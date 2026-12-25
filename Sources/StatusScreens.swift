import SwiftUI
import AppKit

// Screens shown before a device is ready: connect, trust, loading, errors.

// MARK: - Sidebar

struct StatusView: View {
    @ObservedObject var m: DeviceManager
    @State private var stepsShown = false
    /// The connection steps are open; they take the place of the three cards so everything fits in the window.
    @State private var helping = false

    private var phaseKey: String {
        switch m.phase {
        case .searching: return "searching"
        case .toolsMissing: return "tools"
        case .noDevice: return "none"
        case .needsTrust: return "trust"
        case .loading: return "loading"
        case .ready: return "ready"
        case .catalogError: return "error"
        }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 22) { content }
                .padding(40)
                .modifier(PageEntrance(animated: true))
                .id(phaseKey)
        }
        .navigationTitle("PortHop")
    }

    @ViewBuilder private var content: some View {
        switch m.phase {
        case .searching:
            ProgressView().controlSize(.large)
            Text("Looking for your device…").font(.title3).foregroundStyle(.secondary)
        case .loading(let msg):
            LinkLoader(device: m.deviceName, symbol: m.isIPad ? "ipad" : "iphone", organising: msg.hasPrefix("Organising"))
            SlowHelp(m: m)
        case .noDevice where m.isRestarting:
            hero("arrow.clockwise", rings: true)
            Text("\(m.deviceName) is restarting").font(.system(size: 30, weight: .bold))
            Text("It will appear here again by itself in a minute or two. If it asks, unlock it and tap Trust.")
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)
            waiting("Waiting for it to come back")
        case .noDevice:
            hero("cable.connector", rings: true)
            VStack(spacing: 6) {
                Text(m.tools?.adb != nil ? "Connect your iPhone, iPad or Android" : "Connect your iPhone or iPad").font(.system(size: 30, weight: .bold))
                Text("Copy photos and videos to your Mac or an external drive over USB.").font(.title3).foregroundStyle(.secondary)
            }
            if !helping { HStack(spacing: 14) {
                step(1, "cable.connector.horizontal", "Plug in", "Use a USB cable that carries data.")
                step(2, "lock.open.fill", "Unlock & Trust", "Unlock the device and tap Trust if it asks.")
                step(3, "arrow.right.circle.fill", "Hop it across", "Drag a group of photos onto a folder or drive.")
            }
            .frame(maxWidth: 720)
            .onAppear { stepsShown = true } }
            if m.tools?.adb == nil { AndroidSetupRow(m: m) } else { AndroidWirelessButton(m: m) }
            waiting("Waiting for a device — it will appear here automatically")
            ConnectHelp(m: m, open: $helping)
        case .needsTrust(let msg):
            hero("lock.iphone", rings: true)
            Text("Unlock and Trust").font(.system(size: 30, weight: .bold))
            Text(msg).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)
            Button { m.connect(silent: false) } label: { Label("Check Again", systemImage: "arrow.clockwise") }.buttonStyle(PrimaryButtonStyle())
            waiting("Checking again every few seconds")
            ConnectHelp(m: m, open: $helping)
        case .toolsMissing:
            hero("shippingbox.fill", rings: false)
            Text("A part of the app is missing").font(.system(size: 30, weight: .bold))
            Text("The device tools that ship inside PortHop were not found. Download PortHop again and replace this copy, or install them with Homebrew in Terminal:")
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 560)
            HStack(spacing: 10) {
                Button { NSWorkspace.shared.open(URL(string: "https://github.com/\(Updates.repo)/releases/latest")!) } label: { Label("Download PortHop", systemImage: "arrow.down.circle.fill") }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Look Again") { m.connect(silent: false) }.buttonStyle(SoftButtonStyle())
            }
            HStack(spacing: 10) {
                Text("brew install libimobiledevice").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("brew install libimobiledevice", forType: .string)
                } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help("Copy")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.07)))
            waiting("Checking again every few seconds")
        case .catalogError(let msg):
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 52)).foregroundStyle(.orange)
            Text("Can't read this photo library").font(.system(size: 30, weight: .bold))
            Text(msg).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 560)
            Text("Unlock the \(m.deviceKind) and keep it plugged in, then try again. Nothing on it was changed.").font(.callout).foregroundStyle(.secondary)
            Button("Try Again") { m.connect(silent: false) }.buttonStyle(PrimaryButtonStyle())
        case .ready:
            EmptyView()
        }
    }

    private func hero(_ symbol: String, rings: Bool) -> some View {
        ZStack {
            if rings { PulseRings() }
            Circle().fill(Theme.gradient).frame(width: 112, height: 112)
                .shadow(color: Theme.accent.opacity(0.45), radius: 26, y: 10)
            Image(systemName: symbol).font(.system(size: 46, weight: .medium)).foregroundStyle(.white)
        }
        .frame(height: 150)
    }

    private func step(_ n: Int, _ symbol: String, _ title: String, _ text: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.gradient)
                    Spacer()
                    Text("\(n)").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 22, height: 22).background(Circle().fill(Color.primary.opacity(0.08)))
                }
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        }
        .opacity(stepsShown ? 1 : 0)
        .offset(y: stepsShown ? 0 : 18)
        .animation(.spring(response: 0.55, dampingFraction: 0.8).delay(0.12 * Double(n)), value: stepsShown)
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.top, 6)
    }
}

/// Reading that takes unusually long: that it is still going, what helps, and a way to start over.
private struct SlowHelp: View {
    @ObservedObject var m: DeviceManager
    @State private var due = false
    var body: some View {
        ZStack {
            if due {
                VStack(spacing: 12) {
                    Text("Still reading. A very large library can take a few minutes. Keep the \(m.deviceKind) unlocked and plugged in.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                    Button { due = false; m.connect(silent: false) } label: { Label("Start Over", systemImage: "arrow.clockwise") }.buttonStyle(SoftButtonStyle())
                }
            }
        }
        .task(id: due) { guard !due else { return }; try? await Task.sleep(nanoseconds: 60_000_000_000); if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { due = true } } }
    }
}

/// Plugged in and still waiting: after a few seconds, what to check, and a way to look again.
private struct ConnectHelp: View {
    @ObservedObject var m: DeviceManager
    @State private var due = false
    @Binding var open: Bool
    var body: some View {
        ZStack {   // not a Group: an empty one never runs its task, so the link would never come
            if open {
                TroubleCard(trouble: Trouble(.connect, why: "", phone: "device"), close: { open = false }) {
                    Button { m.connect(silent: false) } label: { Label("Look Again", systemImage: "arrow.clockwise") }.buttonStyle(PrimaryButtonStyle())
                }
                .frame(maxWidth: 620)
            } else if due {
                Button("Plugged in, but nothing happens?") { open = true }.buttonStyle(.link)
            }
        }
        .task { try? await Task.sleep(nanoseconds: 6_000_000_000); withAnimation(.easeOut(duration: 0.3)) { due = true } }
    }
}

/// Rings that spread out from the plug while PortHop waits. They animate only themselves: an endless `withAnimation` would carry
/// everything laid out in the same moment along with it, toolbar buttons included, and leave them drifting.
private struct PulseRings: View {
    @State private var out = false
    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle().stroke(Theme.accent.opacity(0.35), lineWidth: 1.5)
                    .frame(width: 112, height: 112)
                    .scaleEffect(out ? 2.1 : 1)
                    .opacity(out ? 0 : 0.7)
                    .animation(.easeOut(duration: 2.4).repeatForever(autoreverses: false).delay(Double(i) * 0.8), value: out)
            }
        }
        .onAppear { out = true }
    }
}
