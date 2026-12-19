import Foundation

/// Android Tune-up: measures how smooth the phone is, switches off preinstalled ad and extra apps from a brand profile
/// (only for the phone's own user, never uninstalled from the system), measures again, and undoes everything in one go.
/// Every change is written to a journal before it is made, so "Undo all" can always put the phone back.
/// The Windows app does the same (windows/core/tuneup.js) with the same profiles (profiles/*.json) and journal format.
enum TuneUp {
    // MARK: Profiles

    struct Profile: Codable {
        struct Match: Codable { var manufacturer: [String] }
        struct Item: Codable, Identifiable, Hashable {
            var id: String
            var package: String?
            var what: String
            var risk: String        // "safe" or "caution"
            var verified: Bool      // tried on a real phone; only verified safe items are ticked for you
            var action: String      // "disable" or "animation"
            var value: String?
        }
        var format: Int
        var id: String
        var name: String
        var match: Match
        var about: String
        var items: [Item]
        var adSwitches: [String]
    }

    /// The profiles bundled with the app (Contents/Resources/profiles), or those in `dir`.
    static func profiles(in dir: URL? = nil) -> [Profile] {
        var dirs: [URL] = []
        if let dir { dirs.append(dir) }
        if let env = ProcessInfo.processInfo.environment["PORTHOP_PROFILES_DIR"], !env.isEmpty { dirs.append(URL(fileURLWithPath: env)) }
        if let r = Bundle.main.resourceURL { dirs.append(r.appendingPathComponent("profiles")) }
        let exe = Bundle.main.executableURL?.resolvingSymlinksInPath()
        if let exe { dirs.append(exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/profiles")) }
        for d in dirs {
            let files = ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
            let list = files.compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(Profile.self, from: $0) } }
            if !list.isEmpty { return list }
        }
        return []
    }

    static func profile(for state: PhoneState, in list: [Profile]) -> Profile? {
        let maker = state.manufacturer.lowercased()
        return list.first { $0.match.manufacturer.contains(maker) }
    }

    // MARK: Never touched

    /// Packages PortHop never switches off, whatever a profile says: the system UI, phone calls, Google Play services and
    /// the store, package installers, settings, permission and security apps, plus the launcher and keyboard in use.
    static let never: Set<String> = [
        "android", "com.android.systemui", "com.android.phone", "com.android.server.telecom", "com.android.dialer", "com.google.android.dialer",
        "com.android.incallui", "com.google.android.gms", "com.google.android.gsf", "com.android.vending", "com.android.packageinstaller",
        "com.google.android.packageinstaller", "com.miui.global.packageinstaller", "com.android.settings", "com.android.permissioncontroller",
        "com.google.android.permissioncontroller", "com.miui.securitycenter", "com.miui.securitycore", "com.lbe.security.miui", "com.miui.home",
        "com.mi.android.globallauncher", "com.miui.core", "com.miui.system", "com.miui.rom", "com.android.shell", "com.android.bluetooth",
        "com.android.nfc", "com.android.networkstack", "com.miui.powerkeeper", "com.xiaomi.xmsf", "com.android.inputmethod.latin",
        "com.google.android.inputmethod.latin", "com.android.mms", "com.google.android.apps.messaging", "com.android.contacts",
        "com.google.android.contacts", "com.android.emergency", "com.android.stk",
    ]
    static let neverPrefixes = ["com.android.providers.", "com.google.android.ext.", "com.android.cellbroadcast", "com.google.android.cellbroadcast"]

    static func isProtected(_ pkg: String, state: PhoneState) -> Bool {
        never.contains(pkg) || neverPrefixes.contains { pkg.hasPrefix($0) } || pkg == state.launcher || pkg == state.keyboard
    }

    static let minimumBattery = 30
    static let animationKeys = ["window_animation_scale", "transition_animation_scale", "animator_duration_scale"]

    // MARK: The phone now

    struct PhoneState {
        var serial = "", manufacturer = "", model = ""
        var launcher = "", keyboard = "", settingsApp = "com.android.settings"
        var installed: Set<String> = []
        var disabled: Set<String> = []
        var battery: Int?
        var animations: [String: String] = [:]
    }

    static func readState(_ device: Device, tools: Tools) -> PhoneState? {
        func sh(_ c: String) -> String { Android.shell(c, device: device, tools: tools)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        guard let list = Android.shell("pm list packages", device: device, tools: tools) else { return nil }
        var s = PhoneState()
        s.serial = device.udid
        s.manufacturer = sh("getprop ro.product.manufacturer")
        s.model = sh("getprop ro.product.model")
        s.installed = packages(list)
        s.disabled = packages(Android.shell("pm list packages -d", device: device, tools: tools) ?? "")
        s.launcher = activityPackage(sh("cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME"))
        let settings = activityPackage(sh("cmd package resolve-activity --brief -a android.settings.SETTINGS"))
        if !settings.isEmpty { s.settingsApp = settings }
        s.keyboard = String(sh("settings get secure default_input_method").split(separator: "/").first ?? "")
        s.battery = batteryLevel(Android.shell("dumpsys battery", device: device, tools: tools) ?? "")
        for k in animationKeys { s.animations[k] = sh("settings get global \(k)") }
        return s
    }

    static func packages(_ out: String) -> Set<String> {
        Set(out.split(whereSeparator: \.isNewline).compactMap { l in l.hasPrefix("package:") ? String(l.dropFirst(8)).trimmingCharacters(in: .whitespaces) : nil })
    }

    /// The package in `cmd package resolve-activity --brief` output ("com.miui.home/.launcher.Launcher" on its last line).
    static func activityPackage(_ out: String) -> String {
        guard let last = out.split(whereSeparator: \.isNewline).last.map(String.init), last.contains("/") else { return "" }
        return String(last.split(separator: "/").first ?? "").trimmingCharacters(in: .whitespaces)
    }

    static func batteryLevel(_ out: String) -> Int? {
        out.split(whereSeparator: \.isNewline).first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("level:") }
            .flatMap { Int($0.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "") }
    }

    // MARK: What could change

    struct Candidate: Identifiable, Hashable {
        enum Status: String { case available, alreadyOff = "already off", notInstalled = "not on this phone", protected = "never touched" }
        var id: String { item.id }
        let item: Profile.Item
        let status: Status
        let current: String
        var tickedByDefault: Bool { status == .available && item.risk == "safe" && item.verified }
    }

    static func candidates(_ profile: Profile, state: PhoneState) -> [Candidate] {
        profile.items.map { item in
            if item.action == "animation" {
                let value = item.value ?? "0.5"
                let now = animationKeys.map { state.animations[$0] ?? "" }
                let done = now.allSatisfy { $0 == value }
                return Candidate(item: item, status: done ? .alreadyOff : .available, current: now.map { $0.isEmpty || $0 == "null" ? "1.0" : $0 }.joined(separator: " / "))
            }
            let pkg = item.package ?? ""
            if isProtected(pkg, state: state) { return Candidate(item: item, status: .protected, current: "") }
            if !state.installed.contains(pkg) { return Candidate(item: item, status: .notInstalled, current: "") }
            if state.disabled.contains(pkg) { return Candidate(item: item, status: .alreadyOff, current: "off") }
            return Candidate(item: item, status: .available, current: "on")
        }
    }

    // MARK: Measuring

    struct Measurement: Codable, Equatable {
        var launcherJank: Double?
        var launcherFrames = 0
        var settingsJank: Double?
        var settingsFrames = 0
        var totalRAMKB: Int64 = 0
        var freeRAMKB: Int64 = 0
        var processes = 0
        var battery: Int?
        var temperatureC: Double?
        var at = ""
    }

    static let inputBlocked = "Xiaomi phones don't let a computer tap and swipe until Developer options › USB debugging (Security settings) is on, and that switch needs a Mi account signed in on the phone. Turn it on, then measure again. Switching apps off works without it."

    /// About a minute: scrolls the home screen and Settings ten times each and reads how many frames were late, then the
    /// free memory, the number of running programs, the battery level and temperature. `pause` is the wait between steps.
    static func measure(_ device: Device, tools: Tools, state: PhoneState, pause: Double = 1.0) -> (Measurement?, String?) {
        func sh(_ c: String, _ t: TimeInterval = 20) -> String { Android.shell(c, device: device, tools: tools, timeout: t) ?? "" }
        let probe = sh("input keyevent 3 2>&1; echo rc=$?")
        if probe.contains("SecurityException") || probe.contains("INJECT_EVENTS") { return (nil, inputBlocked) }
        let size = sh("wm size")
        var w = 1080, h = 2400
        if let r = size.range(of: #"(\d+)x(\d+)"#, options: .regularExpression) {
            let p = size[r].split(separator: "x").compactMap { Int($0) }
            if p.count == 2 { w = p[0]; h = p[1] }
        }
        var m = Measurement()
        func scroll(_ pkg: String, horizontal: Bool) -> (Double?, Int) {
            _ = sh("dumpsys gfxinfo \(pkg) reset")
            let (a, b) = horizontal ? ("\(w * 8 / 10) \(h / 2) \(w * 2 / 10) \(h / 2)", "\(w * 2 / 10) \(h / 2) \(w * 8 / 10) \(h / 2)")
                                    : ("\(w / 2) \(h * 3 / 4) \(w / 2) \(h * 3 / 10)", "\(w / 2) \(h * 3 / 10) \(w / 2) \(h * 3 / 4)")
            _ = sh("for i in 1 2 3 4 5; do input swipe \(a) 220; sleep 0.4; input swipe \(b) 220; sleep 0.4; done", 60)
            return jank(sh("dumpsys gfxinfo \(pkg)"))
        }
        if !state.launcher.isEmpty { (m.launcherJank, m.launcherFrames) = scroll(state.launcher, horizontal: true) }
        _ = sh("am start -a android.settings.SETTINGS")
        if pause > 0 { Thread.sleep(forTimeInterval: pause) }
        (m.settingsJank, m.settingsFrames) = scroll(state.settingsApp, horizontal: false)
        _ = sh("input keyevent 3")
        let mem = sh("dumpsys meminfo", 60)
        m.totalRAMKB = kilobytes(mem, "Total RAM:")
        m.freeRAMKB = kilobytes(mem, "Free RAM:")
        m.processes = max(0, sh("ps -A -o NAME").split(whereSeparator: \.isNewline).count - 1)
        let battery = sh("dumpsys battery")
        m.battery = batteryLevel(battery)
        if let t = battery.split(whereSeparator: \.isNewline).first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("temperature:") }),
           let v = Double(t.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "") { m.temperatureC = v / 10 }
        m.at = Vault.iso(Date())
        return (m, nil)
    }

    /// "Janky frames: 25 (10.42%)" and "Total frames rendered: 240" from `dumpsys gfxinfo`.
    static func jank(_ out: String) -> (Double?, Int) {
        var frames = 0
        var pct: Double?
        for l in out.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if l.hasPrefix("Total frames rendered:") { frames = Int(l.dropFirst(22).trimmingCharacters(in: .whitespaces)) ?? 0 }
            if l.hasPrefix("Janky frames:"), let o = l.firstIndex(of: "("), let c = l.firstIndex(of: "%") { pct = Double(l[l.index(after: o)..<c]) }
        }
        return (frames > 0 ? pct : nil, frames)
    }

    static func kilobytes(_ out: String, _ label: String) -> Int64 {
        guard let l = out.split(whereSeparator: \.isNewline).first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(label) }) else { return 0 }
        let after = l.trimmingCharacters(in: .whitespaces).dropFirst(label.count)
        return Int64(after.prefix { $0.isNumber || $0 == "," || $0 == " " }.filter(\.isNumber)) ?? 0
    }

    // MARK: The journal

    struct Journal: Codable {
        struct Entry: Codable {
            var n: Int
            var action: String       // "disable", "uninstall" or "setting"
            var target: String       // the package, or "global <setting>"
            var what: String
            var before: String
            var value: String?
            var state: String        // "pending", "applied", "failed", "reverted" or "revertFailed"
            var at: String
            var revert: String
        }
        var format = 1
        var serial: String
        var model: String
        var profile: String
        var started: String
        var before: Measurement?
        var after: Measurement?
        var entries: [Entry] = []
        var file: String? = nil
    }

    static var journalsFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PortHop/tuneups", isDirectory: true)
    }

    static func save(_ j: Journal, in dir: URL) {
        let folder = dir.appendingPathComponent(Vault.safe(j.serial), isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var copy = j
        copy.file = nil
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(copy), let file = j.file else { return }
        try? data.write(to: folder.appendingPathComponent(file), options: .atomic)
    }

    static func journals(serial: String, in dir: URL) -> [Journal] {
        let folder = dir.appendingPathComponent(Vault.safe(serial), isDirectory: true)
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
        return files.compactMap { f -> Journal? in
            guard var j = (try? Data(contentsOf: f)).flatMap({ try? JSONDecoder().decode(Journal.self, from: $0) }) else { return nil }
            j.file = f.lastPathComponent
            return j
        }.sorted { $0.started > $1.started }
    }

    /// Changes still on the phone (made and not undone), newest first.
    static func outstanding(serial: String, in dir: URL) -> Int {
        journals(serial: serial, in: dir).reduce(0) { $0 + $1.entries.filter { $0.state == "applied" || $0.state == "pending" }.count }
    }

    // MARK: Applying and undoing

    struct Choice { var item: Profile.Item; var removeForUser = false }

    /// Makes the chosen changes, each written to the journal (as "pending") before it is made. Refuses below 30% battery.
    static func apply(_ choices: [Choice], profile: Profile, device: Device, tools: Tools, state: PhoneState, before: Measurement?, in dir: URL,
                      progress: (String) -> Void = { _ in }) -> (Journal?, String?) {
        guard let level = state.battery, level >= minimumBattery else {
            return (nil, "Charge the phone to at least \(minimumBattery)% first (it's at \(state.battery.map { "\($0)%" } ?? "an unknown level")).")
        }
        let now = Date()
        var j = Journal(serial: state.serial, model: state.model, profile: profile.id, started: Vault.iso(now), before: before)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        j.file = f.string(from: now) + ".json"
        save(j, in: dir)
        func sh(_ c: String) -> String { Android.shell(c, device: device, tools: tools) ?? "" }
        func record(_ e: Journal.Entry) -> Int { j.entries.append(e); save(j, in: dir); return j.entries.count - 1 }
        for c in choices {
            if c.item.action == "animation" {
                let value = c.item.value ?? "0.5"
                for k in animationKeys {
                    let old = sh("settings get global \(k)").trimmingCharacters(in: .whitespacesAndNewlines)
                    let i = record(Journal.Entry(n: j.entries.count + 1, action: "setting", target: "global \(k)", what: c.item.what, before: old, value: value,
                                                 state: "pending", at: Vault.iso(Date()), revert: old.isEmpty || old == "null" ? "settings delete global \(k)" : "settings put global \(k) \(old)"))
                    progress("Setting \(k)…")
                    _ = sh("settings put global \(k) \(value)")
                    j.entries[i].state = sh("settings get global \(k)").trimmingCharacters(in: .whitespacesAndNewlines) == value ? "applied" : "failed"
                    save(j, in: dir)
                }
                continue
            }
            guard let pkg = c.item.package, !isProtected(pkg, state: state), state.installed.contains(pkg), !state.disabled.contains(pkg),
                  pkg.range(of: #"^[A-Za-z0-9_.]+$"#, options: .regularExpression) != nil else { continue }
            let uninstall = c.removeForUser
            let i = record(Journal.Entry(n: j.entries.count + 1, action: uninstall ? "uninstall" : "disable", target: pkg, what: c.item.what, before: "on", value: nil,
                                         state: "pending", at: Vault.iso(Date()), revert: uninstall ? "cmd package install-existing \(pkg)" : "pm enable \(pkg)"))
            progress("Switching off \(pkg)…")
            let out = sh(uninstall ? "pm uninstall -k --user 0 \(pkg)" : "pm disable-user --user 0 \(pkg)")
            j.entries[i].state = (uninstall ? out.contains("Success") : out.contains("new state: disabled")) ? "applied" : "failed"
            save(j, in: dir)
        }
        return (j, nil)
    }

    static func saveAfter(_ m: Measurement, to journal: Journal, in dir: URL) -> Journal {
        var j = journal
        j.after = m
        save(j, in: dir)
        return j
    }

    /// Undoes every change still on the phone, newest first, across all of this phone's journals.
    static func undoAll(serial: String, device: Device, tools: Tools, in dir: URL, progress: (String) -> Void = { _ in }) -> (reverted: Int, failed: [String]) {
        var reverted = 0
        var failed: [String] = []
        func sh(_ c: String) -> String { Android.shell(c, device: device, tools: tools) ?? "" }
        for var j in journals(serial: serial, in: dir) {
            for i in j.entries.indices.reversed() where j.entries[i].state == "applied" || j.entries[i].state == "pending" {
                let e = j.entries[i]
                progress("Undoing: \(e.target)…")
                let out = sh(e.revert)
                let ok: Bool
                switch e.action {
                case "disable": ok = out.contains("new state: enabled") || !packages(sh("pm list packages -d")).contains(e.target)
                case "uninstall": ok = packages(sh("pm list packages")).contains(e.target)
                default:
                    let key = String(e.target.dropFirst(7))
                    let now = sh("settings get global \(key)").trimmingCharacters(in: .whitespacesAndNewlines)
                    ok = e.before.isEmpty || e.before == "null" ? (now == "null" || now.isEmpty) : now == e.before
                }
                j.entries[i].state = ok ? "reverted" : (e.state == "pending" ? "failed" : "revertFailed")
                if ok { reverted += 1 } else if e.state != "pending" { failed.append(e.target) }
                save(j, in: dir)
            }
        }
        return (reverted, failed)
    }

    // MARK: The report

    /// The "Tune-up report" section added to the phone report: before and after, and every change made.
    static func reportHTML(_ j: Journal) -> String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        func pct(_ v: Double?) -> String { v.map { String(format: "%.1f%%", $0) } ?? "—" }
        func mb(_ kb: Int64) -> String { kb > 0 ? "\(kb / 1024) MB" : "—" }
        let b = j.before, a = j.after
        var h = "<h2 style=\"font-size:18px;margin-top:28px\">Tune-up report</h2><table><tr><td></td><td><b>Before</b></td><td><b>After</b></td></tr>"
        h += "<tr><td>Late frames, home screen</td><td>\(pct(b?.launcherJank))</td><td>\(pct(a?.launcherJank))</td></tr>"
        h += "<tr><td>Late frames, Settings</td><td>\(pct(b?.settingsJank))</td><td>\(pct(a?.settingsJank))</td></tr>"
        h += "<tr><td>Free memory</td><td>\(mb(b?.freeRAMKB ?? 0))</td><td>\(mb(a?.freeRAMKB ?? 0))</td></tr>"
        h += "<tr><td>Programs running</td><td>\(b.map { "\($0.processes)" } ?? "—")</td><td>\(a.map { "\($0.processes)" } ?? "—")</td></tr></table>"
        let made = j.entries.filter { $0.state == "applied" || $0.state == "reverted" }
        if !made.isEmpty {
            h += "<table>"
            for e in made { h += "<tr><td>\(esc(e.target))</td><td>\(esc(e.action == "setting" ? "set to \(e.value ?? "")" : "switched off"))\(e.state == "reverted" ? " (undone since)" : "")</td></tr>" }
            h += "</table>"
        }
        h += "<p class=dim>Measured by scrolling the home screen and Settings ten times each. Changes are switched off for the phone's user only and can be undone in PortHop (Tune-up › Undo all).</p>"
        return h
    }
}
