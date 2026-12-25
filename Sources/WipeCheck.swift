import Foundation
import CryptoKit

/// Wipe Check: what to move off a phone before it is sold, traded in or reset. It reads which apps are on the old phone (and,
/// later, on the new one), says what each needs, and keeps the list until everything is done. PortHop never erases a phone,
/// and it can't see inside other apps: for those the person ticks the item themselves.
/// The Windows app does the same (windows/core/wipecheck.js) with the same catalogue (wipecheck/apps.json) and file format.
enum WipeCheck {
    // MARK: Catalogue

    struct Group: Decodable { let id: String, title: String, risk: String, why: String }
    struct Entry: Decodable {
        let id: String, name: String, group: String, ios: [String], android: [String]
        var how: [String: String]?, use: String?, link: String?, links: [String: String]?, risk: String?
        func ids(_ kind: String) -> [String] { kind == "android" ? android : ios }
    }
    struct Guess: Decodable { let group: String, use: String, words: [String] }
    struct Catalogue: Decodable {
        let format: Int, checked: String, groups: [Group], texts: [String: String], links: [String: String], guess: [Guess], apps: [Entry]
    }

    /// The catalogue bundled with the app (Contents/Resources/wipecheck), or the one in `dir`.
    static func catalogue(in dir: URL? = nil) -> Catalogue? {
        var dirs: [URL] = []
        if let dir { dirs.append(dir) }
        if let env = ProcessInfo.processInfo.environment["PORTHOP_WIPECHECK_DIR"], !env.isEmpty { dirs.append(URL(fileURLWithPath: env)) }
        if let r = Bundle.main.resourceURL { dirs.append(r.appendingPathComponent("wipecheck")) }
        for d in dirs {
            if let data = try? Data(contentsOf: d.appendingPathComponent("apps.json")), let c = try? JSONDecoder().decode(Catalogue.self, from: data) { return c }
        }
        return nil
    }

    // MARK: What was read, and what is kept

    struct Phone: Codable, Equatable {
        struct App: Codable, Hashable { let id: String, name: String }
        /// A one-way code of the device's identifier, enough to tell two phones apart.
        var id: String
        var name: String
        var kind: String            // "ios" or "android"
        var noun: String            // "iPhone", "iPad" or "phone"
        var model: String
        var os: String
        var read: Date
        var apps: [App]
        /// Photos and videos on the phone itself, and those that are only in iCloud. nil when the library couldn't be read.
        var photos: Int?
        var cloudPhotos = 0
        var inVault: Int?
        var backup: Date?
        var findMy: Bool?
        var accounts: Int?
    }

    struct Check: Codable, Equatable {
        var format = 1
        var old: Phone
        var new: Phone?
        /// "ios" or "android": what the person said the new phone is, until it is read.
        var newKind: String?
        var done: [String: Date] = [:]

        var target: String { new?.kind ?? newKind ?? old.kind }
    }

    static func code(for udid: String) -> String {
        SHA256.hash(data: Data(("porthop-wipecheck:" + udid).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static var folder: URL {
        if uiTestBuild, let test = testEnv("WIPE_DIR") { return URL(fileURLWithPath: test) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PortHop/WipeCheck")
    }

    static func load(from dir: URL = folder) -> Check? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let c = (try? Data(contentsOf: dir.appendingPathComponent("check.json"))).flatMap({ try? d.decode(Check.self, from: $0) }), c.format == 1 else { return nil }
        return c
    }

    /// Keeps the check, or removes it when `check` is nil.
    @discardableResult static func save(_ check: Check?, to dir: URL = folder) -> Bool {
        let file = dir.appendingPathComponent("check.json")
        guard let check else { return (try? FileManager.default.removeItem(at: file)) != nil }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try? e.encode(check).write(to: file, options: .atomic)) != nil
    }

    // MARK: The list

    enum State { case todo, done, verified }

    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let how: String
        let link: String?
        /// Gone for good if the phone is wiped first (otherwise it can be set up again).
        let lose: Bool
        let state: State
        /// Whether the app is on the new phone; nil before that phone is read, or when the app isn't made for it.
        var onNew: Bool? = nil
        var note = ""
        /// The part of PortHop that helps with this item.
        var page: String? = nil
    }

    /// Items that need the same steps are shown together, with the steps once.
    struct Block: Identifiable, Equatable { let how: String, link: String?, items: [Item]; var id: String { items[0].id } }
    struct Section: Identifiable, Equatable {
        let id: String, title: String, why: String, blocks: [Block]
        var items: [Item] { blocks.flatMap(\.items) }
        var left: Int { items.filter { $0.state == .todo }.count }
    }

    static func sections(_ c: Check, _ cat: Catalogue) -> [Section] {
        let old = c.old, target = c.target, same = old.kind == target
        func text(_ how: [String: String]?, _ use: String?) -> String {
            let h = how ?? [:]
            return h["\(old.kind)>\(target)"] ?? h[same ? "same" : "cross"] ?? h["any"] ?? use.flatMap { cat.texts[$0] } ?? ""
        }
        let newIDs = Set((c.new?.apps ?? []).map(\.id))
        func item(_ id: String, _ title: String, _ how: String, _ link: String?, lose: Bool, onNew: Bool?, note: String) -> Item {
            Item(id: id, title: title, how: how, link: link, lose: lose, state: c.done[id] == nil ? .todo : .done, onNew: onNew, note: note)
        }
        var byGroup: [String: [Item]] = [:]
        var known = Set<String>()
        let risky = Dictionary(uniqueKeysWithValues: cat.groups.map { ($0.id, $0.risk) })
        let present = Set(old.apps.map(\.id))
        for e in cat.apps {
            let mine = e.ids(old.kind).filter(present.contains)
            guard !mine.isEmpty else { continue }
            known.formUnion(mine)
            let there = e.ids(target)
            let onNew: Bool? = c.new == nil || there.isEmpty ? nil : there.contains(where: newIDs.contains)
            let note = there.isEmpty ? "Not made for \(target == "ios" ? "iPhone" : "Android")" : (onNew.map { $0 ? "Installed on the new phone" : "Not on the new phone yet" } ?? "")
            byGroup[e.group, default: []].append(item("app:" + e.id, e.name, text(e.how, e.use), e.links?["\(old.kind)>\(target)"] ?? e.link ?? e.use.flatMap { cat.links[$0] },
                                                      lose: (e.risk ?? risky[e.group]) == "lose", onNew: onNew, note: note))
        }
        for a in old.apps where !known.contains(a.id) {
            guard let g = cat.guess.first(where: { matches(a, $0.words) }) else { continue }
            let onNew: Bool? = c.new == nil || !same ? nil : newIDs.contains(a.id)
            byGroup[g.group, default: []].append(item("guess:" + a.id, a.name, text(nil, g.use), nil, lose: risky[g.group] == "lose", onNew: onNew,
                                                      note: onNew.map { $0 ? "Installed on the new phone" : "Not on the new phone yet" } ?? ""))
        }
        var out = [Section(id: "phone", title: "Photos and phone number", why: "What PortHop can check on the phone itself, and the two things every other sign-in needs.",
                           blocks: phoneItems(c).map { Block(how: $0.how, link: $0.link, items: [$0]) })]
        for g in cat.groups {
            guard let items = byGroup[g.id] else { continue }
            var blocks: [Block] = []
            for i in items {
                if let n = blocks.firstIndex(where: { $0.how == i.how }) { blocks[n] = Block(how: i.how, link: blocks[n].link == i.link ? i.link : nil, items: blocks[n].items + [i]) }
                else { blocks.append(Block(how: i.how, link: i.link, items: [i])) }
            }
            out.append(Section(id: g.id, title: g.title, why: g.why, blocks: blocks))
        }
        return out
    }

    /// A word on its own in the app's name or identifier; longer words also inside another ("mybank"), so "upi" never matches "cupid".
    static func matches(_ app: Phone.App, _ words: [String]) -> Bool {
        let tokens = (app.name + " " + app.id).lowercased().split { !$0.isLetter && !$0.isNumber }
        return words.contains { w in tokens.contains { $0 == w || (w.count >= 4 && $0.contains(w)) } }
    }

    private static func phoneItems(_ c: Check) -> [Item] {
        let old = c.old, n = { (v: Int) in NumberFormatter.localizedString(from: NSNumber(value: v), number: .decimal) }
        func make(_ id: String, _ title: String, _ how: String, lose: Bool, verified: Bool = false, note: String = "", page: String? = nil) -> Item {
            Item(id: "phone:" + id, title: title, how: how, link: nil, lose: lose, state: verified ? .verified : (c.done["phone:" + id] == nil ? .todo : .done), note: note, page: page)
        }
        var out: [Item] = []
        // Photos: only a copy PortHop can see counts as checked.
        let cloud = old.cloudPhotos > 0 ? " Another \(n(old.cloudPhotos)) \(old.cloudPhotos == 1 ? "is" : "are") only in iCloud, and wiping the \(old.noun) doesn't touch \(old.cloudPhotos == 1 ? "it" : "those")." : ""
        var compared = ""
        if let new = c.new, let there = new.photos, let here = old.photos {
            let a = here + old.cloudPhotos, b = there + new.cloudPhotos
            compared = b >= a ? " The new phone has \(n(b))."
                : old.cloudPhotos > 0 ? " The new phone has \(n(b)); this one has \(n(a)), counting iCloud." : " The new phone has \(n(b)), \(n(a - b)) fewer than this one."
        }
        if let photos = old.photos, photos > 0 {
            let saved = min(old.inVault ?? 0, photos)
            if saved == photos {
                out.append(make("photos", "Photos and videos", (photos == 1 ? "The only one" : "Every one of the \(n(photos))") + " on this \(old.noun) is in your Vault." + cloud + compared, lose: true, verified: true, note: "In your Vault"))
            } else {
                out.append(make("photos", "Photos and videos", "\(n(photos)) \(photos == 1 ? "is" : "are") on this \(old.noun)" + (saved > 0 ? ", and \(n(saved)) of them \(saved == 1 ? "is" : "are") in your Vault." : ".") + cloud + compared
                    + " Copy them to a drive or this computer, or check on the new phone that they arrived.", lose: true, note: saved > 0 ? "\(n(photos - saved)) not in your Vault" : "", page: "nav_home"))
            }
        } else if old.photos == 0 {
            out.append(make("photos", "Photos and videos", "There are none on this \(old.noun)." + cloud, lose: true, verified: true, note: "None on the \(old.noun)"))
        } else {
            out.append(make("photos", "Photos and videos", "PortHop couldn't read the photo library. Unlock the \(old.noun) and read it again, or check yourself that your photos are somewhere else.", lose: true))
        }
        if old.kind == "ios" {
            // A backup from the day before the phone was read, or later, has what was on it then.
            let fresh = old.backup.map { $0 > old.read.addingTimeInterval(-24 * 3600) } ?? false
            let when = old.backup.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
            out.append(make("backup", "Full backup", fresh ? "Finished \(when). If you find something missing later, it is in there." : (when.isEmpty ? "PortHop has no backup of this \(old.noun)." : "The last one is from \(when).")
                + (fresh ? "" : " Make one now, so there is a way back. Tick this if you rely on an iCloud backup."), lose: true, verified: fresh, note: fresh ? "Finished" : "", page: fresh ? nil : "nav_backup"))
        } else {
            out.append(make("files", "Downloads and other files", "Look through Download, Documents and Recordings in Files, and copy out what you want to keep.", lose: true, page: "nav_files"))
        }
        out.append(make("sim", "Your phone number", "Move the SIM or eSIM to the new phone, then check that it gets a call and a text there. Banks, WhatsApp and sign-in codes all need it.", lose: false))
        out.append(make("account", old.kind == "ios" ? "Apple Account" : "Google Account", (old.kind == c.target
            ? "Sign in to it on the new phone." : "Sign in to it on another device or on the web, and add a phone number or email it can reach you on.")
            + " Until you do, its sign-in codes may only go to this \(old.noun).", lose: false))
        return out
    }

    /// Other apps on the old phone that aren't on the new one. Only two phones of the same kind can be compared by name.
    static func otherMissing(_ c: Check, _ cat: Catalogue) -> [String]? {
        guard let new = c.new, new.kind == c.old.kind else { return nil }
        let there = Set(new.apps.map(\.id)), known = Set(cat.apps.flatMap { $0.ids(c.old.kind) })
        return c.old.apps.filter { a in !there.contains(a.id) && !known.contains(a.id) && !cat.guess.contains { matches(a, $0.words) } }.map(\.name)
    }

    struct Verdict: Equatable { let total: Int, left: Int, lose: Int, title: String, detail: String; var ready: Bool { left == 0 } }

    static func verdict(_ c: Check, _ s: [Section]) -> Verdict {
        let items = s.flatMap(\.items), todo = items.filter { $0.state == .todo }, lose = todo.filter(\.lose).count
        guard !todo.isEmpty else {
            return Verdict(total: items.count, left: 0, lose: 0, title: "Nothing left on this list",
                           detail: "PortHop can't see inside your apps, so for those it goes by your ticks. Look through \(c.old.name) once more, then follow the steps at the end.")
        }
        return Verdict(total: items.count, left: todo.count, lose: lose, title: "\(todo.count) thing\(todo.count == 1 ? "" : "s") to do before you wipe \(c.old.name)",
                       detail: lose > 0 ? "\(lose == todo.count ? (lose == 1 ? "It" : "All of them") : "\(lose) of them") could be gone for good if you wiped it now."
                                        : "\(todo.count == 1 ? "This" : "These") can be set up again later, but it is easier while this \(c.old.noun) still works.")
    }

    struct Step: Equatable { let title: String, detail: String }

    /// The last things to do on the old phone, in order. PortHop never does these itself.
    static func lastSteps(_ c: Check) -> [Step] {
        let old = c.old
        if old.kind == "ios" {
            var s: [Step] = []
            if old.noun == "iPhone" { s.append(Step(title: "Unpair your Apple Watch, if you have one", detail: "Do it in the Watch app on this iPhone. That also backs the watch up.")) }
            if c.target == "android" { s.append(Step(title: "Turn off iMessage", detail: "It's in Settings, under Messages. Otherwise texts from people with iPhones may keep going to Apple instead of your new phone.")) }
            let lock = old.findMy == true ? "Find My is on, so it asks for your Apple Account password. Entering it takes the lock off: without that, the next owner can't use the \(old.noun)."
                : old.findMy == false ? "Find My is already off, so the next owner can set it up."
                : "If Find My is on, it asks for your Apple Account password. Entering it takes the lock off, so the next owner can use the \(old.noun)."
            s.append(Step(title: "Erase it from Settings", detail: "Settings › General › Transfer or Reset \(old.noun) › Erase All Content and Settings. \(lock) If it asks about an eSIM, erase it only if your number already works on the new phone."))
            s.append(Step(title: "Take it off your account", detail: "At account.apple.com, open Devices and remove this \(old.noun)."))
            return s
        }
        let on = old.accounts.map { $0 == 0 ? "PortHop found no Google account on it, so there may be nothing to remove." : "It has \($0) Google account\($0 == 1 ? "" : "s"). Remove \($0 == 1 ? "it" : "each one") in Settings, under Accounts." }
            ?? "Remove each Google account in Settings, under Accounts."
        return [Step(title: "Take out the SIM and memory card", detail: "A memory card isn't always erased with the phone."),
                Step(title: "Remove your accounts", detail: on + " If one is left on, the phone can ask its next owner for your password. On a Samsung or Xiaomi phone, sign out of that account too."),
                Step(title: "Erase it from Settings", detail: "Settings › System › Reset options › Erase all data. On a Samsung: Settings › General management › Reset › Factory data reset."),
                Step(title: "Take it off your account", detail: "At myaccount.google.com, open Security › Your devices and sign the old phone out.")]
    }

    // MARK: Reading a phone

    enum ReadError: Error, Equatable { case message(String) }

    /// Reads the phone: its apps, how many photos it has, and what stands in the way of the next owner. Nothing on it changes.
    /// `library` is the photo library when it is already open; otherwise it is read here.
    static func read(_ device: Device, tools: Tools, catalogue cat: Catalogue, library: Catalog? = nil, vault: URL? = nil, backups: [BackupEntry] = []) -> Result<Phone, ReadError> {
        guard let info = device.unauthorized ? nil : (device.isAndroid ? Android.details(device, tools: tools) : AFC.details(device, tools: tools)) else {
            return .failure(.message(device.isAndroid ? "Unlock the phone and tap Allow on the “Allow USB debugging?” message, then try again." : "Unlock it and tap Trust if it asks, then try again."))
        }
        let ipad = info.details.productType.hasPrefix("iPad")
        var p = Phone(id: code(for: device.udid), name: info.name, kind: device.isAndroid ? "android" : "ios", noun: device.isAndroid ? "phone" : (ipad ? "iPad" : "iPhone"),
                      model: info.details.modelName, os: "\(device.isAndroid ? "Android" : (ipad ? "iPadOS" : "iOS")) \(info.details.iosVersion)", read: Date(), apps: [])
        var items: [Vault.Item]?
        if device.isAndroid {
            guard let own = Android.shell("pm list packages -3", device: device, tools: tools, timeout: 60) else { return .failure(.message("The app list could not be read. Unlock the phone and try again.")) }
            // Some of the apps that matter come with the phone (Samsung Notes, Google Pay), so those are looked for by name.
            let all = Android.shell("pm list packages", device: device, tools: tools, timeout: 60) ?? ""
            p.apps = androidApps(own: own, all: all, cat)
            p.accounts = googleAccounts(Android.shell("dumpsys account", device: device, tools: tools, timeout: 20))
            items = Android.shell(Vault.androidQuery, device: device, tools: tools, timeout: 180).map { Vault.items(android: $0) }
        } else {
            guard let list = AppManager.list(device: device, tools: tools) else { return .failure(.message("The app list could not be read. Unlock the \(p.noun) and try again.")) }
            p.apps = list.map { .init(id: $0.id, name: $0.name) }
            p.findMy = findMy(Shell.run(tools.ideviceInfo, device.baseArgs + ["-q", "com.apple.fmip", "-k", "IsAssociated"], timeout: 10).flatMap { $0.ok ? $0.output : nil })
            items = (library ?? readLibrary(device, tools: tools)).map { Vault.items(iPhone: $0) }
        }
        if let items {
            let here = items.filter { !$0.cloudOnly }
            p.photos = here.count
            p.cloudPhotos = items.count - here.count
            if let vault, Vault.exists(at: vault) {
                let kept = Set(Vault.entries(root: vault, device: device.udid, snapshot: nil).filter { $0.files["original"] != nil }.map(\.key))
                if !kept.isEmpty { p.inVault = here.filter { kept.contains($0.key) }.count }
            }
        }
        p.backup = backupDate(p.id, backups)
        return .success(p)
    }

    /// The newest finished backup of the phone with this code.
    static func backupDate(_ id: String, _ backups: [BackupEntry]) -> Date? {
        backups.filter { !$0.isSnapshot && code(for: $0.path.lastPathComponent) == id && finished($0.path) }.compactMap(\.date).max()
    }

    private static func finished(_ folder: URL) -> Bool {
        let status = (try? Data(contentsOf: folder.appendingPathComponent("Status.plist"))).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        return (status?["SnapshotState"] as? String) == "finished"
    }

    static func androidApps(own: String, all: String, _ cat: Catalogue) -> [Phone.App] {
        func ids(_ text: String) -> [String] {
            text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("package:") }.map { String($0.dropFirst(8)) }
        }
        var names: [String: String] = [:]
        for e in cat.apps { for i in e.android { names[i] = e.name } }
        return Set(ids(own) + ids(all).filter { names[$0] != nil }).sorted().map { .init(id: $0, name: names[$0] ?? $0) }
    }

    static func findMy(_ out: String?) -> Bool? {
        switch out?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() { case "true": return true; case "false": return false; default: return nil }
    }

    /// How many Google accounts are on the phone. Only the number is kept, never the addresses.
    static func googleAccounts(_ out: String?) -> Int? {
        guard let out, out.contains("Accounts:"), let re = try? NSRegularExpression(pattern: #"Account \{name=([^}]*), type=com\.google\}"#) else { return nil }
        return Set(re.matches(in: out, range: NSRange(out.startIndex..., in: out)).compactMap { Range($0.range(at: 1), in: out).map { String(out[$0]) } }).count
    }

    private static func readLibrary(_ device: Device, tools: Tools) -> Catalog? {
        let fm = FileManager.default, temp = fm.temporaryDirectory.appendingPathComponent("PortHop-db-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        var cmds = ""
        for f in ["Photos.sqlite", "Photos.sqlite-wal", "Photos.sqlite-shm"] {
            if let l = AFC.quote(temp.appendingPathComponent(f).path) { cmds += "get \"PhotoData/\(f)\" \(l)\n" }
        }
        _ = Shell.run(tools.afc, device.baseArgs, stdin: cmds + "quit\n", timeout: 600)
        let db = temp.appendingPathComponent("Photos.sqlite")
        guard AFC.fileSize(db) > 0 else { return nil }
        if case .success(let cat) = CatalogReader.load(path: db.path) { return cat }
        for f in ["Photos.sqlite-wal", "Photos.sqlite-shm"] { try? fm.removeItem(at: temp.appendingPathComponent(f)) }
        if case .success(let cat) = CatalogReader.load(path: db.path) { return cat }
        return nil
    }

    // MARK: Checklist to print

    static func html(_ c: Check, _ cat: Catalogue) -> String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        let s = sections(c, cat), v = verdict(c, s), day = { (d: Date) in d.formatted(date: .long, time: .shortened) }
        var b = "<!doctype html><meta charset=utf-8><title>Safe to Wipe</title><style>body{font:13.5px -apple-system,Segoe UI,sans-serif;margin:36px;color:#1d2433}h1{font-size:24px;margin:0 0 4px}h2{font-size:15px;margin:22px 0 2px}.dim{color:#667;font-size:12.5px}.i{border-bottom:1px solid #dde;padding:8px 0 8px 26px;position:relative;break-inside:avoid}.i:before{content:'\\2610';position:absolute;left:0;font-size:16px}.i.ok:before{content:'\\2611'}ol{padding-left:20px}li{margin:8px 0;break-inside:avoid}</style>"
        b += "<h1>\(esc(v.title))</h1><div class=dim>\(esc(c.old.name)) (\(esc(c.old.os))), read by PortHop on \(esc(day(c.old.read)))."
        b += (c.new.map { " New phone: \(esc($0.name)) (\(esc($0.os)))." } ?? "") + "</div>"
        for g in s {
            b += "<h2>\(esc(g.title))</h2><div class=dim>\(esc(g.why))</div>"
            for i in g.items { b += "<div class='i\(i.state == .todo ? "" : " ok")'><b>\(esc(i.title))</b>\(i.note.isEmpty ? "" : " <span class=dim>\(esc(i.note))</span>")\(i.state == .done ? "" : "<br>\(esc(i.how))")</div>" }
        }
        b += "<h2>When the list is done</h2><ol>" + lastSteps(c).map { "<li><b>\(esc($0.title))</b><br>\(esc($0.detail))</li>" }.joined() + "</ol>"
        return b + "<p class=dim>PortHop can't see inside other apps. Ticks on those are yours.</p>"
    }
}
