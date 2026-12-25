import SwiftUI
import AppKit

// MARK: - Screen transition

/// A page rises into place as it opens. The page before it is taken away at once: two pages showing through each other reads as a
/// smear, and keeping both alive costs frames. Turn off under View ▸ Animated Screen Transitions.
struct PageEntrance: ViewModifier {
    let animated: Bool
    @State private var shown = false
    func body(content: Content) -> some View {
        // Only opacity and offset: the compositor moves the page as one layer, so this runs at the display's full
        // rate (120 Hz on ProMotion) instead of redrawing a blur every frame.
        content
            .compositingGroup()
            .opacity(shown || !animated ? 1 : 0)
            .offset(y: shown || !animated ? 0 : 8)
            .animation(.easeOut(duration: 0.2), value: shown)
            .onAppear { shown = true }
    }
}

struct Ring: View {
    let fraction: Double
    let color: Color
    var lineWidth: CGFloat = 7
    @State private var shown = false
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: lineWidth)
            Circle().trim(from: 0, to: shown ? min(1, max(0, fraction)) : 0)
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .onAppear { withAnimation(.spring(response: 1.0, dampingFraction: 0.8).delay(0.2)) { shown = true } }
    }
}

/// The device itself at the top of its page: a drawing of it with the battery filling its screen, its name, and what it is.
struct DeviceBanner: View {
    @ObservedObject var m: DeviceManager
    var body: some View {
        let d = m.details
        HStack(spacing: 24) {
            let level = Double(d.batteryPercent ?? 100) / 100
            let tint = level < 0.2 ? Theme.danger : Theme.accent
            PhoneFrame(corner: m.isIPad ? 12 : 16) {
                ZStack(alignment: .bottom) {
                    LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.1)], startPoint: .top, endPoint: .bottom)
                    LinearGradient(colors: [tint, Theme.accentDeep], startPoint: .top, endPoint: .bottom).frame(height: (m.isIPad ? 92 : 112) * level)
                    if !m.isIPad && !m.isAndroid { Capsule().fill(.black).frame(width: 18, height: 6).frame(maxHeight: .infinity, alignment: .top).padding(.top, 5) }
                }
                .frame(width: m.isIPad ? 70 : 54, height: m.isIPad ? 92 : 112)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(m.deviceName).font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(d.modelName) · \(m.osName) \(d.iosVersion)").font(.system(size: 15)).foregroundStyle(Theme.secondary)
                HStack(spacing: 8) {
                    Pill(symbol: m.device?.isNetwork == true ? "wifi" : "cable.connector", text: m.device?.isNetwork == true ? "Wi-Fi" : "USB")
                    if let b = d.batteryPercent { Pill(symbol: d.isCharging == true ? "battery.100percent.bolt" : "battery.75percent", text: "\(b)%") }
                    if d.totalDiskBytes > 0 { Pill(symbol: "internaldrive", text: "\(Fmt.bytes(d.freeDiskBytes)) free") }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(LinearGradient(colors: [Theme.accent.opacity(0.16), Theme.accent.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .contentSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct DeviceView: View {
    @ObservedObject var m: DeviceManager
    @State private var confirm: String? = nil
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DeviceBanner(m: m)

                HStack(alignment: .top, spacing: 16) {
                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Battery").font(.headline)
                            HStack(spacing: 16) {
                                ZStack {
                                    Ring(fraction: Double(m.details.batteryPercent ?? 0) / 100, color: (m.details.batteryPercent ?? 100) < 20 ? .red : .green)
                                    Text(m.details.batteryPercent.map { "\($0)%" } ?? "—").font(.system(size: 15, weight: .bold)).monospacedDigit()
                                }
                                .frame(width: 70, height: 70)
                                VStack(alignment: .leading, spacing: 6) {
                                    fact("Charging", m.details.isCharging.map { $0 ? "Yes" : "No" } ?? "—")
                                    fact("Health", m.details.batteryHealth.map { "\($0)% of original capacity" } ?? "Not reported")
                                    fact("Charge cycles", m.details.cycleCount.map { Fmt.count($0) } ?? "Not reported")
                                }
                            }
                        }
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Storage").font(.headline)
                            if m.details.totalDiskBytes > 0 {
                                StorageBar(fraction: m.details.usedFraction).frame(height: 12)
                                fact("Used", Fmt.bytes(m.details.totalDiskBytes - m.details.freeDiskBytes))
                                fact("Available", Fmt.bytes(m.details.freeDiskBytes))
                                fact("Capacity", Fmt.bytes(m.details.totalDiskBytes))
                            } else {
                                Text("Not reported").foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Device information").font(.headline)
                            Spacer()
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(m.details.info.map { "\($0.label): \($0.value)" }.joined(separator: "\n"), forType: .string)
                                copied = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
                            } label: { Label(copied ? "Copied" : "Copy All", systemImage: copied ? "checkmark" : "doc.on.doc") }
                                .buttonStyle(.link)
                        }
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], alignment: .leading, spacing: 9) {
                            ForEach(m.details.info) { r in
                                HStack(spacing: 8) {
                                    Image(systemName: r.symbol).frame(width: 18).foregroundStyle(.secondary)
                                    Text(r.label).foregroundStyle(.secondary)
                                    Spacer(minLength: 8)
                                    Text(r.value).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).truncationMode(.middle)
                                        .textSelection(.enabled)
                                }
                                .font(.system(size: 13))
                            }
                        }
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Quick actions").font(.headline)
                        WrapLayout(spacing: 10) {
                            Group {
                                Button { confirm = "restart" } label: { Label("Restart", systemImage: "arrow.clockwise") }.buttonStyle(SoftButtonStyle())
                                Button { confirm = "sleep" } label: { Label("Sleep", systemImage: "moon.fill") }.buttonStyle(SoftButtonStyle())
                                if !m.isAndroid {
                                    Button { m.selection = "nav_backup" } label: { Label("Back Up…", systemImage: "clock.arrow.circlepath") }.buttonStyle(SoftButtonStyle())
                                }
                                Button { m.connect(silent: false) } label: { Label("Refresh Details", systemImage: "arrow.triangle.2.circlepath") }.buttonStyle(SoftButtonStyle())
                                PhoneReportButton(m: m)
                            }
                            .disabled(m.isExporting || m.afcBusy || m.backupRunning || !m.canPower)
                            Button { m.selection = "nav_wipe" } label: { Label("Safe to Wipe?", systemImage: "checklist") }.buttonStyle(SoftButtonStyle())
                                .help("See what to move before you sell or reset it")
                        }
                        SetbackCard(m: m, area: .power)
                        if !m.powerMessage.isEmpty {
                            Text(m.powerMessage).font(.callout).foregroundStyle(.secondary).transition(.opacity)
                        }
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: m.powerMessage)

                Text("Photo library format: \(m.catalogWarnings.isEmpty ? "recognised" : "partly recognised"). This app reads the device's own photo database, which Apple can change in any update; if that happens the app says so instead of showing wrong results.")
                    .font(.caption).foregroundStyle(.secondary)
                    .opacity(m.isAndroid ? 0 : 1)
            }
            .padding(.horizontal, Page.margin).padding(.top, Page.top).padding(.bottom, 20)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(m.deviceName)
        .navigationSubtitle("")
        .confirmationDialog(confirm == "restart" ? "Restart \(m.deviceName)?" : "Put \(m.deviceName) to sleep?",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button(confirm == "restart" ? "Restart" : "Sleep") { if let c = confirm { m.power(c) }; confirm = nil }
            Button("Cancel", role: .cancel) { confirm = nil }
        } message: {
            Text(confirm == "restart" ? "It will disconnect, restart, and reappear here in about a minute. Nothing is erased."
                                      : "The screen turns off. Wake it and unlock to keep using it here.")
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .font(.system(size: 13))
    }
}
