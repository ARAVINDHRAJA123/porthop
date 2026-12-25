import SwiftUI
import AppKit

/// Light, dark, or following the system (the default). Everything uses adaptive colours, so it switches live.
enum Appearance {
    static let key = "appearance"
    static func apply(_ value: String? = UserDefaults.standard.string(forKey: key)) {
        switch value {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static weak var manager: DeviceManager?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let m = Self.manager, m.underway != nil else { return .terminateNow }
            guard m.mayQuit() else { return .terminateCancel }
            m.wrapUp { sender.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        }
    }
}

@main
struct AlbumExtractorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        signal(SIGPIPE, SIG_IGN)
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        #if UITEST
        if let a = testEnv("UI_APPEARANCE") { Appearance.apply(a); return }
        #endif
        Appearance.apply()
    }

    var body: some Scene {
        WindowGroup("PortHop") {
            RootView()
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button("Refresh") { AppDelegate.manager?.refreshPage() }.keyboardShortcut("r", modifiers: .command)
                TransitionToggle()
            }
            CommandGroup(replacing: .help) {
                Button("Help with USB and Trust") { NSWorkspace.shared.open(Licence.faqURL) }
                Button("PortHop on GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/\(Updates.repo)")!) }
                Divider()
                Button("Copy Diagnostics") { AppDelegate.manager?.copyDiagnostics() }
            }
        }
    }
}

struct TransitionToggle: View {
    @AppStorage("modernTransitions") private var modern = true
    var body: some View { Toggle("Animated Screen Transitions", isOn: $modern) }
}
