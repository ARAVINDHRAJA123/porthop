import SwiftUI
import AppKit

// The copy sheet before a copy and the summary after it.

// MARK: - Export sheet

struct ExportSheet: View {
    @ObservedObject var m: DeviceManager
    let request: DeviceManager.ExportRequest
    @Environment(\.dismiss) private var dismiss
    @State private var destination: URL?
    @State private var volumes: [VolumeInfo] = []
    @State private var showMore = false

    @State private var totalBytes: Int64 = 0
    @State private var liveCount = 0
    @State private var heicCount = 0
    @State private var hugeCount = 0
    @State private var editedCount = 0
    @State private var cloudCount = 0
    @State private var saveHop = false
    @State private var autoHop = false
    @State private var hopName = ""
    @State private var freeBytes: Int64? = nil
    @State private var destinationFormat = ""
    @State private var androidJPEG = true
    @State private var removeAfter = false
    private var target: Device? { request.androidTarget }
    /// What is in the chosen folder already and what is new; nil until it has been looked through.
    @State private var count: Already.Count?
    private var countKey: String {
        let o = m.options
        return "\(destination?.path ?? "")|\(o.skipExisting)|\(o.editedVersions)|\(o.includeLiveVideo)|\(o.convertHEIC)|\(o.useOriginalNames)|\(o.subfolder.rawValue)|\(o.folderPattern)|\(o.namePattern)"
    }
    private var lowSpace: Bool {
        guard target == nil, let f = freeBytes else { return false }
        return f < (count?.room ?? totalBytes + 500_000_000)
    }
    private var allThere: Bool { count.map { $0.new == 0 && $0.there > 0 } ?? false }
    private var copyLabel: String {
        guard let c = count, c.there > 0 else { return "Copy \(Fmt.count(request.assets.count)) Item\(request.assets.count == 1 ? "" : "s")" }
        return c.new == 0 ? "Continue" : "Copy \(Fmt.count(c.new)) New Item\(c.new == 1 ? "" : "s")"
    }
    private var fatProblem: Bool {
        guard destination != nil, hugeCount > 0 else { return false }
        let f = destinationFormat.lowercased()
        return f.contains("fat32") || f.contains("ms-dos")
    }
    private var folderName: String { "\(m.deviceName) Photos".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                IconTile(symbol: "square.and.arrow.down.fill", color: Theme.accent, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(request.title).font(.system(size: 19, weight: .bold))
                    Text(allThere ? "Nothing new to copy. Nothing is removed from your \(m.deviceKind)." : "\(Fmt.bytes(count?.newBytes ?? totalBytes)) to copy. Nothing is removed from your \(m.deviceKind).")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            if let target {
                sectionTitle("1", "Straight to the Android phone")
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "smartphone").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.deviceNames[target.udid] ?? "Android phone").font(.headline)
                                Text("Into DCIM › PortHop › \(Pattern.safe(request.albumName).isEmpty ? "From iPhone" : Pattern.safe(request.albumName)), where its Gallery and Google Photos find them.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        option("Convert HEIC photos to JPEG", "Every Android phone can show JPEG; some older ones can't open HEIC.", $androidJPEG)
                    }
                }
            } else {
            sectionTitle("1", "Where should the copies go?")
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: destination == nil ? "folder.badge.questionmark" : "folder.fill")
                            .font(.title2).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(destination?.lastPathComponent ?? "No folder chosen yet").font(.headline)
                            if let destination {
                                Text((destination.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                        Spacer()
                        Button(destination == nil ? "Choose Folder…" : "Change…") { choose() }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            quick("photo.on.rectangle", "Pictures", nil, enabled: true) {
                                destination = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent(folderName)
                            }
                            ForEach(volumes) { v in
                                quick("externaldrive.fill", v.name, v.readOnly ? "read-only" : "\(Fmt.bytes(v.free)) free", enabled: !v.readOnly) {
                                    destination = v.url.appendingPathComponent(folderName)
                                }
                                .help(v.readOnly ? "This drive can't be written to from a Mac (\(v.format)). Reformat it as exFAT or APFS to use it."
                                                 : "\(v.format) · a “\(folderName)” folder will be created on this drive")
                            }
                        }
                    }
                    if let c = count, c.there > 0 {
                        notice(c.new == 0 ? "\(c.there == 1 ? "It is" : "All \(Fmt.count(c.there)) are") in this folder already."
                                          : "\(Fmt.count(c.there)) \(c.there == 1 ? "is" : "are") in this folder already. \(Fmt.count(c.new)) \(c.new == 1 ? "is" : "are") new (\(Fmt.bytes(c.newBytes))).",
                               "checkmark.circle.fill", .green)
                    } else if destination != nil && count == nil {
                        notice("Checking what is there already…", "magnifyingglass", .secondary)
                    }
                    if let free = freeBytes, count != nil || !lowSpace {
                        notice(lowSpace ? "Not enough room: \(Fmt.bytes(free)) free, about \(Fmt.bytes(count?.room ?? totalBytes)) needed. Make room, or choose another folder."
                                        : "\(Fmt.bytes(free)) free here — enough room.",
                               lowSpace ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", lowSpace ? .orange : .green)
                    }
                    if fatProblem {
                        notice("\(hugeCount) item\(hugeCount == 1 ? " is" : "s are") larger than 4 GB, which this drive's format (FAT32) can't hold. Use an exFAT or APFS drive.",
                               "exclamationmark.triangle.fill", .orange)
                    }
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: destination)

            }
            sectionTitle("2", "Options")
            VStack(alignment: .leading, spacing: 12) {
                option("Skip items already in this folder", "Safe to run again: anything copied before is left alone, not duplicated.", $m.options.skipExisting)
                if editedCount > 0 {
                    option("Copy edited versions", "\(Fmt.count(editedCount)) item\(editedCount == 1 ? " was" : "s were") edited in Photos. Copy the edited look instead of the original where the edit is on the device.", $m.options.editedVersions)
                }
                if cloudCount > 0 {
                    notice("\(Fmt.count(cloudCount)) item\(cloudCount == 1 ? " is" : "s are") stored only in iCloud, not on the \(m.deviceKind), so \(cloudCount == 1 ? "it" : "they") can't be copied over USB. Turn off “Optimise Storage” in the \(m.deviceKind)'s Photos settings to bring \(cloudCount == 1 ? "it" : "them") back first.",
                           "icloud.slash", .orange)
                }
                if liveCount > 0 {
                    option("Include Live Photo videos", "Also saves the short motion clip for \(Fmt.count(liveCount)) Live Photo\(liveCount == 1 ? "" : "s").", $m.options.includeLiveVideo)
                }
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showMore.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).rotationEffect(.degrees(showMore ? 90 : 0))
                        Text("More options")
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                if showMore {
                    VStack(alignment: .leading, spacing: 12) {
                        option("Show the date taken in Finder", "Sets each file's date to when the photo was taken.", $m.options.setDates)
                        if heicCount > 0 {
                            option("Convert HEIC photos to JPEG", "Only needed for apps that can't open HEIC. Slower.", $m.options.convertHEIC)
                        }
                        option("Use original camera filenames", "The name the photo had when it was taken or imported.", $m.options.useOriginalNames)
                        option("Remove location from the copies", "Wipes where each photo and video was taken. Nothing is re-encoded, so quality is untouched.", $m.options.removeLocation)
                        option(m.isPro ? "Save a copy report" : "Save a copy report (Pro)", "A list of what was copied, and anything that wasn't with the reason, in a “PortHop Reports” folder.", m.isPro ? $m.options.saveReport : .constant(false))
                            .disabled(!m.isPro)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("File names")
                                Spacer()
                                TextField("Keep the \(m.deviceKind)'s names", text: $m.options.namePattern).textFieldStyle(.roundedBorder).frame(width: 300)
                            }
                            if !m.options.namePattern.trimmingCharacters(in: .whitespaces).isEmpty, let first = request.assets.first {
                                let name = Pattern.fileStem(m.options.namePattern, first, album: request.albumName, device: m.deviceName, original: first.filename) ?? first.filename
                                Text("Example: \(name).\((first.filename as NSString).pathExtension)  ·  same-second shots get (2), (3)…")
                                    .font(.caption.monospaced()).foregroundStyle(Theme.accent).lineLimit(1).truncationMode(.middle)
                            } else {
                                Text("For example {year}-{month}-{day} {hour}.{minute}.{second} or {device} {name}.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Text("Arrange in")
                            Spacer()
                            Picker("", selection: $m.options.subfolder) {
                                ForEach(SubfolderMode.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .labelsHidden().frame(width: 230)
                        }
                        if m.options.subfolder == .custom {
                            VStack(alignment: .leading, spacing: 5) {
                                TextField("{year}/{month}", text: $m.options.folderPattern).textFieldStyle(.roundedBorder)
                                Text("Use \(SubfolderMode.patternTokens); “/” makes a folder inside a folder.")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let first = request.assets.first {
                                    let folder = SubfolderMode.folder(m.options.folderPattern, first, album: request.albumName, device: m.deviceName)
                                    Text("Example: \(folder.isEmpty ? "(one folder)" : folder)/\(first.filename)")
                                        .font(.caption.monospaced()).foregroundStyle(Theme.accent).lineLimit(1).truncationMode(.middle)
                                }
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            if target == nil && !m.isAndroid {
                option("Remove from the \(m.deviceKind) after copying", "Only items whose copy is confirmed in the folder. You'll be asked once more before anything is removed.", $removeAfter)
            }

            if let albumID = request.albumID, destination != nil, target == nil {
                VStack(alignment: .leading, spacing: 6) {
                    option("Save as a one-click hop", "Shows on the home screen; next time it copies only what's new.", $saveHop)
                    if saveHop {
                        TextField("Name", text: $hopName).textFieldStyle(.roundedBorder)
                        option("Run it by itself when this \(m.deviceKind) is plugged in", "Copies only what's new and tells you when it's done. Only for this \(m.deviceKind).", $autoHop)
                    }
                }
                .onAppear { if hopName.isEmpty { hopName = "\(request.albumName) → \(destination?.lastPathComponent ?? "")" } }
                .onChange(of: destination) { d in hopName = "\(request.albumName) → \(d?.lastPathComponent ?? "")"; _ = albumID }
            }

            Text(m.options.editedVersions && editedCount > 0
                 ? "Edited items come out with their edits; everything else is the original file. Files already in the folder are never replaced."
                 : "You get the original file for each item. Files already in the folder are never replaced.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
                Button {
                    if let target {
                        var o = m.options
                        o.convertHEIC = androidJPEG
                        dismiss()
                        m.startAndroidHop(request.assets, to: target, albumName: request.albumName, options: o)
                        return
                    }
                    guard let destination else { return }
                    m.options.removeAfterCopy = removeAfter
                    let assets = request.assets
                    if saveHop, let id = request.albumID {
                        m.savePreset(name: hopName.isEmpty ? request.albumName : hopName, albumID: id, destination: destination, options: m.options, auto: autoHop)
                    }
                    dismiss()
                    m.startExport(assets, to: destination, albumName: request.albumName)
                } label: { Label(copyLabel, systemImage: "arrow.down.circle.fill") }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled((destination == nil && target == nil) || lowSpace)
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(Theme.bg)
        .task(id: countKey) {
            count = nil
            guard target == nil, let destination else { return }
            try? await Task.sleep(nanoseconds: 200_000_000)   // a name pattern is typed letter by letter
            if Task.isCancelled { return }
            var o = m.options
            o.albumName = request.albumName; o.deviceName = m.deviceName
            let assets = request.assets, options = o
            let c = await Task.detached(priority: .userInitiated) { Already.count(assets, options, in: destination) }.value
            if !Task.isCancelled { count = c }
        }
        .onChange(of: destination) { d in
            freeBytes = d.flatMap(VolumeInfo.freeSpace)
            destinationFormat = d.map(VolumeInfo.format) ?? ""
        }
        .onAppear {
            for a in request.assets {
                totalBytes += max(0, a.fileSize)
                if a.isLivePhoto { liveCount += 1 }
                if a.isHEIC { heicCount += 1 }
                if a.isEdited { editedCount += 1 }
                if a.isCloudOnly { cloudCount += 1 }
                if a.fileSize > 4_294_967_295 { hugeCount += 1 }
            }
            volumes = VolumeInfo.external()
            if let preset = request.destination ?? m.pendingDestination {
                destination = preset
            } else if let last = UserDefaults.standard.string(forKey: "lastDestination"),
               FileManager.default.fileExists(atPath: last) {
                destination = URL(fileURLWithPath: last)
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            withAnimation { volumes = VolumeInfo.external() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            withAnimation { volumes = VolumeInfo.external() }
            if let d = destination, !FileManager.default.fileExists(atPath: d.deletingLastPathComponent().path) { destination = nil }
        }
    }

    private func sectionTitle(_ n: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Text(n).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(Circle().fill(Theme.gradient))
            Text(text).font(.system(size: 13, weight: .semibold))
        }
    }

    private func quick(_ symbol: String, _ name: String, _ detail: String?, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11))
                Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .transition(.scale.combined(with: .opacity))
    }

    private func notice(_ text: String, _ symbol: String, _ color: Color) -> some View {
        Label(text, systemImage: symbol).font(.caption).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func option(_ title: String, _ caption: String, _ value: Binding<Bool>) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder on your Mac or an external drive"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if let destination, FileManager.default.fileExists(atPath: destination.path) { panel.directoryURL = destination }
        if panel.runModal() == .OK, let url = panel.url { destination = url }
    }
}

// MARK: - Summary sheet

struct SummarySheet: View {
    @ObservedObject var m: DeviceManager
    let summary: ExportSummary
    @Environment(\.dismiss) private var dismiss
    @State private var shown = false

    /// Everything was in the folder already, so nothing had to move.
    private var nothingNew: Bool { summary.isClean && summary.sentTo == nil && summary.copied == 0 && summary.skipped > 0 }
    private var stoppedShort: Bool { summary.stoppedShort }
    /// The drive the copies are on, kept so its button can still say it is safe to unplug.
    @State private var drive: VolumeInfo?
    @State private var askUndo = false
    private var onDrive: Bool { summary.destination.path.hasPrefix("/Volumes/") }
    /// A folder that went away is back once its drive is.
    private var reachable: Bool { !summary.folderLost || FileManager.default.fileExists(atPath: summary.destination.deletingLastPathComponent().path) }
    /// How many are still to do when the copy stopped before the end.
    private var left: Int { max(0, summary.total - summary.copied - summary.skipped) }

    /// What to do about a copy that didn't get through.
    private var trouble: Trouble? {
        if let e = summary.fatalError { return Trouble(e.lowercased().contains("space") ? .space : .saving, why: e, phone: m.phoneWord) }
        if summary.folderLost { return Trouble(onDrive ? .drive : .saving, why: "", phone: m.phoneWord) }
        if summary.folderFull { return Trouble(.space, why: "", phone: m.phoneWord) }
        if summary.stalled { return Trouble(m.isAndroid ? .adb : .locked, why: "", phone: m.phoneWord) }
        if summary.disconnected { return Trouble(.unplugged, why: "", phone: m.phoneWord) }
        if !summary.sendFailures.isEmpty && !summary.cancelled { return Trouble(.adb, why: "", phone: "phone") }
        if !summary.cancelled && summary.failures.contains(where: { $0.reason.localizedCaseInsensitiveContains("only in iCloud") }) { return Trouble(.iCloudOnly, why: "", phone: m.phoneWord) }
        return nil
    }

    private var title: String {
        if summary.fatalError != nil { return "The copy couldn't start" }
        if summary.sentTo != nil && !summary.cancelled { return summary.sendFailures.isEmpty && summary.failures.isEmpty ? "Sent" : "Sent, with problems" }
        if summary.folderLost { return onDrive ? "The drive was disconnected" : "The folder is no longer there" }
        if summary.folderFull { return onDrive ? "The drive is full" : "This Mac is full" }
        if summary.stalled { return "The \(m.deviceKind) stopped responding" }
        if summary.disconnected { return "The \(m.deviceKind) was disconnected" }
        if summary.cancelled { return "Copy stopped" }
        if nothingNew { return "Everything is already there" }
        if !summary.failures.isEmpty { return "Done, but \(Fmt.count(summary.failures.count)) item\(summary.failures.count == 1 ? "" : "s") couldn't be copied" }
        return "All done"
    }
    private var subtitle: String {
        if summary.fatalError != nil { return "Nothing was copied. Follow these steps, or choose another folder." }
        if stoppedShort {
            let n = left == 0 ? "" : " \(Fmt.count(left)) \(left == 1 ? "is" : "are") left."
            return (summary.copied + summary.skipped > 0 ? "Everything copied so far is safe." : "Nothing was copied yet.") + n + (summary.cancelled ? " Carry on whenever you like." : " Follow these steps, then carry on from where it stopped.")
        }
        if nothingNew { return "\(summary.skipped == 1 ? "This item is" : "All \(Fmt.count(summary.skipped)) are") in “\(summary.destination.lastPathComponent)”, so nothing had to be copied." }
        if let to = summary.sentTo {
            return "\(Fmt.count(summary.sentCount)) sent to \(to)" + (summary.sentAlready > 0 ? ", \(Fmt.count(summary.sentAlready)) already there" : "")
                + (summary.sendFailures.isEmpty ? "." : ". \(Fmt.count(summary.sendFailures.count)) couldn't be sent: \(summary.sendFailures.prefix(3).joined(separator: ", ")).")
        }
        var s = "\(Fmt.bytes(summary.bytesCopied)) saved to “\(summary.destination.lastPathComponent)”"
        if summary.elapsed >= 1 { s += " in \(Fmt.duration(summary.elapsed))" }
        return s + "."
    }

    /// How tall the part between the title and the buttons may get, so Done never ends up below the screen.
    private var room: CGFloat {
        guard let w = NSApp.windows.filter({ $0.isVisible && $0.sheetParent == nil }).max(by: { $0.frame.height < $1.frame.height }) else { return 530 }
        let below = w.frame.maxY - (w.screen?.visibleFrame.minY ?? w.frame.minY)
        return max(260, max(w.frame.height, below) - 290)
    }
    /// Removing has been started for this copy, so its progress or its steps take the place of what the copy had to say.
    private var removing: Bool { m.removal?.copy == summary.id }

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                let color: Color = summary.isClean ? .green : .orange
                let big: CGFloat = summary.isClean ? 1 : 0.7   // what to do matters more than the sign
                Circle().fill(color.opacity(0.14)).frame(width: 92 * big, height: 92 * big).scaleEffect(shown ? 1 : 0.4)
                Circle().trim(from: 0, to: shown ? 1 : 0).stroke(color.gradient, style: StrokeStyle(lineWidth: 5 * big, lineCap: .round))
                    .frame(width: 72 * big, height: 72 * big).rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: shown)
                Image(systemName: summary.isClean ? "checkmark" : "exclamationmark")
                    .font(.system(size: 32 * big, weight: .bold)).foregroundStyle(color.gradient)
                    .scaleEffect(shown ? 1 : 0.2).opacity(shown ? 1 : 0)
                    .animation(.spring(response: 0.45, dampingFraction: 0.55).delay(0.35), value: shown)
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: shown)
            VStack(spacing: 5) {
                Text(title).font(.system(size: 22, weight: .bold)).multilineTextAlignment(.center)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView { details.padding(.horizontal, 26) }
                .frame(maxHeight: room).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, -26)
            HStack {
                if summary.fatalError == nil && summary.sentTo == nil {
                    Button { NSWorkspace.shared.open(summary.destination) } label: { Label("Show in Finder", systemImage: "folder") }
                        .buttonStyle(SoftButtonStyle()).disabled(!FileManager.default.fileExists(atPath: summary.destination.path))
                }
                Spacer()
                if trouble == nil && (summary.cancelled || !summary.failures.isEmpty) { again }
                Button(m.cleanupBusy ? "Close When Done" : "Done") { dismiss() }
                    .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction).disabled(m.cleanupBusy)
            }
        }
        .padding(26)
        .frame(width: 520)
        .background(Theme.bg)
        .onAppear { shown = true; drive = m.drive(of: summary.destination) }
        .confirmationDialog("Move the \(Fmt.count(summary.copied)) copied item\(summary.copied == 1 ? "" : "s") to the Trash?", isPresented: $askUndo, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { m.undoCopy(summary) }
            Button("Keep Them", role: .cancel) {}
        } message: {
            Text("Only what this copy added to “\(summary.destination.lastPathComponent)” goes. What was there before stays, and nothing changes on the \(m.deviceKind).")
        }
        .interactiveDismissDisabled(m.cleanupBusy)
        .onDisappear { if !m.cleanupBusy { m.removal = nil } }
    }

    private var details: some View {
        VStack(spacing: 18) {
            if summary.fatalError == nil && summary.sentTo != nil {
                HStack(spacing: 10) {
                    stat(summary.sentCount, "Sent", .green, 0)
                    stat(summary.sentAlready, "Already on the phone", .blue, 1)
                    let missed = summary.failures.count + summary.sendFailures.count
                    stat(missed, "Couldn't send", missed == 0 ? .secondary : .orange, 2)
                }
            } else if summary.fatalError == nil {
                HStack(spacing: 10) {
                    stat(summary.copied, "Copied", .green, 0)
                    stat(summary.skipped, "Already there", .blue, 1)
                    stat(summary.failures.count, "Couldn't copy", summary.failures.isEmpty ? .secondary : .orange, 2)
                    if summary.notAttempted > 0 { stat(summary.notAttempted, "Not started", .secondary, 3) }
                }
                if summary.liveVideos > 0 {
                    Label("\(Fmt.count(summary.liveVideos)) Live Photo video\(summary.liveVideos == 1 ? "" : "s") included", systemImage: "livephoto")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if summary.liveMissed > 0 && !stoppedShort {
                    HStack(spacing: 10) {
                        Label("\(Fmt.count(summary.liveMissed)) Live Photo video\(summary.liveMissed == 1 ? "" : "s") didn't come across. The photos did.", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                        Button("Fetch Them") { m.copyAgain(summary) }.buttonStyle(SoftButtonStyle()).disabled(!m.isBack(summary.deviceID) || m.cleanupBusy)
                    }
                }
            }
            if !summary.failures.isEmpty && !removing {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(summary.failures.prefix(500)) { f in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.asset.filename).font(.system(size: 12, weight: .medium))
                                Text(f.reason).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 6).padding(.horizontal, 10)
                            Divider()
                        }
                    }
                }
                .frame(height: min(140, CGFloat(summary.failures.count) * 42))
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            }
            if let report = summary.reportURL {
                Button { NSWorkspace.shared.activateFileViewerSelecting([report]) } label: {
                    Label("Copy report saved: \(report.lastPathComponent)", systemImage: "list.bullet.rectangle")
                        .font(.caption).lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.plain).foregroundStyle(Theme.accentLight)
            }
            if let trouble, !removing { TroubleCard(trouble: trouble, showsWhy: !trouble.why.isEmpty) { again } }
            if summary.options?.removeAfterCopy == true && summary.sentTo == nil && summary.fatalError == nil && !stoppedShort && !m.isAndroid
                && summary.copied + summary.skipped > 0 {
                RemovalSection(m: m, summary: summary)
            }
            if summary.fatalError == nil && summary.sentTo == nil { after }
        }
    }

    /// What can be done with the copies afterwards: eject their drive, or take them back.
    @ViewBuilder private var after: some View {
        if m.undoing {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Moving the copies to the Trash…").font(.callout).foregroundStyle(Theme.secondary) }
        } else if let u = m.undone, u.copy == summary.id {
            Label(u.text, systemImage: "trash").font(.callout).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if (drive != nil && !summary.folderLost) || m.canUndo(summary) {
            HStack(spacing: 10) {
                if let drive, !summary.folderLost { EjectButton(m: m, volume: drive) }
                if m.canUndo(summary) && !m.undoing {
                    Button { askUndo = true } label: { Label("Undo This Copy…", systemImage: "arrow.uturn.backward") }.buttonStyle(SoftButtonStyle())
                }
            }
        }
    }

    /// Carries on or tries again, whichever fits, once the device (and the drive) is back.
    @ViewBuilder private var again: some View {
        RetryButton(m: m, label: stoppedShort ? "Carry On Copying" : "Try Again", device: summary.deviceID, missing: reachable ? nil : "Waiting for the drive…") { m.copyAgain(summary) }
        if summary.fatalError != nil || summary.folderLost || summary.folderFull {
            Button(summary.fatalError != nil ? "Choose Another Folder…" : "Copy the Rest Elsewhere…") {
                let p = NSOpenPanel()
                p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true; p.prompt = "Copy Here"
                if p.runModal() == .OK, let url = p.url { m.copyAgain(summary, to: url) }
            }
            .buttonStyle(SoftButtonStyle()).disabled(!m.isBack(summary.deviceID))
        }
    }

    private func stat(_ n: Int, _ label: String, _ color: Color, _ order: Int) -> some View {
        VStack(spacing: 2) {
            Text(Fmt.count(shown ? n : 0)).font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundStyle(color)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.7).delay(0.25 + 0.08 * Double(order)), value: shown)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10)
        .animation(.spring(response: 0.5, dampingFraction: 0.8).delay(0.15 + 0.07 * Double(order)), value: shown)
    }
}

/// Connects an Android phone over Wi-Fi with Wireless debugging (Android 11 and later).
struct AndroidWirelessButton: View {
    @ObservedObject var m: DeviceManager
    @State private var open = false
    var body: some View {
        Button { open = true } label: { Label("Connect an Android Phone over Wi-Fi…", systemImage: "wifi") }
            .buttonStyle(SoftButtonStyle())
            .sheet(isPresented: $open) { AndroidWirelessSheet(m: m) }
    }
}

struct AndroidWirelessSheet: View {
    @ObservedObject var m: DeviceManager
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var pairAddress = ""
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: "wifi", color: .green, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Android over Wi-Fi").font(.system(size: 18, weight: .bold))
                    Text("On the phone: Settings › Developer options › Wireless debugging (Android 11 or later).").font(.callout).foregroundStyle(.secondary)
                }
            }
            GroupBox("First time only: pair") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tap “Pair device with pairing code” on the phone, then type what it shows.").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        TextField("Pairing address, like 192.168.1.20:37001", text: $pairAddress).textFieldStyle(.roundedBorder)
                        TextField("Code", text: $code).textFieldStyle(.roundedBorder).frame(width: 90)
                    }
                }
                .padding(4)
            }
            GroupBox("Connect") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("The “IP address & Port” on the Wireless debugging screen.").font(.caption).foregroundStyle(.secondary)
                    TextField("Address, like 192.168.1.20:41235", text: $address).textFieldStyle(.roundedBorder)
                }
                .padding(4)
            }
            SetbackCard(m: m, area: .wireless)
            if !m.wirelessMessage.isEmpty { Text(m.wirelessMessage).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
                Button(code.isEmpty ? "Connect" : "Pair and Connect") {
                    m.connectAndroidWireless(pair: pairAddress, code: code, address: address) { ok in if ok { dismiss() } }
                }
                .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction).disabled(m.wirelessBusy || address.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 500)
        .background(Theme.bg)
        .onAppear { m.wirelessMessage = ""; m.clearSetback(.wireless) }
    }
}

/// Offers to download Google's Android tool, which may not be shipped inside the app.
struct AndroidSetupRow: View {
    @ObservedObject var m: DeviceManager
    var body: some View {
        if m.setbacks[.androidSetup] != nil { SetbackCard(m: m, area: .androidSetup).frame(maxWidth: 560) } else { row }
    }

    private var row: some View {
        HStack(spacing: 12) {
            Button { m.setUpAndroid() } label: {
                Label(m.androidSettingUp ? "Downloading…" : "Set Up Android Support", systemImage: "arrow.down.circle")
            }
            .buttonStyle(SoftButtonStyle()).disabled(m.androidSettingUp)
            Text(m.androidSetupMessage.isEmpty ? "Android needs Google's free connection tool (about 15 MB, downloaded from Google)." : m.androidSetupMessage)
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: 420, alignment: .leading)
        }
    }
}
