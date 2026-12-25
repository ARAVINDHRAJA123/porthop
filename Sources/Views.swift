import SwiftUI
import AppKit
import Quartz

// MARK: - Root

struct RootView: View {
    @StateObject private var m = DeviceManager()
    @AppStorage("modernTransitions") private var modernTransitions = true
    @State private var askText = ""
    @FocusState private var askFocused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            ShoreBackground()
            HStack(spacing: 0) {
                Rail(m: m)
                ZStack {
                    let page = m.selection ?? "nav_home", home = page == "nav_home"
                    if m.isReady {
                        // Off to the side while hidden, so nothing dragged or clicked on another page can land on it.
                        ShoresView(m: m, visible: home).modifier(PageEntrance(animated: modernTransitions)).opacity(home ? 1 : 0).offset(x: home ? 0 : 20_000)
                            .allowsHitTesting(home).accessibilityHidden(!home).animation(nil, value: home)
                    }
                    if !m.isReady && !m.standalonePage {
                        StatusView(m: m)
                    } else if !home {
                        route.modifier(PageEntrance(animated: modernTransitions)).id(page)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) { TopFade() }
                // Only the page moves: the rail and the toolbar stay put. Pages bring their own entrance.
                .animation(nil, value: m.isReady)
                .animation(nil, value: m.selection)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if m.isReady && (askFocused || (uiTestBuild && !askText.isEmpty)) {
                AskPanel(m: m, text: $askText, focused: $askFocused)
                    .padding(.top, 6)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .zIndex(2)
            }
        }
        .animation(.easeOut(duration: 0.15), value: askFocused)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if m.isReady, let parent = RailItem.parent(of: m.selection) {
                    Button { m.selection = parent } label: { Label("Back", systemImage: "chevron.left") }
                        .help(parent == "nav_backup" ? "Back to Backups (⌘[)" : "Back to Shores (⌘[)")
                        .keyboardShortcut("[", modifiers: .command)
                }
                DevicePill(m: m)
            }
            ToolbarItem(placement: .principal) { AskField(m: m, text: $askText, focused: $askFocused) }
            ToolbarItemGroup(placement: .primaryAction) {
                UpdateBadge(m: m)
                ActivityBadge(m: m)
                RefreshButton(m: m)
                SettingsMenu(m: m)
            }
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .tint(Theme.accent)
        .frame(minWidth: 980, minHeight: 620)
        .background(WindowFit())
        .background(WindowCare())
        .background(Button("") { askFocused = true }.keyboardShortcut("k", modifiers: .command).opacity(0))
        .sheet(item: $m.exportRequest) { ExportSheet(m: m, request: $0) }
        .sheet(item: $m.summary) { SummarySheet(m: m, summary: $0) }
        .sheet(isPresented: Binding(get: { m.previewAsset != nil }, set: { if !$0 { m.previewAsset = nil } })) {
            PreviewSheet(m: m)
        }
        .onAppear {
            AppDelegate.manager = m
            m.start()
            if uiTestBuild, let size = testEnv("UI_SIZE")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.windows.first { $0.isVisible && $0.title == "PortHop" || $0.canBecomeMain }?.setContentSize(NSSize(width: size[0], height: size[1])) }
            }
            if uiTestBuild, let ask = testEnv("UI_ASK") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { askFocused = true; askText = ask }
            }
        }
        #if UITEST
        .onChange(of: m.isReady) { ready in if ready { PerfProbe.shared.run(m) } }
        #endif
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in m.refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in m.refreshVolumes() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in m.refreshCopied() }   // copies may have been moved or deleted meanwhile
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in m.shutdown() }
    }

    @ViewBuilder private var route: some View {
        let s = m.selection ?? "nav_home"
        if s == "nav_device" {
            DeviceView(m: m)
        } else if s == "nav_backup" {
            BackupView(m: m)
        } else if s == "nav_screen" {
            ScreenView(m: m)
        } else if s == "nav_apps" {
            AppsView(m: m)
        } else if s == "nav_music" {
            MusicView(m: m)
        } else if s == "nav_check" {
            SpywareView(m: m)
        } else if s == "nav_vault" {
            VaultView(m: m)
        } else if s == "nav_wipe" {
            WipeCheckView(m: m)
        } else if s == "nav_tuneup" {
            TuneUpView(m: m)
        } else if s == "nav_pro" {
            ProView(m: m)
        } else if s.hasPrefix("bk:") {
            BackupDataView(m: m)
        } else if s == "nav_files" || s.hasPrefix("app:") {
            FilesView(m: m)
        } else {
            AlbumView(m: m)
        }
    }
}

// MARK: - Quick Look

struct QuickLookView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let v = QLPreviewView(frame: .zero, style: .normal)!
        v.autostarts = true
        v.previewItem = url as NSURL
        return v
    }
    func updateNSView(_ v: QLPreviewView, context: Context) {
        if v.previewItem?.previewItemURL != url { v.previewItem = url as NSURL }
    }
}

struct PreviewSheet: View {
    @ObservedObject var m: DeviceManager
    @State private var localURL: URL?
    @State private var failed = false
    @State private var tries = 0

    private var index: Int? { m.previewAsset.flatMap { a in m.visibleAssets.firstIndex { $0.id == a.id } } }

    var body: some View {
        VStack(spacing: 0) {
            if let a = m.previewAsset {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.filename).font(.headline)
                        Text([a.kindText, a.sizeText, a.dimensionsText, a.dateText].filter { $0 != "—" }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }
                        .keyboardShortcut(.leftArrow, modifiers: []).disabled((index ?? 0) <= 0)
                    Button { step(1) } label: { Image(systemName: "chevron.right") }
                        .keyboardShortcut(.rightArrow, modifiers: []).disabled((index ?? Int.max - 1) + 1 >= m.visibleAssets.count)
                    Button {
                        m.selectedIDs = [a.id]
                        m.previewAsset = nil
                        m.requestExport(selectedOnly: true)
                    } label: { Label("Copy…", systemImage: "square.and.arrow.down") }
                    .disabled(m.isExporting)
                    Button("Done") { m.previewAsset = nil }.keyboardShortcut(.cancelAction)
                }
                .padding(14)
                Divider()
                ZStack {
                    Color.black.opacity(0.9)
                    if let localURL {
                        QuickLookView(url: localURL)
                    } else if failed {
                        TroubleCard(trouble: Trouble(a.isCloudOnly ? .iCloudOnly : (m.device == nil ? .unplugged : .locked),
                                                     why: a.isCloudOnly ? "The original of this item isn't on the \(m.deviceKind)." : "This item could not be read from the \(m.deviceKind).", phone: m.phoneWord)) {
                            RetryButton(m: m, device: device) { tries += 1 }
                        }
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
                        .frame(maxWidth: 560).padding(30)
                    } else {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.large).colorScheme(.dark)
                            Text("Loading \(a.sizeText) from the \(m.deviceKind)…").foregroundStyle(.white.opacity(0.8))
                        }
                    }
                }
                .task(id: "\(a.id) \(tries)") { await load(a) }
            }
        }
        .frame(width: 900, height: 660)
        .background(Theme.bg)
    }

    /// The device whose photos these are: a retry waits for that one.
    private var device: String? { m.device?.udid ?? lastDevice }
    @State private var lastDevice: String?

    private func step(_ d: Int) {
        guard let i = index, m.visibleAssets.indices.contains(i + d) else { return }
        m.previewAsset = m.visibleAssets[i + d]
    }

    private func load(_ a: PhotoAsset) async {
        localURL = nil
        failed = false
        guard let device = m.device, let tools = m.tools else { failed = true; return }
        lastDevice = device.udid
        let dir = ThumbnailLoader.cacheRoot.appendingPathComponent("preview/\(a.id)", isDirectory: true)
        let url = dir.appendingPathComponent(a.filename)
        let ok: Bool = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let size = AFC.fileSize(url)
                if size > 0 && (a.fileSize <= 0 || size == a.fileSize) { cont.resume(returning: true); return }
                try? FileManager.default.removeItem(at: url)
                cont.resume(returning: AFC.get(a.remotePath, to: url, device: device, tools: tools))
            }
        }
        guard !Task.isCancelled, m.previewAsset?.id == a.id else { return }
        if ok { localURL = url } else { failed = true }
    }
}

