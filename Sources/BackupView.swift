import SwiftUI
import AppKit

/// Backups: one screen that uses the whole window. The left side is the backup itself (start it, watch it, see what's in
/// it); the right side is everything around it (passwords, the cable, automatic backups, where they're kept).
struct BackupView: View {
    @ObservedObject var m: DeviceManager
    @State private var volumes: [VolumeInfo] = []
    @State private var freeBytes: Int64? = nil
    @State private var restoreTarget: BackupEntry?
    @State private var trashTarget: BackupEntry?
    @State private var showProtect = false
    @State private var checkPassword = ""
    @AppStorage("autoBackup") private var autoBackup = false
    @AppStorage("keepSnapshots") private var keepSnapshots = true
    @AppStorage("wifiBackup") private var wifiBackup = false
    @State private var confirmStopRestore = false

    private var kind: String { m.deviceKind }
    private var usedOnDevice: Int64 { max(0, m.details.totalDiskBytes - m.details.freeDiskBytes) }
    private var lowSpace: Bool { if let f = freeBytes, usedOnDevice > 0, latest == nil { return f < usedOnDevice }; return false }
    private var folderName: String { "\(kind) Backups" }
    private var latest: BackupEntry? { m.myBackup }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        mainColumn.frame(minWidth: 560, maxWidth: .infinity)
                        sideColumn.frame(width: 330)
                    }
                    VStack(alignment: .leading, spacing: 18) { mainColumn; sideColumn }
                }
            }
            .padding(.horizontal, Page.margin).padding(.top, Page.top).padding(.bottom, 24)
            .id("backups-top")
            .frame(maxWidth: 1400, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Opens at the top, even when the check below fills in after the page appears.
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { proxy.scrollTo("backups-top", anchor: .top) } }
        .onChange(of: m.backupRunning) { running in if running { withAnimation { proxy.scrollTo("backups-top", anchor: .top) } } }
        }
        .navigationTitle(m.deviceName)
        .navigationSubtitle("")
        .sheet(item: $restoreTarget) { RestoreSheet(m: m, entry: $0) }
        .onChange(of: m.restoreAgain?.id) { _ in if let e = m.restoreAgain { m.restoreAgain = nil; restoreTarget = e } }
        .sheet(isPresented: $showProtect) { ProtectSheet(m: m) }
        .onAppear {
            volumes = VolumeInfo.external(); freeBytes = VolumeInfo.freeSpace(at: m.backupFolder); m.refreshBackups(); m.refreshBackupPreflight()
        }
        .onChange(of: m.backups.map(\.id)) { _ in
            if let l = latest, m.backupReportFolder != l.path, !m.backupRunning { m.checkBackup(l.path) }
        }
        .onChange(of: m.backupFolder) { freeBytes = VolumeInfo.freeSpace(at: $0) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in volumes = VolumeInfo.external() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in volumes = VolumeInfo.external() }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            PageHeader(symbol: "clock.arrow.circlepath", color: .orange, title: "Backups",
                       subtitle: "A complete copy of \(m.deviceName) on this Mac: messages, apps and their data, settings and photos. Restore it onto this \(kind) or a new one.")
            if m.smartAlbums.isEmpty && !m.isAndroid, let w = m.catalogWarnings.first {
                LibraryTrouble(m: m, why: w)
            }
        }
    }

    // MARK: Left: the backup itself

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            heroCard
            if !m.backupRunning, latest != nil { checkCard }
            if !m.backups.isEmpty { lookInside; backupList }
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 22) {
                BackupFlow(kind: kind, running: m.backupRunning && !m.restoring, reverse: m.restoring, waiting: m.backupWaiting)
                    .frame(width: 230, height: 110)
                VStack(alignment: .leading, spacing: 6) {
                    Text(heroTitle).font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    Text(heroSubtitle).font(.callout).foregroundStyle(m.backupWaiting ? Theme.warning : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if m.backupRunning, let p = m.backupPercent, !m.backupWaiting { ProgressRing(fraction: p).frame(width: 76, height: 76) }
            }
            if m.backupRunning { runningDetails } else { SetbackCard(m: m, area: .backup); idleActions }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(alignment: .top) {
            Rectangle().fill(m.backupWaiting ? Color.orange : Theme.accent).frame(height: m.backupRunning ? 3 : 0).opacity(0.9)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.line.opacity(0.6), lineWidth: 0.5))
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: m.backupRunning)
        .animation(.easeInOut, value: m.backupWaiting)
    }

    private var heroTitle: String {
        if m.backupRunning {
            if m.backupStopping { return "Stopping…" }
            if m.backupWaiting { return "Waiting for \(m.deviceName) to reconnect" }
            return m.restoring ? "Restoring \(m.deviceName)" : "Backing up \(m.deviceName)"
        }
        if let d = latest?.date { return "Last backed up \(Self.relative(d))" }
        return "\(m.deviceName) isn't backed up to this Mac yet"
    }

    private var heroSubtitle: String {
        if m.backupRunning {
            if m.backupWaiting { return "The connection dropped. Plug it back in and unlock it: the backup carries on by itself from where it stopped." }
            return m.backupPhase
        }
        if !m.backupMessage.isEmpty { return m.backupMessage }
        return latest == nil ? "The first backup takes a while. Later ones only copy what changed. Nothing on the \(kind) is changed."
                             : "Back up again to save what changed since then. Nothing on the \(kind) is changed."
    }

    static func relative(_ d: Date) -> String {
        let cal = Calendar.current, t = DateFormatter()
        t.timeStyle = .short; t.dateStyle = .none
        if cal.isDateInToday(d) { return "today at \(t.string(from: d))" }
        if cal.isDateInYesterday(d) { return "yesterday at \(t.string(from: d))" }
        return "on " + Fmt.date.string(from: d)
    }

    private var runningDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = m.backupPercent, !m.backupWaiting { GlowProgressBar(fraction: p) }
            else { IndeterminateBar(color: m.backupWaiting ? .orange : Theme.accent) }
            if !m.restoring { StepTrail(step: stepIndex) }
            HStack(spacing: 8) {
                if m.backupSavedBytes > 0 { Pill(symbol: "internaldrive", text: "\(Fmt.bytes(m.backupSavedBytes)) saved") }
                if m.backupSpeed > 50_000 { Pill(symbol: "speedometer", text: "\(Fmt.bytes(Int64(m.backupSpeed)))/s") }
                if let s = m.backupStarted {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in Pill(symbol: "clock", text: Self.elapsed(ctx.date.timeIntervalSince(s))) }
                }
                Spacer()
                Button(m.restoring ? "Stop Restore" : "Stop") { if m.restoring { confirmStopRestore = true } else { m.stopBackup() } }
                    .buttonStyle(SoftButtonStyle()).disabled(m.backupStopping)
                    .confirmationDialog("Stop the restore?", isPresented: $confirmStopRestore, titleVisibility: .visible) {
                        Button("Stop Restore", role: .destructive) { m.stopBackup() }
                        Button("Keep Restoring", role: .cancel) {}
                    } message: { Text("The \(kind) may be left incomplete until you run the restore again.") }
            }
            Label(m.restoring ? "Keep the \(kind) plugged in and unlocked until it restarts."
                              : "Keep the \(kind) plugged in and unlocked. If it disconnects, PortHop waits and carries on. Stopping keeps what's saved.",
                  systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var stepIndex: Int {
        if m.backupWaiting { return 1 }
        guard let p = m.backupPercent else { return 0 }
        return p >= 1 ? 2 : 1
    }

    static func elapsed(_ s: TimeInterval) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%dh %02dm", t / 3600, t / 60 % 60) : String(format: "%dm %02ds", t / 60, t % 60)
    }

    private var idleActions: some View {
        HStack(spacing: 10) {
            Button { m.startBackup() } label: { Label("Back Up Now", systemImage: "arrow.down.circle.fill").font(.system(size: 14, weight: .semibold)) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(m.isExporting || m.afcBusy || m.tools?.backup == nil || m.device == nil || m.isAndroid)
            if m.backupPreflight?.encrypted == false {
                Button { showProtect = true } label: { Label("Include passwords too…", systemImage: "lock.fill") }
                    .buttonStyle(SoftButtonStyle())
            }
            Spacer()
            if m.backupFailed {
                Button { m.selection = "nav_screen" } label: { Label("See the \(kind)'s screen", systemImage: "rectangle.on.rectangle") }
                    .buttonStyle(SoftButtonStyle())
            }
        }
    }

    // MARK: The check of the latest backup

    private var checkCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Is the backup complete?").font(.headline)
                    Spacer()
                    if m.backupChecking { ProgressView().controlSize(.small); Text("Checking…").font(.caption).foregroundStyle(.secondary) }
                    else if let l = latest { Button("Check again") { m.checkBackup(l.path) }.buttonStyle(.link) }
                }
                if let r = m.backupReport, m.backupReportFolder == latest?.path {
                    Label(r.verdict, systemImage: r.good ? (r.opened ? "checkmark.seal.fill" : "lock.fill") : "exclamationmark.triangle.fill")
                        .font(.callout.weight(.medium)).foregroundStyle(r.good ? (r.opened ? Theme.success : Theme.accent) : Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Pill(symbol: "internaldrive", text: Fmt.bytes(r.bytes))
                        Pill(symbol: "doc.on.doc", text: "\(r.files.formatted()) files")
                        if r.encrypted { Pill(symbol: "lock.fill", text: "Password protected") }
                        if let d = r.date { Pill(symbol: "calendar", text: Fmt.date.string(from: d)) }
                    }
                    if r.needsPassword {
                        HStack {
                            SecureField("Backup password", text: $checkPassword).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                                .onSubmit { if let l = latest { m.checkBackup(l.path, password: checkPassword) } }
                            Button("Look inside") { if let l = latest { m.checkBackup(l.path, password: checkPassword) } }
                                .buttonStyle(SoftButtonStyle()).disabled(checkPassword.isEmpty)
                            if r.wrongPassword { Text("That password didn't open it.").font(.caption).foregroundStyle(Theme.warning) }
                        }
                    }
                    if !r.items.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                            ForEach(r.items) { item in
                                HStack(spacing: 10) {
                                    Image(systemName: item.symbol).font(.system(size: 14)).foregroundStyle(item.ok ? Theme.accent : Theme.warning).frame(width: 22)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title).font(.system(size: 12, weight: .semibold))
                                        Text(item.detail).font(.system(size: 11)).foregroundStyle(item.ok ? Color.secondary : Theme.warning)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: item.ok ? "checkmark.circle.fill" : "minus.circle").foregroundStyle(item.ok ? Theme.success : Theme.warning)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.raised.opacity(0.6)))
                            }
                        }
                    }
                } else if !m.backupChecking {
                    Text("PortHop checks every backup when it finishes: that it completed, that no file is missing, and what's in it.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var lookInside: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Open something from the backup").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(BackupKind.allCases) { k in
                    Button { m.selection = "bk:\(k.rawValue)" } label: {
                        HStack(spacing: 10) {
                            IconTile(symbol: k.symbol, color: k.color, size: 30)
                            Text(k.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .contentShape(Rectangle())
                        .contentSurface(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .glassGroup(spacing: 10)
        }
    }

    private var backupList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Backups in this folder").font(.headline)
            ForEach(m.backups) { b in
                HStack(spacing: 12) {
                    IconTile(symbol: b.deviceName.lowercased().contains("ipad") ? "ipad" : "iphone", color: .blue, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.isSnapshot ? "\(b.deviceName) · earlier version" : b.deviceName).font(.system(size: 13, weight: .semibold))
                        Text([b.date.map { Fmt.date.string(from: $0) } ?? "Date unknown",
                              b.iosVersion.isEmpty ? nil : "\(b.deviceName.lowercased().contains("ipad") ? "iPadOS" : "iOS") \(b.iosVersion)",
                              b.encrypted ? "Password protected" : "Passwords not included", m.backupSizes[b.sizeKey].map(Fmt.bytes)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if b.encrypted { Image(systemName: "lock.fill").foregroundStyle(.secondary).help("Password protected") }
                    Button("Check") { m.checkBackup(b.path) }.buttonStyle(SoftButtonStyle()).disabled(m.backupChecking)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([b.path]) }.buttonStyle(SoftButtonStyle())
                    Button { trashTarget = b } label: { Image(systemName: "trash") }
                        .buttonStyle(SoftButtonStyle()).disabled(m.backupRunning).help("Move this backup to the Trash…").accessibilityLabel("Move to Trash")
                    Button("Restore…") { restoreTarget = b }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(m.backupRunning || m.isExporting || m.afcBusy || m.tools?.backup == nil || b.date == nil || m.device == nil)
                }
                .padding(12)
                .contentSurface(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .confirmationDialog("Move this backup to the Trash?", isPresented: Binding(get: { trashTarget != nil }, set: { if !$0 { trashTarget = nil } }), titleVisibility: .visible, presenting: trashTarget) { b in
            Button("Move to Trash", role: .destructive) { m.trashBackup(b) }
            Button("Keep It", role: .cancel) {}
        } message: { b in
            let only = m.backups.filter { $0.path.lastPathComponent == b.path.lastPathComponent }.count == 1
            Text("\(b.deviceName), \(b.date.map { Fmt.date.string(from: $0) } ?? "date unknown"). "
                 + (only ? "It is the only backup of this device here. " : "") + "It takes up room until you empty the Trash. Nothing changes on the device.")
        }
    }

    // MARK: Right: what's around it

    private var sideColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            protectCard
            connectionCard
            safetyCard
            automaticCard
            whereCard
            Button { m.selection = "nav_check" } label: { Label("Check the backup for spyware", systemImage: "checkmark.shield") }
                .buttonStyle(.link).font(.callout)
        }
    }

    private func sideTitle(_ text: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            IconTile(symbol: symbol, color: color, size: 24)
            Text(text).font(.system(size: 14, weight: .semibold))
        }
    }

    private var protectCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                sideTitle("Passwords & Health", "key.fill", m.backupPreflight?.encrypted == true ? .green : .orange)
                switch m.backupPreflight?.encrypted {
                case .some(true) where latest != nil && latest?.encrypted == false:
                    Label("Turned on. The backup here was made before that, so back up again to add them.", systemImage: "arrow.clockwise.circle.fill")
                        .font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                    Button { m.startBackup() } label: { Label("Back Up Now", systemImage: "arrow.down.circle.fill") }
                        .buttonStyle(PrimaryButtonStyle()).disabled(m.backupRunning || m.device == nil)
                case .some(true):
                    Label("Included. Backups are protected with your backup password.", systemImage: "checkmark.circle.fill")
                        .font(.callout).foregroundStyle(Theme.success).fixedSize(horizontal: false, vertical: true)
                    Text("Keep that password somewhere safe: without it the backup can't be restored or opened.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .some(false):
                    Text("Not included yet. Saved passwords, Wi-Fi and Health only go into a backup that has a password.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Button { showProtect = true } label: { Label("Add a backup password…", systemImage: "lock.fill") }
                        .buttonStyle(PrimaryButtonStyle()).disabled(m.backupRunning || m.device == nil)
                case .none:
                    Text(m.device == nil ? "Connect the \(kind) to see this." : "Checking…").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var connectionCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                sideTitle("Connection", "cable.connector", m.backupPreflight?.slowCable == true ? .orange : .blue)
                if m.device == nil {
                    Text("Plug the \(kind) in with a cable and unlock it.").font(.callout).foregroundStyle(.secondary)
                } else if m.device?.isNetwork == true {
                    Label("Over Wi-Fi. A cable is much faster for a first backup.", systemImage: "wifi").font(.callout)
                } else if let p = m.backupPreflight, let text = p.cableText {
                    Label(text, systemImage: p.slowCable ? "tortoise.fill" : "hare.fill").font(.callout)
                        .foregroundStyle(p.slowCable ? Theme.warning : Theme.text)
                    if p.slowCable {
                        Text("A USB-C data cable (or Thunderbolt) plugged straight into the Mac makes backups many times faster.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider().padding(.vertical, 2)
                tip("lock.open.fill", "Keep it unlocked. For a long backup, set Auto-Lock to Never (Settings › Display & Brightness).")
                tip("arrow.triangle.2.circlepath", "If it disconnects, the backup waits and carries on by itself.")
                Button { m.selection = "nav_screen" } label: { Label("Screen hard to see? Show it here", systemImage: "rectangle.on.rectangle") }
                    .buttonStyle(.link).font(.caption).disabled(m.device == nil)
            }
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var safetyCard: some View {
        let today = latest?.date.map { Calendar.current.isDateInToday($0) } ?? false
        let protected = latest?.encrypted == true
        let checked = m.backupReport?.good == true && m.backupReportFolder == latest?.path
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                sideTitle("Before you erase or replace it", "checklist", .purple)
                check(today, "A backup from today")
                check(checked, "The backup checked out complete")
                check(protected, "Passwords and Health included")
                tip("icloud", "Anything kept only in iCloud (iCloud Photos, iCloud Drive) isn't in a backup: it stays in iCloud.")
                tip("paintbrush.pointed", "Drawings in apps like Procreate: also export the important ones from the app.")
            }
        }
    }

    private func check(_ ok: Bool, _ text: String) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "circle").font(.callout)
            .foregroundStyle(ok ? Theme.success : Theme.secondary)
    }

    private var automaticCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                sideTitle("Automatic backups", "clock.badge.checkmark", .teal)
                Toggle("Back up once a day when plugged in", isOn: $autoBackup).toggleStyle(.switch).controlSize(.small)
                Toggle("Keep earlier backups too", isOn: $keepSnapshots).toggleStyle(.switch).controlSize(.small)
                    .help("Before each backup the previous one is kept. On APFS drives this takes almost no space; the newest 7 are kept.")
                Toggle("Also back up over Wi-Fi once a day", isOn: Binding(get: { wifiBackup }, set: { wifiBackup = $0; m.setWiFiBackups($0) }))
                    .toggleStyle(.switch).controlSize(.small)
                if wifiBackup, m.phoneWiFiSync == false {
                    Text("Plug the \(kind) in once to switch this on.").font(.caption).foregroundStyle(Theme.warning)
                }
            }
            .font(.callout)
        }
    }

    private var whereCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                sideTitle("Saved in", "folder.fill", .blue)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.backupFolder.lastPathComponent).font(.system(size: 13, weight: .semibold))
                        Text((m.backupFolder.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Change…") { choose() }.disabled(m.backupRunning)
                }
                if let free = freeBytes {
                    Label(lowSpace ? "\(Fmt.bytes(free)) free, but the \(kind) holds \(Fmt.bytes(usedOnDevice)). It may not fit."
                                   : "\(Fmt.bytes(free)) free", systemImage: lowSpace ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(lowSpace ? Color.orange : Color.green)
                }
                ForEach(volumes) { v in
                    Button { m.backupFolder = v.url.appendingPathComponent(folderName) } label: {
                        Label("\(v.name) · \(v.readOnly ? "read-only" : "\(Fmt.bytes(v.free)) free")", systemImage: "externaldrive.fill").font(.caption)
                    }
                    .buttonStyle(.link)
                    .disabled(v.readOnly || v.isFAT || m.backupRunning)
                    .help(v.isFAT ? "FAT32 drives can't hold backups (files over 4 GB). Use exFAT or APFS." : v.format)
                }
                Button("Use the folder Finder backs up to") {
                    if BackupHealth.finderFolderReadable { m.backupFolder = BackupHealth.finderFolder }
                    else { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
                }
                .buttonStyle(.link).font(.caption).disabled(m.backupRunning)
                .help(BackupHealth.finderFolderReadable ? "Shows and updates the same backups Finder makes."
                      : "macOS only lets PortHop see Finder's backups after you turn on Full Disk Access for PortHop in System Settings.")
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder for backups"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { m.backupFolder = url }
    }
}

// MARK: - Turning on a backup password

struct ProtectSheet: View {
    @ObservedObject var m: DeviceManager
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var again = ""
    @State private var written = false
    @State private var problem: String?
    @State private var done = false

    private var ready: Bool { password.count >= 4 && password == again && written && !m.encryptBusy }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: done ? "checkmark.seal.fill" : "lock.fill", color: done ? .green : .orange, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(done ? "Backups now include passwords" : "Add a backup password").font(.title2.weight(.bold))
                    Text(done ? "Back up again so the backup on this Mac includes them." : "So saved passwords, Wi-Fi and Health go into the backup too.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if done {
                HStack {
                    Spacer()
                    Button("Later") { dismiss() }.buttonStyle(SoftButtonStyle())
                    Button("Back Up Now") { dismiss(); m.startBackup() }.buttonStyle(PrimaryButtonStyle())
                }
            } else if m.encryptBusy {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.regular)
                        Text(m.encryptStatus).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    }
                    step("1", "Look at the \(m.deviceKind). It asks for the passcode you unlock it with.")
                    step("2", "Type that passcode on the \(m.deviceKind), not here. It's not the password you just chose.")
                    step("3", "If the screen is hard to read, the number pad is in the middle: type carefully, once.")
                    HStack { Spacer(); Button("Cancel") { m.cancelEncryption() }.buttonStyle(SoftButtonStyle()) }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent.opacity(0.1)))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    step("1", "Choose a password for the backup. Letters and numbers are both fine.")
                    step("2", "The \(m.deviceKind) then asks for its own passcode, the one you unlock it with. Type it on the \(m.deviceKind).")
                    step("3", "Write the backup password down. Without it, the backup can't be restored, and Apple can't recover it.")
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.1)))
                SecureField("Backup password", text: $password).textFieldStyle(.roundedBorder)
                SecureField("Type it again", text: $again).textFieldStyle(.roundedBorder)
                if !again.isEmpty && password != again { Text("The two don't match.").font(.caption).foregroundStyle(Theme.warning) }
                Toggle("I've written the password down", isOn: $written)
                if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
                    Button("Continue") {
                        problem = nil
                        m.setBackupEncryption(true, password: password) { p in if let p { problem = p } else { done = true } }
                    }
                    .buttonStyle(PrimaryButtonStyle()).disabled(!ready)
                }
            }
        }
        .padding(24)
        .frame(width: 500)
        .background(Theme.bg)
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(n).font(.system(size: 11, weight: .bold)).frame(width: 18, height: 18).background(Circle().fill(Theme.accent.opacity(0.2)))
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Moving pieces

/// The device on the left, this Mac on the right, and data flowing between them while a backup (or restore) runs.
struct BackupFlow: View {
    let kind: String
    let running: Bool
    var reverse = false
    var waiting = false

    var body: some View {
        HStack(spacing: 0) {
            end(kind == "iPad" ? "ipad" : (kind == "iPhone" ? "iphone" : "smartphone"), Theme.accent)
            TimelineView(.animation(minimumInterval: nil, paused: !(running || reverse) && !waiting)) { ctx in
                // PortHop's hop: a dotted arc between the two, with pieces of the backup hopping across it.
                Canvas { g, size in
                    let a = CGPoint(x: 6, y: size.height * 0.62), b = CGPoint(x: size.width - 6, y: size.height * 0.62)
                    let c = CGPoint(x: size.width / 2, y: -size.height * 0.25)
                    func at(_ t: CGFloat) -> CGPoint {
                        CGPoint(x: (1 - t) * (1 - t) * a.x + 2 * (1 - t) * t * c.x + t * t * b.x, y: (1 - t) * (1 - t) * a.y + 2 * (1 - t) * t * c.y + t * t * b.y)
                    }
                    var arc = Path(); arc.move(to: a); arc.addQuadCurve(to: b, control: c)
                    let tint: Color = waiting ? .orange : Theme.accent
                    g.stroke(arc, with: .color(tint.opacity(running || reverse || waiting ? 0.5 : 0.25)),
                             style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: waiting ? [5, 7] : [1, 8]))
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    if waiting {
                        let p = at(0.5), r = 6 + 2 * sin(t * 3.2)
                        g.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(Color.orange.opacity(0.55 + 0.35 * sin(t * 3.2))))
                    } else if running || reverse {
                        for i in 0..<4 {
                            var f = CGFloat((t * 0.5 + Double(i) / 4).truncatingRemainder(dividingBy: 1))
                            if reverse { f = 1 - f }
                            let p = at(f), fade = sin(f * .pi)
                            g.fill(Path(roundedRect: CGRect(x: p.x - 7, y: p.y - 5, width: 14, height: 10), cornerRadius: 2.5), with: .color(Theme.accent.opacity(0.25 + 0.75 * fade)))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            end("laptopcomputer", .gray)
        }
    }

    private func end(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol).symbolRenderingMode(.hierarchical).font(.system(size: 38, weight: .light)).foregroundStyle(color)
            .frame(width: 64, height: 64)
    }
}

struct ProgressRing: View {
    let fraction: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 8)
            Circle().trim(from: 0, to: max(0.01, min(1, fraction)))
                .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.4), value: fraction)
            Text("\(Int(fraction * 100))%").font(.system(size: 17, weight: .bold)).monospacedDigit()
                .contentTransition(.numericText())
        }
    }
}

/// A bar that keeps moving when the size of the job isn't known yet.
struct IndeterminateBar: View {
    var color: Color = Theme.accent
    var body: some View {
        TimelineView(.animation) { ctx in
            GeometryReader { geo in
                let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(color).frame(width: geo.size.width * 0.3).offset(x: (geo.size.width * 1.3) * t - geo.size.width * 0.3)
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 6)
    }
}

/// Getting ready › Copying files › Checking › Done.
struct StepTrail: View {
    let step: Int
    private let names = ["Getting ready", "Copying files", "Checking", "Done"]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(names.indices, id: \.self) { i in
                HStack(spacing: 5) {
                    Image(systemName: i < step ? "checkmark.circle.fill" : (i == step ? "circle.dotted" : "circle"))
                        .foregroundStyle(i <= step ? Theme.accent : Theme.faint)
                    Text(names[i]).font(.caption.weight(i == step ? .semibold : .regular)).foregroundStyle(i <= step ? Theme.text : Theme.faint)
                }
                if i < names.count - 1 { Rectangle().fill(i < step ? Theme.accent : Theme.line).frame(width: 18, height: 1.5) }
            }
        }
    }
}

/// The confirmation shown before a restore. Nothing starts until the user ticks the box and types RESTORE.
struct RestoreSheet: View {
    @ObservedObject var m: DeviceManager
    let entry: BackupEntry
    @Environment(\.dismiss) private var dismiss
    @State private var understood = false
    @State private var typed = ""
    @State private var password = ""

    private var ready: Bool { understood && typed.trimmingCharacters(in: .whitespaces).uppercased() == "RESTORE" && (!entry.encrypted || !password.isEmpty) }
    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.orange).frame(width: 18)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: "arrow.counterclockwise", color: .orange, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Restore \(m.deviceName) from a backup?").font(.title2.weight(.bold))
                    Text("Backup of \(entry.deviceName)" + (entry.date.map { ", made \(Fmt.date.string(from: $0))" } ?? ""))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                point("exclamationmark.triangle.fill", "Settings, messages and app data on \(m.deviceName) are replaced with what is in this backup. Anything newer than the backup can be lost, and this cannot be undone.")
                point("location.slash.fill", "Find My must be turned off on the \(m.deviceKind) first (Settings, your name, Find My).")
                point("cable.connector", "Keep the \(m.deviceKind) plugged in and unlocked until it restarts. Unplugging part-way can leave it incomplete.")
                point("clock.arrow.circlepath", "If there is anything on it you want to keep, make a fresh backup first.")
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.1)))
            if entry.encrypted {
                SecureField("Backup password", text: $password).textFieldStyle(.roundedBorder)
            }
            Toggle("I understand that this replaces data on \(m.deviceName)", isOn: $understood)
            HStack {
                Text("Type RESTORE to confirm:").font(.callout)
                TextField("RESTORE", text: $typed).textFieldStyle(.roundedBorder).frame(width: 140)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Restore Now") {
                    m.startRestore(entry, password: entry.encrypted ? password : nil)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle()).disabled(!ready)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(Theme.bg)
    }
}
