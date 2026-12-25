import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Looking after what is running and what was copied: asking before quitting, saying when something finished, taking a copy back,
// ejecting the drive, and knowing which items already have a copy.

extension DeviceManager {
    // MARK: What is running

    /// The work quitting would cut short, and what that would mean. Nil when nothing is running.
    var underway: (what: String, meaning: String)? {
        if restoring { return ("\(deviceName) is being restored", "Stopping a restore part-way can leave the \(deviceKind) unfinished, so it has to be restored again before it can be used.") }
        if backupRunning { return ("A backup is running", "What it has saved so far is kept. Choose Back Up Now later to carry on.") }
        if cleanupBusy { return ("Items are being removed from the \(deviceKind)", "Items that are gone already stay gone: each one has a copy. The rest stay on the \(deviceKind).") }
        if isExporting { return ("\(Fmt.count(progress.shownCount)) of \(Fmt.count(progress.total)) items are copied", "Everything copied so far is safe. Copy to the same folder later to carry on from there.") }
        if afcBusy { return ("Files are being copied", "Files that are finished stay. The one being copied now is left out.") }
        if vaultBusy { return ("The vault is being used", "What is in the vault already is safe. Back up again later to carry on.") }
        if musicBusy && musicJob != nil { return ("Music is being copied", "Songs that are finished stay. Copy again later to carry on.") }
        if appsBusy || tuneBusy { return ("Something is being changed on the \(deviceKind)", "Wait for it to finish, so nothing is left half done.") }
        return nil
    }

    /// Asked when quitting or closing the window while something runs. True when it may quit.
    func mayQuit() -> Bool {
        guard let u = underway else { return true }
        let a = NSAlert()
        a.alertStyle = restoring ? .critical : .warning
        a.messageText = "\(u.what). Quit anyway?"
        a.informativeText = u.meaning
        a.addButton(withTitle: "Keep Going")
        a.addButton(withTitle: "Stop and Quit").hasDestructiveAction = true
        return a.runModal() == .alertSecondButtonReturn
    }

    /// Stops everything, then waits a moment for it to put its unfinished files away.
    func wrapUp(done: @escaping () -> Void) {
        shutdown()
        var tries = 0
        // A timer in the common modes: AppKit waits for the answer in a mode of its own, where queued work may stand still.
        let timer = Timer(timeInterval: 0.15, repeats: true) { t in
            MainActor.assumeIsolated {
                tries += 1
                if tries > 40 || !(self.isExporting || self.afcBusy || self.backupRunning || self.vaultBusy || self.musicJob != nil) { t.invalidate(); done() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Says that a long job ended when PortHop isn't in front: the Dock icon bounces once and a notification shows.
    func finished(_ title: String, _ body: String) {
        guard !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
        Notify.post(title, body)
    }

    /// How far the running job is, for the Dock icon. Nil when nothing measurable runs.
    var workFraction: Double? {
        if backupRunning { return backupPercent }
        if isExporting { return progress.fraction }
        return nil
    }

    // MARK: What already has a copy

    /// Every folder PortHop knows copies went to and can reach now.
    private var copyFolders: [URL] {
        var seen = Set<String>(), out: [URL] = []
        for u in Destinations.list(self).map(\.url) + presets.map({ URL(fileURLWithPath: $0.destination) }) + recentDestinations.map({ URL(fileURLWithPath: $0) })
            where seen.insert(u.path).inserted { out.append(u) }
        return out
    }

    /// Finds the items with a copy in one of those folders. In the background: it looks at every copied file.
    func refreshCopied() {
        copiedToken += 1
        let token = copiedToken, folders = copyFolders, albums = allAlbums
        guard !isAndroid, !albums.isEmpty else { setCopied([]); return }
        Task.detached(priority: .utility) {
            var all: [PhotoAsset] = [], seen = Set<Int64>()
            for a in albums.flatMap(\.assets) where seen.insert(a.id).inserted { all.append(a) }
            let found = Already.copied(all, in: folders)
            await MainActor.run { if token == self.copiedToken { self.setCopied(found) } }
        }
    }

    // MARK: Taking a copy back

    /// Whether this copy's files can go to the Trash again: not once anything was removed from the phone because of them.
    func canUndo(_ s: ExportSummary) -> Bool {
        s.copied > 0 && s.sentTo == nil && !removedAfter.contains(s.id) && undone?.copy != s.id && isBack(s.deviceID) && !isExporting && !cleanupBusy
            && FileManager.default.fileExists(atPath: s.destination.path)
    }

    func undoCopy(_ s: ExportSummary) {
        guard canUndo(s), !undoing else { return }
        undoing = true
        // An item no longer on the phone keeps its copy: it may be the only one.
        let there = Set(allAlbums.flatMap(\.assets).map(\.id)), keep = Set(s.report.map(\.asset.id).filter { !there.contains($0) })
        Task.detached {
            let r = Already.undo(s, keep: keep)
            if r.gone > 0, let report = s.reportURL { try? FileManager.default.trashItem(at: report, resultingItemURL: nil) }
            await MainActor.run {
                self.undoing = false
                var text = r.gone == 0 ? "Nothing was moved." : "\(Fmt.count(r.gone)) item\(r.gone == 1 ? "" : "s") moved to the Trash."
                if r.kept > 0 { text += " \(Fmt.count(r.kept)) stayed in the folder: changed since, no longer on the \(self.deviceKind), or on a drive without a Trash." }
                self.undone = (s.id, text)
                self.refreshVolumes()
                self.refreshCopied()
            }
        }
    }

    // MARK: Drives

    /// The connected external drive a folder is on.
    func drive(of url: URL) -> VolumeInfo? { volumes.first { url.path == $0.url.path || url.path.hasPrefix($0.url.path + "/") } }

    /// Ejects a drive. Returns what went wrong, or nil when it can be unplugged.
    func eject(_ volume: URL, name: String) async -> String? {
        let problem: String? = await Task.detached {
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: volume); return nil }
            catch { return "\(name) could not be ejected." }
        }.value
        refreshVolumes()
        return problem
    }

    // MARK: Saved hops

    func renamePreset(_ p: HopPreset, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = presets.firstIndex(where: { $0.id == p.id }) else { return }
        presets[i].name = clean
        savePresets()
    }

    /// Points a saved hop at another folder: its drive was replaced, or the folder was moved.
    func movePreset(_ p: HopPreset, to folder: URL) {
        guard let i = presets.firstIndex(where: { $0.id == p.id }) else { return }
        presets[i].destination = folder.path
        savePresets()
        refreshCopied()
    }

    // MARK: Old backups

    /// Moves a backup to the Trash. The list is read again either way.
    func trashBackup(_ b: BackupEntry) {
        guard !backupRunning else { return }
        clearSetback(.backup)
        // An earlier version sits alone in a folder named after its date; that folder goes with it.
        let whole = b.isSnapshot ? b.path.deletingLastPathComponent() : b.path
        Task.detached {
            var problem: String?
            do { try FileManager.default.trashItem(at: whole, resultingItemURL: nil) } catch { problem = "The backup could not be moved to the Trash: \(error.localizedDescription)" }
            let p = problem
            await MainActor.run {
                if let p { self.stuck(.backup, p, cause: .saving, needsDevice: false) { self.trashBackup(b) } }
                self.refreshBackups()
            }
        }
    }

    // MARK: Opening a file from the phone

    /// Pictures, videos, sounds and documents open; anything that could run as a program is only shown in Finder.
    nonisolated static func opensSafely(_ file: URL) -> Bool {
        guard let t = UTType(filenameExtension: file.pathExtension) else { return false }
        if [UTType.script, .sourceCode, .executable, .application].contains(where: t.conforms) { return false }
        return [UTType.image, .audiovisualContent, .pdf, .text, .presentation, .spreadsheet, .compositeContent, .epub].contains(where: t.conforms)
    }

    /// Copies one file to a temporary folder and opens it. What is changed there never reaches the phone.
    func openFile(_ e: AFCFileEntry) {
        guard let device, let tools, !e.isDirectory, !afcBusy else { return }
        let app = afcApp, job = ExportJob()
        transferJob = job
        afcBusy = true
        clearSetback(.files)
        afcMessageIsError = false
        afcMessage = "Opening \(e.name)…"
        let dir = ThumbnailLoader.cacheRoot.appendingPathComponent("open/\(UUID().uuidString)", isDirectory: true)
        Task.detached {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let local = dir.appendingPathComponent(e.name.replacingOccurrences(of: "/", with: "-"))
            if device.isAndroid { _ = Android.pull(e.path, to: local, device: device, tools: tools, onStart: { job.track($0) }) }
            else {
                let remote = e.path.hasPrefix("/") ? String(e.path.dropFirst()) : e.path
                _ = Shell.run(tools.afc, device.baseArgs + AFC.container(app) + ["--", "get", remote, local.path], onStart: { job.track($0) })
            }
            let size = AFC.fileSize(local), ok = size > 0 && (e.size <= 0 || size == e.size) || e.size == 0 && FileManager.default.fileExists(atPath: local.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: local.path)   // opens as a locked copy, so nobody saves work into a temporary file
            await MainActor.run {
                self.afcBusy = false
                self.transferJob = nil
                self.afcMessage = ""
                if job.isCancelled { return }
                guard ok else { self.stuck(.files, "“\(e.name)” could not be read.", cause: device.isAndroid ? .adb : .locked) { self.openFile(e) }; return }
                if !Self.opensSafely(local) || !NSWorkspace.shared.open(local) { NSWorkspace.shared.activateFileViewerSelecting([local]) }
            }
        }
    }
}

// MARK: - The Dock icon

/// A progress bar on the Dock icon while something is copied, backed up or restored.
@MainActor
enum DockProgress {
    private static var shown: Int?

    static func show(_ fraction: Double?) {
        let percent = fraction.map { Int(max(0, min(1, $0)) * 100) }
        guard percent != shown else { return }
        shown = percent
        let tile = NSApp.dockTile
        if let percent {
            let icon = NSImageView(image: NSApp.applicationIconImage)
            icon.frame = NSRect(origin: .zero, size: tile.size)
            let bar = Bar(frame: NSRect(x: tile.size.width * 0.12, y: tile.size.height * 0.1, width: tile.size.width * 0.76, height: tile.size.height * 0.11))
            bar.fraction = CGFloat(percent) / 100
            icon.addSubview(bar)
            tile.contentView = icon
        } else { tile.contentView = nil }
        tile.display()
    }

    private final class Bar: NSView {
        var fraction: CGFloat = 0
        override func draw(_ dirty: NSRect) {
            let r = bounds.insetBy(dx: 1, dy: 1), radius = r.height / 2
            NSColor.black.withAlphaComponent(0.6).setFill()
            NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: max(r.height, r.width * fraction), height: r.height).insetBy(dx: 2, dy: 2), xRadius: radius, yRadius: radius).fill()
        }
    }
}

// MARK: - Asking before the window closes

/// Closing the window quits PortHop, so while something runs it asks first. It stands in front of SwiftUI's own window delegate and passes everything else on.
@MainActor
final class CloseGuard: NSObject, NSWindowDelegate {
    static var manager: DeviceManager? { AppDelegate.manager }
    private weak var original: NSWindowDelegate?

    static func watch(_ window: NSWindow) {
        guard !(window.delegate is CloseGuard) else { return }
        let g = CloseGuard()
        g.original = window.delegate
        objc_setAssociatedObject(window, "PortHopCloseGuard", g, .OBJC_ASSOCIATION_RETAIN)
        window.delegate = g
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if Self.manager?.underway != nil { NSApp.terminate(nil); return false }   // the same question as for quitting; the window stays while it is asked
        return original?.windowShouldClose?(sender) ?? true
    }

    override func responds(to s: Selector!) -> Bool { super.responds(to: s) || original?.responds(to: s) == true }
    override func forwardingTarget(for s: Selector!) -> Any? { original }
}

struct WindowCare: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Finder() }
    func updateNSView(_ view: NSView, context: Context) {}
    private final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // SwiftUI puts its own delegate in place first.
            for wait in [0.0, 1.0] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in if let w = self?.window { CloseGuard.watch(w) } } }
        }
    }
}

// MARK: - Buttons

/// Ejects the drive a copy went to, and says when it can be unplugged.
struct EjectButton: View {
    @ObservedObject var m: DeviceManager
    let volume: VolumeInfo
    @State private var ejecting = false
    @State private var out = false

    var body: some View {
        if out {
            Label("Safe to unplug \(volume.name)", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(Theme.success)
        } else {
            Button { eject() } label: { Label(ejecting ? "Ejecting…" : "Eject \(volume.name)", systemImage: "eject.fill") }
                .buttonStyle(SoftButtonStyle()).disabled(ejecting || m.underway != nil)
        }
    }

    private func eject() {
        ejecting = true
        Task {
            let problem = await m.eject(volume.url, name: volume.name)
            ejecting = false
            if let problem { if m.askAgain("The drive is still in use", problem, cause: .eject) { eject() } } else { out = true }
        }
    }
}

/// A message on a page with a button that carries on what was stopped.
struct CarryOnButton: View {
    @ObservedObject var m: DeviceManager
    let area: Setback.Area
    var body: some View {
        if let go = m.carryOn[area] {
            Button { m.carryOn[area] = nil; go() } label: { Label("Carry On", systemImage: "arrow.clockwise") }.buttonStyle(SoftButtonStyle())
        }
    }
}
