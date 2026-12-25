import Foundation
import ImageCaptureCore

/// Talks to the iPhone as a camera (the system's Image Capture service) to delete photos and videos from it.
/// One browser is kept for as long as PortHop runs: macOS announces a phone only to the first one an app starts, so a second
/// try with a new browser would wait for ever. A locked phone isn't a failure either: the work carries on once it is unlocked.
final class PhoneCamera: NSObject, ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    static let shared = PhoneCamera()

    enum Stage: Equatable { case looking, locked, opening, reading(Int), removing(Int, Int) }
    enum Failure: Equatable { case notShowing, unplugged, locked, iCloudPhotos, stoppedAnswering, refused(String), cancelled }
    struct Outcome { var gone = Set<Cleanup.CameraFile>(); var offered = 0; var failure: Failure? }

    /// How long each part may go without anything happening, in seconds.
    var lookFor: TimeInterval = 25, waitLocked: TimeInterval = 600, waitQuiet: TimeInterval = 90
    private let batch = 25

    private final class Job {
        let udid: String, name: String
        let choose: ([Cleanup.CameraFile]) -> [Cleanup.CameraFile]
        let stage: (Stage) -> Void
        let done: (Outcome) -> Void
        var now: Stage?
        var moved = Date()
        var asked: Date?, seen = false, refusals = 0, count = 0
        var queue: [ICCameraItem] = [], total = 0, deleting = false, cancelled = false
        var out = Outcome()
        init(udid: String, name: String, choose: @escaping ([Cleanup.CameraFile]) -> [Cleanup.CameraFile], stage: @escaping (Stage) -> Void, done: @escaping (Outcome) -> Void) {
            self.udid = udid; self.name = name; self.choose = choose; self.stage = stage; self.done = done
        }
    }

    private var browser: ICDeviceBrowser?
    private var camera: ICCameraDevice?
    private var restricted = false, ready = false
    private var job: Job?
    private var timer: Timer?

    /// Opens the iPhone's photo list, asks `choose` which files to remove, removes them and reports which went.
    func remove(udid: String, name: String, choose: @escaping ([Cleanup.CameraFile]) -> [Cleanup.CameraFile],
                stage: @escaping (Stage) -> Void, done: @escaping (Outcome) -> Void) {
        guard job == nil else { return }
        job = Job(udid: udid, name: name, choose: choose, stage: stage, done: done)
        if browser == nil {
            let b = ICDeviceBrowser()
            b.delegate = self
            b.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue) ?? .camera
            browser = b
            b.start()
        }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        step()
    }

    /// Stops after the items being removed at this moment.
    func cancel() {
        guard let job else { return }
        job.cancelled = true
        if job.deleting { camera?.cancelDelete() } else { finish(.cancelled) }
    }

    // MARK: Moving on

    private func set(_ s: Stage) {
        guard let job, job.now != s else { return }
        job.now = s
        job.moved = Date()
        job.stage(s)
    }

    private func finish(_ failure: Failure?) {
        guard let job else { return }
        self.job = nil
        timer?.invalidate()
        timer = nil
        ready = false
        camera?.requestCloseSession()   // the browser stays, so the next try finds the phone at once
        job.out.failure = failure
        job.done(job.out)
    }

    /// Looks at where things stand, twice a second, and does what comes next.
    private func step() {
        guard let job else { return }
        let quiet = Date().timeIntervalSince(job.moved)
        if job.deleting {
            if quiet > waitQuiet { finish(.stoppedAnswering) }
            return
        }
        guard let cam = find(job) else {
            set(.looking)
            if Date().timeIntervalSince(job.moved) > lookFor { finish(job.seen ? .unplugged : .notShowing) }
            return
        }
        if cam !== camera { camera = cam; cam.delegate = self; restricted = false; ready = false; job.asked = nil }
        job.seen = true
        if ready { begin(cam); return }
        let since = job.asked.map { Date().timeIntervalSince($0) }
        if restricted, let since, since > 1.5 {
            // An unlocked phone also says "locked" for a moment while it opens, so only a lasting one counts.
            set(.locked)
            if quiet > waitLocked { finish(.locked) } else if since > 5 { open(cam) }
            return
        }
        if since == nil || (since ?? 0) > 6 && !cam.hasOpenSession { open(cam) }
        if job.count == 0 { set(.opening) }
        if quiet > waitQuiet { finish(.stoppedAnswering) }
    }

    private func open(_ cam: ICCameraDevice) {
        job?.asked = Date()
        cam.requestOpenSession()
    }

    /// Matched by the phone's own identifier. Its name only counts when it is the one phone connected and gives no identifier.
    private func find(_ job: Job) -> ICCameraDevice? {
        let cams = (browser?.devices ?? []).compactMap { $0 as? ICCameraDevice }
        if let mine = cams.first(where: { Cleanup.samePhone($0.serialNumberString, job.udid) }) { return mine }
        return cams.count == 1 && cams[0].name == job.name && (cams[0].serialNumberString ?? "").count < 17 ? cams[0] : nil
    }

    // MARK: Removing

    private static func ref(_ f: ICCameraFile) -> Cleanup.CameraFile {
        Cleanup.CameraFile(folder: f.parentFolder?.name ?? "", name: f.name ?? "", size: Int64(f.fileSize), id: Cleanup.photoID(f.relatedUUID))
    }

    private func begin(_ cam: ICCameraDevice) {
        guard let job else { return }
        let files = (cam.mediaFiles ?? []).compactMap { $0 as? ICCameraFile }
        let refs = files.map(Self.ref)
        job.out.offered = files.count
        let chosen = Set(job.choose(refs))
        job.queue = zip(files, refs).filter { chosen.contains($0.1) }.map(\.0)
        job.total = job.queue.count
        guard job.total > 0 else { finish(nil); return }
        guard cam.capabilities.contains("ICCameraDeviceCanDeleteOneFile") else { finish(cam.iCloudPhotosEnabled ? .iCloudPhotos : .refused("The phone doesn't let this Mac delete its photos.")); return }
        job.deleting = true
        next(cam)
    }

    /// A few at a time, so there is progress to show and stopping works.
    private func next(_ cam: ICCameraDevice) {
        guard let job else { return }
        if job.cancelled { finish(.cancelled); return }
        guard !job.queue.isEmpty else { finish(nil); return }
        set(.removing(job.total - job.queue.count, job.total))
        let now = Array(job.queue.prefix(batch))
        _ = cam.requestDeleteFiles(now, deleteFailed: { _ in }, completion: { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, let job = self.job, job.deleting else { return }
                let went = result[.successful] ?? (error == nil ? now : [])
                job.out.gone.formUnion(went.compactMap { $0 as? ICCameraFile }.map(Self.ref))
                if went.isEmpty && !now.contains(where: { ($0 as? ICCameraFile).map { job.out.gone.contains(Self.ref($0)) } ?? false }) {
                    if job.cancelled { self.finish(.cancelled) }
                    else if cam.isAccessRestrictedAppleDevice || cam.isLocked { self.finish(.locked) }
                    else if cam.iCloudPhotosEnabled { self.finish(.iCloudPhotos) }
                    else { self.finish(.refused(error?.localizedDescription ?? "The phone kept the items.")) }
                    return
                }
                job.queue.removeFirst(min(now.count, job.queue.count))
                self.next(cam)
            }
        })
    }

    // MARK: What the phone tells

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) { step() }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        guard device === camera else { return }
        camera = nil
        ready = false
        restricted = false
        if job?.deleting == true { finish(.unplugged) }
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        guard device === camera, let job, let e = error as NSError? else { return }
        switch e.code {
        case -9943: restricted = true          // locked, or not looked at yet: `step` waits
        case -21347: break                     // already open
        default:
            job.refusals += 1
            if job.refusals >= 3 { finish(.refused(e.localizedDescription)) }
        }
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        guard device === camera, job != nil else { return }
        ready = true
        restricted = false
        step()
    }

    func cameraDevice(_ cam: ICCameraDevice, didAdd items: [ICCameraItem]) {
        guard cam === camera, let job, !job.deleting else { return }
        job.count += items.count
        set(.reading(job.count))
    }

    func cameraDevice(_ cam: ICCameraDevice, didRemove items: [ICCameraItem]) {
        guard cam === camera, let job, job.deleting else { return }
        job.moved = Date()
        job.out.gone.formUnion(items.compactMap { $0 as? ICCameraFile }.map(Self.ref))
    }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        guard device === camera else { return }
        restricted = false
        job?.asked = Date()
        if job?.now == .locked { set(.opening) }
    }

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        guard device === camera else { return }
        restricted = true
        ready = false
    }

    func didRemove(_ device: ICDevice) {}
    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
}
