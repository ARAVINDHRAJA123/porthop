import Foundation
import AppKit

/// PortHop Pro (the licence), the Vault and the Android tune-up, as the app drives them.
extension DeviceManager {
    // MARK: Pro

    var isPro: Bool { licence.isPro }

    func refreshLicence() { licence = Licence.current() }

    /// Checks and keeps a licence key. Returns what went wrong, or nil when Pro is now on.
    func enterLicence(_ key: String) -> String? {
        let c = Licence.check(key, publicKey: Licence.publicKey(), buildDate: Licence.buildDate())
        guard c.isPro else { lastError = Licence.describe(c); return Licence.describe(c) }
        guard Licence.save(key) else { return "The key could not be saved in Application Support." }
        refreshLicence()
        return nil
    }

    func removeLicence() { Licence.remove(); refreshLicence() }

    /// App version, macOS, the phone's model and system and the last problem: nothing personal (no names, serial
    /// numbers or phone identifiers), for pasting into a support message.
    var diagnostics: String {
        let info = Bundle.main.infoDictionary ?? [:]
        var arch = "Apple Silicon"
        #if arch(x86_64)
        arch = "Intel"
        #endif
        var lines = ["PortHop \(info["CFBundleShortVersionString"] as? String ?? "?") (build \(info["CFBundleVersion"] as? String ?? "?")), Mac, \(arch)",
                     "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                     "Edition: \(isPro ? "Pro" : "Free")"]
        if let device {
            lines.append("Device: \(device.isAndroid ? "Android" : "iPhone or iPad"), \(details.modelName) \(details.productType), \(device.isAndroid ? "Android" : "iOS") \(details.iosVersion)\(device.isNetwork ? ", over Wi-Fi" : "")")
        } else { lines.append("Device: none connected (\(phaseDescription))") }
        lines.append("Device tools: \(tools == nil ? "not found" : "found")\(tools?.adb == nil ? ", no adb" : ", adb")")
        lines.append("Last problem: \(lastError.isEmpty ? "none" : lastError)")
        return lines.joined(separator: "\n")
    }

    private var phaseDescription: String {
        switch phase {
        case .ready: return "ready"
        default: return String(describing: phase).components(separatedBy: "(").first ?? "waiting"
        }
    }

    func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnostics, forType: .string)
    }

    // MARK: Vault

    var vaultRoot: URL? { vaultPlace.map { Vault.root(for: $0) } }

    /// The drive or folder holding the vault is connected (an unplugged drive's folder doesn't exist).
    var vaultReachable: Bool {
        guard let p = vaultPlace else { return false }
        return FileManager.default.fileExists(atPath: p.path)
    }

    func setVaultPlace(_ url: URL) {
        vaultPlace = url
        UserDefaults.standard.set(url.path, forKey: "vaultPlace")
        vaultSnapshot = nil; vaultDevice = nil; vaultEntries = []
        refreshVault()
    }

    /// Re-reads the vault's snapshots, and the items for the chosen phone and snapshot.
    func refreshVault() {
        guard let root = vaultRoot, vaultReachable else { vaultStatus = Vault.Status(); vaultEntries = []; return }
        let wantDevice = vaultDevice ?? device?.udid, snapshot = vaultSnapshot
        Task.detached(priority: .userInitiated) {
            let st = Vault.status(root: root)
            let dev = wantDevice.flatMap { d in st.devices[d] != nil ? d : nil } ?? st.snapshots.first?.device
            let entries = dev.map { Vault.entries(root: root, device: $0, snapshot: snapshot) } ?? []
            await MainActor.run {
                self.vaultStatus = st
                if self.vaultDevice == nil { self.vaultDevice = dev }
                self.vaultEntries = entries
            }
        }
    }

    var vaultAutoDevices: [String] { UserDefaults.standard.stringArray(forKey: "vaultAuto") ?? [] }

    func vaultAuto(for udid: String) -> Bool { vaultAutoDevices.contains(udid) }

    func setVaultAuto(_ udid: String, _ on: Bool) {
        var list = vaultAutoDevices.filter { $0 != udid }
        if on { list.append(udid); Notify.requestPermission() }
        UserDefaults.standard.set(list, forKey: "vaultAuto")
        objectWillChange.send()
    }

    /// Once per plug-in, for a phone set to back up into the vault by itself. True when it started.
    @discardableResult
    func runAutoVaultIfDue() -> Bool {
        guard let d = device, isPro, vaultAuto(for: d.udid), vaultAutoRanFor != d.udid, vaultReachable, !vaultBusy, !isExporting,
              !uiTestBuild || testEnv("AUTO_VAULT") != nil else { return false }
        vaultAutoRanFor = d.udid
        startVaultBackup(automatic: true)
        return vaultBusy
    }

    func startVaultBackup(automatic: Bool = false) {
        guard isPro else { vaultMessage = "The Vault is part of PortHop Pro."; vaultMessageIsError = true; return }
        guard let device, let tools, let root = vaultRoot, vaultReachable, !vaultBusy, !isExporting else {
            if !vaultReachable { vaultMessage = ""; stuck(.vault, "The drive that holds the vault isn't connected.", cause: .drive, needsDevice: false) { self.startVaultBackup() } }
            return
        }
        // Without its photo library an iPhone would look empty, and every item in the vault would be marked deleted.
        guard device.isAndroid || !smartAlbums.isEmpty else {
            vaultMessage = ""
            stuck(.vault, "\(deviceName)'s photo library couldn't be read, so the vault can't back it up.", cause: .locked, label: "Read the Photos Again", needsDevice: false) { self.connect(silent: false) }
            return
        }
        let job = ExportJob()
        vaultJob = job
        vaultBusy = true
        clearSetback(.vault)
        vaultMessageIsError = false
        vaultMessage = "Reading what's on \(deviceName)…"
        vaultProgress = Vault.Progress()
        let name = deviceName
        let catalog = Catalog(smart: smartAlbums, user: userAlbums, people: peopleAlbums)
        var options = Vault.Options()
        options.convertHEICInBrowse = UserDefaults.standard.bool(forKey: "vaultBrowseJPEG")
        Task.detached(priority: .userInitiated) {
            let items: [Vault.Item] = device.isAndroid
                ? Vault.items(android: Android.shell(Vault.androidQuery, device: device, tools: tools, timeout: 180) ?? "")
                : Vault.items(iPhone: catalog)
            var last = Date.distantPast
            let s = Vault.backup(items: items, device: device, name: name, root: root, tools: tools, options: options, job: job) { p in
                guard Date().timeIntervalSince(last) > 0.25 || p.done == p.total else { return }
                last = Date()
                Task { @MainActor in self.vaultProgress = p; self.vaultMessage = "Copying \(p.done) of \(p.total)…" }
            }
            await MainActor.run {
                self.vaultBusy = false
                self.vaultJob = nil
                if let fatal = s.fatal { self.vaultMessage = ""; self.stuck(.vault, fatal) { self.startVaultBackup() } }
                else if s.cancelled { self.vaultMessage = "Stopped. What was copied is kept; the next backup carries on." }
                else {
                    self.vaultMessage = "\(name): \(s.line)" + (s.cloudOnly > 0 ? " · \(s.cloudOnly) only in iCloud" : "")
                        + (s.deletedOnPhone > 0 ? " · \(s.deletedOnPhone) deleted on the phone, kept here" : "")
                    self.vaultMessageIsError = !s.errors.isEmpty
                    if !s.errors.isEmpty {
                        self.stuck(.vault, "\(Fmt.count(s.errors.count)) item\(s.errors.count == 1 ? "" : "s") didn't get into the vault. \(s.errors[0])", label: "Back Those Up Again") { self.startVaultBackup() }
                    }
                    Notify.post("Vault: \(name)", s.line)
                }
                self.vaultSnapshot = nil
                self.refreshVault()
                if automatic { self.runAutoBackupIfDue() }
            }
        }
    }

    func stopVault() { vaultJob?.cancel(); vaultMessage = "Stopping…" }

    func verifyVault() {
        guard let root = vaultRoot, vaultReachable, !vaultBusy else { return }
        vaultBusy = true
        clearSetback(.vault)
        vaultMessageIsError = false
        vaultMessage = "Checking the vault…"
        Task.detached(priority: .userInitiated) {
            let v = Vault.verify(root: root) { done, total in Task { @MainActor in self.vaultMessage = "Checking \(done) of \(total) files…" } }
            await MainActor.run {
                self.vaultBusy = false
                let bad = v.damaged.count + v.missing.count
                self.vaultMessage = bad == 0 ? "Checked \(Fmt.count(v.checked)) files: all intact."
                    : "\(bad) of \(Fmt.count(v.checked)) files checked are damaged or missing: \((v.damaged + v.missing).prefix(3).joined(separator: ", "))"
                self.vaultMessageIsError = false
                if bad > 0 { self.stuck(.vault, self.vaultMessage, cause: .vaultDamage, label: "Check Again", needsDevice: false) { self.verifyVault() }; self.vaultMessage = "" }
            }
        }
    }

    func exportVault(_ entries: [Vault.Entry], to dest: URL, removeLocation: Bool) {
        guard let root = vaultRoot, !vaultBusy, !entries.isEmpty else { return }
        let job = ExportJob()
        vaultJob = job
        vaultBusy = true
        clearSetback(.vault)
        vaultMessageIsError = false
        vaultMessage = "Copying out of the vault…"
        Task.detached(priority: .userInitiated) {
            let r = Vault.export(entries, root: root, to: dest, removeLocation: removeLocation, job: job) { done, total in
                Task { @MainActor in self.vaultMessage = "Copying \(done) of \(total) out of the vault…" }
            }
            await MainActor.run {
                self.vaultBusy = false
                self.vaultJob = nil
                self.vaultMessage = "Copied \(r.copied) (\(Fmt.bytes(r.bytes))), \(r.skipped) already there" + (r.failed > 0 ? ", \(r.failed) couldn't be copied" : "") + "."
                self.vaultMessageIsError = r.failed > 0
                if r.failed > 0 {
                    self.stuck(.vault, "\(Fmt.count(r.failed)) couldn't be copied out of the vault.", cause: .saving, needsDevice: false) { self.exportVault(entries, to: dest, removeLocation: removeLocation) }
                }
                if r.copied > 0 { NSWorkspace.shared.open(dest) }
            }
        }
    }

    // MARK: Tune-up

    func loadTuneUp(keep: String = "") {
        guard let device, let tools, device.isAndroid, !tuneBusy else { return }
        tuneBusy = true
        clearSetback(.tune, loading: true)
        tuneMessage = "Reading the phone…"
        tuneMessageIsError = false
        Task.detached(priority: .userInitiated) {
            let st = TuneUp.readState(device, tools: tools)
            let profile = st.flatMap { TuneUp.profile(for: $0, in: TuneUp.profiles()) }
            let outstanding = TuneUp.outstanding(serial: device.udid, in: TuneUp.journalsFolder)
            let journal = TuneUp.journals(serial: device.udid, in: TuneUp.journalsFolder).first
            await MainActor.run {
                self.tuneBusy = false
                self.tuneState = st
                self.tuneProfile = profile
                self.tuneCandidates = profile.flatMap { p in st.map { TuneUp.candidates(p, state: $0) } } ?? []
                self.tuneOutstanding = outstanding
                if self.tuneJournal == nil { self.tuneJournal = journal; self.tuneBefore = journal?.before; self.tuneAfter = journal?.after }
                if keep.isEmpty { self.tuneMessage = "" } else { self.tuneMessage = keep }
                if st == nil { self.stuck(.tune, "The phone didn't answer.", cause: .adb, loading: true) { self.loadTuneUp() } }
            }
        }
    }

    func measureTuneUp(after: Bool) {
        guard let device, let tools, let st = tuneState, !tuneBusy else { return }
        tuneBusy = true
        clearSetback(.tune)
        tuneMessageIsError = false
        tuneMessage = "Measuring: PortHop scrolls the home screen and Settings for about a minute. Don't touch the phone."
        Task.detached(priority: .userInitiated) {
            let (m, problem) = TuneUp.measure(device, tools: tools, state: st)
            await MainActor.run {
                self.tuneBusy = false
                if let problem { self.tuneMessage = ""; self.stuck(.tune, problem, cause: .tapping) { self.measureTuneUp(after: after) }; return }
                if after {
                    self.tuneAfter = m
                    if let j = self.tuneJournal, let m { self.tuneJournal = TuneUp.saveAfter(m, to: j, in: TuneUp.journalsFolder) }
                } else { self.tuneBefore = m; self.tuneAfter = nil; self.tuneJournal = nil }
                self.tuneMessage = "Measured."
            }
        }
    }

    func applyTuneUp(_ choices: [TuneUp.Choice]) {
        guard isPro, let device, let tools, let st = tuneState, let profile = tuneProfile, !tuneBusy, !choices.isEmpty else { return }
        tuneBusy = true
        clearSetback(.tune)
        tuneMessageIsError = false
        let before = tuneBefore
        Task.detached(priority: .userInitiated) {
            let (j, problem) = TuneUp.apply(choices, profile: profile, device: device, tools: tools, state: st, before: before, in: TuneUp.journalsFolder) { text in
                Task { @MainActor in self.tuneMessage = text }
            }
            await MainActor.run {
                self.tuneBusy = false
                if let problem { self.tuneMessage = ""; self.stuck(.tune, problem) { self.applyTuneUp(choices) }; return }
                self.tuneJournal = j
                let done = j?.entries.filter { $0.state == "applied" }.count ?? 0, failed = j?.entries.filter { $0.state == "failed" }.count ?? 0
                self.tuneMessage = "Made \(done) change\(done == 1 ? "" : "s")" + (failed > 0 ? "; \(failed) the phone refused" : "") + ". Measure again to see the difference."
                self.tuneMessageIsError = failed > 0
                self.loadTuneUp(keep: self.tuneMessage)
            }
        }
    }

    func undoTuneUp() {
        guard let device, let tools, !tuneBusy else { return }
        tuneBusy = true
        clearSetback(.tune)
        tuneMessageIsError = false
        Task.detached(priority: .userInitiated) {
            let r = TuneUp.undoAll(serial: device.udid, device: device, tools: tools, in: TuneUp.journalsFolder) { text in
                Task { @MainActor in self.tuneMessage = text }
            }
            await MainActor.run {
                self.tuneBusy = false
                let undone = r.failed.isEmpty ? "Undid \(r.reverted) change\(r.reverted == 1 ? "" : "s"): the phone is as it was."
                    : "Undid \(r.reverted); these didn't switch back: \(r.failed.joined(separator: ", "))."
                self.tuneJournal = nil; self.tuneAfter = nil
                self.loadTuneUp(keep: r.failed.isEmpty ? undone : "")
                if !r.failed.isEmpty { self.stuck(.tune, undone, cause: .adb, label: "Undo the Rest") { self.undoTuneUp() } }
            }
        }
    }
}
