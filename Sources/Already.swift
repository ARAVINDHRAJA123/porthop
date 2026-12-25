import Foundation

// What earlier copies left in a folder, what is still to come, and taking a copy back.
// The rules are the copy's own (Exporter.run) and the Windows edition's (windows/core/already.js); Tests/golden/already.json holds all of them to it.

/// A folder copies went to, with its record of them.
struct CopyFolder {
    let url: URL
    let record: [String: ExportManifestEntry]

    init(_ url: URL) {
        self.url = url
        // A folder filled by an earlier version keeps its record under the old name: read both, the new one counts.
        record = Exporter.readManifest(url.appendingPathComponent(Exporter.legacyManifestName))
            .merging(Exporter.readManifest(url.appendingPathComponent(Exporter.manifestName))) { _, new in new }
    }

    /// Whether the file a copy left is still there at its full size.
    func stands(_ e: ExportManifestEntry) -> Bool {
        e.exportedSize > 0 && AFC.fileSize(url.appendingPathComponent(e.exportedPath)) == e.exportedSize
    }

    /// The copy of this item in the folder, wherever in it that is: its original or, for an edited one, the edit.
    func holds(_ a: PhotoAsset) -> Bool {
        if let e = record[a.remotePath], e.sourceSize == a.fileSize, stands(e) { return true }
        return a.isEdited && a.renderCandidates.contains { record[$0].map(stands) == true }
    }
}

enum Already {
    struct Count: Equatable {
        var there = 0
        var new = 0
        var newBytes: Int64 = 0
        /// Stored only in iCloud: not there, and not to be had over the cable either.
        var cloud = 0
        /// The room it takes: the new items, their Live Photo videos, and what is needed on the way.
        var room: Int64 = 0
    }

    /// Where the copy of one item goes under these options; nil when its name can't be used.
    static func place(_ a: PhotoAsset, _ o: ExportOptions, in destination: URL) -> URL? {
        var dir = destination
        switch o.subfolder {
        case .flat: break
        case .yearMonth: dir = destination.appendingPathComponent(a.yearMonthFolder, isDirectory: true)
        case .iphoneFolder: dir = destination.appendingPathComponent(a.directory.split(separator: "/").last.map(String.init) ?? "DCIM", isDirectory: true)
        case .custom:
            let sub = SubfolderMode.folder(o.folderPattern, a, album: o.albumName, device: o.deviceName)
            if !sub.isEmpty { dir = destination.appendingPathComponent(sub, isDirectory: true) }
        }
        let chosen = (o.useOriginalNames && !a.originalFilename.isEmpty) ? a.originalFilename : a.filename
        var name = URL(fileURLWithPath: chosen).lastPathComponent.replacingOccurrences(of: ":", with: "-")
        if let stem = Pattern.fileStem(o.namePattern, a, album: o.albumName, device: o.deviceName, original: chosen) {
            let ext = (name as NSString).pathExtension
            name = ext.isEmpty ? stem : stem + "." + ext
        }
        guard !name.isEmpty, name != ".", name != "..", name != "/" else { return nil }
        let file = dir.appendingPathComponent(name)
        return o.convertHEIC && a.isHEIC ? file.deletingPathExtension().appendingPathExtension("jpg") : file
    }

    /// The file an earlier copy of this item left where it would go now, and whether only its name and size say so (it isn't in the record).
    static func copy(of a: PhotoAsset, at final: URL, _ o: ExportOptions, in folder: CopyFolder, record: [String: ExportManifestEntry], taken: Set<String>) -> (path: String, unrecorded: Bool)? {
        guard o.skipExisting else { return nil }
        let rel = Exporter.relativePath(of: final, inside: folder.url)
        if let e = record[a.remotePath], e.preferredPath == rel, e.sourceSize == a.fileSize, folder.stands(e) { return (e.exportedPath, false) }
        // A same-name file whose byte size equals the iPhone's recorded size is the same file from an earlier export (including the
        // original app's): adopt it instead of duplicating.
        if !(o.convertHEIC && a.isHEIC), a.fileSize > 0, !taken.contains(final.path), AFC.fileSize(final) == a.fileSize { return (rel, true) }
        return nil
    }

    /// How much of a copy is there already and how much is new, without asking the phone.
    static func count(_ assets: [PhotoAsset], _ o: ExportOptions, in destination: URL) -> Count {
        let folder = CopyFolder(destination)
        var c = Count(), taken = Set<String>()
        for a in assets {
            guard let final = place(a, o, in: destination) else { continue }
            // With edits asked for, the original being there isn't enough.
            let there = a.isEdited && o.editedVersions ? o.skipExisting && a.renderCandidates.contains { folder.record[$0].map(folder.stands) == true }
                : copy(of: a, at: final, o, in: folder, record: folder.record, taken: taken) != nil
            if there { c.there += 1; taken.insert(final.path); continue }
            if a.isCloudOnly { c.cloud += 1; continue }
            taken.insert(final.path)
            c.new += 1
            c.newBytes += max(0, a.fileSize)
            if o.includeLiveVideo && a.isLivePhoto { c.room += 4_000_000 }
        }
        if c.new > 0 { c.room += c.newBytes + 20_000_000 + (o.convertHEIC ? 300_000_000 : 0) }
        return c
    }

    /// The items with a copy in any of these folders.
    static func copied(_ assets: [PhotoAsset], in folders: [URL]) -> Set<Int64> {
        var left = assets, found = Set<Int64>()
        for f in folders {
            let folder = CopyFolder(f)
            if folder.record.isEmpty { continue }
            left.removeAll { a in
                guard folder.holds(a) else { return false }
                found.insert(a.id)
                return true
            }
        }
        return found
    }

    /// Takes a copy back: the files it made go to the Trash, and the folder's record forgets them. `keep` stays: items no longer on the phone.
    static func undo(_ s: ExportSummary, keep: Set<Int64>, trash: (URL) -> Bool = { (try? FileManager.default.trashItem(at: $0, resultingItemURL: nil)) != nil }) -> (gone: Int, kept: Int) {
        let folder = CopyFolder(s.destination)
        var record = folder.record, gone = 0, kept = 0, dirs = Set<URL>()
        for line in s.report where line.status == .copied && !line.savedAs.isEmpty {
            let file = s.destination.appendingPathComponent(line.savedAs), size = AFC.fileSize(file)
            guard size > 0 else { continue }
            let entry = record.first { $0.value.exportedPath == line.savedAs }
            guard !keep.contains(line.asset.id), entry == nil || entry!.value.exportedSize == size, trash(file) else { kept += 1; continue }
            gone += 1
            dirs.insert(file.deletingLastPathComponent())
            if let entry { record[entry.key] = nil }
            if !line.liveSavedAs.isEmpty { _ = trash(s.destination.appendingPathComponent(line.liveSavedAs)) }
        }
        if gone > 0, let data = try? JSONEncoder().encode(record) { try? data.write(to: s.destination.appendingPathComponent(Exporter.manifestName), options: .atomic) }
        // Folders the copy made and that are empty again.
        for d in dirs where d.path != s.destination.path { rmdir(d.path) }
        return (gone, kept)
    }
}
