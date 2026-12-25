import Foundation
import AppKit

/// The phone tools: spyware check, apps, music and ringtones, sending to an Android phone, removing copied items from the
/// phone, Wi-Fi backups, the phone report and installing updates.
extension DeviceManager {
    /// What the tools read from one phone (its apps, music, last spyware check) is dropped when another phone takes its place.
    func clearDeviceTools() {
        // What went wrong on a device waits for that device to come back, and goes when another one takes its place.
        if let now = device?.udid { setbacks = setbacks.filter { $0.value.device == nil || $0.value.device == now } }
        installedApps = []; appsLoaded = false; appsMessage = ""; appsMessageIsError = false
        songs = []; musicLoaded = false; musicMessage = ""
        spyReport = nil; spyMessage = ""; spyNeedsPassword = false
        androidCopied = []; phoneWiFiSync = nil
        tuneState = nil; tuneProfile = nil; tuneCandidates = []; tuneBefore = nil; tuneAfter = nil; tuneJournal = nil; tuneOutstanding = 0; tuneMessage = ""
    }

    // MARK: Spyware check

    func loadSpySources() { spySources = Spyware.sources(in: Spyware.folder) }

    func downloadIndicators() {
        guard !spyBusy else { return }
        spyBusy = true
        clearSetback(.spy)
        spyMessage = "Downloading the latest indicator files…"
        Task {
            let problem = await Spyware.download(to: Spyware.folder)
            spyBusy = false
            loadSpySources()
            if let problem { spyMessage = ""; stuck(.spy, problem, cause: .internet, needsDevice: false) { self.downloadIndicators() }; return }
            spyMessage = "Indicators updated: \(Fmt.count(spySources.reduce(0) { $0 + $1.count })) from \(spySources.count) investigations."
        }
    }

    func addIndicatorFile(_ url: URL) {
        let problem = Spyware.add(file: url, to: Spyware.folder)
        loadSpySources()
        spyMessage = problem ?? "Added “\(url.lastPathComponent)”."
    }

    /// The newest finished backup of the connected iPhone (the check reads that, never the phone itself).
    var spyBackup: BackupEntry? { device == nil ? nil : myBackup }

    /// The newest backup of the connected device; without one, the newest there is. Another device's backup is never taken for
    /// this one's: that would say a phone is safe when it isn't.
    var myBackup: BackupEntry? { Backup.latest(backups, of: device?.udid) }

    func runSpywareCheck(password: String? = nil) {
        guard let device, let tools, !spyBusy else { return }
        let set = Spyware.load(from: Spyware.folder)
        guard !set.isEmpty else { spyMessage = "Download the indicators first."; return }
        spyBusy = true
        clearSetback(.spy)
        spyNeedsPassword = false
        spyReport = nil
        spyMessage = device.isAndroid ? "Checking \(deviceName)…" : "Reading the backup…"
        let name = deviceName
        let entry = spyBackup
        spyTask = Task.detached(priority: .userInitiated) {
            var report: Spyware.Report?
            var message = ""
            var needs = false
            if device.isAndroid {
                report = Spyware.scan(android: device, tools: tools, with: set)
            } else if let entry {
                switch BackupReader.open(folder: entry.path, password: password) {
                case .ready(let r): report = Spyware.scan(backup: r, with: set)
                case .needsPassword: needs = true; message = "This backup is encrypted. Enter its password to check it."
                case .wrongPassword: needs = true; message = "That password didn't open the backup."
                case .unreadable: message = "The backup could not be opened. Make a new one and try again."
                }
            } else {
                message = "Make a backup of \(name) first: the check reads the backup, so nothing on the device changes."
            }
            if Task.isCancelled {
                await MainActor.run { self.spyBusy = false; self.spyTask = nil; self.spyMessage = "Stopped. Nothing was changed." }
                return
            }
            let final = report, finalMessage = message, finalNeeds = needs
            await MainActor.run {
                self.spyBusy = false
                self.spyTask = nil
                self.spyNeedsPassword = finalNeeds
                self.spyReport = final
                self.spyReportFor = name
                self.spyMessage = final == nil ? finalMessage : ""
                if final == nil && !finalNeeds {
                    self.spyMessage = ""
                    self.stuck(.spy, finalMessage.isEmpty ? "\(name) didn't answer." : finalMessage, cause: device.isAndroid ? .adb : .backup) { self.runSpywareCheck(password: password) }
                }
            }
        }
    }

    func stopSpywareCheck() { spyTask?.cancel(); spyMessage = "Stopping…" }

    func saveSpyReport(to url: URL) {
        guard let r = spyReport else { return }
        let source = isAndroid ? "checked live over USB" : (spyBackup?.date.map { "from the backup made \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "from a backup")
        savePage(Spyware.html(r, device: spyReportFor, source: source), as: url) { self.spyMessage = $0 }
    }

    /// Saves a web page as a PDF (or as the page itself when the name ends in .html).
    func savePage(_ html: String, as url: URL, report: @escaping (String) -> Void) {
        if url.pathExtension.lowercased() == "html" {
            report((try? html.write(to: url, atomically: true, encoding: .utf8)) != nil ? "Saved “\(url.lastPathComponent)”." : "It could not be saved there. Choose another folder and try again.")
            return
        }
        let page = FileManager.default.temporaryDirectory.appendingPathComponent("PortHop-page-\(UUID().uuidString).html")
        guard (try? html.write(to: page, atomically: true, encoding: .utf8)) != nil else { report("It could not be saved."); return }
        PagePrinter.pdf(from: page, to: url) { ok in
            try? FileManager.default.removeItem(at: page)
            report(ok ? "Saved “\(url.lastPathComponent)”." : "The PDF could not be made. Try again, or choose another folder.")
            if ok { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    // MARK: Phone report

    func savePhoneReport(to url: URL) {
        var html = PhoneReport.html(name: deviceName, details: details, isAndroid: isAndroid)
        if isAndroid, let device, let j = TuneUp.journals(serial: device.udid, in: TuneUp.journalsFolder).first { html += TuneUp.reportHTML(j) }
        savePage(html, as: url) { self.powerMessage = $0 }
    }

    // MARK: Apps

    func loadApps() {
        guard let device, let tools, !appsBusy else { return }
        appsBusy = true
        clearSetback(.apps, loading: true)
        appsMessage = ""
        Task.detached {
            let list = AppManager.list(device: device, tools: tools)
            await MainActor.run {
                self.appsBusy = false
                self.appsLoaded = true
                self.installedApps = list ?? []
                if list == nil { self.stuck(.apps, "The app list could not be read.", cause: device.isAndroid ? .adb : .locked, loading: true) { self.loadApps() } }
            }
        }
    }

    func installApp(_ file: URL) {
        guard let device, let tools, !appsBusy else { return }
        appsBusy = true
        clearSetback(.apps)
        appsMessageIsError = false
        appsMessage = "Installing \(file.lastPathComponent)…"
        Task.detached {
            let problem = AppManager.install(file, device: device, tools: tools) { p in
                Task { @MainActor in self.appsMessage = "Installing \(file.lastPathComponent)… \(p)%" }
            }
            let list = AppManager.list(device: device, tools: tools)
            await MainActor.run {
                self.appsBusy = false
                if let list { self.installedApps = list }
                if let problem { self.appsMessage = ""; self.stuck(.apps, problem) { self.installApp(file) }; return }
                self.appsMessage = "Installed \(file.deletingPathExtension().lastPathComponent)."
            }
        }
    }

    func removeApp(_ app: InstalledApp) {
        guard let device, let tools, !appsBusy else { return }
        appsBusy = true
        clearSetback(.apps)
        appsMessageIsError = false
        appsMessage = "Removing \(app.name)…"
        Task.detached {
            let problem = AppManager.uninstall(app.id, device: device, tools: tools)
            await MainActor.run {
                self.appsBusy = false
                if problem == nil { self.installedApps.removeAll { $0.id == app.id } }
                if let problem { self.appsMessage = ""; self.stuck(.apps, problem) { self.removeApp(app) }; return }
                self.appsMessage = "Removed \(app.name) and its data."
            }
        }
    }

    // MARK: Music and ringtones

    func loadMusic() {
        guard let device, let tools, !device.isAndroid, !musicBusy else { return }
        musicBusy = true
        clearSetback(.music, loading: true)
        musicMessage = "Reading the music library…"
        Task.detached {
            let (list, problem) = MusicLibrary.load(device: device, tools: tools)
            await MainActor.run {
                self.musicBusy = false
                self.musicLoaded = true
                self.songs = list
                self.musicMessage = ""
                if let problem { self.stuck(.music, problem, loading: true) { self.loadMusic() } }
            }
        }
    }

    /// The Android phone plugged in alongside the iPhone, if there is one.
    var androidPeer: Device? { devices.first { $0.isAndroid && !$0.unauthorized && $0.udid != device?.udid } }

    func copyMusic(_ chosen: [Song], to folder: URL? = nil, toAndroid phone: Device? = nil) {
        guard let device, let tools, !musicBusy, !chosen.isEmpty, folder != nil || phone != nil else { return }
        let job = ExportJob()
        musicJob = job
        musicBusy = true
        clearSetback(.music)
        let peerName = phone.map { deviceNames[$0.udid] ?? "the Android phone" } ?? ""
        Task.detached {
            let report: (Int, Int, String) -> Void = { n, total, title in
                Task { @MainActor in self.musicMessage = "\(phone == nil ? "Copying" : "Sending") \(n + 1) of \(total): \(title)" }
            }
            var outcome = MusicLibrary.Outcome()
            if let phone { outcome = MusicLibrary.send(chosen, from: device, toAndroid: phone, tools: tools, job: job, progress: report) }
            else if let folder { outcome = MusicLibrary.copy(chosen, to: folder, device: device, tools: tools, job: job, progress: report) }
            let o = outcome
            await MainActor.run {
                self.musicBusy = false
                self.musicJob = nil
                var parts = ["\(phone == nil ? "Copied" : "Sent") \(Fmt.count(o.copied))"]
                if o.skipped > 0 { parts.append("\(Fmt.count(o.skipped)) already there") }
                if !o.failed.isEmpty { parts.append("\(Fmt.count(o.failed.count)) couldn't be copied (protected by Apple Music, or only in the cloud)") }
                self.musicMessage = (o.cancelled ? "Stopped. " : "") + parts.joined(separator: ", ") + (phone == nil ? "." : " to \(peerName).")
                if o.cancelled { self.carryOn[.music] = { self.copyMusic(chosen, to: folder, toAndroid: phone) } }   // what arrived is skipped
                if let folder, o.copied > 0 { NSWorkspace.shared.open(folder) }
                // Protected and cloud songs can never be copied; anything else that failed is worth another go.
                let missed = Set(o.failed), again = o.cancelled ? [] : chosen.filter { $0.canCopy && missed.contains($0.title) }
                if !again.isEmpty {
                    self.stuck(.music, "\(Fmt.count(again.count)) song\(again.count == 1 ? "" : "s") didn't come across.") { self.copyMusic(again, to: folder, toAndroid: phone) }
                }
            }
        }
    }

    func stopMusic() { musicJob?.cancel() }

    func makeRingtone(from source: URL, start: Double, length: Double, to dest: URL, sendTo phone: Device?) {
        guard let tools else { return }
        musicBusy = true
        clearSetback(.music)
        musicMessage = "Making the ringtone…"
        Task {
            let problem = await RingtoneMaker.make(from: source, start: start, length: length, to: dest)
            if let problem {
                musicBusy = false; musicMessage = ""
                stuck(.music, problem, cause: .saving, needsDevice: false) { self.makeRingtone(from: source, start: start, length: length, to: dest, sendTo: phone) }
                return
            }
            var note = "Ringtone saved as “\(dest.lastPathComponent)”."
            if let phone {
                let sent: Bool = await Task.detached {
                    var existing = Set(Android.list(Android.storageRoot + "/Ringtones", device: phone, tools: tools).map(\.name))
                    guard Android.mkdirs(Android.storageRoot + "/Ringtones", device: phone, tools: tools),
                          Android.push(dest, intoDir: Android.storageRoot + "/Ringtones", existing: &existing, device: phone, tools: tools) else { return false }
                    Android.scan([Android.storageRoot + "/Ringtones/" + dest.lastPathComponent], device: phone, tools: tools)
                    return true
                }.value
                note += sent ? " It's on the Android phone too: pick it in Settings › Sound › Ringtone." : " It couldn't be sent to the Android phone."
            } else {
                note += " To put it on the \(deviceKind), drag it onto the \(deviceKind) in Finder's sidebar (General tab), then pick it in Settings › Sounds & Haptics."
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            }
            musicBusy = false
            musicMessage = note
        }
    }

    // MARK: Sending a group straight to an Android phone

    /// Copies the items from the iPhone into a temporary folder, sends them to the Android phone's DCIM/PortHop/<group>,
    /// and lets its Gallery know. Items already on the phone (same name and size) are skipped.
    func startAndroidHop(_ assets: [PhotoAsset], to phone: Device, albumName: String, options override: ExportOptions) {
        guard let device, let tools, !assets.isEmpty, !isExporting else { return }
        let job = ExportJob()
        self.job = job
        isExporting = true
        isStopping = false
        var p = ExportProgress()
        p.total = assets.count
        progress = p
        var opts = override
        opts.albumName = albumName
        opts.deviceName = deviceName
        opts.saveReport = false
        opts.skipExisting = false
        let folderName = Pattern.safe(albumName).isEmpty ? "From iPhone" : Pattern.safe(albumName)
        let remoteRoot = Android.storageRoot + "/DCIM/PortHop/" + folderName
        let phoneName = deviceNames[phone.udid] ?? "Android phone"
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("PortHop-hop-" + UUID().uuidString, isDirectory: true)
        var lastEmit = Date.distantPast
        Task.detached {
            defer { try? FileManager.default.removeItem(at: staging) }
            var result = Exporter.run(assets: assets, destination: staging, options: opts, device: device, tools: tools, job: job) { p in
                let now = Date()
                if now.timeIntervalSince(lastEmit) < 0.15 && p.processed < p.total { return }
                lastEmit = now
                Task { @MainActor in if self.isExporting { self.progress = p } }
            }
            // Then send each file, keeping the folder layout the copy options made.
            let sent = Android.sendFolder(staging, to: remoteRoot, phone: phone, tools: tools, job: job) { done, total in
                Task { @MainActor in var q = self.progress; q.total = total; q.copied = done; q.skipped = 0; q.failed = 0; q.inFlight = 1; self.progress = q }
            }
            if job.isCancelled { result.cancelled = true }
            result.sentTo = "\(phoneName) › DCIM/PortHop/\(folderName)"
            result.sentCount = sent.sent
            result.sentAlready = sent.already
            result.sendFailures = sent.failed
            result.options = opts
            result.assets = assets
            result.deviceID = device.udid
            result.androidTarget = phone
            let final = result
            await MainActor.run {
                self.isExporting = false
                self.isStopping = false
                self.job = nil
                self.summary = final
                if final.isClean && final.sendFailures.isEmpty { NSSound(named: "Glass")?.play() }
            }
        }
    }

    // MARK: Removing copied items from the phone

    /// Removes from the Android phone the files of the folders just copied whose copies are confirmed (same size).
    func removeCopiedFromAndroid() {
        guard let device, let tools, device.isAndroid, !cleanupBusy, !androidCopied.isEmpty else { return }
        cleanupBusy = true
        clearSetback(.files)
        let pairs = androidCopied
        Task.detached {
            let there = pairs.contains { !Android.filesBelow($0.remote, device: device, tools: tools).isEmpty }
            let confirmed = Cleanup.androidConfirmed(pairs, device: device, tools: tools)
            let gone = Android.delete(confirmed.map(\.path), device: device, tools: tools)
            await MainActor.run {
                self.cleanupBusy = false
                let left = confirmed.count - gone.count
                if !there {
                    self.stuck(.files, "The phone didn't answer, so nothing was removed.", cause: .adb) { self.androidCopied = pairs; self.removeCopiedFromAndroid() }
                } else if confirmed.isEmpty {
                    self.androidCopied = []
                    self.afcMessage = "Nothing was removed: no copy on this Mac matches the phone's files. Copy the folder again, then remove."
                    self.afcMessageIsError = true
                } else if left > 0 {
                    self.stuck(.files, "Removed \(Fmt.count(gone.count)) of \(Fmt.count(confirmed.count)) files. The phone kept the rest.") { self.androidCopied = pairs; self.removeCopiedFromAndroid() }
                } else {
                    self.androidCopied = []
                    self.afcMessage = "Removed \(Fmt.count(gone.count)) file\(gone.count == 1 ? "" : "s") from the phone (only ones whose copy matched)."
                    self.afcMessageIsError = false
                }
                self.connect(silent: true)
            }
        }
    }

    // MARK: Wi-Fi backups

    func readPhoneWiFiSync() {
        guard let device, let tools, !device.isAndroid else { phoneWiFiSync = nil; return }
        Task.detached {
            let on = WiFiSync.state(device: device, tools: tools)
            await MainActor.run { self.phoneWiFiSync = on }
        }
    }

    /// Turns Wi-Fi backups on or off: the iPhone's own setting (while it is on USB) and PortHop's daily check.
    func setWiFiBackups(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "wifiBackup")
        if let device, let tools, !device.isAndroid {
            Task.detached {
                let state = WiFiSync.state(device: device, tools: tools, set: on ? true : nil)
                await MainActor.run { self.phoneWiFiSync = state }
            }
        }
        startWiFiBackupWatch()
    }

    /// Every ten minutes, while the setting is on: an iPhone that was backed up here before, now on the same Wi-Fi and not on
    /// USB, gets its daily backup over Wi-Fi. The screen keeps showing whatever it showed.
    func startWiFiBackupWatch() {
        wifiTimer?.invalidate()
        wifiTimer = nil
        guard UserDefaults.standard.bool(forKey: "wifiBackup"), !uiTestBuild else { return }
        wifiTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkWiFiBackups() }
        }
    }

    func checkWiFiBackups() {
        guard let tools, tools.backup != nil, !backupRunning, !isExporting, !afcBusy else { return }
        let folder = backupFolder
        let usb = Set(devices.filter { !$0.isNetwork }.map(\.udid))
        let tried = wifiTried
        Task.detached {
            let online = (Shell.run(tools.ideviceId, ["-n"], timeout: 10)?.output ?? "").split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.contains(" ") }
            let known = Backup.existing(in: folder).filter { !$0.isSnapshot }
            for udid in online where !usb.contains(udid) {
                let last = known.filter { $0.path.lastPathComponent == udid }.compactMap(\.date).max()
                guard let last, Date().timeIntervalSince(last) > 20 * 3600 else { continue }
                if let t = tried[udid], Date().timeIntervalSince(t) < 6 * 3600 { continue }
                await MainActor.run {
                    self.wifiTried[udid] = Date()
                    self.startBackup(automatic: true, target: Device(udid: udid, isNetwork: true))
                }
                return
            }
        }
    }

    // MARK: Updates

    func installUpdate() {
        guard let r = update, updateStatus.isEmpty else { return }
        guard !isExporting, !backupRunning, !afcBusy, !musicBusy, !appsBusy else {
            inform("Finish what's running first", "PortHop restarts to install the update. Wait for the current copy or backup to finish, or stop it, then try again.")
            return
        }
        updateStatus = "Starting…"
        Task {
            let problem = await Updates.install(r) { self.updateStatus = $0 }
            updateStatus = ""
            if let problem, askAgain("The update wasn't installed", problem + " Nothing was changed.") { installUpdate() }
        }
    }
}
