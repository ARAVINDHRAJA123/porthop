import SwiftUI

// After a copy: carrying on when it stopped, and removing from the iPhone what was copied.

/// Removing one copy's items from the iPhone. It stays with the copy until its window closes, so trying again carries on.
struct Removal {
    let copy: UUID
    var stage: PhoneCamera.Stage?
    /// Items gone from the phone so far, over all tries.
    var gone = Set<Int64>()
    var stay: [Cleanup.Stay: Int] = [:]
    var trouble: Trouble?
    var stopped = false
}

extension DeviceManager {
    // MARK: Carrying on

    /// Runs a copy again to the same place with the same options. Items that are there already are skipped.
    func copyAgain(_ s: ExportSummary, to folder: URL? = nil, withEdits: Bool = false) {
        var o = s.options ?? options
        var items = s.assets.isEmpty ? s.report.map(\.asset) : s.assets
        if (!o.skipExisting || (folder != nil && s.stoppedShort)) && !withEdits {
            // Copying everything again would make doubles of what arrived, here or in the other folder.
            let arrived = Set(s.report.filter { $0.status == .copied || $0.status == .skipped }.map(\.asset.id))
            items = items.filter { !arrived.contains($0.id) }
        }
        if withEdits { o.editedVersions = true; o.includeLiveVideo = true; o.skipExisting = true }
        guard !items.isEmpty, !isExporting, isBack(s.deviceID) else { return }
        removal = nil
        summary = nil
        let run = { [self] in
            if let phone = s.androidTarget { startAndroidHop(items, to: phone, albumName: o.albumName, options: o) }
            else { startExport(items, to: folder ?? s.destination, albumName: o.albumName, options: o) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: run)   // after the window has slid away
    }

    // MARK: Removing

    /// The copy without the items already removed from the phone because of it: what a second look has left to do.
    func remaining(_ s: ExportSummary) -> ExportSummary {
        guard removedAfter.contains(s.id) else { return s }
        let there = Set(allAlbums.flatMap(\.assets).map(\.id))
        var left = s
        left.report = s.report.filter { there.contains($0.asset.id) }
        return left
    }

    /// Removes the items whose copy is confirmed through the camera interface. Run again, it carries on with what is left.
    func removeCopied(_ s: ExportSummary) {
        guard let device, !device.isAndroid, device.udid == s.deviceID, !cleanupBusy, let options = s.options else { return }
        var r = removal?.copy == s.id ? removal! : Removal(copy: s.id)
        r.trouble = nil
        r.stopped = false
        r.stage = .looking
        removal = r
        cleanupBusy = true
        let gone = r.gone, kind = deviceKind, s = remaining(s)
        Task.detached {
            let plan = Cleanup.review(s, options: options)
            await MainActor.run {
                let ready = plan.ready.filter { !gone.contains($0.id) }
                self.removal?.stay = plan.stay
                guard !ready.isEmpty else { self.endRemoval(); return }
                var files: [Int64: [Cleanup.CameraFile]] = [:]
                let choose: ([Cleanup.CameraFile]) -> [Cleanup.CameraFile] = { offered in
                    let m = Cleanup.match(ready, files: offered, liveVideos: options.includeLiveVideo)
                    files = m.remove
                    self.removal?.stay.merge(m.stay) { $0 + $1 }
                    return m.remove.values.flatMap { $0 }
                }
                let stage: (PhoneCamera.Stage) -> Void = { self.removal?.stage = $0 }
                let done: (PhoneCamera.Outcome) -> Void = { out in
                    self.removal?.gone.formUnion(files.filter { $0.value.contains { out.gone.contains($0) } }.keys)
                    self.removal?.stopped = out.failure == .cancelled
                    self.removal?.trouble = out.failure.flatMap { Self.trouble($0, kind) }
                    if out.failure != nil && files.isEmpty { self.removal?.stay = plan.stay }
                    self.endRemoval()
                    if !out.gone.isEmpty { self.removedAfter.insert(s.id) }
                    if let gone = self.removal?.gone, !out.gone.isEmpty { self.forget(gone); self.connect(silent: true, without: gone) }
                }
                #if UITEST
                if let how = testEnv("CAMERA") { PhoneCamera.played(how, assets: ready, choose: choose, stage: stage, done: done); return }
                #endif
                PhoneCamera.shared.remove(udid: device.udid, name: self.deviceName, choose: choose, stage: stage, done: done)
            }
        }
    }

    func stopRemoval() { PhoneCamera.shared.cancel() }

    private func endRemoval() {
        cleanupBusy = false
        removal?.stage = nil
    }

    private static func trouble(_ f: PhoneCamera.Failure, _ kind: String) -> Trouble? {
        switch f {
        case .cancelled: return nil
        case .locked: return Trouble(.locked, why: "It stayed locked, so nothing more was removed.", phone: kind)
        case .unplugged: return Trouble(.unplugged, why: "It was disconnected before this finished.", phone: kind)
        case .notShowing: return Trouble(.notShowing, why: "It is connected, but macOS didn't give PortHop its photo list.", phone: kind)
        case .iCloudPhotos: return Trouble(.iCloudPhotos, why: "Nothing was removed.", phone: kind)
        case .stoppedAnswering: return Trouble(.unknown, why: "The \(kind) stopped answering while its photos were open.", phone: kind)
        case .refused(let said): return Trouble(.unknown, why: "The \(kind) refused: \(said)", phone: kind)
        }
    }
}

// MARK: - In the summary

/// The part of the copy summary that removes the copied items: the button, what is happening, how it ended and what to do next.
struct RemovalSection: View {
    @ObservedObject var m: DeviceManager
    let summary: ExportSummary
    @State private var asking = false
    @State private var plan: (ready: Int, stay: [Cleanup.Stay: Int]) = (0, [:])
    @State private var checking = false

    private var back: Bool { m.isBack(summary.deviceID) }
    private var state: Removal? { m.removal?.copy == summary.id ? m.removal : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let r = state {
                if let stage = r.stage { running(stage) } else { ended(r) }
            } else if m.removedAfter.contains(summary.id) && m.remaining(summary).report.allSatisfy({ $0.status != .copied && $0.status != .skipped }) {
                Label("The copied items were removed from the \(m.deviceKind).", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(Theme.success)
            } else {
                Button { check() } label: {
                    if checking { ProgressView().controlSize(.small) } else { Label("Remove the Copied Items from the \(m.deviceKind)…", systemImage: "trash") }
                }
                .buttonStyle(SoftButtonStyle()).disabled(checking || m.cleanupBusy || !back)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeInOut(duration: 0.2), value: state?.stage == nil)
        .confirmationDialog("Remove \(Fmt.count(plan.ready)) item\(plan.ready == 1 ? "" : "s") from \(m.deviceName)?", isPresented: $asking, titleVisibility: .visible) {
            Button("Remove from \(m.deviceKind)", role: .destructive) { m.removeCopied(summary) }
            Button("Keep Them", role: .cancel) {}
        } message: {
            Text("Each one has a complete copy in “\(summary.destination.lastPathComponent)”."
                 + (plan.stay.isEmpty ? "" : " \(Fmt.count(plan.stay.values.reduce(0, +))) more will stay, because their copy isn't complete.")
                 + (summary.options?.editedVersions == true ? " For photos you edited, your copy is the edited version; the one from before the edit is removed too." : "")
                 + " Keep the \(m.deviceKind) unlocked. PortHop can't bring removed items back; they may still be in Recently Deleted on the \(m.deviceKind).")
        }
    }

    /// Checks the copies first, so the question can say how many go and how many stay.
    private func check() {
        guard let o = summary.options else { return }
        checking = true
        let s = m.remaining(summary)
        Task.detached {
            let p = Cleanup.review(s, options: o)
            await MainActor.run {
                checking = false
                plan = (p.ready.count, p.stay)
                if p.ready.isEmpty { m.removeCopied(s) } else { asking = true }   // nothing to ask: show why they stay
            }
        }
    }

    private func running(_ stage: PhoneCamera.Stage) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    if stage == .locked { Image(systemName: "lock.fill").foregroundStyle(Theme.warning) } else { ProgressView().controlSize(.small) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(headline(stage)).font(.headline).monospacedDigit()
                        Text(detail(stage)).font(.callout).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Stop") { m.stopRemoval() }.buttonStyle(SoftButtonStyle())
                }
                if case .removing(let n, let total) = stage { GlowProgressBar(fraction: Double(n) / Double(max(1, total))) }
            }
        }
    }

    private func headline(_ s: PhoneCamera.Stage) -> String {
        switch s {
        case .looking: return "Looking for the \(m.deviceKind)…"
        case .locked: return "Unlock your \(m.deviceKind)"
        case .opening: return "Opening its photo list…"
        case .reading(let n): return "Reading its photo list… \(Fmt.count(n))"
        case .removing(let n, let total): return "Removing \(Fmt.count(min(n + 1, total))) of \(Fmt.count(total))…"
        }
    }

    private func detail(_ s: PhoneCamera.Stage) -> String {
        switch s {
        case .looking: return "Keep it plugged in and unlocked. If macOS asks to let PortHop use it, choose Allow."
        case .locked: return "Enter its passcode, and tap Trust if it asks. This carries on by itself."
        case .opening, .reading: return "Keep it unlocked. Nothing is removed yet."
        case .removing: return "Keep it plugged in and unlocked."
        }
    }

    @ViewBuilder private func ended(_ r: Removal) -> some View {
        let stayed = r.stay.filter { $0.value > 0 }.sorted { $0.key.rawValue < $1.key.rawValue }
        if !r.gone.isEmpty {
            Label("Removed \(Fmt.count(r.gone.count)) item\(r.gone.count == 1 ? "" : "s") from the \(m.deviceKind).", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium)).foregroundStyle(Theme.success)
        } else if r.trouble == nil {
            Label(r.stopped ? "Stopped. Nothing was removed." : "Nothing was removed.", systemImage: "info.circle.fill").font(.callout.weight(.medium)).foregroundStyle(Theme.secondary)
        }
        if let t = r.trouble {
            TroubleCard(trouble: t) { if t.cause != .iCloudPhotos { RetryButton(m: m, device: summary.deviceID) { m.removeCopied(summary) } } }
        } else if r.stopped {
            Button { m.removeCopied(summary) } label: { Label("Carry On Removing", systemImage: "arrow.clockwise") }.buttonStyle(SoftButtonStyle()).disabled(!back)
        }
        if !stayed.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(stayed, id: \.key) { why, n in
                    Label { Text(Self.reason(why, n, m.deviceKind)).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "hand.raised.fill").foregroundStyle(Theme.warning) }
                        .font(.callout)
                }
            }
            if r.stay[.edited, default: 0] + r.stay[.live, default: 0] > 0 {
                Button { m.copyAgain(summary, withEdits: true) } label: { Label("Copy the Missing Parts", systemImage: "square.and.arrow.down") }
                    .buttonStyle(SoftButtonStyle()).disabled(!back || m.isExporting)
                    .help("Copies the edited versions and Live Photo videos to the same folder. Then these can be removed too.")
            } else if r.stay[.unconfirmed, default: 0] + r.stay[.changed, default: 0] > 0 {
                Button { m.copyAgain(summary) } label: { Label("Copy Them Again", systemImage: "arrow.clockwise") }.buttonStyle(SoftButtonStyle()).disabled(!back || m.isExporting)
            }
        }
    }

    static func reason(_ why: Cleanup.Stay, _ n: Int, _ kind: String) -> String {
        let one = n == 1, them = one ? "1 stayed" : "\(Fmt.count(n)) stayed"
        switch why {
        case .edited: return "\(them): edited on the \(kind), and only the original was copied."
        case .live: return "\(them): \(one ? "a Live Photo" : "Live Photos") whose moving part wasn't copied."
        case .unconfirmed: return "\(them): the copy is missing from the folder or isn't complete."
        case .more: return "\(them): the \(kind) holds another version (an edit or a RAW) that wasn't copied."
        case .changed: return "\(them): changed on the \(kind) since the copy."
        case .hidden: return "\(them): in the Hidden album, which only the \(kind) itself can empty."
        case .notOffered: return "\(them): the \(kind) doesn't offer \(one ? "it" : "them") to a Mac. Delete \(one ? "it" : "them") in its Photos app."
        }
    }
}

#if UITEST
extension PhoneCamera {
    /// Plays the phone for checks on screen: PORTHOP_CAMERA=ok | locked | missing | icloud. A second try always works.
    static var tries = 0
    static func played(_ how: String, assets: [PhotoAsset], choose: ([Cleanup.CameraFile]) -> [Cleanup.CameraFile], stage: @escaping (Stage) -> Void, done: @escaping (Outcome) -> Void) {
        tries += 1
        let files = assets.map { Cleanup.CameraFile(folder: "202411_a", name: "X\($0.id)." + Cleanup.ext($0.filename), size: $0.fileSize, id: $0.uuid.uppercased()) }
        var out = Outcome(offered: files.count), at = 0.0
        func after(_ s: Double, _ run: @escaping () -> Void) { at += s; DispatchQueue.main.asyncAfter(deadline: .now() + at, execute: run) }
        stage(.looking)
        if tries == 1, how == "missing" || how == "icloud" { after(3) { out.failure = how == "icloud" ? .iCloudPhotos : .notShowing; done(out) }; return }
        if tries == 1, how == "locked" { after(1.5) { stage(.locked) }; after(6) { stage(.opening) } }
        after(0.6) { stage(.reading(files.count)) }
        let chosen = choose(files)
        for n in stride(from: 0, to: chosen.count, by: max(1, chosen.count / 8)) { after(0.5) { stage(.removing(n, chosen.count)) } }
        after(0.5) { out.gone = Set(chosen); done(out) }
    }
}
#endif
