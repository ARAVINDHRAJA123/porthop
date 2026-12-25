import SwiftUI
import AppKit

// Android set-up and Wi-Fi pairing, restart and sleep, backups and restores.

extension DeviceManager {
    // MARK: Android setup


    /// Pairs (when a code is given) and connects an Android phone over Wi-Fi; it then shows up like a plugged-in one.
    func connectAndroidWireless(pair: String, code: String, address: String, done: @escaping (Bool) -> Void) {
        guard let tools, !wirelessBusy else { return }
        wirelessBusy = true
        clearSetback(.wireless)
        wirelessMessage = code.isEmpty ? "Connecting…" : "Pairing…"
        Task.detached {
            let problem = Android.wireless(pair: pair, code: code, connect: address, tools: tools)
            await MainActor.run {
                self.wirelessBusy = false
                let typing = problem?.hasPrefix("Enter ") == true
                self.wirelessMessage = problem == nil ? "Connected." : (typing ? problem ?? "" : "")
                if let problem, !typing { self.setbacks[.wireless] = Setback(trouble: Trouble(.wireless, why: problem, phone: "phone"), label: "", device: nil, retry: nil) }
                if problem == nil { self.connect(silent: true) }
                done(problem == nil)
            }
        }
    }


    /// Downloads Google's Android tool on request (it may not be shipped inside other apps).
    func setUpAndroid() {
        guard !androidSettingUp else { return }
        androidSettingUp = true
        clearSetback(.androidSetup)
        androidSetupMessage = "Downloading from Google…"
        Task {
            let problem = await Android.setUp()
            androidSettingUp = false
            if let problem { androidSetupMessage = ""; stuck(.androidSetup, problem, cause: .internet, needsDevice: false) { self.setUpAndroid() }; return }
            androidSetupMessage = "Android support is ready. Turn on USB debugging on the phone and plug it in."
            tools = Tools.locate(); connect(silent: true)
        }
    }

    // MARK: Power

    var isRestarting: Bool { restartingSince.map { Date().timeIntervalSince($0) < 600 } ?? false }

    /// Keeps the Mac from sleeping while a copy, backup or restore runs.
    func updateAwake() {
        let busy = isExporting || afcBusy || backupRunning || vaultBusy || cleanupBusy || musicJob != nil
        if !isExporting && !backupRunning { DockProgress.show(nil) }
        if busy, awakeToken == nil {
            awakeToken = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Copying between this Mac and a device")
        } else if !busy, let token = awakeToken {
            ProcessInfo.processInfo.endActivity(token)
            awakeToken = nil
        }
    }


    func power(_ action: String) {
        guard let device, let tools, !isExporting, !afcBusy, !backupRunning else { return }
        clearSetback(.power)
        powerMessage = action == "restart" ? "Asking the \(deviceKind) to restart…" : "Putting the \(deviceKind) to sleep…"
        let kind = deviceKind
        Task.detached {
            let ok = device.isAndroid ? Android.power(action, device: device, tools: tools) : AFC.power(action, device: device, tools: tools)
            await MainActor.run {
                if ok && action == "restart" { self.restartingSince = Date() }
                self.powerMessage = ok ? (action == "restart" ? "The \(kind) is restarting. It will reappear here when it is back." : "The \(kind) is asleep.")
                                       : ""
                if !ok { self.stuck(.power, "The \(kind) did not \(action == "restart" ? "restart" : "go to sleep").", cause: device.isAndroid ? .adb : .locked) { self.power(action) } }
            }
        }
    }

    // MARK: Backups

    func refreshBackups() {
        let folder = backupFolder
        Task.detached(priority: .utility) {
            let list = Backup.existing(in: folder)
            let known = await MainActor.run { () -> [String: Int64] in
                if self.backupFolder == folder { self.backups = list }
                return self.backupSizes
            }
            // Earlier versions share their files with the newest one, so their size would say little.
            for b in list where !b.isSnapshot && known[b.sizeKey] == nil {
                let size = Backup.size(of: b.path)
                await MainActor.run { self.backupSizes[b.sizeKey] = size }
            }
        }
    }

    /// Backs up the connected iPhone, or `target` (an iPhone reached over Wi-Fi in the background).
    func startBackup(automatic: Bool = false, target: Device? = nil) {
        guard let device = target ?? device, let tools, !device.isAndroid, !backupRunning, !isExporting, !afcBusy else { return }
        let keepVersions = UserDefaults.standard.object(forKey: "keepSnapshots") as? Bool ?? true
        let job = ExportJob()
        backupJob = job
        backupRunning = true
        backupStopping = false
        backupWaiting = false
        backupPercent = nil
        backupSavedBytes = 0
        backupSpeed = 0
        Notify.requestPermission()
        backupPhase = "Getting ready… if the \(deviceKind) asks for its passcode, type it on the \(deviceKind)."
        backupStarted = Date()
        backupMessage = ""
        clearSetback(.backup)
        let folder = backupFolder
        var last = Date.distantPast
        sampleBackupSpeed(folder: folder)
        Task.detached {
            if keepVersions { Backup.snapshot(udid: device.udid, in: folder) }
            let problem = Backup.run(device: device, tools: tools, folder: folder, job: job, waiting: { w in
                Task { @MainActor in self.backupWaiting = w }
            }) { percent, phase in
                let now = Date()
                if now.timeIntervalSince(last) < 0.25 && percent != nil { return }
                last = now
                Task { @MainActor in
                    guard self.backupRunning else { return }
                    if let percent { self.backupPercent = percent }
                    self.backupPhase = phase
                }
            }
            await MainActor.run {
                self.backupRunning = false
                self.backupStopping = false
                self.backupWaiting = false
                self.backupJob = nil
                self.backupFailed = problem != nil
                self.backupMessage = problem ?? "Backup complete."
                if let problem, !job.isCancelled {
                    self.backupMessage = ""
                    let partWay = [.unplugged, .locked].contains(Trouble.cause(of: problem, android: false))
                    self.stuck(.backup, problem, label: partWay ? "Carry On Backing Up" : "Try Again") { self.startBackup() }
                }
                if problem == nil { NSSound(named: "Glass")?.play() }
                let who = target.map { self.deviceNames[$0.udid] ?? "Your iPhone" } ?? self.deviceName
                if !automatic && !job.isCancelled { self.finished(problem == nil ? "Backup complete" : "The backup didn't finish", problem ?? "\(who) is backed up.") }
                if automatic { Notify.post(problem == nil ? (target == nil ? "Backup complete" : "Backed up over Wi-Fi") : "The automatic backup didn't finish", problem ?? "\(who) is backed up.") }
                self.refreshBackups()
                if problem == nil { self.checkBackup(folder.appendingPathComponent(device.udid)) }
            }
        }
    }

    /// How much has been saved and how fast, from the backup disk's free space (cheap, and right for a backup that only adds).
    private func sampleBackupSpeed(folder: URL) {
        let start = VolumeInfo.freeSpace(at: folder) ?? 0
        Task { @MainActor in
            var previous = (Date(), start)
            while self.backupRunning {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard self.backupRunning, let free = VolumeInfo.freeSpace(at: folder) else { continue }
                let now = Date()
                self.backupSavedBytes = max(0, start - free)
                let rate = Double(previous.1 - free) / max(0.5, now.timeIntervalSince(previous.0))
                self.backupSpeed = self.backupWaiting ? 0 : max(0, self.backupSpeed == 0 ? rate : self.backupSpeed * 0.6 + rate * 0.4)
                previous = (now, free)
            }
        }
    }

    /// Reads whether backups carry passwords, and how fast the cable is.
    func refreshBackupPreflight() {
        guard let device, let tools, !device.isAndroid else { backupPreflight = nil; return }
        Task.detached(priority: .utility) {
            let p = BackupHealth.preflight(device: device, tools: tools)
            await MainActor.run { if self.device == device { self.backupPreflight = p } }
        }
    }

    /// Checks a backup: finished, nothing missing, and what's inside. Uses the password typed this session, if any.
    func checkBackup(_ folder: URL, password: String? = nil) {
        guard !backupChecking else { return }
        backupChecking = true
        backupReportFolder = folder
        if let password, !password.isEmpty { dataPassword = password }
        let pw = password ?? dataPassword
        Task.detached(priority: .userInitiated) {
            let r = BackupHealth.inspect(folder, password: pw)
            await MainActor.run {
                self.backupChecking = false
                if self.backupReportFolder == folder { self.backupReport = r }
            }
        }
    }

    /// Turns password protection of backups on or off. The device asks for its passcode on its own screen.
    func setBackupEncryption(_ on: Bool, password: String, done: @escaping (String?) -> Void) {
        guard let device, let tools, !encryptBusy, !backupRunning else { return }
        let job = ExportJob()
        encryptJob = job
        encryptBusy = true
        encryptStatus = "Waiting for the \(deviceKind)… type its passcode on the \(deviceKind) when it asks."
        Task.detached {
            let problem = BackupHealth.setEncryption(on, password: password, device: device, tools: tools, job: job) { s in
                Task { @MainActor in self.encryptStatus = s }
            }
            await MainActor.run {
                self.encryptBusy = false
                self.encryptJob = nil
                self.encryptStatus = ""
                if problem == nil { self.dataPassword = on ? password : nil }
                self.refreshBackupPreflight()
                done(problem)
            }
        }
    }

    func cancelEncryption() { encryptJob?.cancel() }


    /// Replaces the connected device's settings and app data with a backup. Only called after the user confirms.
    func startRestore(_ entry: BackupEntry, password: String?) {
        guard let device, let tools, !device.isAndroid, !backupRunning, !isExporting, !afcBusy else { return }
        let job = ExportJob()
        backupJob = job
        backupRunning = true
        restoring = true
        backupStopping = false
        backupPercent = nil
        backupPhase = "Starting the restore… enter the passcode on the \(deviceKind) if it asks."
        backupStarted = Date()
        backupMessage = ""
        clearSetback(.backup)
        let kind = deviceKind
        var last = Date.distantPast
        Task.detached {
            let problem = Backup.restore(entry, to: device, tools: tools, password: password, job: job) { percent, phase in
                let now = Date()
                if now.timeIntervalSince(last) < 0.25 { return }
                last = now
                Task { @MainActor in
                    guard self.backupRunning else { return }
                    if let percent { self.backupPercent = percent }
                    self.backupPhase = phase
                }
            }
            await MainActor.run {
                self.backupRunning = false
                self.restoring = false
                self.backupStopping = false
                self.backupJob = nil
                self.backupFailed = problem != nil
                if problem == nil { self.restartingSince = Date() }
                if let problem { self.stuck(.backup, problem, label: "Restore Again…") { self.restoreAgain = entry } }
                self.backupMessage = problem != nil ? "" : "Restore complete. The \(kind) is restarting and will reappear here when it is back."
                if problem == nil { NSSound(named: "Glass")?.play() }
                if !job.isCancelled { self.finished(problem == nil ? "Restore complete" : "The restore didn't finish", problem ?? "The \(kind) is restarting.") }
            }
        }
    }

    func stopBackup() {
        backupStopping = true
        backupJob?.cancel()
    }
}
