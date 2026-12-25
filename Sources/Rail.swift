import SwiftUI
import AppKit

// The rail on the left edge: every part of PortHop one click away, from any screen.

struct RailItem: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let help: String

    /// What the connected device can do, in the order people reach for it.
    @MainActor static func list(_ m: DeviceManager) -> [[RailItem]] {
        guard m.isReady else { return [[RailItem(id: "nav_home", title: "Shores", symbol: "arrow.left.arrow.right", help: "Connect a device"), vault, wipe]] }
        var keep = [RailItem(id: "nav_home", title: "Shores", symbol: "arrow.left.arrow.right", help: "Photos on one side, places to copy them on the other")]
        if !m.isAndroid { keep.append(RailItem(id: "nav_backup", title: "Backups", symbol: "clock.arrow.circlepath", help: "A complete copy of the \(m.deviceKind)")) }
        keep.append(vault)
        var look = [RailItem(id: "nav_files", title: "Files", symbol: "folder", help: m.isAndroid ? "Everything in the phone's storage" : "The media area the \(m.deviceKind) shares over USB"),
                    RailItem(id: "nav_apps", title: "Apps", symbol: "square.grid.2x2", help: "Install and remove apps")]
        if !m.isAndroid { look.append(RailItem(id: "nav_music", title: "Music", symbol: "music.note", help: "Songs and ringtones")) }
        look.append(RailItem(id: "nav_screen", title: "Screen", symbol: "rectangle.on.rectangle", help: "See the screen live, take screenshots"))
        var care = [RailItem(id: "nav_device", title: m.isIPad ? "iPad" : (m.isAndroid ? "Phone" : "iPhone"), symbol: m.isIPad ? "ipad" : (m.isAndroid ? "smartphone" : "iphone"), help: "Battery, storage and details"),
                    RailItem(id: "nav_check", title: "Safety", symbol: "checkmark.shield", help: "Check for known spyware")]
        if m.isAndroid { care.append(RailItem(id: "nav_tuneup", title: "Tune-up", symbol: "gauge.with.dots.needle.67percent", help: "Switch off ad and extra apps")) }
        care.append(wipe)
        return [keep, look, care]
    }
    static let vault = RailItem(id: "nav_vault", title: "Vault", symbol: "archivebox", help: "Every photo, kept once on your drive")

    static let wipe = RailItem(id: "nav_wipe", title: "Wipe Check", symbol: "checklist", help: "What to move before you sell or reset a phone")

    /// The rail entry a screen belongs to: a photo group is part of Shores, a backup's messages part of Backups.
    static func owner(of selection: String?) -> String {
        let s = selection ?? "nav_home"
        if s.hasPrefix("bk:") { return "nav_backup" }
        if s.hasPrefix("app:") { return "nav_files" }
        return s.hasPrefix("nav_") ? s : "nav_home"
    }
    /// Screens opened from another one, which need a way back.
    static func parent(of selection: String?) -> String? {
        guard let s = selection, !s.hasPrefix("nav_") else { return nil }
        return s.hasPrefix("app:") ? "nav_home" : owner(of: s)
    }
}

struct Rail: View {
    @ObservedObject var m: DeviceManager
    static let width: CGFloat = 90

    var body: some View {
        let groups = RailItem.list(m), current = RailItem.owner(of: m.selection)
        let order = groups.flatMap { $0 }.map(\.id)
        VStack(spacing: 2) {
            ForEach(Array(groups.enumerated()), id: \.offset) { i, items in
                if i > 0 { Capsule().fill(Theme.line).frame(width: 24, height: 1).padding(.vertical, 5) }
                ForEach(items) { item in
                    RailButton(item: item, selected: current == item.id, progress: progress(item.id)) { m.selection = item.id }
                        .modifier(NumberShortcut(index: order.firstIndex(of: item.id)))
                }
            }
            Spacer(minLength: 0).layoutPriority(-1)
            RailButton(item: RailItem(id: "nav_pro", title: "Pro", symbol: m.isPro ? "checkmark.seal" : "sparkles", help: "PortHop Pro"), selected: current == "nav_pro", progress: nil) { m.selection = "nav_pro" }
        }
        .padding(.vertical, 8).padding(.horizontal, 6)
        .frame(width: Rail.width - 12)
        .contentSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.leading, 12).padding(.bottom, 12).padding(.top, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    private func progress(_ id: String) -> Double? {
        if id == "nav_home", m.isExporting { return m.progress.fraction }
        if id == "nav_backup", m.backupRunning { return m.backupPercent ?? 0.02 }
        if id == "nav_vault", m.vaultBusy { return Double(m.vaultProgress.done) / Double(max(1, m.vaultProgress.total)) }
        return nil
    }
}

private struct NumberShortcut: ViewModifier {
    let index: Int?
    func body(content: Content) -> some View {
        if let index, index < 9 { content.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command) } else { content }
    }
}

private struct RailButton: View {
    let item: RailItem
    let selected: Bool
    let progress: Double?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    if let progress {
                        Circle().stroke(Theme.accent.opacity(0.2), lineWidth: 2)
                        Circle().trim(from: 0, to: max(0.03, progress)).stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    Image(systemName: item.symbol).font(.system(size: progress == nil ? 17 : 11, weight: .medium)).symbolVariant(selected ? .fill : .none)
                }
                .frame(width: 24, height: 22)
                Text(item.title).font(.system(size: 10.5, weight: selected ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(selected ? Theme.accent : (hover ? Theme.text : Theme.secondary))
            .frame(maxWidth: .infinity).frame(minHeight: 36, maxHeight: 47)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(selected ? Theme.accent.opacity(0.15) : Color.primary.opacity(hover ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .help(item.help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
