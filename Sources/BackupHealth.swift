import Foundation
import SQLite3

// What PortHop checks around a backup: the cable, whether backups carry passwords, turning that on, and a check of a
// finished backup that says plainly what is in it.

struct BackupPreflight {
    /// Whether the device puts passwords, Wi-Fi and Health into its backups (backup encryption). nil when it didn't say.
    var encrypted: Bool?
    /// The USB link, in megabits per second (480 is USB 2), or nil over Wi-Fi or when unknown.
    var linkMbps: Int?

    var slowCable: Bool { (linkMbps ?? 5000) <= 480 }
    var cableText: String? {
        guard let mbps = linkMbps else { return nil }
        if mbps <= 480 { return "Slow connection (USB 2, 480 Mb/s)" }
        return mbps >= 1000 ? "Fast connection (\(mbps / 1000) Gb/s)" : "Connection \(mbps) Mb/s"
    }
}

struct BackupReport {
    struct Item: Identifiable { let id: String; let symbol: String; let title: String; let detail: String; let ok: Bool }
    var finished = false
    var encrypted = false
    var opened = false
    var needsPassword = false
    var wrongPassword = false
    var bytes: Int64 = 0
    var files = 0
    var missing = 0
    var date: Date?
    var passwordsIncluded = false
    var healthIncluded = false
    var items: [Item] = []

    var verdict: String {
        if !finished { return "This backup didn't finish. Run Back Up Now again: it carries on from where it stopped." }
        if opened && missing > 0 { return "\(missing) files listed in this backup are missing from the folder. Run Back Up Now again to replace them." }
        if !opened && encrypted { return "The backup finished and is protected by its password. Enter the password to check what's inside." }
        return encrypted ? "Complete and checked. Passwords, Wi-Fi and Health are included." : "Complete and checked. Saved passwords, Wi-Fi and Health aren't included: turn on password protection to add them."
    }
    var good: Bool { finished && (!opened || missing == 0) }
}

enum BackupHealth {
    static func preflight(device: Device, tools: Tools) -> BackupPreflight {
        var p = BackupPreflight()
        if let r = Shell.run(tools.ideviceInfo, device.baseArgs + ["-q", "com.apple.mobile.backup", "-k", "WillEncrypt"], timeout: 10), r.ok {
            let v = r.output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if v == "true" { p.encrypted = true } else if v == "false" || v.isEmpty { p.encrypted = false }
        }
        if !device.isNetwork { p.linkMbps = linkSpeed(udid: device.udid) }
        return p
    }

    /// The USB speed the device is connected at, read from the system's USB list (its serial is the UDID without dashes).
    static func linkSpeed(udid: String) -> Int? {
        guard let r = Shell.run("/usr/sbin/system_profiler", ["SPUSBHostDataType", "-json"], timeout: 15), r.ok,
              let json = try? JSONSerialization.jsonObject(with: Data(r.output.utf8)) else { return nil }
        let serial = udid.replacingOccurrences(of: "-", with: "").uppercased()
        func find(_ o: Any) -> String? {
            if let d = o as? [String: Any] {
                let s = (d["USBDeviceKeySerialNumber"] as? String ?? d["serial_num"] as? String ?? "").uppercased()
                if !s.isEmpty, s == serial { return d["USBDeviceKeyLinkSpeed"] as? String ?? d["device_speed"] as? String }
                for v in d.values { if let f = find(v) { return f } }
            } else if let a = o as? [Any] { for v in a { if let f = find(v) { return f } } }
            return nil
        }
        return find(json).flatMap(parseSpeed)
    }

    static func parseSpeed(_ text: String) -> Int? {
        let t = text.lowercased()
        if t.contains("super_speed_plus") { return 10000 }
        if t.contains("super_speed") { return 5000 }
        if t.contains("high_speed") { return 480 }
        guard let n = Double(t.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).first { !$0.isEmpty } ?? "") else { return nil }
        return t.contains("gb") ? Int(n * 1000) : Int(n)
    }

    /// Turns password protection of backups on or off. The device asks for its own passcode on its screen to agree.
    /// The password reaches the tool through its environment, never its command line. Returns nil on success.
    static func setEncryption(_ on: Bool, password: String, device: Device, tools: Tools, job: ExportJob,
                              status: @escaping (String) -> Void) -> String? {
        guard let tool = tools.backup else { return "The backup tool is missing from this copy of the app." }
        guard !password.isEmpty else { return "Enter a password." }
        var out = ""
        let lock = NSLock()
        let code = Shell.stream(tool, device.baseArgs + ["encryption", on ? "on" : "off"], environment: ["BACKUP_PASSWORD": password],
                                onStart: { job.track($0) }) { chunk in
            lock.lock(); out += chunk; lock.unlock()
            if chunk.lowercased().contains("passcode") || chunk.lowercased().contains("enter") {
                status("Type the passcode you unlock the device with, on the device itself.")
            }
        }
        job.clear()
        lock.lock(); let text = out.lowercased(); lock.unlock()
        if job.isCancelled { return "Stopped. Nothing was changed." }
        if text.contains("successfully") || (code == 0 && !text.contains("error")) { return nil }
        if text.contains("already") { return nil }
        if text.contains("wrong") || text.contains("invalid") || text.contains("incorrect") {
            return on ? "The device didn't accept the request." : "That isn't the current backup password."
        }
        if text.contains("passcode") || text.contains("locked") || text.contains("cancel") {
            return "The device's passcode wasn't entered. Unlock it and try again: it asks on its own screen."
        }
        return "The device didn't turn \(on ? "on" : "off") password protection. Keep it unlocked and try again."
    }

    /// Checks a finished backup: did it finish, is every file it lists on disk, and what does it hold. A password-protected
    /// backup is only looked inside when its password is given; without it, the outside is still checked.
    static func inspect(_ folder: URL, password: String?) -> BackupReport {
        var r = BackupReport()
        let fm = FileManager.default
        func plist(_ name: String) -> [String: Any]? {
            (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        }
        let status = plist("Status.plist")
        r.finished = (status?["SnapshotState"] as? String) == "finished" || (status == nil && fm.fileExists(atPath: folder.appendingPathComponent("Manifest.db").path))
        r.encrypted = (plist("Manifest.plist")?["IsEncrypted"] as? Bool) ?? false
        r.date = plist("Info.plist")?["Last Backup Date"] as? Date
        if let e = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
                r.files += 1; r.bytes += Int64(v.fileSize ?? 0)
            }
        }
        let reader: BackupReader
        switch BackupReader.open(folder: folder, password: password) {
        case .ready(let b): reader = b
        case .needsPassword: r.needsPassword = true; return r
        case .wrongPassword: r.needsPassword = true; r.wrongPassword = true; return r
        case .unreadable: return r
        }
        r.opened = true
        let (missing, _) = reader.missingFiles()
        r.missing = missing
        func count(_ domain: String, _ path: String, _ sqls: [String]) -> Int? {
            guard let db = reader.database(domain: domain, path: path) else { return nil }
            for sql in sqls {
                var n: Int?
                if db.each(sql, { n = Int(sqlite3_column_int64($0, 0)) }), let n { return n }
            }
            return nil
        }
        let n = { (sql: String) in reader.manifestNumber(sql) ?? 0 }
        r.passwordsIncluded = r.encrypted && n("SELECT count(*) FROM Files WHERE domain='KeychainDomain' AND flags=1") > 0
        r.healthIncluded = r.encrypted && n("SELECT count(*) FROM Files WHERE domain LIKE 'HealthDomain%' AND flags=1") > 0
        func fmt(_ v: Int) -> String { NumberFormatter.localizedString(from: NSNumber(value: v), number: .decimal) }
        var items: [BackupReport.Item] = []
        func add(_ id: String, _ symbol: String, _ title: String, _ value: Int?, _ unit: String) {
            guard let value, value > 0 else { return }
            items.append(.init(id: id, symbol: symbol, title: title, detail: "\(fmt(value)) \(value == 1 ? unit : unit + "s")", ok: true))
        }
        add("apps", "square.grid.2x2.fill", "Apps with their data", (plist("Info.plist")?["Installed Applications"] as? [Any])?.count
            ?? n("SELECT count(DISTINCT domain) FROM Files WHERE domain LIKE 'AppDomain-%'"), "app")
        add("photos", "photo.on.rectangle.angled", "Photos & videos on the device",
            count("CameraRollDomain", "Media/PhotoData/Photos.sqlite", ["SELECT count(*) FROM ZASSET WHERE ZTRASHEDSTATE=0", "SELECT count(*) FROM ZASSET"])
              ?? n("SELECT count(*) FROM Files WHERE domain='CameraRollDomain' AND relativePath LIKE 'Media/DCIM/%' AND flags=1"), "item")
        add("messages", "message.fill", "Messages", count("HomeDomain", "Library/SMS/sms.db", ["SELECT count(*) FROM message"]), "message")
        add("whatsapp", "phone.bubble.fill", "WhatsApp", count("AppDomainGroup-group.net.whatsapp.WhatsApp.shared", "ChatStorage.sqlite", ["SELECT count(*) FROM ZWAMESSAGE"]), "message")
        add("contacts", "person.crop.circle.fill", "Contacts", count("HomeDomain", "Library/AddressBook/AddressBook.sqlitedb", ["SELECT count(*) FROM ABPerson"]), "contact")
        add("notes", "note.text", "Notes", count("AppDomainGroup-group.com.apple.notes", "NoteStore.sqlite",
            ["SELECT count(*) FROM ZICCLOUDSYNCINGOBJECT WHERE ZTITLE1 IS NOT NULL AND IFNULL(ZMARKEDFORDELETION,0)=0", "SELECT count(*) FROM ZICNOTEDATA"]), "note")
        add("memos", "waveform", "Voice memos", n("SELECT count(*) FROM Files WHERE domain LIKE '%VoiceMemos%' AND relativePath LIKE '%.m4a' AND flags=1"), "recording")
        add("files", "folder.fill", "Files app (On My device)", n("SELECT count(*) FROM Files WHERE domain='AppDomainGroup-group.com.apple.FileProvider.LocalStorage' AND flags=1"), "file")
        items.append(.init(id: "passwords", symbol: "key.fill", title: "Saved passwords & Wi-Fi",
                           detail: r.passwordsIncluded ? "Included" : (r.encrypted ? "Not found" : "Not included: needs password protection"), ok: r.passwordsIncluded))
        items.append(.init(id: "health", symbol: "heart.fill", title: "Health",
                           detail: r.healthIncluded ? "Included" : (r.encrypted ? "None on this device" : "Not included: needs password protection"), ok: r.healthIncluded || r.encrypted))
        r.items = items
        return r
    }

    /// Finder's own backup folder. macOS only lets apps read it after Full Disk Access is given.
    static var finderFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MobileSync/Backup")
    }
    static var finderFolderReadable: Bool { (try? FileManager.default.contentsOfDirectory(atPath: finderFolder.path)) != nil }
}
