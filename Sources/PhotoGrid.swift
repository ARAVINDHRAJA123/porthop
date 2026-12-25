import SwiftUI
import AppKit

// The thumbnail grid inside a group. Every cell is a plain layer that is reused as it scrolls in, so a library of 100,000
// photos scrolls at the display's full rate. (SwiftUI's LazyVGrid builds a view per photo and misses frames on large ones.)

struct PhotoGrid: NSViewRepresentable {
    @ObservedObject var m: DeviceManager
    let cell: Double

    func makeNSView(context: Context) -> NSScrollView {
        let grid = PhotoGridView()
        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(grid, selector: #selector(PhotoGridView.scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(grid, selector: #selector(PhotoGridView.resized), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let grid = scroll.documentView as? PhotoGridView else { return }
        grid.manager = m
        grid.show(m.visibleAssets, generation: m.visibleGeneration, byMonth: m.sortField == .date)
        grid.setCell(CGFloat(cell))
        grid.setSelection(m.selectedIDs)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        guard let grid = scroll.documentView as? PhotoGridView else { return }
        NotificationCenter.default.removeObserver(grid)
        grid.stop()
    }
}

// MARK: - The grid

final class PhotoGridView: NSView {
    weak var manager: DeviceManager?
    private var assets: [PhotoAsset] = [], sections: [MonthSection] = [], tops: [CGFloat] = []
    private var generation = Int.min, pending = 0
    private var cell: CGFloat = 150, side: CGFloat = 150, columns = 1
    private var selection = Set<Int64>(), anchor: Int?
    private var live: [Int: GridCellLayer] = [:], spare: [GridCellLayer] = []
    private var headers: [Int: MonthHeader] = [:]
    private let hover = HoverLayer()
    private var hovered: Int?
    private var loadQueued = false, lastY: CGFloat = 0, lastTime = 0.0
    private let gap: CGFloat = 6, headerHeight: CGFloat = 40, pad: CGFloat = 8

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        hover.isHidden = true
        hover.zPosition = 5
        layer?.addSublayer(hover)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        setAccessibilityRole(.list)
        setAccessibilityLabel("Photos")
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // MARK: What is shown

    func show(_ new: [PhotoAsset], generation g: Int, byMonth: Bool) {
        guard g != generation else { return }
        generation = g
        pending += 1
        let token = pending
        guard byMonth else { apply(new, []); return }
        if new.count < 3000 { apply(new, MonthSection.group(new)); return }
        Task.detached(priority: .userInitiated) {
            let groups = MonthSection.group(new)
            await MainActor.run { if self.pending == token { self.apply(new, groups) } }
        }
    }

    private func apply(_ new: [PhotoAsset], _ groups: [MonthSection]) {
        assets = new
        sections = groups.isEmpty ? [MonthSection(title: "", range: 0..<new.count)] : groups
        anchor = nil
        recycleAll()
        layoutGrid(keepingPlace: false)
        enclosingScrollView?.contentView.scroll(to: .zero)
        tile()
    }

    func setCell(_ c: CGFloat) {
        guard c != cell else { return }
        cell = c
        layoutGrid(keepingPlace: true)
    }

    func setSelection(_ s: Set<Int64>) {
        guard s != selection else { return }
        selection = s
        for (i, c) in live { c.setSelected(s.contains(assets[i].id), scale: scale) }
        for (i, h) in headers { h.allSelected = isAllSelected(i) }
    }

    func stop() {
        pending += 1
        recycleAll()
    }

    // MARK: Layout

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    private var hasHeaders: Bool { !(sections.first?.title.isEmpty ?? true) }

    private func layoutGrid(keepingPlace: Bool) {
        guard let clip = enclosingScrollView?.contentView else { return }
        let place = keepingPlace ? topItem() : nil
        let width = max(200, clip.bounds.width), room = width - Page.margin * 2
        columns = max(1, Int((room + gap) / (cell + gap)))
        side = (((room - gap * CGFloat(columns - 1)) / CGFloat(columns)) * scale).rounded(.down) / scale
        tops = []; tops.reserveCapacity(sections.count)
        var y = pad
        for s in sections {
            tops.append(y)
            y += (hasHeaders ? headerHeight : 0) + CGFloat((s.range.count + columns - 1) / columns) * (side + gap)
        }
        setFrameSize(NSSize(width: width, height: max(clip.bounds.height, y + pad)))
        if let place, place.item < assets.count {
            clip.scroll(to: NSPoint(x: 0, y: max(0, min(frame.height - clip.bounds.height, rect(place.item).minY - place.offset))))
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
        for (i, c) in live { c.place(rect(i)) }
        hideHover()
        tile()
    }

    /// The first photo on screen and how far below the top edge it sits, so a new size keeps the same photos in view.
    private func topItem() -> (item: Int, offset: CGFloat)? {
        let top = visibleRect.minY
        guard top > pad, let i = items(in: NSRect(x: 0, y: top, width: 1, height: side + headerHeight)).first else { return nil }
        return (i, rect(i).minY - top)
    }

    private func section(of item: Int) -> Int {
        var lo = 0, hi = sections.count - 1
        while lo < hi { let mid = (lo + hi + 1) / 2; if sections[mid].range.lowerBound <= item { lo = mid } else { hi = mid - 1 } }
        return lo
    }
    private func section(atY y: CGFloat) -> Int {
        var lo = 0, hi = max(0, tops.count - 1)
        while lo < hi { let mid = (lo + hi + 1) / 2; if tops[mid] <= y { lo = mid } else { hi = mid - 1 } }
        return lo
    }
    private func rect(_ item: Int) -> NSRect {
        let s = section(of: item), n = item - sections[s].range.lowerBound
        return NSRect(x: Page.margin + CGFloat(n % columns) * (side + gap),
                      y: tops[s] + (hasHeaders ? headerHeight : 0) + CGFloat(n / columns) * (side + gap), width: side, height: side)
    }

    /// The photos whose rows touch a stretch of the page.
    private func items(in r: NSRect) -> Range<Int> {
        guard !tops.isEmpty, !assets.isEmpty else { return 0..<0 }
        func bound(_ y: CGFloat, after: Bool) -> Int {
            let s = section(atY: y), range = sections[s].range
            let row = Int(((y - tops[s] - (hasHeaders ? headerHeight : 0)) / (side + gap)).rounded(.down))
            return min(range.upperBound, range.lowerBound + max(0, row + (after ? 1 : 0)) * columns)
        }
        let a = bound(r.minY, after: false), b = bound(r.maxY, after: true)
        return a..<max(a, b)
    }

    private func item(at p: NSPoint) -> Int? {
        items(in: NSRect(x: 0, y: p.y, width: 1, height: 0)).first { rect($0).contains(p) }
    }

    @objc func resized() {
        guard let clip = enclosingScrollView?.contentView, clip.bounds.width != frame.width || frame.height < clip.bounds.height else { tile(); return }
        layoutGrid(keepingPlace: true)
    }

    @objc func scrolled() {
        hideHover()
        tile()
    }

    /// Puts a cell on every photo near the visible part, taking them from the ones that scrolled away.
    private func tile() {
        guard !tops.isEmpty, let clip = enclosingScrollView?.contentView else { return }
        let area = clip.bounds.insetBy(dx: 0, dy: -240), want = items(in: area)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, c) in live where !want.contains(i) { recycle(i, c) }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for i in want where live[i] == nil {
                let c = spare.popLast() ?? { let new = GridCellLayer(); layer?.addSublayer(new); return new }()
                let a = assets[i]
                c.isHidden = false
                c.place(rect(i))
                c.show(a, image: ThumbnailLoader.shared.cached(a.id), selected: selection.contains(a.id), scale: scale)
                live[i] = c
            }
        }
        if hasHeaders { tileHeaders(area) } else { headers.values.forEach { $0.removeFromSuperview() }; headers = [:] }
        CATransaction.commit()
        queueLoads()
    }

    private func tileHeaders(_ area: NSRect) {
        var near = Set<Int>(), s = section(atY: area.minY)
        while s < sections.count, tops[s] < area.maxY { near.insert(s); s += 1 }
        for (i, h) in headers where !near.contains(i) { h.removeFromSuperview(); headers[i] = nil }
        for i in near {
            let h = headers[i] ?? {
                let new = MonthHeader()
                new.onToggle = { [weak self] in self?.toggleMonth(i) }
                new.set(sections[i].title, Fmt.count(sections[i].range.count))
                new.allSelected = isAllSelected(i)
                addSubview(new); headers[i] = new
                return new
            }()
            h.frame = NSRect(x: Page.margin, y: tops[i], width: frame.width - Page.margin * 2, height: headerHeight)
        }
    }

    private func recycle(_ i: Int, _ c: GridCellLayer) {
        c.clear()
        c.isHidden = true
        live[i] = nil
        spare.append(c)
    }
    private func recycleAll() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, c) in live { recycle(i, c) }
        headers.values.forEach { $0.removeFromSuperview() }
        headers = [:]
        CATransaction.commit()
        hideHover()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance { for (i, c) in live { c.setColors(); c.setSelected(selection.contains(assets[i].id), scale: scale) } }
    }

    // MARK: Pictures

    /// Asks for the missing pictures a moment later, and not at all while the page is flying past.
    private func queueLoads() {
        guard !loadQueued else { return }
        loadQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.load() }
    }

    private func load() {
        loadQueued = false
        guard let clip = enclosingScrollView?.contentView, let device = manager?.device, let tools = manager?.tools else { return }
        let now = CACurrentMediaTime(), speed = abs(clip.bounds.minY - lastY) / max(0.001, now - lastTime)
        lastY = clip.bounds.minY; lastTime = now
        if speed > 5000 { queueLoads(); return }
        for (i, c) in live where c.needsImage {
            let a = assets[i]
            c.task = Task { [weak c] in
                let img = await ThumbnailLoader.shared.image(for: a, device: device, tools: tools)
                await MainActor.run {
                    guard !Task.isCancelled, let c, c.assetID == a.id else { return }
                    c.loaded(img)
                }
            }
        }
    }

    // MARK: Mouse and keys

    override func mouseMoved(with e: NSEvent) { hover(at: convert(e.locationInWindow, from: nil)) }
    override func mouseExited(with e: NSEvent) { hideHover() }

    private func hover(at p: NSPoint) {
        let i = visibleRect.contains(p) ? item(at: p) : nil
        guard i != hovered else { return }
        hideHover()
        guard let i, let c = live[i] else { return }
        hovered = i
        c.setBadgeHidden(true)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        hover.show(assets[i].filename, assets[i].sizeText + (manager?.copiedIDs.contains(assets[i].id) == true ? " · copied" : ""), in: rect(i), scale: scale)
        CATransaction.commit()
    }
    private func hideHover() {
        guard let i = hovered else { return }
        live[i]?.setBadgeHidden(false)
        hovered = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        hover.isHidden = true
        CATransaction.commit()
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard let m = manager else { return }
        guard let i = item(at: convert(e.locationInWindow, from: nil)) else { if !m.selectedIDs.isEmpty { m.selectedIDs = [] }; return }
        let id = assets[i].id
        if e.clickCount == 2 { m.selectedIDs = [id]; m.previewAsset = assets[i]; anchor = i; return }
        if e.modifierFlags.contains(.command) {
            if m.selectedIDs.contains(id) { m.selectedIDs.remove(id) } else { m.selectedIDs.insert(id) }
        } else if e.modifierFlags.contains(.shift), let anchor, anchor < assets.count {
            m.selectedIDs.formUnion(assets[min(anchor, i)...max(anchor, i)].map(\.id))
            return
        } else {
            m.selectedIDs = m.selectedIDs == [id] ? [] : [id]
        }
        anchor = i
    }

    override func keyDown(with e: NSEvent) {
        let step: Int
        switch e.keyCode {
        case 123: step = -1
        case 124: step = 1
        case 125: step = columns
        case 126: step = -columns
        case 49, 36:
            if let m = manager, let a = m.selectedAssets.first { m.previewAsset = a }
            return
        default: super.keyDown(with: e); return
        }
        guard let m = manager, !assets.isEmpty else { return }
        let from = anchor ?? (step > 0 ? -1 : assets.count), to = max(0, min(assets.count - 1, from + (anchor == nil ? step.signum() : step)))
        anchor = to
        if e.modifierFlags.contains(.shift) { m.selectedIDs.insert(assets[to].id) } else { m.selectedIDs = [assets[to].id] }
        scrollToVisible(rect(to).insetBy(dx: 0, dy: -headerHeight))
    }

    override func selectAll(_ sender: Any?) { manager?.selectedIDs = Set(assets.map(\.id)) }

    private func isAllSelected(_ s: Int) -> Bool {
        let r = sections[s].range
        return selection.count >= r.count && r.allSatisfy { selection.contains(assets[$0].id) }
    }
    private func toggleMonth(_ s: Int) {
        guard let m = manager, s < sections.count else { return }
        let ids = sections[s].range.map { assets[$0].id }
        if isAllSelected(s) { m.selectedIDs.subtract(ids) } else { m.selectedIDs.formUnion(ids) }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        guard let m = manager, let i = item(at: convert(e.locationInWindow, from: nil)) else { return nil }
        let a = assets[i], ids = m.selectedIDs.contains(a.id) ? m.selectedIDs : [a.id]
        let menu = NSMenu()
        if ids.count == 1 {
            menu.addItem(BlockItem("Quick Look", "eye") { m.previewAsset = a })
            menu.addItem(BlockItem("Copy Filename", "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(a.filename, forType: .string)
            })
            menu.addItem(.separator())
        }
        menu.addItem(BlockItem("Copy \(Fmt.count(ids.count)) Item\(ids.count == 1 ? "" : "s")…", "square.and.arrow.down") {
            m.selectedIDs = ids
            m.requestExport(selectedOnly: true)
        })
        return menu
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? {
        let photos: [NSAccessibilityElement] = live.keys.sorted().filter { rect($0).intersects(visibleRect) }.map { i in
            let e = PhotoElement()
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel(assets[i].filename)
            e.setAccessibilityHelp(assets[i].sizeText)
            e.setAccessibilitySelected(selection.contains(assets[i].id))
            e.setAccessibilityParent(self)
            let r = rect(i)
            e.setAccessibilityFrameInParentSpace(NSRect(x: r.minX, y: frame.height - r.maxY, width: r.width, height: r.height))
            let id = assets[i].id
            e.press = { [weak self] in
                guard let m = self?.manager else { return }
                if m.selectedIDs.contains(id) { m.selectedIDs.remove(id) } else { m.selectedIDs.insert(id) }
            }
            return e
        }
        return headers.sorted { $0.key < $1.key }.map(\.value) + photos
    }
}

private final class PhotoElement: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
}

/// A menu item that runs a closure.
private final class BlockItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ symbol: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(go), keyEquivalent: "")
        target = self
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func go() { run() }
}

// MARK: - Pieces

/// One photo. Its picture, badges and selection mark are ready-made images, so moving it costs nothing.
private final class GridCellLayer: CALayer {
    private let photo = CALayer(), badge = CALayer(), check = CALayer()
    private(set) var assetID: Int64 = 0
    private var waiting = false
    var task: Task<Void, Never>?
    var needsImage: Bool { waiting && task == nil }

    override init() {
        super.init()
        cornerRadius = 8; cornerCurve = .continuous; masksToBounds = true
        photo.contentsGravity = .resizeAspectFill
        photo.masksToBounds = true
        for l in [photo, badge, check] { l.delegate = Still.shared; addSublayer(l) }
        delegate = Still.shared
        setColors()
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    func setColors() { backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor }

    func place(_ r: NSRect) {
        frame = r
        photo.frame = bounds
        badge.frame.origin = CGPoint(x: 6, y: r.height - badge.bounds.height - 6)
        check.frame = CGRect(x: r.width - 28, y: 6, width: 22, height: 22)
    }

    func show(_ a: PhotoAsset, image: NSImage?, selected: Bool, scale: CGFloat) {
        assetID = a.id
        photo.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        waiting = image == nil
        let art = GridArt.badge(a, scale)
        badge.contents = art?.image
        badge.isHidden = art == nil
        if let art { badge.frame = CGRect(x: 6, y: bounds.height - art.size.height - 6, width: art.size.width, height: art.size.height) }
        setSelected(selected, scale: scale)
    }

    func loaded(_ image: NSImage?) {
        waiting = false
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        photo.contents = cg
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.18
        photo.add(fade, forKey: "fade")
    }

    func setSelected(_ on: Bool, scale: CGFloat) {
        borderWidth = on ? 3 : 0
        borderColor = NSColor.systemBlue.cgColor
        check.contents = on ? GridArt.check(scale) : nil
    }

    func setBadgeHidden(_ hidden: Bool) { badge.opacity = hidden ? 0 : 1 }

    func clear() {
        task?.cancel(); task = nil
        waiting = false
        photo.removeAllAnimations()
        photo.contents = nil
        badge.opacity = 1
    }
}

/// Turns off Core Animation's built-in fades and slides: cells must be in place at once while scrolling.
private final class Still: NSObject, CALayerDelegate {
    static let shared = Still()
    func action(for layer: CALayer, forKey event: String) -> CAAction? { NSNull() }
}

/// The name and size over the photo under the pointer.
private final class HoverLayer: CALayer {
    private let shade = CAGradientLayer(), file = CATextLayer(), detailText = CATextLayer()
    override init() {
        super.init()
        cornerRadius = 8; cornerCurve = .continuous; masksToBounds = true
        borderWidth = 1; borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        shade.colors = [NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.75).cgColor]
        file.font = NSFont.systemFont(ofSize: 11, weight: .semibold); file.fontSize = 11; file.truncationMode = .middle
        detailText.font = NSFont.systemFont(ofSize: 10); detailText.fontSize = 10; detailText.opacity = 0.85
        delegate = Still.shared
        for l in [shade, file, detailText] { l.delegate = Still.shared; addSublayer(l) }
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    func show(_ title: String, _ detail: String, in r: NSRect, scale: CGFloat) {
        frame = r
        shade.frame = CGRect(x: 0, y: r.height - 56, width: r.width, height: 56)
        file.string = title; file.contentsScale = scale
        file.frame = CGRect(x: 8, y: r.height - 34, width: r.width - 16, height: 14)
        detailText.string = detail; detailText.contentsScale = scale
        detailText.frame = CGRect(x: 8, y: r.height - 20, width: r.width - 16, height: 13)
        isHidden = false
    }
}

/// A month's name, how many photos it holds, and a button that selects them all.
private final class MonthHeader: NSView {
    var onToggle: (() -> Void)?
    var allSelected = false { didSet { if oldValue != allSelected { setButton() } } }
    private let title = NSTextField(labelWithString: ""), count = NSTextField(labelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 15, weight: .bold)
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); count.textColor = .secondaryLabelColor
        button.isBordered = false; button.target = self; button.action = #selector(tap)
        for v in [title, count, button] { addSubview(v) }
        setButton()
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func set(_ t: String, _ n: String) { title.stringValue = t; count.stringValue = n; title.sizeToFit(); count.sizeToFit(); needsLayout = true }
    private func setButton() {
        button.attributedTitle = NSAttributedString(string: allSelected ? "Deselect" : "Select", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.linkColor])
        button.setAccessibilityLabel("\(allSelected ? "Deselect" : "Select") \(title.stringValue)")
        button.sizeToFit(); needsLayout = true
    }
    override func layout() {
        super.layout()
        let base = bounds.height - 10
        title.frame.origin = CGPoint(x: 0, y: base - title.frame.height)
        count.frame.origin = CGPoint(x: title.frame.maxX + 6, y: base - count.frame.height - 1)
        button.frame.origin = CGPoint(x: bounds.width - button.frame.width, y: base - button.frame.height)
    }
    @objc private func tap() { onToggle?() }
}

/// The small marks drawn on cells, each drawn once and kept.
private enum GridArt {
    struct Mark { let image: CGImage; let size: CGSize }
    private static var badges: [String: Mark] = [:]
    private static var checks: [CGFloat: CGImage] = [:]

    static func badge(_ a: PhotoAsset, _ scale: CGFloat) -> Mark? {
        var parts: [(String, String)] = []
        if a.isVideo { parts.append(("video.fill", a.durationText.isEmpty ? "Video" : a.durationText)) } else if a.isLivePhoto { parts.append(("livephoto", "")) }
        if a.isFavorite { parts.append(("heart.fill", "")) }
        if parts.isEmpty { return nil }
        let key = parts.map { $0.0 + $0.1 }.joined(separator: "|") + "@\(scale)"
        if let hit = badges[key] { return hit }
        if badges.count > 3000 { badges = [:] }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let texts = parts.map { NSAttributedString(string: $0.1, attributes: [.font: font, .foregroundColor: NSColor.white]) }
        let widths = texts.map { 12 + ($0.length > 0 ? 15 + ceil($0.size().width) : 11) }
        let size = CGSize(width: widths.reduce(0, +) + CGFloat(parts.count - 1) * 4, height: 18)
        guard let image = draw(size, scale, {
            var x: CGFloat = 0
            for (i, p) in parts.enumerated() {
                NSColor.black.withAlphaComponent(0.55).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: widths[i], height: 18), xRadius: 9, yRadius: 9).fill()
                symbol(p.0, 9, .white, in: NSRect(x: x + 6, y: 3, width: 12, height: 12))
                texts[i].draw(at: NSPoint(x: x + 21, y: 9 - texts[i].size().height / 2))
                x += widths[i] + 4
            }
        }) else { return nil }
        let mark = Mark(image: image, size: size)
        badges[key] = mark
        return mark
    }

    static func check(_ scale: CGFloat) -> CGImage? {
        if let hit = checks[scale] { return hit }
        let img = draw(CGSize(width: 22, height: 22), scale) {
            NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 0.5, y: 0.5, width: 21, height: 21)).fill()
            NSColor.systemBlue.setFill(); NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 18, height: 18)).fill()
            symbol("checkmark", 10, .white, in: NSRect(x: 5, y: 5, width: 12, height: 12))
        }
        checks[scale] = img
        return img
    }

    private static func symbol(_ name: String, _ points: CGFloat, _ color: NSColor, in r: NSRect) {
        let look = NSImage.SymbolConfiguration(pointSize: points, weight: .semibold).applying(.init(paletteColors: [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        img.draw(in: NSRect(x: r.midX - img.size.width / 2, y: r.midY - img.size.height / 2, width: img.size.width, height: img.size.height))
    }

    private static func draw(_ size: CGSize, _ scale: CGFloat, _ body: () -> Void) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
