import SwiftUI
import AppKit

// Failures on screen: which page has one, the card with its steps, and the button that tries again.

/// A failure on one page, and how to try the same thing again.
struct Setback {
    enum Area: String { case files, backup, apps, music, vault, tune, spy, wipe, power, data, wireless, androidSetup }
    let trouble: Trouble
    let label: String
    /// The device it was for: trying again waits until that one is back.
    let device: String?
    /// The page itself couldn't be read, so reading it again replaces this. A failed job stays until it is tried again or dismissed.
    var loading = false
    let retry: (@MainActor () -> Void)?
}

extension DeviceManager {
    var phoneWord: String { isAndroid ? "phone" : deviceKind }

    /// Shows what went wrong on that page, with its steps and a button that runs `retry`.
    func stuck(_ area: Setback.Area, _ why: String, cause: Trouble.Cause? = nil, label: String = "Try Again", needsDevice: Bool = true, loading: Bool = false, retry: (@MainActor () -> Void)?) {
        if loading, let s = setbacks[area], !s.loading { return }
        let t = cause.map { Trouble($0, why: why, phone: phoneWord) } ?? Trouble(why, phone: phoneWord)
        lastError = why
        setbacks[area] = Setback(trouble: t, label: label, device: needsDevice ? device?.udid : nil, loading: loading, retry: t.canRetry ? retry : nil)
    }

    func clearSetback(_ area: Setback.Area, loading: Bool = false) {
        if let s = setbacks[area], !loading || s.loading { setbacks[area] = nil }
        if !loading { carryOn[area] = nil }
    }

    func retrySetback(_ area: Setback.Area) {
        guard let s = setbacks[area] else { return }
        setbacks[area] = nil
        s.retry?()
    }

    /// Whether the device a failure was about is connected and answering again.
    func isBack(_ udid: String?) -> Bool { udid == nil || (device?.udid == udid && isReady) }
}

// MARK: - The card

/// What went wrong, numbered steps, and the buttons that get past it.
struct TroubleCard<Buttons: View>: View {
    let trouble: Trouble
    var showsWhy = true
    var close: (() -> Void)?
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                VStack(alignment: .leading, spacing: 3) {
                    Text(trouble.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    if showsWhy && !trouble.why.isEmpty {
                        Text(trouble.why).font(.callout).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                Spacer(minLength: 0)
                if let close {
                    Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(Theme.secondary).help("Dismiss").accessibilityLabel("Dismiss")
                }
            }
            if !trouble.steps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(trouble.steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(i + 1)").font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(Theme.warning)
                                .frame(width: 20, height: 20).background(Circle().fill(Theme.warning.opacity(0.16)))
                            Text(step).font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons(); privacy }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) { buttons() }
                    privacy
                }
                VStack(alignment: .leading, spacing: 10) { buttons(); privacy }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.warning.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.warning.opacity(0.35), lineWidth: 1))
    }

    @ViewBuilder private var privacy: some View {
        if let url = trouble.settings {
            Button { NSWorkspace.shared.open(url) } label: { Label("Open Privacy Settings", systemImage: "gearshape") }.buttonStyle(SoftButtonStyle())
        }
    }
}

/// "Try Again", which waits (and says so) until the device it needs is connected and answering.
struct RetryButton: View {
    @ObservedObject var m: DeviceManager
    var label = "Try Again"
    var device: String?
    /// Something else it waits for, such as a drive.
    var missing: String?
    let action: () -> Void

    var body: some View {
        let back = m.isBack(device), ready = back && missing == nil
        Button(action: action) { Label(label, systemImage: "arrow.clockwise") }.buttonStyle(PrimaryButtonStyle()).disabled(!ready)
        if !ready {
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text(back ? missing ?? "" : "Waiting for the \(m.deviceKind)…").font(.callout).foregroundStyle(Theme.secondary).lineLimit(1).fixedSize() }
        }
    }
}

/// The failure of one page, if it has one.
struct SetbackCard: View {
    @ObservedObject var m: DeviceManager
    let area: Setback.Area

    var body: some View {
        if let s = m.setbacks[area] {
            TroubleCard(trouble: s.trouble, close: { m.clearSetback(area) }) {
                if s.retry != nil { RetryButton(m: m, label: s.label, device: s.device) { m.retrySetback(area) } }
            }
            .transition(.opacity)
        }
    }
}

/// The same in a narrow column: what it was, the button, and the steps one click away.
struct SetbackNote: View {
    @ObservedObject var m: DeviceManager
    let area: Setback.Area
    @State private var steps = false

    var body: some View {
        if let s = m.setbacks[area] {
            VStack(spacing: 8) {
                Label(s.trouble.title, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.warning)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if !s.trouble.why.isEmpty { Text(s.trouble.why).font(.caption2).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
                if s.retry != nil { RetryButton(m: m, label: s.label, device: s.device) { m.retrySetback(area) } }
                Button("What to do") { steps = true }.buttonStyle(.link).font(.caption)
                    .popover(isPresented: $steps) { SetbackCard(m: m, area: area).padding(14).frame(width: 420) }
            }
            .padding(.top, 8)
        }
    }
}

/// The photo library couldn't be read, though the device is connected: what to do, and reading it again.
struct LibraryTrouble: View {
    @ObservedObject var m: DeviceManager
    let why: String
    var body: some View {
        TroubleCard(trouble: Trouble(.locked, why: why, phone: m.phoneWord)) {
            Button { m.connect(silent: false) } label: { Label("Read the Photos Again", systemImage: "arrow.clockwise") }
                .buttonStyle(PrimaryButtonStyle()).disabled(m.backupRunning || m.isExporting || m.afcBusy)
        }
    }
}
