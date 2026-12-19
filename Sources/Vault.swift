import Foundation
import SQLite3
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// PortHop Vault: every photo and video from each phone, kept once on a drive and versioned by date, like Time Machine.
///
///     <drive>/PortHop Vault/
///       objects/ab/cd/<sha256>.<ext>     each unique file once, named by its SHA-256
///       snapshots/<date>_<device>.json   what was on a phone at each backup
///       devices/<device>.json            name, kind, first and last seen
///       Browse/<device>/<YYYY>/<MM>/…    the same files as clones, for Finder (APFS only: clones take no extra space)
///       vault.sqlite                     the index: which file of which phone item is which object
///       tmp/                             files on their way in; cleared at the start of every run
///
/// Nothing is copied twice: an item already in the vault is recognised by its key (the phone's own ID, name, size and
/// change date) before anything is transferred, and a file whose content is already stored (from another phone, say)
/// is dropped after hashing. Items deleted on the phone are kept and marked. The Windows app writes the same layout.
enum Vault {
    static let folderName = "PortHop Vault"
    static let format = 1

    /// The vault for a chosen place: the place itself when it already is one, else "PortHop Vault" inside it.
    static func root(for place: URL) -> URL {
        place.lastPathComponent == folderName ? place : place.appendingPathComponent(folderName, isDirectory: true)
    }
    static func exists(at root: URL) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent("vault.sqlite").path) }

    // MARK: What is on a phone

    /// One file of an item: the original, a Live Photo's video or the rendered edit. Optional parts may not be on the phone.
    struct Part {
        var part: String
        var remotes: [String]
        var size: Int64
        var optional = false
    }

    struct Item {
        var key: String
        var name: String
        var taken: Date?
        var kind: String
        var albums: [String] = []
        var favorite = false
        var hidden = false
        var cloudOnly = false
        var parts: [Part]
    }

    /// Every item in an iPhone's library (hidden ones included, Recently Deleted left out): the original, the video of a
    /// Live Photo and the rendered edit of an edited item, each kept as it is on the phone.
    static func items(iPhone cat: Catalog) -> [Item] {
        var albums: [Int64: [String]] = [:]
        for album in cat.user { for a in album.assets { albums[a.id, default: []].append(album.title) } }
        let all = (cat.smart.first { $0.id == "smart_all" }?.assets ?? []) + (cat.smart.first { $0.id == "smart_hidden" }?.assets ?? [])
        var seen = Set<Int64>()
        return all.compactMap { a -> Item? in
            guard seen.insert(a.id).inserted else { return nil }
            let dir = a.directory.hasPrefix("/") ? String(a.directory.dropFirst()) : a.directory
            let original = "\(dir)/\(a.filename)"
            var parts = [Part(part: "original", remotes: [original], size: a.fileSize)]
            if a.isLivePhoto { parts.append(Part(part: "live", remotes: [(original as NSString).deletingPathExtension + ".MOV"], size: 0, optional: true)) }
            if a.isEdited { parts.append(Part(part: "edited", remotes: a.renderCandidates, size: 0, optional: true)) }
            let key = [a.uuid.isEmpty ? original : a.uuid, a.filename, String(a.fileSize), String(Int64(a.modified))].joined(separator: "|")
            return Item(key: key, name: a.filename, taken: a.dateCreated, kind: a.isVideo ? "video" : (a.isLivePhoto ? "live" : "photo"),
                        albums: Array(Set(albums[a.id] ?? [])).sorted(), favorite: a.isFavorite, hidden: a.isHidden, cloudOnly: a.isCloudOnly, parts: parts)
        }
    }

    /// Android's media index (MediaStore): every photo and video with its path, size, change date and type.
    static let androidQuery = "content query --uri content://media/external/file --projection _id:_data:_size:date_modified:mime_type:datetaken --where 'media_type=1 OR media_type=3'"

    static func items(android out: String) -> [Item] {
        guard let re = try? NSRegularExpression(pattern: #"^Row: \d+ _id=\d+, _data=(.*), _size=(\d+|NULL), date_modified=(\d+|NULL), mime_type=(.*?), datetaken=(\d+|NULL)\s*$"#) else { return [] }
        var list: [Item] = []
        var seen = Set<String>()
        for raw in out.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            guard let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
            func g(_ i: Int) -> String { Range(m.range(at: i), in: line).map { String(line[$0]) } ?? "" }
            var path = g(1)
            for pre in ["/storage/emulated/0", "/sdcard"] where path.hasPrefix(pre + "/") { path = "/sdcard" + path.dropFirst(pre.count) }
            guard path.hasPrefix("/"), seen.insert(path).inserted else { continue }
            let size = Int64(g(2)) ?? 0, modified = Int64(g(3)) ?? 0, takenMS = Int64(g(5)) ?? 0
            let taken = takenMS > 0 ? Date(timeIntervalSince1970: Double(takenMS) / 1000) : (modified > 0 ? Date(timeIntervalSince1970: Double(modified)) : nil)
            let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            list.append(Item(key: "\(path)|\(size)|\(modified)", name: (path as NSString).lastPathComponent, taken: taken,
                             kind: g(4).hasPrefix("video/") ? "video" : "photo", albums: folder.isEmpty ? [] : [folder],
                             parts: [Part(part: "original", remotes: [path], size: size)]))
        }
        return list
    }

    // MARK: Running a backup

    struct Options {
        /// Browse view: HEIC photos become JPEG copies there (the vault itself always keeps the original).
        var convertHEICInBrowse = false
        /// nil: make the Browse view when the drive can clone files (APFS). false: never (tests use it to act like exFAT).
        var browse: Bool? = nil
        /// Tests: stop as if the app crashed after this many files were stored.
        var crashAfterFiles: Int? = nil
    }

    struct Summary {
        var items = 0, newItems = 0, newFiles = 0, duplicates = 0, cloudOnly = 0, deletedOnPhone = 0
        var newBytes: Int64 = 0
        var errors: [String] = []
        var cancelled = false, crashed = false, browse = false
        var snapshot: URL?
        var fatal: String?
        var elapsed: Double = 0
        var line: String { "\(newItems) new · \(Fmt.bytes(newBytes)) · \(errors.count) error\(errors.count == 1 ? "" : "s")" }
    }

    struct Progress { var done = 0, total = 0; var bytes: Int64 = 0, totalBytes: Int64 = 0; var current = "" }

    /// Backs up one phone into the vault at `root`. `items` is what the phone has now; only files the vault doesn't have are copied.
    static func backup(items: [Item], device: Device, name: String, root: URL, tools: Tools, options: Options = Options(),
                       job: ExportJob, progress: @escaping (Progress) -> Void = { _ in }) -> Summary {
        let started = Date()
        var s = Summary()
        s.items = items.count
        let fm = FileManager.default
        let tmp = root.appendingPathComponent("tmp", isDirectory: true)
        do {
            for d in ["objects", "snapshots", "devices"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
            try? fm.removeItem(at: tmp)   // what a stopped or crashed run left: never part of the vault
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        } catch { s.fatal = "The vault folder can't be written to (\(error.localizedDescription))."; return s }
        guard let db = DB(root.appendingPathComponent("vault.sqlite")) else { s.fatal = "The vault's index (vault.sqlite) can't be opened."; return s }
        let now = Date(), stamp = iso(now)
        writeDevice(root: root, device: device, name: name, now: stamp)

        // What the vault already holds for this phone, and the optional files it already knows are not there.
        var known: [String: (hash: String, ext: String)] = [:]
        db.run("SELECT f.key, f.part, f.hash, o.ext FROM files f JOIN objects o ON o.hash = f.hash WHERE f.device = ?", [device.udid]) { r in
            known[r.text(0) + "\u{1}" + r.text(1)] = (r.text(2), r.text(3))
        }
        var absent = Set<String>()
        db.run("SELECT key, part FROM absent WHERE device = ?", [device.udid]) { r in absent.insert(r.text(0) + "\u{1}" + r.text(1)) }
        let knownKeys: Set<String> = {
            var k = Set<String>()
            db.run("SELECT DISTINCT key FROM files WHERE device = ?", [device.udid]) { r in k.insert(r.text(0)) }
            return k
        }()

        struct Want { var item: Int; var part: Int; var remote: String; var local: URL; var size: Int64; var optional: Bool; var ext: String }
        var queue: [Want] = []
        var stored: [Int: [String: String]] = [:]   // item → part → object name
        for (i, item) in items.enumerated() {
            for (p, part) in item.parts.enumerated() {
                let id = item.key + "\u{1}" + part.part
                if let k = known[id], fm.fileExists(atPath: objectURL(root, k.hash, k.ext).path) { stored[i, default: [:]][part.part] = k.hash + "." + k.ext; continue }
                if part.optional && absent.contains(id) { continue }
                if part.part == "original" && item.cloudOnly { s.cloudOnly += 1; continue }
                for remote in part.remotes {
                    let ext = extensionOf(remote)
                    queue.append(Want(item: i, part: p, remote: remote, local: tmp.appendingPathComponent("\(queue.count).\(ext)"), size: part.size, optional: part.optional, ext: ext))
                }
            }
        }

        var pr = Progress(total: queue.count, totalBytes: queue.reduce(0) { $0 + max(0, $1.size) })
        progress(pr)
        var storedCount = 0
        var newKeys = Set<String>()
        func ingest(_ w: Want) -> Bool {
            guard let hash = sha256(w.local) else { return false }
            let size = AFC.fileSize(w.local)
            let dest = objectURL(root, hash, w.ext)
            if fm.fileExists(atPath: dest.path) { try? fm.removeItem(at: w.local); s.duplicates += 1 }
            else {
                do {
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.moveItem(at: w.local, to: dest)
                } catch { return false }
                s.newBytes += size
                db.run("INSERT OR IGNORE INTO objects(hash, ext, size, added) VALUES(?, ?, ?, ?)", [hash, w.ext, size, stamp])
            }
            let item = items[w.item], part = item.parts[w.part]
            db.run("""
                INSERT INTO files(device, key, part, hash, name, taken, kind, albums, favorite, hidden, first_seen, last_seen, deleted_on, browse)
                VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL)
                ON CONFLICT(device, key, part) DO UPDATE SET hash = excluded.hash, last_seen = excluded.last_seen, deleted_on = NULL, browse = NULL
                """, [device.udid, item.key, part.part, hash, item.name, item.taken?.timeIntervalSince1970, item.kind, item.albums.joined(separator: "\n"),
                      item.favorite, item.hidden, stamp, stamp])
            stored[w.item, default: [:]][part.part] = hash + "." + w.ext
            s.newFiles += 1
            if !knownKeys.contains(item.key) { newKeys.insert(item.key) }
            storedCount += 1
            return true
        }

        // Copies in batches: one afcclient session (iPhone) or a few adb pulls (Android) per batch.
        let batchSize = device.isAndroid ? 40 : 20
        var start = 0
        while start < queue.count, !job.isCancelled {
            let batch = Array(queue[start..<min(start + batchSize, queue.count)])
            start += batch.count
            fetch(batch.map { ($0.remote, $0.local) }, expected: batch.reduce(0) { $0 + max(0, $1.size) }, device: device, tools: tools, tmp: tmp, job: job)
            if job.isCancelled { break }   // a transfer stopped part-way is never stored
            db.exec("BEGIN")
            for w in batch {
                pr.done += 1; pr.current = items[w.item].name
                let got = AFC.fileSize(w.local)
                var good = got > 0 && (w.size <= 0 || got == w.size)
                if got > 0, w.size > 0, got != w.size, !device.isAndroid { good = AFC.remoteSize(w.remote, device: device, tools: tools) == got }
                if got > 0, device.isAndroid { good = true }   // adb checks every transfer itself; the media index can lag behind
                if good, stored[w.item]?[items[w.item].parts[w.part].part] == nil, ingest(w) {
                    pr.bytes += got
                    if let limit = options.crashAfterFiles, storedCount >= limit { db.exec("COMMIT"); s.crashed = true; return s }
                    continue
                }
                try? fm.removeItem(at: w.local)
            }
            // Optional files that weren't on the phone are remembered, so they aren't asked for again next time.
            for w in batch where w.optional && stored[w.item]?[items[w.item].parts[w.part].part] == nil {
                let rest = batch.filter { $0.item == w.item && $0.part == w.part }
                if rest.last?.remote == w.remote { db.run("INSERT OR IGNORE INTO absent(device, key, part) VALUES(?, ?, ?)", [device.udid, items[w.item].key, items[w.item].parts[w.part].part]) }
            }
            db.exec("COMMIT")
            progress(pr)
        }
        try? fm.removeItem(at: tmp)
        s.newItems = newKeys.count
        for (i, item) in items.enumerated() where !item.cloudOnly && stored[i]?["original"] == nil && !job.isCancelled {
            s.errors.append("\(item.name): the copy did not complete.")
        }
        if job.isCancelled { s.cancelled = true; s.elapsed = Date().timeIntervalSince(started); return s }

        // Items the vault holds for this phone that are no longer on it: deleted on the phone, kept here and marked.
        let present = Set(items.map(\.key))
        var gone: [String] = []
        db.run("SELECT DISTINCT key FROM files WHERE device = ? AND deleted_on IS NULL", [device.udid]) { r in if !present.contains(r.text(0)) { gone.append(r.text(0)) } }
        db.exec("BEGIN")
        for k in gone { db.run("UPDATE files SET deleted_on = ? WHERE device = ? AND key = ? AND deleted_on IS NULL", [stamp, device.udid, k]) }
        db.run("UPDATE files SET deleted_on = NULL, last_seen = ? WHERE device = ? AND deleted_on IS NOT NULL AND key IN (SELECT value FROM json_each(?))",
               [stamp, device.udid, jsonString(Array(present))])
        db.exec("COMMIT")
        s.deletedOnPhone = gone.count

        // The snapshot: everything on the phone now, and what was deleted on it since the last one.
        var deleted: [[String: Any]] = []
        if !gone.isEmpty {
            var byKey: [String: [String: Any]] = [:]
            db.run("SELECT f.key, f.part, f.hash, o.ext, f.name FROM files f JOIN objects o ON o.hash = f.hash WHERE f.device = ? AND f.deleted_on = ?", [device.udid, stamp]) { r in
                var e = byKey[r.text(0)] ?? ["key": r.text(0), "name": r.text(4), "files": [String: String]()]
                var files = e["files"] as? [String: String] ?? [:]
                files[r.text(1)] = r.text(2) + "." + r.text(3)
                e["files"] = files
                byKey[r.text(0)] = e
            }
            deleted = byKey.keys.sorted().compactMap { byKey[$0] }
        }
        let snapshot: [String: Any] = [
            "format": format, "app": "PortHop (Mac)", "takenAt": stamp,
            "device": ["id": device.udid, "name": name, "kind": device.isAndroid ? "android" : "ios"],
            "counts": ["items": items.count, "new": s.newItems, "newBytes": s.newBytes, "errors": s.errors.count, "deletedOnPhone": gone.count, "cloudOnly": s.cloudOnly],
            "items": items.enumerated().map { i, item -> [String: Any] in
                var e: [String: Any] = ["key": item.key, "name": item.name, "kind": item.kind, "albums": item.albums, "favorite": item.favorite,
                                        "hidden": item.hidden, "taken": item.taken.map(iso) ?? NSNull(), "files": stored[i] ?? [:]]
                if item.cloudOnly { e["cloudOnly"] = true }
                return e
            },
            "deletedOnPhone": deleted,
        ]
        var fileName = "\(snapshotStamp(now))_\(safe(device.udid)).json"
        var n = 2
        while fm.fileExists(atPath: root.appendingPathComponent("snapshots").appendingPathComponent(fileName).path) {
            fileName = "\(snapshotStamp(now))_\(safe(device.udid))-\(n).json"   // two backups of one phone in the same second
            n += 1
        }
        let url = root.appendingPathComponent("snapshots").appendingPathComponent(fileName)
        if let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys]),
           (try? data.write(to: url, options: .atomic)) != nil {
            s.snapshot = url
            db.run("INSERT OR REPLACE INTO snapshots(file, device, taken_at, items, new_items, new_bytes, errors) VALUES(?, ?, ?, ?, ?, ?, ?)",
                   [fileName, device.udid, stamp, items.count, s.newItems, s.newBytes, s.errors.count])
        } else { s.errors.append("The snapshot could not be written.") }

        if options.browse ?? canClone(root) { s.browse = makeBrowse(root: root, device: device, name: name, db: db, convertHEIC: options.convertHEICInBrowse) }
        s.elapsed = Date().timeIntervalSince(started)
        return s
    }

    /// Copies phone files into the vault's tmp folder. A file that couldn't be copied is simply missing afterwards.
    private static func fetch(_ files: [(remote: String, local: URL)], expected: Int64, device: Device, tools: Tools, tmp: URL, job: ExportJob) {
        let timeout = 120 + Double(expected) / 5_000_000
        if !device.isAndroid {
            var cmds = ""
            for f in files { if let r = AFC.quote(f.remote), let l = AFC.quote(f.local.path) { cmds += "get \(r) \(l)\n" } }
            _ = Shell.run(tools.afc, device.baseArgs, stdin: cmds + "quit\n", timeout: timeout, onStart: { job.track($0) })
            return
        }
        guard let adb = tools.adb else { return }
        // adb pull takes several files into one folder; files with the same name go in separate pulls.
        var groups: [[(remote: String, local: URL)]] = []
        for f in files {
            let n = (f.remote as NSString).lastPathComponent
            if let i = groups.firstIndex(where: { g in !g.contains { ($0.remote as NSString).lastPathComponent == n } }) { groups[i].append(f) } else { groups.append([f]) }
        }
        for (gi, group) in groups.enumerated() where !job.isCancelled {
            let dir = tmp.appendingPathComponent("pull-\(UUID().uuidString)-\(gi)", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            _ = Shell.run(adb, Android.args(device) + ["pull", "-a"] + group.map(\.remote) + [dir.path], timeout: timeout, onStart: { job.track($0) })
            for f in group {
                let got = dir.appendingPathComponent((f.remote as NSString).lastPathComponent)
                try? FileManager.default.moveItem(at: got, to: f.local)
            }
            try? FileManager.default.removeItem(at: dir)
        }
    }

    // MARK: Browse view (APFS clones)

    /// True when files on this drive can be cloned (APFS): the Browse view then takes no extra space.
    static func canClone(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeSupportsFileCloningKey]))?.volumeSupportsFileCloning ?? false
    }

    /// Browse/<device>/<YYYY>/<MM>/<name>: every file of this phone not yet there, as a clone of its object.
    @discardableResult
    private static func makeBrowse(root: URL, device: Device, name: String, db: DB, convertHEIC: Bool) -> Bool {
        let fm = FileManager.default
        let base = root.appendingPathComponent("Browse").appendingPathComponent(safe(name.isEmpty ? device.udid : name))
        var rows: [(key: String, part: String, hash: String, ext: String, name: String, taken: Double?)] = []
        db.run("SELECT f.key, f.part, f.hash, o.ext, f.name, f.taken FROM files f JOIN objects o ON o.hash = f.hash WHERE f.device = ? AND f.browse IS NULL",
               [device.udid]) { r in rows.append((r.text(0), r.text(1), r.text(2), r.text(3), r.text(4), r.isNull(5) ? nil : r.double(5))) }
        var ok = true
        db.exec("BEGIN")
        for row in rows {
            let date = row.taken.map { Date(timeIntervalSince1970: $0) }
            let folder = date.map { base.appendingPathComponent(yearFormatter.string(from: $0)).appendingPathComponent(monthFormatter.string(from: $0)) }
                ?? base.appendingPathComponent("Unknown Date")
            let stem = safe((row.name as NSString).deletingPathExtension)
            let heic = convertHEIC && ["heic", "heif"].contains(row.ext)
            let fileName = row.part == "edited" ? "\(stem) (edited).\(heic ? "jpg" : row.ext)" : (row.part == "live" ? "\(stem).\(row.ext)" : "\(stem).\(heic ? "jpg" : row.ext)")
            let src = objectURL(root, row.hash, row.ext)
            var dst = folder.appendingPathComponent(fileName)
            var n = 2
            while fm.fileExists(atPath: dst.path) { dst = folder.appendingPathComponent("\((fileName as NSString).deletingPathExtension) (\(n)).\((fileName as NSString).pathExtension)"); n += 1 }
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let made = heic ? jpeg(from: src, to: dst) : clonefile(src.path, dst.path, 0) == 0
            if made {
                if let date { try? fm.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: dst.path) }
                let rel = String(dst.path.dropFirst(root.path.count + 1))
                db.run("UPDATE files SET browse = ? WHERE device = ? AND key = ? AND part = ?", [rel, device.udid, row.key, row.part])
            } else { ok = false }
        }
        db.exec("COMMIT")
        return ok
    }

    private static func jpeg(from src: URL, to dst: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
              let out = CGImageDestinationCreateWithURL(dst as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImageFromSource(out, source, 0, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(out)
    }

    // MARK: Verify

    struct Verification { var checked = 0; var damaged: [String] = []; var missing: [String] = [] }

    /// Re-reads a random 2% of everything stored plus every file in each phone's latest snapshot, and compares each with its
    /// SHA-256 (its name). A damaged or missing file is reported, never "repaired".
    static func verify(root: URL, sample: Double = 0.02, progress: @escaping (Int, Int) -> Void = { _, _ in }) -> Verification {
        var v = Verification()
        guard let db = DB(root.appendingPathComponent("vault.sqlite")) else { v.missing.append("vault.sqlite"); return v }
        var objects: [String: String] = [:]
        db.run("SELECT hash, ext FROM objects") { r in objects[r.text(0)] = r.text(1) }
        var chosen = Set(objects.keys.shuffled().prefix(objects.isEmpty ? 0 : max(1, Int((Double(objects.count) * sample).rounded(.up)))))
        db.run("SELECT s.file FROM snapshots s WHERE s.taken_at = (SELECT MAX(t.taken_at) FROM snapshots t WHERE t.device = s.device)") { r in
            let url = root.appendingPathComponent("snapshots").appendingPathComponent(r.text(0))
            guard let data = try? Data(contentsOf: url), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = j["items"] as? [[String: Any]] else { return }
            for item in items { for (_, obj) in (item["files"] as? [String: String] ?? [:]) { chosen.insert((obj as NSString).deletingPathExtension) } }
        }
        let list = chosen.sorted()
        for (i, hash) in list.enumerated() {
            let ext = objects[hash] ?? ""
            let url = objectURL(root, hash, ext)
            v.checked += 1
            if !FileManager.default.fileExists(atPath: url.path) { v.missing.append(relative(root, url)) }
            else if sha256(url) != hash { v.damaged.append(relative(root, url)) }
            if i % 20 == 0 { progress(i + 1, list.count) }
        }
        progress(list.count, list.count)
        return v
    }

    // MARK: Looking inside

    struct Snapshot: Identifiable, Hashable {
        var id: String { file }
        let file: String, device: String, deviceName: String, takenAt: Date
        let items: Int, newItems: Int, newBytes: Int64, errors: Int
    }

    struct Entry: Identifiable, Hashable {
        var id: String { device + "\u{1}" + key }
        let device: String, key: String, name: String, kind: String
        let taken: Date?, albums: [String], favorite: Bool, hidden: Bool
        let files: [String: String]   // part → object name
        let deletedOn: Date?
        var original: String? { files["original"] ?? files.values.sorted().first }
    }

    struct Status { var objects = 0; var bytes: Int64 = 0; var snapshots: [Snapshot] = []; var devices: [String: String] = [:] }

    static func status(root: URL) -> Status {
        var st = Status()
        guard exists(at: root), let db = DB(root.appendingPathComponent("vault.sqlite")) else { return st }
        db.run("SELECT COUNT(*), COALESCE(SUM(size), 0) FROM objects") { r in st.objects = Int(r.int(0)); st.bytes = r.int(1) }
        st.devices = deviceNames(root)
        db.run("SELECT file, device, taken_at, items, new_items, new_bytes, errors FROM snapshots ORDER BY taken_at DESC, rowid DESC") { r in
            st.snapshots.append(Snapshot(file: r.text(0), device: r.text(1), deviceName: st.devices[r.text(1)] ?? r.text(1), takenAt: parseISO(r.text(2)) ?? .distantPast,
                                         items: Int(r.int(3)), newItems: Int(r.int(4)), newBytes: r.int(5), errors: Int(r.int(6))))
        }
        return st
    }

    /// The items of one snapshot (what was on the phone then), or with `snapshot` nil everything ever kept from `device`.
    static func entries(root: URL, device: String, snapshot: String?) -> [Entry] {
        guard let db = DB(root.appendingPathComponent("vault.sqlite")) else { return [] }
        var deletedOn: [String: Date] = [:]
        var all: [String: (name: String, kind: String, taken: Double?, albums: String, fav: Bool, hid: Bool, files: [String: String])] = [:]
        db.run("SELECT f.key, f.part, f.hash, o.ext, f.name, f.kind, f.taken, f.albums, f.favorite, f.hidden, f.deleted_on FROM files f JOIN objects o ON o.hash = f.hash WHERE f.device = ?", [device]) { r in
            let k = r.text(0)
            var e = all[k] ?? (r.text(4), r.text(5), r.isNull(6) ? nil : r.double(6), r.text(7), r.int(8) != 0, r.int(9) != 0, [:])
            e.files[r.text(1)] = r.text(2) + "." + r.text(3)
            all[k] = e
            if !r.isNull(10), let d = parseISO(r.text(10)) { deletedOn[k] = d }
        }
        var keys = Array(all.keys)
        if let snapshot, let data = try? Data(contentsOf: root.appendingPathComponent("snapshots").appendingPathComponent(snapshot)),
           let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let items = j["items"] as? [[String: Any]] {
            keys = items.compactMap { $0["key"] as? String }.filter { all[$0] != nil }
        }
        return keys.compactMap { k -> Entry? in
            guard let e = all[k] else { return nil }
            return Entry(device: device, key: k, name: e.name, kind: e.kind, taken: e.taken.map { Date(timeIntervalSince1970: $0) },
                         albums: e.albums.split(separator: "\n").map(String.init), favorite: e.fav, hidden: e.hid, files: e.files,
                         deletedOn: snapshot == nil ? deletedOn[k] : nil)
        }.sorted { ($0.taken ?? .distantPast) > ($1.taken ?? .distantPast) }
    }

    // MARK: Export (restore to a folder)

    struct ExportResult { var copied = 0, skipped = 0, failed = 0; var bytes: Int64 = 0 }

    /// Copies entries out of the vault into `dest`/<YYYY>/<MM>/, with their original names and dates. Never overwrites:
    /// a name that is taken gets " (2)". `removeLocation` wipes the GPS position from the copies (the vault keeps it).
    static func export(_ entries: [Entry], root: URL, to dest: URL, removeLocation: Bool, job: ExportJob, progress: @escaping (Int, Int) -> Void = { _, _ in }) -> ExportResult {
        var r = ExportResult()
        let fm = FileManager.default
        var total = 0
        for e in entries { total += e.files.count }
        var done = 0
        for e in entries where !job.isCancelled {
            for (part, obj) in e.files.sorted(by: { $0.key < $1.key }) where !job.isCancelled {
                done += 1
                let src = root.appendingPathComponent("objects").appendingPathComponent(String(obj.prefix(2))).appendingPathComponent(String(obj.dropFirst(2).prefix(2))).appendingPathComponent(obj)
                let folder = e.taken.map { dest.appendingPathComponent(yearFormatter.string(from: $0)).appendingPathComponent(monthFormatter.string(from: $0)) } ?? dest.appendingPathComponent("Unknown Date")
                let ext = (obj as NSString).pathExtension
                let stem = safe((e.name as NSString).deletingPathExtension)
                let fileName = part == "edited" ? "\(stem) (edited).\(ext)" : "\(stem).\(ext)"
                var out = folder.appendingPathComponent(fileName)
                if fm.fileExists(atPath: out.path), AFC.fileSize(out) == AFC.fileSize(src), sha256(out) == (obj as NSString).deletingPathExtension { r.skipped += 1; continue }
                var n = 2
                while fm.fileExists(atPath: out.path) { out = folder.appendingPathComponent("\((fileName as NSString).deletingPathExtension) (\(n)).\(ext)"); n += 1 }
                do {
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    try fm.copyItem(at: src, to: out)
                    if removeLocation { _ = LocationScrubber.scrub(out) }
                    if let t = e.taken { try? fm.setAttributes([.modificationDate: t, .creationDate: t], ofItemAtPath: out.path) }
                    r.copied += 1; r.bytes += AFC.fileSize(out)
                } catch { r.failed += 1 }
                if done % 10 == 0 { progress(done, total) }
            }
        }
        progress(done, total)
        return r
    }

    // MARK: Helpers

    static func objectURL(_ root: URL, _ hash: String, _ ext: String) -> URL {
        root.appendingPathComponent("objects").appendingPathComponent(String(hash.prefix(2))).appendingPathComponent(String(hash.dropFirst(2).prefix(2)))
            .appendingPathComponent(ext.isEmpty ? hash : "\(hash).\(ext)")
    }
    static func objectURL(_ root: URL, name obj: String) -> URL {
        objectURL(root, (obj as NSString).deletingPathExtension, (obj as NSString).pathExtension)
    }

    static func extensionOf(_ path: String) -> String {
        let e = (path as NSString).pathExtension.lowercased()
        return e.isEmpty || e.count > 8 || e.contains(where: { !$0.isLetter && !$0.isNumber }) ? "bin" : e
    }

    static func sha256(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try? h.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func safe(_ s: String) -> String {
        let cleaned = s.unicodeScalars.map { "\\/:*?\"<>|".unicodeScalars.contains($0) || $0.value < 32 ? "-" : String($0) }.joined()
        let t = cleaned.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"[. ]+$"#, with: "", options: .regularExpression)
        return t.isEmpty ? "Item" : t
    }

    private static func relative(_ root: URL, _ url: URL) -> String { String(url.path.dropFirst(root.path.count + 1)) }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
    static func parseISO(_ s: String) -> Date? { ISO8601DateFormatter().date(from: s) }
    private static func snapshotStamp(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        return f.string(from: d)
    }
    private static let yearFormatter: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy"; return f }()
    private static let monthFormatter: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "MM"; return f }()

    private static func jsonString(_ v: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: v)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private static func writeDevice(root: URL, device: Device, name: String, now: String) {
        let url = root.appendingPathComponent("devices").appendingPathComponent(safe(device.udid) + ".json")
        var j = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        j["id"] = device.udid; j["name"] = name; j["kind"] = device.isAndroid ? "android" : "ios"
        if j["firstSeen"] == nil { j["firstSeen"] = now }
        j["lastSeen"] = now
        if let data = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: url, options: .atomic) }
    }

    static func deviceNames(_ root: URL) -> [String: String] {
        var out: [String: String] = [:]
        let dir = root.appendingPathComponent("devices")
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
            if let data = try? Data(contentsOf: f), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let id = j["id"] as? String { out[id] = j["name"] as? String ?? id }
        }
        return out
    }

    // MARK: The index

    final class DB {
        private var db: OpaquePointer?
        private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        init?(_ url: URL) {
            guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
            sqlite3_busy_timeout(db, 10_000)
            let ok = exec("""
                PRAGMA journal_mode = DELETE;
                CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
                INSERT OR IGNORE INTO meta(key, value) VALUES('format', '1');
                CREATE TABLE IF NOT EXISTS objects(hash TEXT PRIMARY KEY, ext TEXT NOT NULL, size INTEGER NOT NULL, added TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS files(device TEXT NOT NULL, key TEXT NOT NULL, part TEXT NOT NULL, hash TEXT NOT NULL, name TEXT NOT NULL,
                  taken REAL, kind TEXT, albums TEXT, favorite INTEGER, hidden INTEGER, first_seen TEXT NOT NULL, last_seen TEXT NOT NULL,
                  deleted_on TEXT, browse TEXT, PRIMARY KEY(device, key, part));
                CREATE TABLE IF NOT EXISTS absent(device TEXT NOT NULL, key TEXT NOT NULL, part TEXT NOT NULL, PRIMARY KEY(device, key, part));
                CREATE TABLE IF NOT EXISTS snapshots(file TEXT PRIMARY KEY, device TEXT NOT NULL, taken_at TEXT NOT NULL, items INTEGER, new_items INTEGER, new_bytes INTEGER, errors INTEGER);
                CREATE INDEX IF NOT EXISTS files_hash ON files(hash);
                CREATE INDEX IF NOT EXISTS files_taken ON files(taken);
                """)
            if !ok { sqlite3_close(db); return nil }
        }
        deinit { sqlite3_close(db) }

        @discardableResult func exec(_ sql: String) -> Bool { sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK }

        struct Row {
            let s: OpaquePointer?
            func text(_ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
            func int(_ i: Int32) -> Int64 { sqlite3_column_int64(s, i) }
            func double(_ i: Int32) -> Double { sqlite3_column_double(s, i) }
            func isNull(_ i: Int32) -> Bool { sqlite3_column_type(s, i) == SQLITE_NULL }
        }

        /// One statement with its values bound in order; `row` is called for every result row.
        @discardableResult func run(_ sql: String, _ values: [Any?] = [], row: ((Row) -> Void)? = nil) -> Bool {
            var s: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(s) }
            for (i, v) in values.enumerated() {
                let n = Int32(i + 1)
                switch v {
                case let x as String: sqlite3_bind_text(s, n, x, -1, DB.transient)
                case let x as Bool: sqlite3_bind_int(s, n, x ? 1 : 0)
                case let x as Int64: sqlite3_bind_int64(s, n, x)
                case let x as Int: sqlite3_bind_int64(s, n, Int64(x))
                case let x as Double: sqlite3_bind_double(s, n, x)
                default: sqlite3_bind_null(s, n)
                }
            }
            while true {
                let rc = sqlite3_step(s)
                if rc == SQLITE_ROW { row?(Row(s: s)) } else { return rc == SQLITE_DONE }
            }
        }
    }
}
