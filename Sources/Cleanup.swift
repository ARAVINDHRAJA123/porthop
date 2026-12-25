import Foundation

/// Removing from the phone what has been copied, the way Image Capture does it, so the phone's Photos library stays correct.
/// Only items whose copy is confirmed in the destination folder are ever removed.
enum Cleanup {
    struct CameraFile: Hashable {
        let folder: String, name: String, size: Int64
        /// The photo's own ID in the phone's library, when the phone tells it.
        var id = ""
    }

    /// Why something that was copied stays on the phone.
    enum Stay: String, CaseIterable {
        case edited, live, unconfirmed, more, changed, hidden, notOffered
    }

    static func ext(_ name: String) -> String { (name as NSString).pathExtension.lowercased() }

    /// Items safe to remove after a copy: copied (or already there), the copy is in the folder at its full size, and nothing
    /// of the item would be lost (a Live Photo's video and an edited version must have been copied too). The rest, by reason.
    static func review(_ s: ExportSummary, options: ExportOptions) -> (ready: [PhotoAsset], stay: [Stay: Int]) {
        var ready: [PhotoAsset] = [], stay: [Stay: Int] = [:]
        for line in s.report {
            guard line.status == .copied || line.status == .skipped, !line.savedAs.isEmpty else { continue }
            let a = line.asset
            let size = AFC.fileSize(s.destination.appendingPathComponent(line.savedAs))
            let converted = options.convertHEIC && ["heic", "heif"].contains(ext(a.filename))
            let why: Stay? = !(size > 0 && (converted || a.fileSize <= 0 || size == a.fileSize)) ? .unconfirmed
                : (a.isEdited && !options.editedVersions ? .edited : (a.isLivePhoto && !hasLive(line, s.destination) ? .live : nil))
            if let why { stay[why, default: 0] += 1 } else { ready.append(a) }
        }
        return (ready, stay)
    }

    /// The copy of its video is there too. The option being on isn't enough: the video may not have come across.
    private static func hasLive(_ line: ReportLine, _ folder: URL) -> Bool {
        !line.liveSavedAs.isEmpty && AFC.fileSize(folder.appendingPathComponent(line.liveSavedAs)) > 0
    }

    static func confirmed(_ s: ExportSummary, options: ExportOptions) -> [PhotoAsset] { review(s, options: options).ready }

    /// The photo's ID inside what the camera interface calls a file's related ID ("<ID>/L0/001").
    static func photoID(_ related: String?) -> String {
        let id = String((related ?? "").prefix(36)).uppercased()
        return UUID(uuidString: id) == nil ? "" : id
    }

    /// Whether a camera's serial number and a device ID name the same phone. The camera leaves out a zero of the second half
    /// ("00008130-0A…" for "00008130-00A…"), so each half is compared as a number.
    static func samePhone(_ serial: String?, _ udid: String) -> Bool {
        func halves(_ s: String) -> [String] {
            var h = s.lowercased().split(separator: "-").map(String.init)
            if h.count == 1, (17...24).contains(h[0].count) { h = [String(h[0].prefix(8)), String(h[0].dropFirst(8))] }
            return h.map { String($0.drop { $0 == "0" }) }
        }
        let mine = halves(serial ?? "")
        return mine.contains { !$0.isEmpty } && mine == halves(udid)
    }

    /// The iPhone's camera files that belong to confirmed items, and why the others stay.
    /// Recent iOS versions show made-up folders and names to a camera program but tell each photo's own ID, and then only the ID counts.
    /// A photo with a file that wasn't copied (an edit made since, the RAW next to a JPEG) stays, as does one whose size has changed.
    static func match(_ assets: [PhotoAsset], files: [CameraFile], liveVideos: Bool) -> (remove: [Int64: [CameraFile]], stay: [Stay: Int]) {
        var byID: [String: [CameraFile]] = [:]
        for f in files where !f.id.isEmpty { byID[f.id, default: []].append(f) }
        guard assets.contains(where: { byID[$0.uuid.uppercased()] != nil }) else { return matchByName(assets, files: files, liveVideos: liveVideos) }
        var out: [Int64: [CameraFile]] = [:], stay: [Stay: Int] = [:]
        for a in assets {
            guard let mine = byID[a.uuid.uppercased()] else { stay[a.isHidden ? .hidden : .notOffered, default: 0] += 1; continue }
            let kind = ext(a.filename)
            let videos = a.isLivePhoto && liveVideos ? mine.filter { ext($0.name) == "mov" }.count : 0
            let sameKind = mine.filter { ext($0.name) == kind }
            if mine.count - videos > (a.renderPath == nil ? 1 : 2) { stay[.more, default: 0] += 1 }
            else if a.fileSize > 0, !sameKind.isEmpty, !sameKind.contains(where: { $0.size <= 0 || $0.size == a.fileSize }) { stay[.changed, default: 0] += 1 }
            else { out[a.id] = mine }
        }
        return (out, stay)
    }

    /// Older iOS versions: the same folder and name. The iPhone may offer a HEIC photo as a JPEG
    /// (Settings › Photos › Transfer to Mac or PC: Automatic), so the name without its extension decides.
    private static func matchByName(_ assets: [PhotoAsset], files: [CameraFile], liveVideos: Bool) -> (remove: [Int64: [CameraFile]], stay: [Stay: Int]) {
        func key(_ folder: String, _ name: String) -> String { folder.uppercased() + "/" + (name as NSString).deletingPathExtension.uppercased() }
        var byKey: [String: [CameraFile]] = [:]
        for f in files { byKey[key(f.folder, f.name), default: []].append(f) }
        var out: [Int64: [CameraFile]] = [:], stay: [Stay: Int] = [:]
        for a in assets {
            guard let list = byKey[key((a.directory as NSString).lastPathComponent, a.filename)] else { stay[a.isHidden ? .hidden : .notOffered, default: 0] += 1; continue }
            let mine = ext(a.filename)
            let offersOriginal = list.contains { ext($0.name) == mine }
            let picked = list.filter { f in
                let theirs = ext(f.name)
                let same = theirs == mine && (f.size <= 0 || a.fileSize <= 0 || f.size == a.fileSize)
                let converted = !offersOriginal && ["heic", "heif"].contains(mine) && ["jpg", "jpeg"].contains(theirs)
                let live = a.isLivePhoto && liveVideos && theirs == "mov" && mine != "mov"
                return same || converted || live
            }
            let raw = list.contains { !picked.contains($0) && ["dng", "cr2", "cr3", "nef", "arw", "raf"].contains(ext($0.name)) }
            if picked.isEmpty { stay[.changed, default: 0] += 1 } else if raw { stay[.more, default: 0] += 1 } else { out[a.id] = picked }
        }
        return (out, stay)
    }

    static func deletable(_ assets: [PhotoAsset], files: [CameraFile], liveVideos: Bool) -> [CameraFile] {
        Set(match(assets, files: files, liveVideos: liveVideos).remove.values.joined()).sorted { ($0.folder, $0.name) < ($1.folder, $1.name) }
    }

    struct AndroidPair: Hashable { let remote: String; let local: URL }

    /// Phone files under copied folders whose copy has the same size: safe to delete.
    static func androidConfirmed(_ pairs: [AndroidPair], device: Device, tools: Tools) -> [AFCFileEntry] {
        var out: [AFCFileEntry] = []
        for p in pairs {
            for e in Android.filesBelow(p.remote, device: device, tools: tools) where e.path.hasPrefix(p.remote + "/") {
                let rel = String(e.path.dropFirst(p.remote.count + 1))
                let local = p.local.appendingPathComponent(rel)
                if e.size > 0, AFC.fileSize(local) == e.size { out.append(e) }
            }
        }
        return out
    }
}
