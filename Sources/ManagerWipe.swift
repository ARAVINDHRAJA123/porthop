import Foundation

/// Safe to Wipe, as the app drives it: which phone is read, and the list kept between visits.
extension DeviceManager {
    nonisolated static let wipeCatalogue = WipeCheck.catalogue()

    func openWipeCheck() {
        refreshBackups()
    }

    /// The connected phones, each marked as the old one, the new one or neither.
    var wipeOldDevice: Device? { wipe.flatMap { w in devices.first { WipeCheck.code(for: $0.udid) == w.old.id } } }
    var wipeNewDevice: Device? { wipe?.new.flatMap { n in devices.first { WipeCheck.code(for: $0.udid) == n.id } } }
    /// Phones that could be the new one: anything connected that isn't the old phone.
    var wipeCandidates: [Device] { devices.filter { WipeCheck.code(for: $0.udid) != wipe?.old.id && WipeCheck.code(for: $0.udid) != wipe?.new?.id } }

    func readForWipe(_ device: Device, asNew: Bool) {
        guard let tools, let cat = Self.wipeCatalogue, wipeReading == nil else { return }
        wipeReading = device.udid
        clearSetback(.wipe)
        wipeMessage = ""
        // The photo library that is already open saves reading it twice.
        var library: Catalog?
        if device == self.device, !device.isAndroid, !smartAlbums.isEmpty { library = Catalog(smart: smartAlbums, user: userAlbums) }
        let vault = vaultReachable ? vaultRoot : nil, folder = backupFolder, open = library
        Task.detached(priority: .userInitiated) {
            let result = WipeCheck.read(device, tools: tools, catalogue: cat, library: open, vault: vault, backups: Backup.existing(in: folder))
            await MainActor.run {
                self.wipeReading = nil
                switch result {
                case .success(let phone):
                    if asNew { self.wipe?.new = phone } else if self.wipe != nil { self.wipe?.old = phone } else { self.wipe = WipeCheck.Check(old: phone) }
                    self.saveWipe()
                case .failure(.message(let why)): self.stuck(.wipe, why, cause: device.isAndroid ? .adb : .locked, needsDevice: false) { self.readForWipe(device, asNew: asNew) }
                }
            }
        }
    }

    func setWipeTarget(_ kind: String) { wipe?.newKind = kind; saveWipe() }

    func toggleWipe(_ item: WipeCheck.Item) {
        guard item.state != .verified else { return }
        wipe?.done[item.id] = item.state == .done ? nil : Date()
        saveWipe()
    }

    func startWipeOver() { wipe = nil; wipeMessage = ""; WipeCheck.save(nil) }

    /// A backup made after the phone was read ticks its line without reading the phone again.
    func noteBackupsForWipe(_ list: [BackupEntry]) {
        guard let old = wipe?.old, old.kind == "ios", let made = WipeCheck.backupDate(old.id, list), made > old.backup ?? .distantPast else { return }
        wipe?.old.backup = made
        saveWipe()
    }

    private func saveWipe() {
        if let wipe, !WipeCheck.save(wipe) { wipeMessage = "This list could not be saved, so it lasts only until PortHop closes." }
    }

    /// Opens the part of PortHop that helps with an item, on the old phone.
    func openForWipe(_ page: String) {
        if let old = wipeOldDevice, old != device { switchDevice(to: old.udid) }
        selection = page
    }

    func saveWipeList(to url: URL) {
        guard let wipe, let cat = Self.wipeCatalogue else { return }
        savePage(WipeCheck.html(wipe, cat), as: url) { self.wipeMessage = $0 }
    }
}
