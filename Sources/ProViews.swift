import SwiftUI
import AppKit
import ImageIO

// The Vault, the Android tune-up and PortHop Pro.

/// Shown where a Pro feature would be. Browsing, verifying and restoring from a vault, measuring a phone and undoing a
/// tune-up always stay free: your own files and your phone's settings are never behind a payment.
struct ProLock: View {
    @ObservedObject var m: DeviceManager
    let feature: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: 18)).foregroundStyle(Theme.accentLight)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(feature) is part of PortHop Pro").font(.system(size: 13, weight: .semibold))
                Text(Licence.price).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("About PortHop Pro") { m.selection = "nav_pro" }.buttonStyle(SoftButtonStyle())
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.opacity(0.08)))
    }
}

struct ProView: View {
    @ObservedObject var m: DeviceManager
    @State private var key = ""
    @State private var problem = ""

    private static func look(_ feature: String) -> (String, Color) {
        switch feature {
        case "Vault": return ("archivebox", Color(nsColor: .systemPurple))
        case "Tune-up": return ("gauge.with.dots.needle.67percent", Color(nsColor: .systemOrange))
        case "Hops on plug-in": return ("bolt.fill", Color(nsColor: .systemYellow))
        case "Chat export": return ("bubble.left.and.bubble.right.fill", Color(nsColor: .systemGreen))
        case "Screen recording": return ("record.circle", Color(nsColor: .systemRed))
        default: return ("tablecells", Theme.accent)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(symbol: m.isPro ? "checkmark.seal.fill" : "sparkles", color: m.isPro ? Theme.success : Theme.accent, title: "PortHop Pro", subtitle: Licence.describe(m.licence)) {
                    if !m.isPro {
                        VStack(alignment: .trailing, spacing: 6) {
                            Button("Buy PortHop Pro…") { NSWorkspace.shared.open(Licence.buyURL) }.buttonStyle(PrimaryButtonStyle())
                        }
                    }
                }
                if !m.isPro { Text(Licence.price).font(.system(size: 14, weight: .medium)) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3), spacing: 14) {
                    ForEach(Licence.features, id: \.0) { f in IdeaCard(symbol: Self.look(f.0).0, color: Self.look(f.0).1, title: f.0, text: f.1) }
                }
                Label("Always free: copying, albums and search, the spyware check, the phone report, and getting your files back out of a vault. Undoing a tune-up never needs Pro.", systemImage: "heart.fill")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(m.isPro ? "Your licence key" : "Already have a key?").font(.system(size: 13, weight: .semibold))
                        if m.isPro {
                            Button("Remove the Key from This Mac") { m.removeLicence() }.buttonStyle(SoftButtonStyle())
                        } else {
                            HStack {
                                TextField("PORTHOP-…", text: $key).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                                Button("Unlock") { problem = m.enterLicence(key) ?? ""; if problem.isEmpty { key = "" } }
                                    .buttonStyle(PrimaryButtonStyle()).disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if !problem.isEmpty { Text(problem).font(.caption).foregroundStyle(Theme.danger) }
                        }
                        Text("Keys are checked on this Mac only: nothing is sent anywhere. One key is for up to two of your computers.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button { m.copyDiagnostics() } label: { Label("Copy Diagnostics", systemImage: "doc.on.clipboard") }.buttonStyle(SoftButtonStyle())
                        .help("Copies PortHop's version, macOS, the phone's model and the last problem (nothing personal) for a support message")
                    Button { NSWorkspace.shared.open(Licence.faqURL) } label: { Label("Help with USB and Trust", systemImage: "questionmark.circle") }.buttonStyle(SoftButtonStyle())
                }
            }
            .padding(.horizontal, Page.margin).padding(.top, Page.top).padding(.bottom, 20)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("PortHop Pro")
        .onAppear { m.refreshLicence() }
    }
}

// MARK: - Vault

/// Small pictures of vault files, made off the main thread and kept while the app runs.
final class VaultThumbs: ObservableObject {
    @Published private(set) var images: [String: NSImage] = [:]
    private var loading = Set<String>()
    func image(_ obj: String, root: URL) -> NSImage? {
        if let i = images[obj] { return i }
        guard !loading.contains(obj), ["jpg", "jpeg", "heic", "heif", "png", "dng", "gif"].contains((obj as NSString).pathExtension.lowercased()) else { return nil }
        loading.insert(obj)
        let url = Vault.objectURL(root, name: obj)
        DispatchQueue.global(qos: .utility).async {
            let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 220, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts) else { return }
            let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            DispatchQueue.main.async { self.images[obj] = img }
        }
        return nil
    }
}

struct VaultView: View {
    @ObservedObject var m: DeviceManager
    @StateObject private var thumbs = VaultThumbs()
    @State private var deletedOnly = false
    @State private var selected = Set<String>()
    @State private var removeLocation = false
    @AppStorage("vaultBrowseJPEG") private var browseJPEG = false

    private var shown: [Vault.Entry] { deletedOnly ? m.vaultEntries.filter { $0.deletedOn != nil } : m.vaultEntries }
    private var months: [(String, [Vault.Entry])] {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"
        var order: [String] = []
        var groups: [String: [Vault.Entry]] = [:]
        for e in shown {
            let k = e.taken.map { f.string(from: $0) } ?? "Unknown date"
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(e)
        }
        return order.map { ($0, groups[$0]!) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if m.vaultPlace == nil { intro } else if !m.vaultReachable { missing } else { controls; content }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Page.margin).padding(.top, Page.top).padding(.bottom, 20)
        .navigationTitle("Vault")
        .onAppear { m.refreshVault() }
    }

    private var header: some View {
        PageHeader(symbol: "archivebox", color: Color(nsColor: .systemPurple), title: "Vault", subtitle: headline) {
            if m.vaultPlace != nil { Button("Change…") { choosePlace() }.buttonStyle(SoftButtonStyle()).disabled(m.vaultBusy) }
        }
    }

    private var headline: String {
        guard let root = m.vaultRoot else { return "Every photo and video from your phones, kept once on your drive, with each day's version." }
        guard m.vaultReachable else { return root.path }
        let n = m.vaultStatus.snapshots.count
        return "\(root.path) · \(Fmt.count(m.vaultStatus.objects)) files · \(Fmt.bytes(m.vaultStatus.bytes)) · \(n) snapshot\(n == 1 ? "" : "s")"
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top, spacing: 14) {
                IdeaCard(symbol: "square.on.square.dashed", color: Theme.accent, title: "Each photo once", text: "A backup copies only what the vault doesn't have yet. The same picture on two phones isn't stored twice.")
                IdeaCard(symbol: "calendar", color: Color(nsColor: .systemOrange), title: "Every day kept", text: "Each backup is a dated snapshot, so you can go back to how the library looked on any of them.")
                IdeaCard(symbol: "trash.slash", color: Color(nsColor: .systemGreen), title: "Deleted isn't gone", text: "Photos you delete on the phone stay in the vault, marked as deleted. Originals, edits and Live Photo videos are kept as they are.")
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                Button { choosePlace() } label: { Label("Choose a Drive…", systemImage: "externaldrive.badge.plus") }.buttonStyle(PrimaryButtonStyle())
                Text("PortHop makes a “PortHop Vault” folder on it and never formats the drive.").font(.system(size: 12.5)).foregroundStyle(Theme.secondary)
            }
        }
        .padding(.top, 8)
    }

    private var missing: some View {
        EmptyPage(symbol: "externaldrive.badge.questionmark", title: "The vault's drive isn't connected", text: "Plug in the drive that holds \(m.vaultPlace?.path ?? "the vault"), or choose another place.", color: Theme.warning) {
            Button("Choose Another Place…") { choosePlace() }.buttonStyle(SoftButtonStyle())
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !m.isPro { ProLock(m: m, feature: "Backing up into the vault") }
            HStack(spacing: 10) {
                if m.vaultBusy {
                    ProgressView(value: Double(m.vaultProgress.done), total: Double(max(1, m.vaultProgress.total))).frame(width: 160)
                    Button("Stop") { m.stopVault() }.buttonStyle(SoftButtonStyle())
                } else {
                    Button { m.startVaultBackup() } label: { Label(m.device.map { _ in "Back Up \(m.deviceName) Now" } ?? "Back Up Now", systemImage: "externaldrive.fill.badge.plus") }
                        .buttonStyle(PrimaryButtonStyle()).disabled(!m.isPro || m.device == nil || m.isExporting)
                    Button { m.verifyVault() } label: { Label("Check the Vault", systemImage: "checkmark.seal") }.buttonStyle(SoftButtonStyle())
                        .help("Re-reads 2% of all files plus every file in each phone's latest snapshot, and reports any that changed")
                }
                if let d = m.device {
                    Toggle("Back up \(m.deviceName) by itself when plugged in", isOn: Binding(get: { m.vaultAuto(for: d.udid) }, set: { m.setVaultAuto(d.udid, $0) }))
                        .toggleStyle(.switch).controlSize(.mini).disabled(!m.isPro)
                }
                Spacer()
                if let root = m.vaultRoot {
                    Button { NSWorkspace.shared.open(FileManager.default.fileExists(atPath: root.appendingPathComponent("Browse").path) ? root.appendingPathComponent("Browse") : root) } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }.buttonStyle(SoftButtonStyle())
                }
            }
            SetbackCard(m: m, area: .vault)
            if !m.vaultMessage.isEmpty {
                Text(m.vaultMessage).font(.callout).foregroundStyle(m.vaultMessageIsError ? Theme.danger : Theme.secondary)
            }
            if let root = m.vaultRoot {
                if Vault.canClone(root) {
                    Toggle("In the Browse folder, show HEIC photos as JPEG (takes extra space; the vault keeps the originals)", isOn: $browseJPEG).font(.caption)
                } else {
                    Text("This drive can't clone files (exFAT or similar), so there's no Browse folder in Finder: browse the vault here. A drive formatted as APFS gets a Browse folder that takes no extra space; PortHop never formats drives.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                if m.vaultStatus.devices.count > 1 {
                    Picker("Phone", selection: Binding(get: { m.vaultDevice ?? "" }, set: { m.vaultDevice = $0; m.vaultSnapshot = nil; m.refreshVault() })) {
                        ForEach(m.vaultStatus.devices.sorted { $0.value < $1.value }, id: \.key) { Text($0.value).tag($0.key) }
                    }.labelsHidden()
                }
                List(selection: Binding(get: { m.vaultSnapshot ?? "all" }, set: { m.vaultSnapshot = $0 == "all" ? nil : $0; selected = []; m.refreshVault() })) {
                    Label("Everything kept", systemImage: "tray.full").tag("all")
                    ForEach(m.vaultStatus.snapshots.filter { $0.device == m.vaultDevice }) { s in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.takenAt.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12.5, weight: .medium))
                            Text("\(Fmt.count(s.items)) items · \(s.newItems) new\(s.errors > 0 ? " · \(s.errors) errors" : "")").font(.caption).foregroundStyle(.secondary)
                        }.tag(s.file)
                    }
                }
                .listStyle(.sidebar)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .frame(width: 230)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(Fmt.count(shown.count)) items\(selected.isEmpty ? "" : " · \(selected.count) selected")").font(.callout).foregroundStyle(.secondary)
                    if m.vaultSnapshot == nil { Toggle("Deleted on the phone only", isOn: $deletedOnly).toggleStyle(.checkbox).font(.callout) }
                    Spacer()
                    Toggle("Remove location", isOn: $removeLocation).toggleStyle(.checkbox).font(.callout)
                        .help("Wipes the GPS position from the copies; the vault keeps it")
                    Button(selected.isEmpty ? "Copy All Shown to a Folder…" : "Copy \(selected.count) to a Folder…") { exportShown() }
                        .buttonStyle(SoftButtonStyle()).disabled(shown.isEmpty || m.vaultBusy)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                        ForEach(months, id: \.0) { month in
                            Section {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                                    ForEach(month.1) { e in tile(e) }
                                }
                            } header: {
                                Text(month.0).font(.system(size: 13, weight: .semibold)).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).background(.background.opacity(0.9))
                            }
                        }
                    }
                }
            }
        }
    }

    private func tile(_ e: Vault.Entry) -> some View {
        let on = selected.contains(e.id)
        return VStack(spacing: 3) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised)
                if let root = m.vaultRoot, let obj = e.files["edited"] ?? e.original, let img = thumbs.image(obj, root: root) {
                    Image(nsImage: img).resizable().scaledToFill().frame(width: 92, height: 92).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Image(systemName: e.kind == "video" ? "film" : "photo").font(.system(size: 22)).foregroundStyle(Theme.faint)
                }
                HStack(spacing: 2) {
                    if e.files["live"] != nil { badge("livephoto") }
                    if e.files["edited"] != nil { badge("wand.and.stars") }
                    if e.deletedOn != nil { badge("trash") }
                }.padding(4)
            }
            .frame(width: 92, height: 92)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(on ? Theme.accent : .clear, lineWidth: 3))
            Text(e.name).font(.system(size: 10)).lineLimit(1).truncationMode(.middle).frame(width: 92)
        }
        .help(e.deletedOn.map { "Deleted on the phone on \($0.formatted(date: .abbreviated, time: .omitted)); kept in the vault" } ?? (e.albums.isEmpty ? e.name : "\(e.name) · \(e.albums.joined(separator: ", "))"))
        .onTapGesture { if on { selected.remove(e.id) } else { selected.insert(e.id) } }
        .contextMenu {
            if let root = m.vaultRoot, let obj = e.original {
                Button("Open") { NSWorkspace.shared.open(Vault.objectURL(root, name: obj)) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Vault.objectURL(root, name: obj)]) }
            }
        }
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.white).padding(3).background(Circle().fill(.black.opacity(0.55)))
    }

    private func choosePlace() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Use for the Vault"
        p.message = "Choose an external drive (or a folder on it). PortHop makes a “PortHop Vault” folder there."
        if p.runModal() == .OK, let url = p.url { m.setVaultPlace(url) }
    }

    private func exportShown() {
        let list = selected.isEmpty ? shown : shown.filter { selected.contains($0.id) }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Copy Here"
        p.message = "The files go into year and month folders, with their original names. Nothing is overwritten."
        if p.runModal() == .OK, let url = p.url { m.exportVault(list, to: url, removeLocation: removeLocation) }
    }
}

// MARK: - Tune-up

struct TuneUpView: View {
    @ObservedObject var m: DeviceManager
    @State private var ticked = Set<String>()
    @State private var remove = Set<String>()
    @State private var doneSwitches = Set<Int>()
    @State private var confirm = false
    @State private var confirmUndo = false
    @State private var seeded = false

    private var chosen: [TuneUp.Candidate] { m.tuneCandidates.filter { ticked.contains($0.id) && $0.status == .available } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(symbol: "gauge.with.dots.needle.67percent", color: Color(nsColor: .systemOrange), title: "Tune-up",
                           subtitle: m.tuneProfile?.name ?? (m.tuneState == nil ? "Measures the phone, switches off ad and extra apps, and undoes it all in one click." :
                            "PortHop has no profile for \(m.tuneState?.manufacturer ?? "this phone") yet. Measuring works; switching apps off is for Xiaomi, Redmi and POCO phones for now."))
                if !m.isAndroid {
                    EmptyPage(symbol: "gauge.with.dots.needle.67percent", title: "For Android phones", text: "iPhones don't let a computer switch apps off. Connect an Android phone to use Tune-up.", color: Color(nsColor: .systemOrange)) { EmptyView() }
                        .padding(.top, 60)
                } else {
                    if !m.isPro { ProLock(m: m, feature: "Switching apps off") }
                    actions
                    SetbackCard(m: m, area: .tune)
                    if !m.tuneMessage.isEmpty {
                        HStack(spacing: 8) {
                            if m.tuneBusy { ProgressView().controlSize(.small) }
                            Text(m.tuneMessage).foregroundStyle(m.tuneMessageIsError ? Theme.danger : Theme.secondary).fixedSize(horizontal: false, vertical: true)
                        }.font(.callout)
                    }
                    measurements
                    if let p = m.tuneProfile { checklist(p) }
                }
            }
            .padding(.horizontal, Page.margin).padding(.top, Page.top).padding(.bottom, 20)
        }
        .navigationTitle("Tune-up")
        .onAppear { if m.tuneState == nil { m.loadTuneUp() } }
        .onChange(of: m.tuneCandidates) { list in
            if !seeded, !list.isEmpty { ticked = Set(list.filter(\.tickedByDefault).map(\.id)); seeded = true }
            ticked = ticked.filter { id in list.contains { $0.id == id && $0.status == .available } }
        }
        .confirmationDialog("Switch off \(chosen.count) item\(chosen.count == 1 ? "" : "s") on \(m.deviceName)?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Switch Off") { m.applyTuneUp(chosen.map { TuneUp.Choice(item: $0.item, removeForUser: remove.contains($0.id)) }) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each change is written to the undo journal first. Apps are switched off for your user only; Undo All turns them back on.\n\n" + chosen.map { $0.item.package ?? $0.item.what }.joined(separator: "\n"))
        }
        .confirmationDialog("Undo every tune-up change on \(m.deviceName)?", isPresented: $confirmUndo, titleVisibility: .visible) {
            Button("Undo All") { m.undoTuneUp() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button { m.measureTuneUp(after: false) } label: { Label(m.tuneBefore == nil ? "Measure" : "Measure Again From Scratch", systemImage: "gauge.with.dots.needle.33percent") }
                .buttonStyle(SoftButtonStyle()).disabled(m.tuneBusy || m.tuneState == nil)
            if m.tuneJournal != nil {
                Button { m.measureTuneUp(after: true) } label: { Label("Measure After", systemImage: "gauge.with.dots.needle.67percent") }.buttonStyle(SoftButtonStyle()).disabled(m.tuneBusy)
            }
            Button { confirm = true } label: { Label("Switch Off \(chosen.count)…", systemImage: "power") }
                .buttonStyle(PrimaryButtonStyle()).disabled(!m.isPro || chosen.isEmpty || m.tuneBusy || (m.tuneState?.battery ?? 0) < TuneUp.minimumBattery)
            if m.tuneOutstanding > 0 {
                Button { confirmUndo = true } label: { Label("Undo All (\(m.tuneOutstanding))", systemImage: "arrow.uturn.backward") }.buttonStyle(SoftButtonStyle()).disabled(m.tuneBusy)
            }
            Spacer()
            Button { m.loadTuneUp() } label: { Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly) }.help("Refresh").buttonStyle(SoftButtonStyle()).disabled(m.tuneBusy)
        }
    }

    private var measurements: some View {
        HStack(spacing: 12) {
            stat("Late frames, home screen", m.tuneBefore?.launcherJank, m.tuneAfter?.launcherJank) { String(format: "%.1f%%", $0) }
            stat("Late frames, Settings", m.tuneBefore?.settingsJank, m.tuneAfter?.settingsJank) { String(format: "%.1f%%", $0) }
            stat("Free memory", m.tuneBefore.map { Double($0.freeRAMKB) }, m.tuneAfter.map { Double($0.freeRAMKB) }) { "\(Int($0 / 1024)) MB" }
            stat("Programs running", m.tuneBefore.map { Double($0.processes) }, m.tuneAfter.map { Double($0.processes) }) { "\(Int($0))" }
        }
        .overlay(alignment: .bottomLeading) {
            if let b = m.tuneState?.battery, b < TuneUp.minimumBattery {
                Text("Battery at \(b)%: charge to \(TuneUp.minimumBattery)% before switching anything off.").font(.caption).foregroundStyle(Theme.warning).offset(y: 18)
            }
        }
    }

    private func stat(_ title: String, _ before: Double?, _ after: Double?, _ f: (Double) -> String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(before.map(f) ?? "—").font(.system(size: 18, weight: .semibold)).monospacedDigit()
                    if let after {
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                        Text(f(after)).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.success).monospacedDigit()
                    }
                }
            }
        }
    }

    private func checklist(_ p: TuneUp.Profile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dry run: nothing changes until you choose Switch Off. \(p.about)").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(m.tuneCandidates) { c in
                HStack(alignment: .top, spacing: 10) {
                    Toggle("", isOn: Binding(get: { ticked.contains(c.id) }, set: { if $0 { ticked.insert(c.id) } else { ticked.remove(c.id) } }))
                        .toggleStyle(.checkbox).labelsHidden().disabled(c.status != .available)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(c.item.package ?? "Animations").font(.system(size: 12.5, weight: .medium, design: c.item.package == nil ? .default : .monospaced))
                            tag(c.item.risk == "safe" ? "low risk" : "caution", c.item.risk == "safe" ? Theme.success : Theme.warning)
                            if !c.item.verified { tag("not yet checked on a real phone", Theme.secondary) }
                            if c.status != .available { tag(c.status.rawValue, Theme.secondary) }
                        }
                        Text(c.item.what + (c.item.action == "animation" ? " Now: \(c.current)." : "")).font(.caption).foregroundStyle(.secondary)
                        if ticked.contains(c.id), c.item.action == "disable" {
                            Toggle("Remove for this user instead of switching off (undo reinstalls it from the phone)", isOn: Binding(get: { remove.contains(c.id) },
                                   set: { if $0 { remove.insert(c.id) } else { remove.remove(c.id) } })).toggleStyle(.checkbox).font(.caption)
                        }
                    }
                }
            }
            if !p.adSwitches.isEmpty {
                Text("Ad switches only you can turn off, on the phone").font(.system(size: 13, weight: .semibold)).padding(.top, 6)
                ForEach(Array(p.adSwitches.enumerated()), id: \.offset) { i, s in
                    Toggle(s, isOn: Binding(get: { doneSwitches.contains(i) }, set: { if $0 { doneSwitches.insert(i) } else { doneSwitches.remove(i) } }))
                        .toggleStyle(.checkbox).font(.caption)
                }
            }
            Text("Never touched, whatever the list says: the system interface, phone calls, Google Play services and the Play Store, package installers, Settings, security and permission apps, and the launcher and keyboard you're using.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .medium)).foregroundStyle(color).padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.12)))
    }
}
