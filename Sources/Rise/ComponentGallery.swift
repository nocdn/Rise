import AppKit

/// A piece of Rise's interface, made as the app makes it, in each of the states worth seeing.
struct Component {
    /// What's behind it in the app: the page, the sidebar, a private window's, a macOS popover or a video.
    enum Ground { case page, sidebar, privateWindow, popover, video }
    let name: String
    /// Its class, to find it in the code.
    let type: String
    var ground = Ground.page
    /// Whether what it's drawn with counts in the summary: a palette, every colour of which is the
    /// same choice, would only fill it.
    var counts = true
    let make: @MainActor (ComponentKit) -> [ComponentPose]
    init(_ name: String, _ type: String, on ground: Ground = .page, counts: Bool = true, _ make: @escaping @MainActor (ComponentKit) -> [ComponentPose]) {
        self.name = name; self.type = type; self.ground = ground; self.counts = counts; self.make = make
    }
}
struct ComponentPose {
    var label: String?
    let view: NSView
    /// The space it's given to place itself in, for a card that does; nil for a view with a frame of its own.
    var host: NSView?
}
struct ComponentSection {
    let title: String
    let components: [Component]
}

/// `rise://components`: a summary of every corner, shadow, border and colour in use, each with the
/// components that have it, then the components themselves, live, with what each is drawn with
/// under it. A value in the summary shows only the components that have it.
@MainActor final class ComponentGallery: FlippedView {
    static let margin: CGFloat = 48, maximumWidth: CGFloat = 1280
    private let scroll = NSScrollView(), content = FlippedView()
    private let title = NSTextField(labelWithString: "Components"), subtitle = NSTextField(wrappingLabelWithString: "")
    /// Stays at the top as the page scrolls: the sections, the style set's switch and dark mode's.
    private let header = Surface(), hairline = Surface(), contents = GalleryLinks()
    private let setSwitch = NSSwitch(), setLabel = NSTextField(labelWithString: "Simplified")
    private let darkSwitch = NSSwitch(), darkLabel = NSTextField(labelWithString: "Dark mode")
    private var summaries: [GallerySummary] = []
    private var sections: [GallerySectionView] = []
    private let filterNote = NSTextField(labelWithString: ""), clearFilter = GalleryLink()
    private var filter: GalleryValue?
    private var kit: ComponentKit?
    private var isBuilt = false, nextMeasure: DispatchWorkItem?
    /// Rise's own theme, which the page starts in; the switch changes only what's on the page.
    var appTheme = RiseTheme.neutral {
        didSet { if appTheme != oldValue || !isBuilt { theme = appTheme } }
    }
    private(set) var theme = RiseTheme.neutral {
        didSet {
            if theme != oldValue, isBuilt { rebuild() } else { applyTheme() }
            // The page bar takes its colour, as it does any page's.
            (window?.windowController as? BrowserController)?.samplePlainBarColor()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
        scroll.documentView = content
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        subtitle.font = .systemFont(ofSize: 13)
        darkSwitch.controlSize = .small; darkSwitch.target = self; darkSwitch.action = #selector(switchTheme)
        darkSwitch.setAccessibilityLabel("Dark mode"); darkLabel.font = .systemFont(ofSize: 13)
        setSwitch.controlSize = .small; setSwitch.target = self; setSwitch.action = #selector(switchSet)
        setSwitch.setAccessibilityLabel("Simplified styles"); setLabel.font = .systemFont(ofSize: 13)
        for view in [setSwitch, setLabel] { view.toolTip = "Draws all of Rise with five corners, three shadows and two borders" }
        filterNote.font = .systemFont(ofSize: 13, weight: .medium)
        clearFilter.set("Show all", size: 13); clearFilter.onClick = { [weak self] in self?.show(nil); self?.scrollTo(0) }
        contents.onPick = { [weak self] in self?.reveal($0) }
        [title, subtitle, filterNote, clearFilter].forEach(content.addSubview)
        [contents, setLabel, setSwitch, darkLabel, darkSwitch, hairline].forEach(header.addSubview)
        addSubview(scroll); addSubview(header)
        StyleSet.follow(self) { if $0.isBuilt { $0.rebuild() } else { $0.applyTheme() } }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, !isBuilt { rebuild() }
    }
    override func layout() {
        super.layout()
        let width = pageWidth, size = darkSwitch.intrinsicContentSize
        darkSwitch.frame = NSRect(x: Self.margin+width-size.width, y: 24-size.height/2, width: size.width, height: size.height)
        darkLabel.sizeToFit(); darkLabel.setFrameOrigin(NSPoint(x: darkSwitch.frame.minX-8-darkLabel.frame.width, y: 24-darkLabel.frame.height/2))
        setSwitch.frame = darkSwitch.frame.offsetBy(dx: darkLabel.frame.minX-20-darkSwitch.frame.maxX, dy: 0)
        setLabel.sizeToFit(); setLabel.setFrameOrigin(NSPoint(x: setSwitch.frame.minX-8-setLabel.frame.width, y: darkLabel.frame.minY))
        let links = setLabel.frame.minX-24-Self.margin
        contents.frame = NSRect(x: Self.margin, y: 15.5, width: links, height: contents.height(width: links))
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: contents.frame.maxY+10.5)
        hairline.frame = NSRect(x: 0, y: header.frame.height-0.5, width: bounds.width, height: 0.5)
        scroll.frame = NSRect(x: 0, y: header.frame.maxY, width: bounds.width, height: max(0, bounds.height-header.frame.maxY))
        place()
    }
    private var pageWidth: CGFloat { max(360, min(Self.maximumWidth, bounds.width-2*Self.margin)) }

    private func applyTheme() {
        appearance = theme.appearance
        layer?.backgroundColor = theme.page.cgColor
        title.textColor = theme.selectedText; subtitle.textColor = theme.muted
        filterNote.textColor = theme.text; clearFilter.theme = theme; contents.theme = theme
        header.fill = theme.page; hairline.fill = theme.border
        darkLabel.textColor = theme.text; setLabel.textColor = theme.text
        darkSwitch.state = theme.isDark ? .on : .off; setSwitch.state = StyleSet.isOn ? .on : .off
    }
    @objc private func switchSet() { StyleSet.turn(setSwitch.state == .on) }
    @objc private func switchTheme() { theme = darkSwitch.state == .on ? .dark : .neutral }

    /// Makes every component again, in the page's theme.
    func rebuild() {
        guard let window else { isBuilt = false; return }
        isBuilt = true
        let offset = scroll.contentView.bounds.origin
        sections.forEach { $0.removeFromSuperview() }; summaries.forEach { $0.removeFromSuperview() }
        kit?.tearDown()
        applyTheme()
        let kit = ComponentKit(theme: theme, browser: window.windowController as? BrowserController)
        self.kit = kit
        sections = ComponentCatalog.sections.map { section in
            let view = GallerySectionView(section, kit: kit)
            view.onResize = { [weak self] in self?.setNeedsMeasure() }
            content.addSubview(view)
            return view
        }
        specimens.forEach { $0.present() }
        contents.set(sections.map(\.section.title))
        needsLayout = true; layoutSubtreeIfNeeded()
        measure()
        scroll.contentView.scroll(to: offset)
        // A field among them may have taken the keyboard as it came in.
        if let focused = window.firstResponder as? NSView, focused.isDescendant(of: self) { window.makeFirstResponder(self) }
        // Some finish arriving after a moment, as a calendar does its events.
        setNeedsMeasure()
    }
    private func setNeedsMeasure() {
        nextMeasure?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.measure() }
        nextMeasure = work
        DispatchQueue.main.asyncAfter(deadline: .now()+0.4, execute: work)
    }
    var specimens: [GallerySpecimen] { sections.flatMap(\.specimens) }
    /// Reads what each component is drawn with, and sums it up.
    func measure() {
        // The switches take their real size only once they've been drawn.
        needsLayout = true; layoutSubtreeIfNeeded()
        let specimens = specimens
        specimens.forEach { $0.measure() }
        sections.forEach { $0.summarise() }
        summaries.forEach { $0.removeFromSuperview() }
        summaries = GalleryValue.Kind.allCases.map { kind in
            let summary = GallerySummary(kind, specimens: specimens, theme: theme)
            summary.onPick = { [weak self] value in
                guard let self else { return }
                show(filter == value ? nil : value)
                // What has it is below the rest of the summary.
                if filter != nil { scrollTo(filterNote.frame.minY-24) }
            }
            summary.chosen = filter
            content.addSubview(summary)
            return summary
        }
        func count(_ kind: GalleryValue.Kind) -> Int { summaries.first { $0.kind == kind }?.values.count { !$0.isColoredBorder } ?? 0 }
        let colored = summaries.reduce(0) { $0+$1.values.count { $0.isColoredBorder } }
        subtitle.stringValue = "\(specimens.count) components, live, with \(count(.corner)) corner radii, \(count(.shadow)) shadows, \(count(.edge)) borders\(colored == 0 ? "" : " besides \(colored) in colours of their own"), \(count(.fill)) fills and \(count(.type)) text styles between them. Click a value to see only what uses it."
        place()
    }

    /// Only the components with `value`; nil for all of them.
    func show(_ value: GalleryValue?) {
        filter = value
        var shown = 0
        for specimen in specimens {
            specimen.isHidden = value.map { !specimen.values.contains($0) } ?? false
            if !specimen.isHidden { shown += 1 }
        }
        summaries.forEach { $0.chosen = value }
        filterNote.stringValue = value.map { "\(shown) component\(shown == 1 ? "" : "s") with \($0.sentence)" } ?? ""
        place()
    }
    private func reveal(_ index: Int) {
        guard sections.indices.contains(index) else { return }
        show(nil)
        scrollTo(sections[index].frame.minY-24)
    }
    func scrollTo(_ y: CGFloat) {
        let point = NSPoint(x: 0, y: min(max(0, y), max(0, content.frame.height-scroll.contentView.bounds.height)))
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { scroll.contentView.scroll(to: point); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3; context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            scroll.contentView.animator().setBoundsOrigin(point)
        }
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func place() {
        guard bounds.width > 0 else { return }
        let width = pageWidth, x = Self.margin
        var y: CGFloat = 32
        title.sizeToFit(); title.setFrameOrigin(NSPoint(x: x-2, y: y))
        y = title.frame.maxY+6
        let words = min(width, 680)
        subtitle.frame = NSRect(x: x-2, y: y, width: words, height: ceil(subtitle.sizeThatFits(NSSize(width: words, height: 400)).height))
        y = subtitle.frame.maxY+36
        for summary in summaries {
            summary.frame = NSRect(x: x, y: y, width: width, height: summary.height(width: width))
            y = summary.frame.maxY+28
        }
        filterNote.isHidden = filter == nil; clearFilter.isHidden = filter == nil
        if filter != nil {
            filterNote.sizeToFit(); filterNote.setFrameOrigin(NSPoint(x: x-2, y: y+8))
            clearFilter.sizeToFit(); clearFilter.setFrameOrigin(NSPoint(x: filterNote.frame.maxX+10, y: y+8))
            y = filterNote.frame.maxY+16
        }
        for section in sections {
            section.isHidden = section.specimens.allSatisfy(\.isHidden)
            guard !section.isHidden else { continue }
            section.frame = NSRect(x: x, y: y+24, width: width, height: section.height(width: width))
            y = section.frame.maxY+40
        }
        // Room to bring what a value shows to the top, however little of it there is.
        let end = filter == nil ? 0 : filterNote.frame.minY-24+scroll.frame.height
        content.setFrameSize(NSSize(width: bounds.width, height: max(y+60, end)))
    }
}

/// One value components are drawn with, such as a 12 pt corner.
enum GalleryValue: Hashable {
    enum Kind: CaseIterable { case corner, shadow, edge, fill, type
        var title: String {
            switch self {
            case .corner: "Corners"; case .shadow: "Shadows"; case .edge: "Borders"; case .fill: "Fills"; case .type: "Text"
            }
        }
    }
    case corner(ComponentLook.Corner), shadow([ComponentLook.Shadow]), edge(ComponentLook.Edge), fill(ComponentLook.Ink), type(String)
    var text: String {
        switch self {
        case .corner(let corner): corner.text
        case .shadow(let shadows): shadows.map(\.text).joined(separator: "\n")
        case .edge(let edge): edge.text
        case .fill(let ink): ink.text
        case .type(let type): type
        }
    }
    var sentence: String {
        switch self {
        case .corner(.full): "fully rounded corners"
        case .corner(let corner): "\(["8", "11", "18"].contains { corner.text.components(separatedBy: ".")[0] == $0 } ? "an" : "a") \(corner.text) pt corner"
        case .shadow(let shadows): shadows.count == 1 ? "the shadow \(shadows[0].text.lowercased())" : "these \(shadows.count) shadows together"
        case .edge(let edge): "a \(edge.text) border"
        case .fill(let ink): "the fill \(ink.text)"
        case .type(let type): "\(type.split(separator: " ").enumerated().map { $0 == 0 ? "\($1) pt" : String($1) }.joined(separator: " ")) text"
        }
    }
    static func values(of look: ComponentLook) -> Set<GalleryValue> {
        var values = Set(look.corners.map(GalleryValue.corner)).union(look.edges.map(GalleryValue.edge)).union(look.type.map(GalleryValue.type))
        // Shadows laid together make one look.
        if !look.shadows.isEmpty { values.insert(.shadow(look.shadows)) }
        if let fill = look.fill { values.insert(.fill(fill)) }
        return values
    }
    var kind: Kind {
        switch self { case .corner: .corner; case .shadow: .shadow; case .edge: .edge; case .fill: .fill; case .type: .type }
    }
    /// A border in a colour that means something, as a tab group's, rather than one of the greys.
    var isColoredBorder: Bool { if case .edge(let edge) = self { return !edge.ink.isNeutral }; return false }
    /// Small to large, light to heavy, and colours from light to dark.
    func comes(before other: GalleryValue) -> Bool {
        switch (self, other) {
        case (.corner(let a), .corner(let b)): return a < b
        case (.edge(let a), .edge(let b)): return (a.ink.isNeutral ? 0 : 1, a.width, a.ink.text) < (b.ink.isNeutral ? 0 : 1, b.width, b.ink.text)
        case (.fill(let a), .fill(let b)): return (a.alpha < 100 ? 1 : 0, -a.brightness, a.text) < (b.alpha < 100 ? 1 : 0, -b.brightness, b.text)
        case (.shadow(let a), .shadow(let b)):
            return (a.map(\.blur).max() ?? 0, a.map(\.ink.alpha).max() ?? 0, text) < (b.map(\.blur).max() ?? 0, b.map(\.ink.alpha).max() ?? 0, other.text)
        case (.type(let a), .type(let b)): return a.compare(b, options: .numeric) == .orderedAscending
        default: return false
        }
    }
}

/// Every value of a kind in use, drawn, with how many components have it.
@MainActor final class GallerySummary: FlippedView {
    let kind: GalleryValue.Kind
    private(set) var values: [GalleryValue] = []
    private let heading: NSTextField
    private var swatches: [GallerySwatch] = []
    var onPick: ((GalleryValue) -> Void)?
    var chosen: GalleryValue? { didSet { swatches.forEach { $0.isChosen = $0.value == chosen } } }
    init(_ kind: GalleryValue.Kind, specimens: [GallerySpecimen], theme: RiseTheme) {
        self.kind = kind
        heading = label(kind.title, size: 13, weight: .semibold, color: theme.text)
        super.init(frame: .zero)
        var users: [GalleryValue: [String]] = [:]
        for specimen in specimens { for value in specimen.values where value.kind == kind { users[value, default: []].append(specimen.component.name) } }
        values = users.keys.sorted { $0.comes(before: $1) }
        swatches = values.map { value in
            let swatch = GallerySwatch(value, users: users[value] ?? [], theme: theme)
            swatch.onClick = { [weak self] in self?.onPick?(value) }
            return swatch
        }
        addSubview(heading); swatches.forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    private func frames(width: CGFloat) -> ([NSRect], CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 28, row: CGFloat = 0, frames: [NSRect] = []
        for swatch in swatches {
            let size = swatch.size
            if x > 0, x+size.width > width { x = 0; y += row+10; row = 0 }
            frames.append(NSRect(origin: NSPoint(x: x, y: y), size: size))
            x += size.width+6; row = max(row, size.height)
        }
        return (frames, y+row)
    }
    func height(width: CGFloat) -> CGFloat { frames(width: width).1 }
    override func layout() {
        super.layout()
        heading.sizeToFit(); heading.setFrameOrigin(NSPoint(x: -2, y: 0))
        for (swatch, frame) in zip(swatches, frames(width: bounds.width).0) { swatch.frame = frame }
    }
}

/// A value drawn plainly: a corner, a shadow, a border, a colour or a line of text.
@MainActor final class GallerySwatch: FlippedView {
    let value: GalleryValue
    let size: NSSize
    private let theme: RiseTheme
    private let sample = FlippedView(), name: NSTextField, count: NSTextField
    private let shape = CALayer()
    private var hovered = false { didSet { updateFill() } }
    var isChosen = false { didSet { updateFill() } }
    var onClick: (() -> Void)?
    private static let inset: CGFloat = 8
    init(_ value: GalleryValue, users: [String], theme: RiseTheme) {
        self.value = value; self.theme = theme
        name = NSTextField(labelWithString: value.text)
        name.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium); name.textColor = theme.text
        name.maximumNumberOfLines = 0; name.cell?.wraps = false
        count = NSTextField(labelWithString: "\(users.count)")
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); count.textColor = theme.muted
        let drawn: NSSize
        switch value {
        case .corner, .edge: drawn = NSSize(width: 52, height: 44)
        case .shadow: drawn = NSSize(width: 92, height: 60)
        case .fill: drawn = NSSize(width: 52, height: 32)
        case .type: drawn = NSSize(width: 44, height: 30)
        }
        let text = name.intrinsicContentSize
        size = NSSize(width: ceil(max(drawn.width, text.width+4))+2*Self.inset, height: drawn.height+ceil(text.height)+15+2*Self.inset+4)
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerRadius = 8; layer?.cornerCurve = .continuous; layer?.masksToBounds = false
        sample.wantsLayer = true; sample.layer?.masksToBounds = false
        sample.frame = NSRect(origin: NSPoint(x: Self.inset, y: Self.inset), size: drawn)
        shape.frame = NSRect(origin: .zero, size: drawn); shape.cornerCurve = .continuous
        let ink = theme.isDark ? NSColor.white : NSColor.black
        switch value {
        case .corner(let corner):
            shape.backgroundColor = ink.withAlphaComponent(0.12).cgColor
            if case .radius(let radius) = corner { shape.cornerRadius = min(radius, drawn.height/2) } else { shape.cornerRadius = drawn.height/2 }
            sample.layer?.addSublayer(shape)
        case .shadow(let shadows):
            let card = CGRect(x: 14, y: 10, width: 64, height: 38)
            for shadow in shadows {
                let cast = CALayer(); cast.frame = card
                cast.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: card.size), cornerWidth: 10, cornerHeight: 10, transform: nil)
                cast.shadowColor = shadow.ink.color.withAlphaComponent(1).cgColor; cast.shadowOpacity = Float(shadow.ink.alpha)/100
                cast.shadowRadius = shadow.blur/2
                cast.shadowOffset = CGSize(width: shadow.x, height: shadow.y)
                sample.layer?.addSublayer(cast)
            }
            shape.frame = card; shape.cornerRadius = 10; shape.backgroundColor = (theme.isDark ? theme.popup : .white).cgColor
            sample.layer?.addSublayer(shape)
        case .edge(let edge):
            shape.cornerRadius = 8; shape.borderWidth = edge.width; shape.borderColor = edge.ink.color.cgColor
            sample.layer?.addSublayer(shape)
        case .fill(let fill):
            shape.cornerRadius = 6; shape.backgroundColor = fill.color.cgColor
            shape.borderWidth = 0.5; shape.borderColor = ink.withAlphaComponent(0.14).cgColor
            sample.layer?.addSublayer(shape)
        case .type(let type):
            let parts = type.split(separator: " ")
            let weight: NSFont.Weight = parts.last == "bold" ? .bold : parts.last == "semibold" ? .semibold : parts.last == "medium" ? .medium : .regular
            let letters = NSTextField(labelWithString: "Ag")
            letters.font = .systemFont(ofSize: CGFloat(Double(parts[0]) ?? 13), weight: weight); letters.textColor = theme.text
            letters.sizeToFit(); letters.setFrameOrigin(NSPoint(x: -2, y: drawn.height-letters.frame.height)); sample.addSubview(letters)
        }
        [sample, name, count].forEach(addSubview)
        let words = "\(users.count) component\(users.count == 1 ? "" : "s"): \(users.joined(separator: ", "))"
        toolTip = words
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(value.text); setAccessibilityHelp(words)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let text = name.intrinsicContentSize
        name.frame = NSRect(x: Self.inset-2, y: sample.frame.maxY+6, width: ceil(text.width)+4, height: ceil(text.height))
        count.sizeToFit(); count.setFrameOrigin(NSPoint(x: Self.inset-2, y: name.frame.maxY))
    }
    private func updateFill() {
        layer?.backgroundColor = (theme.isDark ? NSColor.white : .black).withAlphaComponent(isChosen ? 0.09 : hovered ? 0.045 : 0).cgColor
    }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); removeOwnTrackingAreas()
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        // Scrolling moves it from under the pointer without a word.
        if hovered, let window, !bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) { hovered = false }
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() } }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// A section: its title, how many different looks its components have, and the components, as many to a row as fit.
@MainActor final class GallerySectionView: FlippedView {
    let section: ComponentSection
    let specimens: [GallerySpecimen]
    private let title: NSTextField, detail: NSTextField
    private static let gap = NSSize(width: 48, height: 44), top: CGFloat = 64
    var onResize: (() -> Void)?
    init(_ section: ComponentSection, kit: ComponentKit) {
        self.section = section
        specimens = section.components.map { GallerySpecimen($0, kit: kit) }
        title = label(section.title, size: 20, weight: .semibold, color: kit.theme.selectedText)
        detail = label("", size: 13, color: kit.theme.muted)
        super.init(frame: .zero)
        [title, detail].forEach(addSubview)
        for specimen in specimens { specimen.onResize = { [weak self] in self?.onResize?() }; addSubview(specimen) }
    }
    required init?(coder: NSCoder) { fatalError() }
    /// The corners, borders and shadows the section's components have between them.
    func summarise() {
        let values = specimens.reduce(into: Set<GalleryValue>()) { $0.formUnion($1.values) }
        let corners = values.compactMap { value -> ComponentLook.Corner? in if case .corner(let corner) = value { return corner }; return nil }.sorted()
        func count(_ kind: GalleryValue.Kind, _ one: String, colored: Bool = false) -> String? {
            let count = values.count { $0.kind == kind && $0.isColoredBorder == colored }
            return count == 0 ? nil : "\(count) \(one)\(count == 1 ? "" : "s")"
        }
        var parts: [String] = []
        if !corners.isEmpty { parts.append("Corners \(corners.map { $0.text.lowercased() }.joined(separator: ", "))") }
        parts += [count(.edge, "border"), count(.edge, "coloured border", colored: true), count(.shadow, "shadow"), count(.fill, "fill")].compactMap { $0 }
        detail.stringValue = parts.joined(separator: "  ·  ")
        needsLayout = true
    }
    private func frames(width: CGFloat) -> ([NSRect], CGFloat) {
        var x: CGFloat = 0, y = Self.top, row: CGFloat = 0, frames: [NSRect] = []
        for specimen in specimens {
            guard !specimen.isHidden else { frames.append(.zero); continue }
            let size = specimen.size
            if x > 0, x+size.width > width { x = 0; y += row+Self.gap.height; row = 0 }
            frames.append(NSRect(origin: NSPoint(x: x, y: y), size: size))
            x += size.width+Self.gap.width; row = max(row, size.height)
        }
        return (frames, y+row)
    }
    func height(width: CGFloat) -> CGFloat { frames(width: width).1 }
    override func layout() {
        super.layout()
        title.sizeToFit(); title.setFrameOrigin(NSPoint(x: -2, y: 0))
        detail.sizeToFit(); detail.setFrameOrigin(NSPoint(x: -2, y: title.frame.maxY+2))
        for (specimen, frame) in zip(specimens, frames(width: bounds.width).0) where !specimen.isHidden { specimen.frame = frame }
    }
}

/// A component in each of its states, under its name and over what it's drawn with.
@MainActor final class GallerySpecimen: FlippedView {
    let component: Component
    private(set) var values: Set<GalleryValue> = []
    private let theme: RiseTheme
    private let name: NSTextField, type: NSTextField, stage = Surface()
    private var stands: [ComponentStand] = []
    private var spec: [(key: NSTextField, value: NSTextField)] = []
    var onResize: (() -> Void)?
    private static let stageTop: CGFloat = 46, specGap: CGFloat = 16, line: CGFloat = 17, keyWidth: CGFloat = 56

    init(_ component: Component, kit: ComponentKit) {
        self.component = component; theme = kit.theme
        name = label(component.name, size: 13, weight: .semibold, color: theme.text)
        type = label(component.type, size: 11, color: theme.muted)
        type.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = false
        [name, type, stage].forEach(addSubview)
        stage.layer?.cornerCurve = .continuous
        stage.cornerRadius = component.ground == .page ? 0 : 14
        switch component.ground {
        case .page: break
        case .sidebar: stage.fill = theme.background
        case .privateWindow: stage.fill = RiseTheme.privateDark.background
        case .popover: stage.fill = NSColor(hex: theme.isDark ? 0x2B2B2D : 0xF1F1F3)
        case .video: stage.fill = NSColor(hex: 0x2E3A46)
        }
        stands = component.make(kit).map { pose in
            let stand = ComponentStand(pose, theme: theme, ground: component.ground)
            stand.onResize = { [weak self] in self?.onResize?() }
            stage.addSubview(stand)
            return stand
        }
        type.isSelectable = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Once it's in the window, in the theme it's shown in.
    func present() { stands.forEach { $0.present() } }
    func measure() {
        let looks = stands.map(\.look)
        values = component.counts ? looks.reduce(into: []) { $0.formUnion(GalleryValue.values(of: $1)) } : []
        // The state that says most about it, the first of those that say as much.
        guard let best = looks.max(by: { $0.detail < $1.detail }) else { return }
        let look = looks.first { $0.detail == best.detail } ?? best
        var lines: [(String, String)] = []
        if let corner = look.corner { lines.append(("Corner", corner.text)) }
        if !look.inner.isEmpty { lines.append(("Inside", look.inner.map { $0.text.lowercased() }.joined(separator: ", "))) }
        for (index, edge) in look.edges.enumerated() { lines.append((index == 0 ? "Border" : "", edge.text)) }
        if look.hasLitEdge, theme.isDark { lines.append((look.edges.isEmpty ? "Border" : "", "Lit from above")) }
        for (index, shadow) in look.shadows.enumerated() { lines.append((index == 0 ? "Shadow" : "", shadow.text)) }
        if let fill = look.fill { lines.append(("Fill", fill.text)) }
        if !look.type.isEmpty { lines.append(("Text", look.type.joined(separator: ", "))) }
        if looks.contains(where: \.hasSystemControls) { lines.append(("Others", "macOS’s own controls")) }
        if let part = look.part { lines.append(("Part", "\(ComponentLook.number(part.width)) × \(ComponentLook.number(part.height)), its largest")) }
        if let stand = stands.first { lines.append(("Size", "\(ComponentLook.number(stand.subjectSize.width)) × \(ComponentLook.number(stand.subjectSize.height))")) }
        spec.forEach { $0.key.removeFromSuperview(); $0.value.removeFromSuperview() }
        spec = lines.map { key, value in
            let fields = (key: label(key, size: 11, color: theme.muted), value: label(value, size: 11, color: theme.text))
            fields.value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            fields.value.isSelectable = true
            addSubview(fields.key); addSubview(fields.value)
            return fields
        }
        needsLayout = true
    }

    var subjectSizes: [NSSize] { stands.map(\.subjectSize) }
    var specification: [(key: String, value: String)] { spec.map { ($0.key.stringValue, $0.value.stringValue) } }
    /// States side by side while they're small, one over another once they're wide.
    private var stacks: Bool { stands.count > 1 && (stands.map { $0.size.width }.max() ?? 0) > 130 }
    private var stageInset: CGFloat { component.ground == .page ? 0 : 18 }
    private var stageSize: NSSize {
        let sizes = stands.map(\.size), gap: CGFloat = stacks ? 14 : 24, count = CGFloat(max(0, sizes.count-1))
        let inner = stacks ? NSSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).reduce(0, +)+gap*count)
            : NSSize(width: sizes.map(\.width).reduce(0, +)+gap*count, height: sizes.map(\.height).max() ?? 0)
        return NSSize(width: inner.width+2*stageInset, height: inner.height+2*stageInset)
    }
    var size: NSSize {
        let words = max(name.intrinsicContentSize.width, type.intrinsicContentSize.width, (spec.map { $0.value.intrinsicContentSize.width }.max() ?? 0)+Self.keyWidth)
        return NSSize(width: ceil(max(stageSize.width, words, 150)), height: ceil(Self.stageTop+stageSize.height+Self.specGap+CGFloat(spec.count)*Self.line))
    }
    override func layout() {
        super.layout()
        name.sizeToFit(); name.setFrameOrigin(NSPoint(x: -2, y: 0))
        type.sizeToFit(); type.setFrameOrigin(NSPoint(x: -2, y: 17))
        stage.frame = NSRect(origin: NSPoint(x: 0, y: Self.stageTop), size: stageSize)
        var point = NSPoint(x: stageInset, y: stageInset)
        for stand in stands {
            stand.frame = NSRect(origin: point, size: stand.size)
            if stacks { point.y += stand.size.height+14 } else { point.x += stand.size.width+24 }
        }
        var y = stage.frame.maxY+Self.specGap
        for (key, value) in spec {
            key.sizeToFit(); key.setFrameOrigin(NSPoint(x: -2, y: y))
            value.sizeToFit(); value.setFrameOrigin(NSPoint(x: Self.keyWidth-2, y: y))
            y += Self.line
        }
    }
}

/// The shadows views have on their layers, to give back. AppKit drops such a shadow once the view's
/// appearance changes, as it does on this page for one shown in the theme Rise isn't using.
@MainActor struct KeptShadows {
    private var kept: [(layer: CALayer, opacity: Float)] = []
    init(of view: NSView) {
        if let layer = view.layer, layer.shadowOpacity > 0 { kept.append((layer, layer.shadowOpacity)) }
        for view in view.subviews { kept += KeptShadows(of: view).kept }
    }
    func restore() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (layer, opacity) in kept where layer.shadowOpacity == 0 { layer.shadowOpacity = opacity }
        CATransaction.commit()
    }
}

/// Where one state of a component stands, with its name. A card that places itself is followed,
/// its host moved so the card is where it's wanted.
@MainActor final class ComponentStand: FlippedView {
    private let pose: ComponentPose
    private let caption: NSTextField?
    private var observer: NSObjectProtocol?
    private var shownSize = NSSize.zero
    private let shadows: KeptShadows
    var onResize: (() -> Void)?
    init(_ pose: ComponentPose, theme: RiseTheme, ground: Component.Ground) {
        self.pose = pose; shadows = KeptShadows(of: pose.host ?? pose.view)
        caption = pose.label.map { label($0, size: 11, color: ground == .video ? NSColor.white.withAlphaComponent(0.6) : theme.muted) }
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = false
        appearance = theme.appearance
        addSubview(pose.host ?? pose.view)
        if let caption { addSubview(caption) }
        shownSize = pose.view.frame.size
        pose.view.postsFrameChangedNotifications = true
        observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: pose.view, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.followed() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    func present() { shadows.restore() }
    private func followed() {
        if pose.host != nil { needsLayout = true }
        guard pose.view.frame.size != shownSize else { return }
        shownSize = pose.view.frame.size
        needsLayout = true; onResize?()
    }
    var subjectSize: NSSize { pose.view.frame.size }
    var size: NSSize {
        let words = caption?.intrinsicContentSize ?? .zero
        return NSSize(width: ceil(max(subjectSize.width, words.width)), height: ceil(subjectSize.height)+(caption == nil ? 0 : 20))
    }
    var look: ComponentLook { ComponentLook(of: pose.view) }
    override func layout() {
        super.layout()
        if let host = pose.host {
            host.setFrameOrigin(NSPoint(x: -pose.view.frame.minX, y: -pose.view.frame.minY))
        } else { pose.view.setFrameOrigin(.zero) }
        if let caption { caption.sizeToFit(); caption.setFrameOrigin(NSPoint(x: -2, y: subjectSize.height+5)) }
    }
}

/// A word to click.
@MainActor final class GalleryLink: NSButton {
    var onClick: (() -> Void)?
    var theme = RiseTheme.neutral { didSet { draw() } }
    private var words = "", size: CGFloat = 13
    private var hovered = false { didSet { draw() } }
    func set(_ words: String, size: CGFloat) {
        self.words = words; self.size = size
        isBordered = false; target = self; action = #selector(clicked); draw()
    }
    private func draw() {
        attributedTitle = NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: size),
                                                                        .foregroundColor: hovered ? theme.selectedText : theme.muted])
    }
    @objc private func clicked() { onClick?() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); removeOwnTrackingAreas()
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// The sections' names, to go to one.
@MainActor final class GalleryLinks: FlippedView {
    private var links: [GalleryLink] = []
    var onPick: ((Int) -> Void)?
    var theme = RiseTheme.neutral { didSet { links.forEach { $0.theme = theme } } }
    func set(_ titles: [String]) {
        links.forEach { $0.removeFromSuperview() }
        links = titles.enumerated().map { index, title in
            let link = GalleryLink(); link.set(title, size: 13); link.theme = theme; link.sizeToFit()
            link.onClick = { [weak self] in self?.onPick?(index) }
            addSubview(link); return link
        }
        needsLayout = true
    }
    private func frames(width: CGFloat) -> ([NSRect], CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, frames: [NSRect] = []
        for link in links {
            let size = link.frame.size
            if x > 0, x+size.width > width { x = 0; y += 24 }
            frames.append(NSRect(origin: NSPoint(x: x, y: y), size: size)); x += size.width+18
        }
        return (frames, y+20)
    }
    func height(width: CGFloat) -> CGFloat { frames(width: width).1 }
    override func layout() {
        super.layout()
        for (link, frame) in zip(links, frames(width: bounds.width).0) { link.frame = frame }
    }
}
