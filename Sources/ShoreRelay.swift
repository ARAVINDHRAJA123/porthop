import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Relay: with a device and an external drive both plugged in, Shores shows the Mac as a stop between them.
// Copies stream through the Mac straight onto the drive, and folders already on the drive can go back to the device.

/// One folder at the top of a drive.
struct DriveFolder: Identifiable, Equatable {
    var id: String { url.path }
    let url: URL
    let items: Int
    let modified: Date

    private static let skip: Set<String> = ["System Volume Information", "$RECYCLE.BIN", "RECYCLER", "Recovery", "lost+found", "Backups.backupdb"]

    /// The drive's newest top-level folders, for sending back to the device. Hidden and system folders are left out.
    static func list(on volume: URL, limit: Int = 5) -> [DriveFolder] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .isHiddenKey, .isPackageKey]
        guard let urls = try? fm.contentsOfDirectory(at: volume, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let folders: [DriveFolder] = urls.compactMap { u in
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isDirectory == true, v.isHidden != true, v.isPackage != true,
                  !skip.contains(u.lastPathComponent) else { return nil }
            let n = (try? fm.contentsOfDirectory(atPath: u.path).filter { !$0.hasPrefix(".") }.count) ?? 0
            return DriveFolder(url: u, items: n, modified: v.contentModificationDate ?? .distantPast)
        }
        return Array(folders.sorted { $0.modified > $1.modified }.prefix(limit))
    }
}

@MainActor
enum Relay {
    /// The drive copies relay to: the first one the Mac can write to, while a device is connected.
    static func drive(_ m: DeviceManager, in destinations: [Destination]) -> Destination? {
        guard m.device != nil else { return nil }
        return destinations.first { $0.kind == .drive && !$0.readOnly }
    }

    static func volume(of d: Destination) -> URL { URL(fileURLWithPath: d.id) }

    static func isOnDrive(_ url: URL?, _ drive: Destination?) -> Bool {
        guard let url, let drive else { return false }
        return url.path == drive.id || url.path.hasPrefix(drive.id + "/")
    }

    /// Whether the drive is in use by a copy or backup, so it must not be ejected.
    static func busy(_ m: DeviceManager, _ drive: Destination) -> Bool {
        (m.isExporting && isOnDrive(m.exportDestination, drive)) || (m.backupRunning && isOnDrive(m.backupFolder, drive))
    }
}

// MARK: - Relay channel

/// Two short hops with this Mac drawn between them. While something is crossing, small cards hop phone → Mac → drive.
struct RelayArc: View {
    let active: Bool
    var deviceSymbol = "iphone"
    var moving = true
    let map: ShoreMap
    var body: some View {
        ZStack(alignment: .bottom) {
            if active {
                TimelineView(.animation(paused: !moving)) { ctx in arcs(phase: ctx.date.timeIntervalSinceReferenceDate) }
            } else {
                arcs(phase: nil)
            }
            HStack { ArcEnd(symbol: deviceSymbol, active: active); Spacer(); ArcEnd(symbol: "externaldrive.fill", active: active) }.offset(y: 17)
            RelayStation(active: active).shoreFrame("station", map).offset(y: 56)
        }
    }

    private func arcs(phase: Double?) -> some View {
        Canvas { g, size in
            let gap: CGFloat = 24, y = size.height - 26, mid = size.width / 2
            let legs = [(CGPoint(x: 19, y: y), CGPoint(x: mid - gap, y: y)), (CGPoint(x: mid + gap, y: y), CGPoint(x: size.width - 19, y: y))]
            let lift = -size.height * 0.45
            func point(_ leg: (CGPoint, CGPoint), _ t: CGFloat) -> CGPoint {
                let (a, b) = leg, c = CGPoint(x: (a.x + b.x) / 2, y: lift)
                return CGPoint(x: (1 - t) * (1 - t) * a.x + 2 * (1 - t) * t * c.x + t * t * b.x,
                               y: (1 - t) * (1 - t) * a.y + 2 * (1 - t) * t * c.y + t * t * b.y)
            }
            for leg in legs {
                var path = Path()
                path.move(to: leg.0)
                path.addQuadCurve(to: leg.1, control: CGPoint(x: (leg.0.x + leg.1.x) / 2, y: lift))
                g.stroke(path, with: .color(Theme.accent.opacity(active ? 0.7 : 0.45)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [1, 9]))
            }
            guard let phase else { return }
            for i in 0..<3 {
                let t = CGFloat((phase * 0.3 + Double(i) / 3).truncatingRemainder(dividingBy: 1))
                // A short pause inside the Mac between the two hops.
                let p: CGPoint
                if t < 0.45 { p = point(legs[0], t / 0.45) } else if t < 0.55 { continue } else { p = point(legs[1], (t - 0.55) / 0.45) }
                let r = CGRect(x: p.x - 8, y: p.y - 6, width: 16, height: 12)
                g.fill(Path(roundedRect: r, cornerRadius: 3), with: .linearGradient(Gradient(colors: [Theme.accentLight, Theme.accentDeep]),
                                                                                       startPoint: r.origin, endPoint: CGPoint(x: r.maxX, y: r.maxY)))
            }
        }
    }
}

/// This Mac, as a stop on the way.
struct RelayStation: View {
    let active: Bool
    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(active ? .white : Theme.accentLight)
                .frame(width: 48, height: 48)
                .background(Circle().fill(active ? Theme.accent : Theme.accent.opacity(0.12)))
                .overlay(Circle().strokeBorder(Theme.accent.opacity(active ? 0 : 0.35), lineWidth: 1))
                .shadow(color: Theme.accent.opacity(active ? 0.45 : 0), radius: 10)
            Text("This Mac").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text)
            Text("passes it on").font(.system(size: 10)).foregroundStyle(Theme.faint)
        }
        .fixedSize()
        .animation(.easeOut(duration: 0.25), value: active)
    }
}

// MARK: - Drive shore

/// The drive's side of Shores in relay mode: where new copies go, the folders already on it, a backup, and Eject.
struct DriveShore<Tile: View>: View {
    @ObservedObject var m: DeviceManager
    let drive: Destination
    @ViewBuilder let tile: () -> Tile
    let send: (URL) -> Void
    @State private var folders: [DriveFolder] = []
    @State private var ejecting = false
    @State private var note: String?

    var body: some View {
        let busy = Relay.busy(m, drive)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconTile(symbol: "externaldrive.fill", color: drive.tint, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(drive.name).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text([drive.free.map { "\(Fmt.bytes($0)) free" }, drive.detail.isEmpty ? nil : drive.detail].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 6)
                Button { eject() } label: { Label(ejecting ? "Ejecting…" : "Eject", systemImage: "eject.fill") }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(busy || ejecting)
                    .help(busy ? "A copy or backup is using this drive. Wait for it to finish." : "Eject \(drive.name) so it can be unplugged")
            }
            if let note {
                TroubleCard(trouble: Trouble(.eject, why: note, phone: m.phoneWord), close: { self.note = nil }) {
                    Button { eject() } label: { Label("Try Again", systemImage: "arrow.clockwise") }.buttonStyle(SoftButtonStyle()).disabled(ejecting)
                }
            }

            tile()

            if !folders.isEmpty {
                ShoreLabel(text: "Already on \(drive.name)").padding(.top, 4)
                VStack(spacing: 6) {
                    ForEach(folders) { f in FolderRow(m: m, folder: f) { send(f.url) } }
                }
                Text("Drag a folder onto your \(m.deviceKind) on the left, or press Send.")
                    .font(.caption2).foregroundStyle(Theme.faint)
            }

            if !m.isAndroid { backupRow }
        }
        .padding(14)
        .contentSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .task(id: drive.id + (m.isExporting ? "1" : "0") + (m.afcBusy ? "1" : "0")) { await loadFolders() }
    }

    private var backupRow: some View {
        let here = Relay.isOnDrive(m.backupFolder, drive)
        return Button {
            if !here { m.backupFolder = Relay.volume(of: drive).appendingPathComponent("\(m.deviceKind) Backups") }
            m.selection = "nav_backup"
        } label: {
            HStack(spacing: 10) {
                IconTile(symbol: "clock.arrow.circlepath", color: Theme.warning, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.backupRunning && here ? "Backing up to \(drive.name)…" : "Back up to \(drive.name)…")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(here ? "Backups already go here. Opens Backup." : "Opens Backup, where you start it.")
                        .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.faint)
            }
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadFolders() async {
        let volume = Relay.volume(of: drive)
        let list = await Task.detached(priority: .utility) { DriveFolder.list(on: volume) }.value
        if list != folders { withAnimation(.easeOut(duration: 0.2)) { folders = list } }
    }

    private func eject() {
        guard !Relay.busy(m, drive) else { return }
        ejecting = true
        note = nil
        Task {
            note = await m.eject(Relay.volume(of: drive), name: drive.name)
            ejecting = false
        }
    }
}

private struct FolderRow: View {
    @ObservedObject var m: DeviceManager
    let folder: DriveFolder
    let send: () -> Void
    @State private var hover = false

    var body: some View {
        let canSend = m.isAndroid || !m.apps.isEmpty
        HStack(spacing: 10) {
            Image(systemName: "folder.fill").font(.system(size: 15)).foregroundStyle(Theme.accentLight).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(folder.url.lastPathComponent).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                Text("\(Fmt.count(folder.items)) item\(folder.items == 1 ? "" : "s")").font(.system(size: 10.5)).foregroundStyle(Theme.faint).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button { send() } label: { Label("Send", systemImage: "arrow.left") }
                .buttonStyle(SoftButtonStyle())
                .controlSize(.small)
                .disabled(!canSend || m.afcBusy || m.isExporting)
                .help(canSend ? (m.isAndroid ? "Send this folder to the Download folder on your \(m.deviceKind)"
                                             : "Send this folder to an app on your \(m.deviceKind) that takes files")
                              : "No app on this \(m.deviceKind) takes files over USB, so there is nowhere to send it.")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.raised.opacity(hover ? 0.9 : 0.5)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onDrag { NSItemProvider(object: folder.url as NSURL) }
        .contextMenu {
            if canSend { Button("Send to your \(m.deviceKind)") { send() } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
        }
    }
}
