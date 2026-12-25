import SwiftUI
import AppKit

// Inside a group: filters, timeline, grid or list, and the floating action bar.

// MARK: - Album screen

struct AlbumView: View {
    @ObservedObject var m: DeviceManager
    @AppStorage("gridMode") private var gridMode = true
    @AppStorage("thumbSize") private var thumbSize = 150.0
    @Namespace private var chipSpace

    var body: some View {
        VStack(spacing: 0) {
            header
            filterBar
            TimelineStrip(m: m)
            if m.smartAlbums.isEmpty && !m.isAndroid, let w = m.catalogWarnings.first { LibraryTrouble(m: m, why: w).padding(.horizontal, 16).padding(.vertical, 8) }
            ForEach(m.smartAlbums.isEmpty && !m.isAndroid ? [] : m.catalogWarnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Theme.warning)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.warning.opacity(0.1))
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            ZStack {
                if m.isOpening {
                    Color.clear
                } else if m.visibleAssets.isEmpty {
                    emptyState.transition(.opacity)
                } else if gridMode {
                    PhotoGrid(m: m, cell: thumbSize)
                } else {
                    AssetTable(m: m)
                }
            }
            .animation(nil, value: gridMode)   // grid and list swap at once: both showing together is unreadable
            .animation(m.isOpening ? nil : .easeInOut(duration: 0.22), value: m.visibleAssets.isEmpty)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { ActionBar(m: m) }
        .background(
            Button("") { if let a = m.selectedAssets.first { m.previewAsset = a } }
                .keyboardShortcut("y", modifiers: .command).opacity(0).frame(width: 0, height: 0)
        )
    }

    private var header: some View {
        PageHeader(symbol: m.currentAlbum?.icon ?? "photo", color: Theme.color(for: m.currentAlbum?.id ?? ""), title: m.currentAlbum?.title ?? "Photos",
                   subtitle: m.isOpening ? " " : "\(Fmt.count(m.visibleAssets.count)) item\(m.visibleAssets.count == 1 ? "" : "s") · \(Fmt.bytes(m.visibleBytes))\(m.visibleVideoCount > 0 ? " · \(Fmt.count(m.visibleVideoCount)) video\(m.visibleVideoCount == 1 ? "" : "s")" : "")") {
            if m.isFiltering { ProgressView().controlSize(.small) }
            SearchField(prompt: "Search name, folder or date", text: $m.searchText, width: 230)
            Picker("View", selection: $gridMode) {
                Image(systemName: "square.grid.2x2").tag(true)
                Image(systemName: "list.bullet").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 76)
            .help("Thumbnails or a detailed list")
        }
        .padding(.horizontal, Page.margin).padding(.top, Page.top).padding(.bottom, 8)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(MediaFilter.allCases) { f in
                        let on = m.mediaFilter == f
                        Button {
                            m.mediaFilter = f
                        } label: {
                            Label(f.rawValue, systemImage: f.icon)
                                .font(.system(size: 12, weight: on ? .semibold : .regular))
                                .padding(.horizontal, 11).padding(.vertical, 5)
                                .foregroundStyle(on ? Color.white : Theme.secondary)
                                .background {
                                    if liquidGlass {
                                        Capsule().fill(on ? Theme.accent.opacity(0.9) : Color.white.opacity(0.0001))
                                    } else {
                                        ZStack {
                                            Capsule().fill(Theme.raised.opacity(0.7))
                                            if on { Capsule().fill(Theme.gradient).matchedGeometryEffect(id: "chip", in: chipSpace) }
                                        }
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                    if !m.copiedIDs.isEmpty || m.onlyNew {
                        Button { m.onlyNew.toggle() } label: {
                            Label("Not Copied Yet", systemImage: m.onlyNew ? "checkmark" : "sparkles")
                                .font(.system(size: 12, weight: m.onlyNew ? .semibold : .regular)).foregroundStyle(m.onlyNew ? Color.white : Theme.secondary)
                                .padding(.horizontal, 11).padding(.vertical, 5)
                                .background(Capsule().fill(m.onlyNew ? Theme.accent.opacity(0.9) : (liquidGlass ? Color.white.opacity(0.0001) : Theme.raised.opacity(0.7))))
                        }
                        .buttonStyle(.plain).help("Only items without a copy in the folders PortHop copied to, as far as they are connected now")
                    }
                    if m.minBytes > 0 {
                        Button { m.minBytes = 0 } label: {
                            Label("Over \(Fmt.bytes(m.minBytes))", systemImage: "xmark")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 11).padding(.vertical, 5)
                                .background(Capsule().fill(Theme.color(for: "smart_videos")))
                        }
                        .buttonStyle(.plain).help("Remove the size filter")
                    }
                }
            }
            .padding(liquidGlass ? 4 : 0)
            .glassSurface(Capsule(), fallback: .clear, stroke: .clear)
            Spacer(minLength: 8)
            SortMenu(field: m.sortField, ascending: m.sortAscending) { m.setSort($0, ascending: $1) }
            if gridMode {
                Slider(value: $thumbSize, in: 100...260).frame(width: 90).controlSize(.small).help("Thumbnail size")
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .padding(.horizontal, Page.margin).padding(.vertical, 4)
        .animation(.easeInOut(duration: 0.2), value: gridMode)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: m.mediaFilter)
    }

    private var emptyState: some View {
        let unfiltered = m.searchText.isEmpty && m.mediaFilter == .all && m.dateRange == nil && m.minBytes == 0 && !m.onlyNew
        let allCopied = m.onlyNew && m.searchText.isEmpty && m.mediaFilter == .all && m.dateRange == nil && m.minBytes == 0
        return EmptyPage(symbol: allCopied ? "checkmark.circle" : (unfiltered ? "photo.on.rectangle.angled" : "magnifyingglass"), title: allCopied ? "Everything here is copied" : (unfiltered ? "This group is empty" : "Nothing matches"),
                         text: allCopied ? "Every item in this group has a copy in a folder that is connected now."
                             : (unfiltered ? "Items added to it on your \(m.deviceKind) show up here." : "No item fits this search and these filters.")) {
            if !unfiltered {
                Button(allCopied ? "Show Everything" : "Clear Filters") { m.searchText = ""; m.mediaFilter = .all; m.dateRange = nil; m.minBytes = 0; m.onlyNew = false }.buttonStyle(SoftButtonStyle())
            }
        }
    }
}

/// What a list is sorted by, and which way: groups and the file browser.
struct SortMenu<Field: SortOption>: View {
    let field: Field
    let ascending: Bool
    let set: (Field, Bool) -> Void
    var body: some View {
        Menu {
            Picker("Sort by", selection: Binding(get: { field }, set: { if $0 != field { set($0, $0.startsAscending) } })) {
                ForEach(Field.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Order", selection: Binding(get: { ascending }, set: { set(field, $0) })) {
                Text(field.ascendingLabel).tag(true)
                Text(field.descendingLabel).tag(false)
            }
            .pickerStyle(.inline)
        } label: {
            Text("\(field.rawValue): \(ascending ? field.ascendingLabel : field.descendingLabel)").font(.system(size: 12))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Choose what to sort by, and the order")
    }
}

/// Where the next copy goes; picked here or by asking ("… to T7").
struct DestinationPicker: View {
    @ObservedObject var m: DeviceManager
    var body: some View {
        let list = Destinations.list(m).filter { !$0.readOnly }
        let name = m.pendingDestination.map { u in list.first { $0.url == u }?.name ?? u.lastPathComponent }
        Menu {
            ForEach(list) { d in
                Button { m.pendingDestination = d.url } label: {
                    if d.url == m.pendingDestination { Label(d.name, systemImage: "checkmark") } else { Text(d.name) }
                }
            }
            Divider()
            Button("Choose another folder…") {
                if let u = Destinations.choose(m) { m.rememberDestination(u); m.pendingDestination = u }
            }
            if m.pendingDestination != nil { Button("Ask each time") { m.pendingDestination = nil } }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.right.circle.fill").foregroundStyle(Theme.accentLight)
                Text(name.map { "To \($0)" } ?? "Choose where").foregroundStyle(Theme.text)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.faint)
            }
            .font(.system(size: 12, weight: .semibold))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Where the copies go")
    }
}

// MARK: - Floating action bar

struct ActionBar: View {
    @ObservedObject var m: DeviceManager

    var body: some View {
        ZStack {
            if m.isExporting {
                progress.transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            } else {
                idle.transition(.asymmetric(insertion: .opacity, removal: .move(edge: .top).combined(with: .opacity)))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Theme.surface.opacity(liquidGlass ? 0.86 : 0)))
        .glassSurface(RoundedRectangle(cornerRadius: 26, style: .continuous), fallback: Theme.surface.opacity(0.97))
        .shadow(color: .black.opacity(liquidGlass ? 0 : 0.4), radius: 18, y: 6)
        .padding(.horizontal, Page.margin - 8).padding(.bottom, 12).padding(.top, 6)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: m.isExporting)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: m.selectedIDs.isEmpty)
    }

    private var idle: some View {
        HStack(spacing: 10) {
            if m.selectedIDs.isEmpty {
                Image(systemName: "hand.tap").foregroundStyle(.secondary)
                Text("Select items to copy just those, or copy everything shown.")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                Text("\(Fmt.count(m.selectedIDs.count)) selected · \(Fmt.bytes(m.selectedBytes))")
                    .font(.callout.weight(.medium)).monospacedDigit().contentTransition(.numericText())
                Button("Deselect") { m.selectedIDs.removeAll() }.buttonStyle(.link)
            }
            Spacer()
            DestinationPicker(m: m)
            if !m.visibleAssets.isEmpty && m.selectedIDs.count < m.visibleAssets.count {
                Button("Select All") { m.selectedIDs = Set(m.visibleAssets.map(\.id)) }
                    .buttonStyle(.link).keyboardShortcut("a", modifiers: [.command, .shift])
            }
            if m.selectedIDs.isEmpty {
                Button { m.requestExport(selectedOnly: false) } label: {
                    Label("Copy All \(Fmt.count(m.visibleAssets.count))…", systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(m.visibleAssets.isEmpty)
                .keyboardShortcut("e", modifiers: .command)
            } else {
                Button("Copy All \(Fmt.count(m.visibleAssets.count))…") { m.requestExport(selectedOnly: false) }
                    .buttonStyle(SoftButtonStyle())
                Button { m.requestExport(selectedOnly: true) } label: {
                    Label("Copy \(Fmt.count(m.selectedIDs.count)) Selected…", systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut("e", modifiers: .command)
            }
        }
    }

    private var progress: some View {
        let p = m.progress
        return HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 4)
                Circle().trim(from: 0, to: p.fraction).stroke(Theme.gradient, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90)).animation(.linear(duration: 0.3), value: p.fraction)
                Text("\(Int(p.fraction * 100))").font(.system(size: 11, weight: .bold)).monospacedDigit()
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(m.isStopping ? "Stopping…" : "Copying to your Mac").font(.callout.weight(.semibold))
                    Text("\(Fmt.count(p.shownCount)) of \(Fmt.count(p.total))").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    if p.failed > 0 {
                        Label("\(p.failed) failed", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                GlowProgressBar(fraction: p.fraction)
                Text(detail(p)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Button("Stop") { m.stopExport() }.buttonStyle(SoftButtonStyle()).disabled(m.isStopping)
        }
    }

    private func detail(_ p: ExportProgress) -> String {
        var parts: [String] = []
        if p.bytesTotal > 0 { parts.append("\(Fmt.bytes(p.bytesDone)) of \(Fmt.bytes(p.bytesTotal))") }
        if p.bytesPerSecond > 0 {
            parts.append("\(Fmt.bytes(Int64(p.bytesPerSecond)))/s")
            let eta = Fmt.eta(Double(p.bytesTotal - p.bytesDone) / p.bytesPerSecond)
            if !eta.isEmpty { parts.append(eta) }
        }
        if p.skipped > 0 { parts.append("\(Fmt.count(p.skipped)) already there") }
        return parts.isEmpty ? "Keep the device connected and unlocked." : parts.joined(separator: " · ")
    }
}
