import Foundation

// porthop: PortHop's engine from Terminal, for scripts and power users. The same rules as the app: nothing on the
// device is changed, nothing in the destination is overwritten, and running a copy again copies only what is new.

// It lives in PortHop.app/Contents/Helpers (a name that can't clash with the app's own "PortHop" on a case-insensitive disk).
let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() ?? URL(fileURLWithPath: CommandLine.arguments[0])
let appInfo = (try? Data(contentsOf: exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")))
    .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
let version = appInfo?["CFBundleShortVersionString"] as? String ?? "2.4"
var args = Array(CommandLine.arguments.dropFirst())
func flag(_ name: String) -> Bool { if let i = args.firstIndex(of: name) { args.remove(at: i); return true }; return false }
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
}
func fail(_ s: String, _ code: Int32 = 2) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(code) }
func emit(_ value: Any) {
    if let d = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) { print(String(decoding: d, as: UTF8.self)) }
}

let usage = """
porthop \(version): copy photos and videos off an iPhone or iPad, from Terminal.

  porthop devices                    the connected devices
  porthop groups                     the photo groups on the device: Library, Hidden, Favorites, albums, people…
  porthop copy <group> <folder>      copy a group (its id or name); running it again copies only what is new
      --pattern "{year}/{month}"     folders inside <folder>
      --names "{year}-{month}-{day} {hour}.{minute}.{second}"   rename the copies
      --heic-to-jpeg  --edited  --live  --original-names  --no-location  --no-report  --no-dates
  porthop backup <folder> [--keep-versions] [--wait]   a full backup in the same format as Finder's; it waits and carries on if the
                                     device disconnects part-way; --wait waits up to
                                     10 minutes for the device to be unlocked and trusted (a broken screen: unlock it with a keyboard)
  porthop verify <backup folder>     check a finished backup: complete, nothing missing, and what's in it (asks for an
                                     encrypted backup's password; exit code 1 if it's incomplete)
  porthop pair                       check that the device trusts this Mac, or ask it to (waits up to 2 minutes for Trust)
  porthop music <folder>             copy the iPhone's songs and ringtones (Artist/Album/01 Title)
  porthop apps                       the apps installed on the iPhone, iPad or Android phone
  porthop indicators [file.stix2]    download the public spyware indicators (or add a file someone sent you)
  porthop check <backup folder>      check an iPhone backup for known spyware (exit code 1 when something matches)
  porthop check                      check a connected Android phone for known spyware and stalkerware
      an encrypted backup's password is asked for, or read from the first line piped in
  porthop vault <drive>              back up the connected iPhone or Android phone into <drive>/PortHop Vault:
                                     only what's new is copied, each file is kept once, each backup is a dated snapshot (Pro)
  porthop vault status <drive>       the vault's phones, snapshots and size
  porthop vault verify <drive>       re-check 2% of the files plus each phone's latest snapshot (exit code 1 if any changed)
  porthop vault export <drive> <folder> [--from 2024-01-01] [--to 2024-12-31] [--album "Goa Trip"] [--no-location]
                                     copy files out of the vault into year and month folders (never overwrites)
  porthop licence [key]              show PortHop Pro's status, or enter a licence key

  Pattern tokens: \(Pattern.tokens)
  Options: --device <id> picks a device when several are connected; --json prints machine-readable results.
"""

let json = flag("--json"), wantedDevice = option("--device")
guard let command = args.first, !["-h", "--help", "help"].contains(command) else { print(usage); exit(0) }
if command == "version" || command == "--version" { print("porthop \(version)"); exit(0) }
args.removeFirst()

// The device tools sit next to this program inside PortHop.app, also when it is started through a link.
var helperDirs: [String] = []
if let env = ProcessInfo.processInfo.environment["PORTHOP_TOOLS_DIR"], !env.isEmpty { helperDirs.append(env) }
helperDirs.append(exe.deletingLastPathComponent().path)
guard let tools = Tools.locate(extraDirs: helperDirs) else { fail("The device tools were not found. Run porthop from inside PortHop.app (Contents/MacOS).") }

func expand(_ p: String) -> String { (p as NSString).expandingTildeInPath }

/// Prints a spyware check and exits: 0 when nothing matched, 1 when something did.
func report(_ r: Spyware.Report) -> Never {
    if json {
        emit(["matches": r.findings.map { ["area": $0.area, "found": $0.found, "spyware": $0.indicator.malware, "source": $0.indicator.source, "when": $0.when] },
              "checked": r.checked, "notAvailable": r.missing, "indicators": r.indicatorCount, "warnings": r.warnings,
              "review": r.review.map { ["title": $0.title, "apps": $0.apps] as [String: Any] }])
    } else {
        print(r.findings.isEmpty ? "No known spyware found (checked against \(r.indicatorCount) indicators)." : "\(r.findings.count) match(es) with known spyware:")
        for f in r.findings { print("  \(f.area): \(f.found)  [\(f.indicator.malware), \(f.indicator.source)]\(f.when.isEmpty ? "" : "  " + f.when)") }
        for w in r.warnings { print("Warning: \(w)") }
        for g in r.review { print("\(g.title): \(g.apps.joined(separator: ", "))") }
        if !r.findings.isEmpty { print("A match can be a false alarm, but get expert help: securitylab.amnesty.org, accessnow.org/help") }
    }
    exit(r.findings.isEmpty ? 0 : 1)
}

func indicators() -> Spyware.Indicators {
    let set = Spyware.load(from: Spyware.folder)
    if set.isEmpty { fail("No spyware indicators yet. Run: porthop indicators", 3) }
    return set
}

if command == "indicators" {
    if let file = args.first {
        let problem = Spyware.add(file: URL(fileURLWithPath: expand(file)), to: Spyware.folder)
        if let problem { fail(problem, 2) }
    } else {
        let done = DispatchSemaphore(value: 0)
        var problem: String?
        Task.detached { problem = await Spyware.download(to: Spyware.folder); done.signal() }
        done.wait()
        if let problem, Spyware.load(from: Spyware.folder).isEmpty { fail(problem, 1) }
        if let problem { FileHandle.standardError.write(Data((problem + "\n").utf8)) }
    }
    let n = Spyware.load(from: Spyware.folder).count, sources = Spyware.sources(in: Spyware.folder).count
    if json { emit(["indicators": n, "sources": sources]) } else { print("\(n) indicators from \(sources) source\(sources == 1 ? "" : "s").") }
    exit(0)
}
/// An encrypted backup's password: typed at a prompt that doesn't show it, or the first line piped in. On the command line
/// it would be in the process list, where other programs can read it.
func askPassword() -> String? {
    if isatty(STDIN_FILENO) != 0 {
        var buf = [CChar](repeating: 0, count: 1024)
        guard readpassphrase("Backup password: ", &buf, buf.count, RPP_ECHO_OFF | RPP_REQUIRE_TTY) != nil else { return nil }
        let typed = String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return typed.isEmpty ? nil : typed
    }
    guard let line = readLine(), !line.isEmpty else { return nil }
    return line
}
let password = option("--password")
if password != nil { FileHandle.standardError.write(Data("Note: other programs can read a password given with --password. Leave it out and porthop asks for it.\n".utf8)) }
if command == "check", let path = args.first {
    let set = indicators()
    let folder = URL(fileURLWithPath: expand(path))
    var opened = BackupReader.open(folder: folder, password: password)
    if case .needsPassword = opened, password == nil, let typed = askPassword() { opened = BackupReader.open(folder: folder, password: typed) }
    switch opened {
    case .ready(let r): report(Spyware.scan(backup: r, with: set))
    case .needsPassword: fail("This backup is encrypted. Run porthop in Terminal to type its password, or pipe it in: porthop check <folder> < password-file")
    case .wrongPassword: fail("That password didn't open the backup.")
    case .unreadable: fail("That folder isn't a readable backup (it should hold Manifest.db).", 3)
    }
}

// Checks a finished backup: did it complete, is every file it lists there, and what's in it (no device needed).
if command == "verify", let path = args.first {
    let folder = URL(fileURLWithPath: expand(path))
    var r = BackupHealth.inspect(folder, password: password)
    if r.needsPassword, password == nil, let typed = askPassword() { r = BackupHealth.inspect(folder, password: typed) }
    if json {
        emit(["finished": r.finished, "encrypted": r.encrypted, "opened": r.opened, "files": r.files, "bytes": r.bytes, "missing": r.missing,
              "passwordsIncluded": r.passwordsIncluded, "healthIncluded": r.healthIncluded, "verdict": r.verdict,
              "contents": Dictionary(uniqueKeysWithValues: r.items.map { ($0.id, $0.detail) })])
    } else {
        print(r.verdict)
        print("\(r.files) files, \(ByteCountFormatter.string(fromByteCount: r.bytes, countStyle: .file))\(r.encrypted ? ", password protected" : "")")
        for i in r.items { print("  \(i.ok ? "✓" : "–") \(i.title): \(i.detail)") }
    }
    exit(r.good ? 0 : 1)
}

// PortHop Pro: checked on this Mac against the key built into PortHop.app (nothing is sent anywhere).
let licence = Licence.current(info: appInfo)
if command == "licence" || command == "license" {
    if let key = args.first {
        let c = Licence.check(key, publicKey: Licence.publicKey(info: appInfo), buildDate: Licence.buildDate(info: appInfo))
        guard c.isPro else { fail(Licence.describe(c)) }
        guard Licence.save(key) else { fail("The key could not be saved.", 3) }
        print(Licence.describe(c)); exit(0)
    }
    print(Licence.describe(licence)); exit(licence.isPro ? 0 : 1)
}

// The vault's own commands need no phone; restoring and checking stay free.
if command == "vault", let sub = args.first, ["status", "verify", "export"].contains(sub) {
    guard args.count >= 2 else { fail("Usage: porthop vault \(sub) <drive>") }
    let root = Vault.root(for: URL(fileURLWithPath: expand(args[1])))
    guard Vault.exists(at: root) else { fail("There is no PortHop Vault at \(root.path).", 3) }
    switch sub {
    case "status":
        let st = Vault.status(root: root)
        if json {
            emit(["files": st.objects, "bytes": st.bytes, "phones": st.devices,
                  "snapshots": st.snapshots.map { ["file": $0.file, "phone": $0.deviceName, "takenAt": Vault.iso($0.takenAt), "items": $0.items, "new": $0.newItems, "errors": $0.errors] as [String: Any] }])
        } else {
            print("\(st.objects) files, \(Fmt.bytes(st.bytes)), \(st.devices.count) phone\(st.devices.count == 1 ? "" : "s")")
            for s in st.snapshots { print("\(Vault.iso(s.takenAt))\t\(s.deviceName)\t\(s.items) items\t\(s.newItems) new") }
        }
        exit(0)
    case "verify":
        let v = Vault.verify(root: root)
        if json { emit(["checked": v.checked, "damaged": v.damaged, "missing": v.missing]) }
        else {
            print("Checked \(v.checked) files: \(v.damaged.count) damaged, \(v.missing.count) missing.")
            for f in v.damaged { print("  damaged: \(f)") }
            for f in v.missing { print("  missing: \(f)") }
        }
        exit(v.damaged.isEmpty && v.missing.isEmpty ? 0 : 1)
    default:
        let from = option("--from"), to = option("--to"), album = option("--album"), noLocation = flag("--no-location")
        guard args.count >= 3 else { fail("Usage: porthop vault export <drive> <folder> [--from yyyy-mm-dd] [--to yyyy-mm-dd] [--album name]") }
        let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy-MM-dd"
        let start = from.flatMap { day.date(from: $0) }, end = to.flatMap { day.date(from: $0) }.map { $0.addingTimeInterval(86400) }
        if (from != nil && start == nil) || (to != nil && end == nil) { fail("Dates are written like 2024-12-31.") }
        let phones = Vault.status(root: root).devices.keys.filter { wantedDevice == nil || $0 == wantedDevice }
        let list = phones.sorted().flatMap { Vault.entries(root: root, device: $0, snapshot: nil) }.filter { e in
            (start == nil || (e.taken.map { $0 >= start! } ?? false)) && (end == nil || (e.taken.map { $0 < end! } ?? false))
                && (album == nil || e.albums.contains { $0.caseInsensitiveCompare(album!) == .orderedSame })
        }
        let r = Vault.export(list, root: root, to: URL(fileURLWithPath: expand(args[2])), removeLocation: noLocation, job: ExportJob())
        if json { emit(["copied": r.copied, "skipped": r.skipped, "failed": r.failed, "bytes": r.bytes]) }
        else { print("Copied \(r.copied) (\(Fmt.bytes(r.bytes))), already there \(r.skipped), couldn't copy \(r.failed).") }
        exit(r.failed == 0 ? 0 : 1)
    }
}

// Trust: idevicepair (bundled next to porthop) checks the pairing, or asks the device for it. Useful when the screen is broken
// and the device is unlocked some other way (a keyboard, VoiceOver, an external display).
let pairTool = (tools.ideviceId as NSString).deletingLastPathComponent + "/idevicepair"
func paired(_ d: Device) -> Bool { Shell.run(pairTool, ["-u", d.udid, "validate"], timeout: 15)?.output.contains("SUCCESS") == true }
func waitForTrust(_ d: Device, seconds: Double, ask: Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    var said = ""
    repeat {
        if paired(d) && AFC.details(d, tools: tools) != nil { return true }
        let out = ask ? (Shell.run(pairTool, ["-u", d.udid, "pair"], timeout: 20)?.output ?? "") : ""
        if out.contains("SUCCESS"), AFC.details(d, tools: tools) != nil { return true }
        let say = out.contains("passcode") ? "Unlock the device (enter its passcode), then it can be paired…"
            : out.contains("trust dialog") ? "Tap Trust on the device (with a keyboard: Tab to Trust, then Space), then enter the passcode…"
            : "Waiting for the device to be unlocked and to trust this Mac…"
        if say != said { FileHandle.standardError.write(Data((say + "\n").utf8)); said = say }
        Thread.sleep(forTimeInterval: 2)
    } while Date() < end
    return false
}

let found = AFC.findDevices(tools) + Android.findDevices(tools)
if command == "pair" || command == "trust" {
    guard let d = (wantedDevice.map { id in found.first { $0.udid == id } } ?? found.first { !$0.isAndroid }) else { fail("No iPhone or iPad is plugged in.", 3) }
    if paired(d) { print("\(d.udid) trusts this Mac."); exit(0) }
    guard waitForTrust(d, seconds: 120, ask: true) else { fail("The device didn't trust this Mac within 2 minutes. Unlock it, tap Trust, and run porthop pair again.", 3) }
    print("\(d.udid) now trusts this Mac."); exit(0)
}
if command == "devices" {
    let list: [[String: Any]] = found.map { d in
        let name = d.isAndroid ? Android.details(d, tools: tools)?.name : AFC.details(d, tools: tools)?.name
        return ["id": d.udid, "kind": d.isAndroid ? "android" : "ios", "name": name ?? (d.unauthorized ? "(not allowed yet)" : "(locked)"), "wifi": d.isNetwork]
    }
    if json { emit(list) } else if list.isEmpty { print("No device. Plug one in, unlock it and tap Trust (or Allow on Android).") }
    else { for d in list { print("\(d["kind"]!)\t\(d["name"]!)\t\(d["id"]!)") } }
    exit(0)
}

let androidToo = ["apps", "check", "vault"].contains(command)
guard let device = (wantedDevice.map { id in found.first { $0.udid == id } } ?? found.first(where: { !$0.isAndroid }) ?? (androidToo ? found.first : nil)) else {
    fail(wantedDevice != nil ? "No connected device has the id \(wantedDevice!)." : "No iPhone or iPad. Plug it in, unlock it and tap Trust.", 3)
}
guard !device.isAndroid || androidToo else { fail("Android phones are copied from the app for now; the command line copies from iPhones and iPads.") }

func catalog() -> Catalog {
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.appendingPathComponent("PortHop-cli-\(UUID().uuidString)", isDirectory: true)
    try? fm.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    var cmds = ""
    for f in ["Photos.sqlite", "Photos.sqlite-wal", "Photos.sqlite-shm"] {
        if let l = AFC.quote(temp.appendingPathComponent(f).path) { cmds += "get \"PhotoData/\(f)\" \(l)\n" }
    }
    _ = Shell.run(tools.afc, device.baseArgs, stdin: cmds + "quit\n", timeout: 600)
    let db = temp.appendingPathComponent("Photos.sqlite")
    guard AFC.fileSize(db) > 0 else { fail("The photo library could not be read. Unlock the device and tap Trust.", 3) }
    var result = CatalogReader.load(path: db.path)
    if case .failure = result {
        for f in ["Photos.sqlite-wal", "Photos.sqlite-shm"] { try? fm.removeItem(at: temp.appendingPathComponent(f)) }
        result = CatalogReader.load(path: db.path)
    }
    guard case .success(let cat) = result else { fail("This version of iOS stores its photo library in a way PortHop can't read yet.", 3) }
    return cat
}

switch command {
case "vault":
    guard let place = args.first else { fail("Usage: porthop vault <drive>   (see porthop help)") }
    guard licence.isPro else { fail("The vault is part of PortHop Pro (\(Licence.price)). Enter a key with: porthop licence <key>", 4) }
    let root = Vault.root(for: URL(fileURLWithPath: expand(place)))
    let items = device.isAndroid ? Vault.items(android: Android.shell(Vault.androidQuery, device: device, tools: tools, timeout: 180) ?? "") : Vault.items(iPhone: catalog())
    let name = device.isAndroid ? Android.name(of: device, tools: tools) : AFC.name(of: device, tools: tools)
    var lastShown = Date.distantPast
    let s = Vault.backup(items: items, device: device, name: name, root: root, tools: tools, job: ExportJob()) { p in
        guard !json, Date().timeIntervalSince(lastShown) > 1 else { return }
        lastShown = Date()
        FileHandle.standardError.write(Data("\rCopying \(p.done) of \(p.total)…".utf8))
    }
    if let fatal = s.fatal { fail(fatal, 3) }
    if json {
        emit(["items": s.items, "new": s.newItems, "newFiles": s.newFiles, "newBytes": s.newBytes, "duplicates": s.duplicates, "onlyInICloud": s.cloudOnly,
              "deletedOnPhone": s.deletedOnPhone, "errors": s.errors, "snapshot": s.snapshot?.lastPathComponent ?? NSNull(), "browse": s.browse])
    } else {
        if !s.errors.isEmpty || s.newFiles > 0 { FileHandle.standardError.write(Data("\r".utf8)) }
        print("\(name): \(s.line)\(s.cloudOnly > 0 ? " · \(s.cloudOnly) only in iCloud" : "")\(s.deletedOnPhone > 0 ? " · \(s.deletedOnPhone) deleted on the phone, kept" : "")")
        for e in s.errors.prefix(20) { print("  \(e)") }
    }
    exit(s.errors.isEmpty ? 0 : 1)

case "groups":
    let cat = catalog()
    let groups = cat.smart.filter { !$0.assets.isEmpty || $0.id == "smart_hidden" } + cat.user + cat.people
    if json { emit(groups.map { ["id": $0.id, "title": $0.title, "count": $0.assets.count, "bytes": $0.totalBytes] as [String: Any] }) }
    else { for g in groups { print("\(g.id)\t\(g.title)\t\(g.assets.count) items\t\(Fmt.bytes(g.totalBytes))") } }

case "copy":
    guard args.count >= 2 else { fail("Usage: porthop copy <group> <folder>   (see porthop help)") }
    var o = ExportOptions()
    if let p = option("--pattern") { o.subfolder = .custom; o.folderPattern = p }
    if let n = option("--names") { o.namePattern = n }
    o.convertHEIC = flag("--heic-to-jpeg"); o.editedVersions = flag("--edited"); o.includeLiveVideo = flag("--live")
    o.useOriginalNames = flag("--original-names"); o.removeLocation = flag("--no-location")
    o.saveReport = !flag("--no-report") && licence.isPro; o.setDates = !flag("--no-dates")   // copy reports are part of Pro
    let want = args[0], folder = URL(fileURLWithPath: (args[1] as NSString).expandingTildeInPath)
    let cat = catalog()
    let all = cat.smart + cat.user + cat.people
    guard let group = all.first(where: { $0.id == want }) ?? all.first(where: { $0.title.lowercased() == want.lowercased() }) else {
        fail("No group called “\(want)”. See the list with: porthop groups")
    }
    o.albumName = group.title
    o.deviceName = AFC.details(device, tools: tools)?.name ?? "iPhone"
    let job = ExportJob()
    signal(SIGINT, SIG_IGN)
    let stop = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    stop.setEventHandler { FileHandle.standardError.write(Data("\nStopping…\n".utf8)); job.cancel() }
    stop.resume()
    var last = Date.distantPast
    let s = Exporter.run(assets: group.assets, destination: folder, options: o, device: device, tools: tools, job: job) { p in
        guard !json, Date().timeIntervalSince(last) > 0.5 || p.processed == p.total else { return }
        last = Date()
        let speed = p.bytesPerSecond > 0 ? " · \(Fmt.bytes(Int64(p.bytesPerSecond)))/s" : ""
        FileHandle.standardError.write(Data("\r\(p.processed)/\(p.total) · \(Fmt.bytes(p.bytesDone)) of \(Fmt.bytes(p.bytesTotal))\(speed)   ".utf8))
    }
    if !json { FileHandle.standardError.write(Data("\n".utf8)) }
    if json {
        emit(["copied": s.copied, "skipped": s.skipped, "failed": s.failures.map { ["file": $0.asset.filename, "reason": $0.reason] }, "notCopied": s.notAttempted,
              "bytes": s.bytesCopied, "report": (s.reportURL?.path as Any?) ?? NSNull(), "stopped": s.stoppedShort, "error": (s.fatalError as Any?) ?? NSNull()])
    } else {
        if let e = s.fatalError { fail(e, 1) }
        print("Copied \(s.copied), already there \(s.skipped), couldn't copy \(s.failures.count)\(s.notAttempted > 0 ? ", not copied \(s.notAttempted)" : "") · \(Fmt.bytes(s.bytesCopied))")
        for f in s.failures.prefix(10) { print("  \(f.asset.filename): \(f.reason)") }
        if s.failures.count > 10 { print("  …and \(s.failures.count - 10) more") }
        if s.folderLost || s.folderFull {
            print(s.folderLost ? "The folder is no longer there: was its drive unplugged? Run the same command again to carry on."
                               : "The drive is full. Make room, then run the same command again to carry on.")
        }
        if let r = s.reportURL { print("Report: \(r.path)") }
    }
    exit(s.isClean ? 0 : 1)

case "backup":
    let wait = flag("--wait")
    guard let path = args.first else { fail("Usage: porthop backup <folder> [--keep-versions]") }
    let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    if wait, !device.isAndroid, !waitForTrust(device, seconds: 600, ask: true) {
        fail("The device wasn't unlocked and trusted within 10 minutes.", 3)
    }
    if flag("--keep-versions") { Backup.snapshot(udid: device.udid, in: folder) }
    FileHandle.standardError.write(Data("Backing up… enter the passcode on the device if it asks.\n".utf8))
    let problem = Backup.run(device: device, tools: tools, folder: folder, job: ExportJob()) { percent, phase in
        if let percent, !json { FileHandle.standardError.write(Data("\r\(phase) \(Int(percent * 100))%   ".utf8)) }
    }
    if json { emit(["ok": problem == nil, "error": (problem as Any?) ?? NSNull()]) } else { print(problem.map { "\n" + $0 } ?? "\nBackup complete.") }
    exit(problem == nil ? 0 : 1)

case "check":
    guard device.isAndroid else { fail("Give the backup folder to check: porthop check <backup folder>. Make one with: porthop backup <folder>") }
    report(Spyware.scan(android: device, tools: tools, with: indicators()))

case "apps":
    guard let list = AppManager.list(device: device, tools: tools) else { fail("The app list could not be read. Unlock the device.", 3) }
    if json { emit(list.map { ["id": $0.id, "name": $0.name, "version": $0.version, "bytes": $0.bytes] as [String: Any] }) }
    else { for a in list { print("\(a.id)\t\(a.name)\t\(a.version)") } }

case "music":
    guard let path = args.first else { fail("Usage: porthop music <folder>") }
    let (songs, problem) = MusicLibrary.load(device: device, tools: tools)
    if let problem { fail(problem, 3) }
    let o = MusicLibrary.copy(songs, to: URL(fileURLWithPath: expand(path)), device: device, tools: tools, job: ExportJob()) { n, total, title in
        if !json { FileHandle.standardError.write(Data("\r\(n + 1)/\(total) \(title)                    ".utf8)) }
    }
    let locked = songs.filter { !$0.canCopy }.count
    if json { emit(["copied": o.copied, "skipped": o.skipped, "failed": o.failed.count - locked, "notCopyable": locked]) }
    else { print("\nCopied \(o.copied), already there \(o.skipped)" + (locked > 0 ? ", \(locked) not copyable (Apple Music or only in the cloud)" : "") + (o.failed.count > locked ? ", \(o.failed.count - locked) failed." : ".")) }
    exit(o.failed.count > locked ? 1 : 0)

default:
    fail("Unknown command “\(command)”.\n\n" + usage)
}
