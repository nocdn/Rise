import AppKit
import RiseCore

/// A group's icon and colour, opened from its icon into the card its folded tabs show in, beside
/// its header: its colours in a row, as Scribe's Pick Icon has them, the chosen one shrunk inside
/// a ring of itself, over every icon in eight columns under them, in its ink. A colour turns the
/// group, and the icons in a wave from the colour's own column at the top; an icon is the group's,
/// and the card goes back into its header.
@MainActor final class TabGroupIconPicker: FlippedView {
    /// A column for each colour, the icons in the colours' columns.
    static var columns: Int { TabGroupColor.all.count }
    static let cell: CGFloat = 32, padding: CGFloat = 10
    static var width: CGFloat { CGFloat(columns)*cell+2*padding }
    static let colourRowHeight: CGFloat = 34
    /// Between the colours and the first icons: a little more than between rows of icons.
    static let colourGap: CGFloat = 6
    /// How long each step of the wave waits after the one before: a row down, or a column across.
    static let waveStep: TimeInterval = 0.028
    static func waveDelay(index: Int, from column: Int) -> TimeInterval {
        Double(index/columns+abs(index%columns-column))*waveStep
    }
    static var rows: Int { (TabGroupIcons.all.count+columns-1)/columns }
    static var contentHeight: CGFloat { padding+colourRowHeight+colourGap+CGFloat(rows)*cell+padding }
    /// The selected icon's box, faintly its colour.
    static func tint(_ color: Int, _ theme: RiseTheme) -> NSColor { TabGroupColor.swatch(color).base.withAlphaComponent(theme.isDark ? 0.2 : 0.14) }

    let groupID: UUID
    private let panel = CardPanel(darkShadow: 0.12)
    private let clip = FlippedView()
    let scroll = CardScrollView()
    private let content = FlippedView()
    private(set) var dots: [GroupColourDot] = []
    private(set) var cells: [GroupIconCell] = []
    private(set) var color: Int
    private(set) var icon: String?
    private(set) var theme: RiseTheme
    var onPickColour: ((Int) -> Void)?
    var onPickIcon: ((String?) -> Void)?
    /// Where it grows out of and shrinks back into, in its own coordinates: its header's middle,
    /// at its edge beside the header, as a folded group's card does.
    private(set) var origin = CGPoint.zero

    init(groupID: UUID, color: Int, icon: String?, theme: RiseTheme) {
        self.groupID = groupID; self.color = color; self.theme = theme
        self.icon = TabGroupIcons.glyph(icon).name == TabGroupIcons.folder.name ? nil : icon
        super.init(frame: .zero)
        wantsLayer = true; clipsToBounds = false; layer?.masksToBounds = false
        clip.wantsLayer = true; clip.layer?.cornerRadius = FindBar.radius
        clip.layer?.cornerCurve = .continuous; clip.layer?.masksToBounds = true
        scroll.useCardScroller(); scroll.hideScrollerUntilScrolled()
        scroll.documentView = content; scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        clip.addSubview(scroll); panel.addSubview(clip); addSubview(panel)
        let chosen = TabGroupIcons.glyph(icon).name
        for index in TabGroupColor.all.indices {
            let dot = GroupColourDot(index: index)
            dot.onPick = { [weak self] in self?.pickColour(index) }
            content.addSubview(dot); dots.append(dot)
        }
        for glyph in TabGroupIcons.all {
            let cell = GroupIconCell(glyph: glyph)
            cell.onPick = { [weak self] in self?.pickIcon(glyph.name) }
            content.addSubview(cell); cells.append(cell)
        }
        applyTheme(theme)
        for dot in dots { dot.setSelected(dot.index == color, animated: false) }
        for cell in cells { cell.setSelected(cell.glyph.name == chosen, animated: false) }
        setAccessibilityElement(true); setAccessibilityRole(.popover); setAccessibilityLabel("Icon and Colour")
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        appearance = theme.appearance
        panel.fill = theme.isDark ? theme.popup : TabAppearance.selectedFill(theme)
        panel.applyTheme(theme)
        for dot in dots { dot.applyTheme(theme) }
        for cell in cells { cell.apply(color: color, theme: theme) }
    }

    /// Beside its group's header, `left` of the window's edge, level with the header unless that
    /// would take it past `maxBottom`; shorter than its icons, scrolling them, where the window is.
    func place(left: CGFloat, anchorTop: CGFloat, maxBottom: CGFloat) {
        let height = min(Self.contentHeight, max(160, maxBottom-8))
        let top = max(8, min(anchorTop, maxBottom-height))
        frame = NSRect(x: left, y: top, width: Self.width, height: height)
        origin = CGPoint(x: 0, y: anchorTop-top+TabAppearance.height/2)
        layoutSubtreeIfNeeded()
        if let chosen = cells.first(where: \.isSelected), chosen.frame.maxY > scroll.contentView.bounds.maxY {
            content.scrollToVisible(chosen.frame.insetBy(dx: 0, dy: -Self.padding))
        }
    }
    override func layout() {
        super.layout()
        panel.frame = bounds; clip.frame = bounds; scroll.frame = clip.bounds
        panel.layer?.shadowPath = PageOutline.path(in: panel.bounds, radius: FindBar.radius, continuous: true)
        content.frame = NSRect(x: 0, y: 0, width: Self.width, height: Self.contentHeight)
        let p = Self.padding, cell = Self.cell
        for dot in dots { dot.frame = NSRect(x: p+CGFloat(dot.index)*cell, y: p, width: cell, height: Self.colourRowHeight) }
        let top = p+Self.colourRowHeight+Self.colourGap
        for (index, view) in cells.enumerated() {
            view.frame = NSRect(x: p+CGFloat(index%Self.columns)*cell, y: top+CGFloat(index/Self.columns)*cell, width: cell, height: cell)
        }
    }

    /// The colours turn to it, and the icons in a wave: first the top row's under the colour,
    /// then outward and down, a step for each row and each column away.
    func pickColour(_ index: Int) {
        guard index != color, TabGroupColor.all.indices.contains(index) else { return }
        color = index
        for dot in dots { dot.setSelected(dot.index == index, animated: true) }
        let column = index%Self.columns
        for (place, cell) in cells.enumerated() {
            cell.recolour(index, theme: theme, after: Self.waveDelay(index: place, from: column))
        }
        onPickColour?(index)
    }
    func pickIcon(_ name: String) {
        let name = name == TabGroupIcons.folder.name ? nil : name
        icon = name
        let chosen = TabGroupIcons.glyph(name).name
        for cell in cells { cell.setSelected(cell.glyph.name == chosen, animated: true) }
        onPickIcon?(name)
    }

    func present() { CardMotionAnimator.animateIn(self, CardMotion.selected, tab: origin) }
    func dismiss(done: @escaping () -> Void) {
        hover(nil)
        CardMotionAnimator.animateOut(self, CardMotion.selected, tab: origin, done: done)
    }

    // The icon under the pointer is lit as a tab's close button is.
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); removeOwnTrackingAreas()
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hover(event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { hover(event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    @objc private func scrolled() { hover(window?.mouseLocationOutsideOfEventStream) }
    func cell(at location: NSPoint?) -> GroupIconCell? {
        guard let location, bounds.contains(convert(location, from: nil)),
              scroll.contentView.bounds.contains(scroll.contentView.convert(location, from: nil)) else { return nil }
        let point = content.convert(location, from: nil)
        return cells.first { $0.frame.contains(point) }
    }
    private func hover(_ location: NSPoint?) {
        let hovered = cell(at: location)
        for cell in cells { cell.isHovered = cell === hovered }
    }
}

/// A colour's circle; chosen, it shrinks inside a soft ring of itself, the two together a touch
/// bigger than the circle was, so they look the same size as the others: Scribe's, smaller.
@MainActor final class GroupColourDot: FlippedView {
    static let diameter: CGFloat = 22
    static let ringWidth: CGFloat = 1.75
    /// Between the shrunk circle and the ring.
    static let ringGap: CGFloat = 2
    /// Across the ring's outer edge: a little more than an unchosen circle, as a ring reads smaller.
    static let chosenDiameter: CGFloat = 26
    /// The chosen circle's scale, inside its ring.
    static var chosenScale: CGFloat { (chosenDiameter-2*(ringWidth+ringGap))/diameter }
    let index: Int
    /// Holds the circle and its ring, shrunk a little while pressed.
    let body = CALayer(), fill = CALayer(), ring = CAShapeLayer()
    private(set) var isSelected = false
    var onPick: (() -> Void)?
    private var pressed = false { didSet { if pressed != oldValue { PressScale.set(body, to: pressed ? 0.88 : 1) } } }
    init(index: Int) {
        self.index = index
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = false
        body.addSublayer(fill); body.addSublayer(ring); layer?.addSublayer(body)
        ring.fillColor = nil; ring.lineWidth = Self.ringWidth; ring.opacity = 0
        setAccessibilityElement(true); setAccessibilityRole(.radioButton)
        setAccessibilityLabel(TabGroupColor.swatch(index).name)
    }
    required init?(coder: NSCoder) { fatalError() }
    func applyTheme(_ theme: RiseTheme) {
        let base = TabGroupColor.swatch(index).base
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fill.backgroundColor = base.cgColor; ring.strokeColor = base.withAlphaComponent(0.45).cgColor
        CATransaction.commit()
    }
    /// Chosen, the circle shrinks into its ring as the ring grows in round it; unchosen, it comes
    /// back out as the ring goes.
    func setSelected(_ selected: Bool, animated: Bool) {
        isSelected = selected
        setAccessibilityValue(selected ? 1 : 0)
        let opacity: Float = selected ? 1 : 0, scale = selected ? Self.chosenScale : 1
        guard animated, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            ring.removeAllAnimations(); fill.removeAllAnimations()
            ring.opacity = opacity; ring.transform = CATransform3DIdentity
            fill.transform = CATransform3DMakeScale(scale, scale, 1)
            CATransaction.commit()
            return
        }
        let wasScale = ((fill.presentation() ?? fill).value(forKeyPath: "transform.scale") as? CGFloat) ?? (selected ? 1 : Self.chosenScale)
        guard ring.opacity != opacity || abs(wasScale-scale) > 0.001 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = ring.presentation()?.opacity ?? ring.opacity; fade.toValue = opacity; fade.duration = 0.13
        let grow = CASpringAnimation(perceptualDuration: 0.2, bounce: 0.2)
        grow.keyPath = "transform.scale"
        grow.fromValue = selected ? 0.82 : 1; grow.toValue = selected ? 1 : 0.9; grow.duration = grow.settlingDuration
        ring.opacity = opacity
        ring.add(fade, forKey: "fade"); ring.add(grow, forKey: "grow")
        let shrink = CASpringAnimation(perceptualDuration: 0.2, bounce: 0.1)
        shrink.keyPath = "transform.scale"
        shrink.fromValue = wasScale; shrink.toValue = scale; shrink.duration = shrink.settlingDuration
        fill.transform = CATransform3DMakeScale(scale, scale, 1)
        fill.add(shrink, forKey: "shrink")
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        body.bounds = bounds; body.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let d = Self.diameter
        fill.bounds = CGRect(x: 0, y: 0, width: d, height: d); fill.position = body.position
        fill.cornerRadius = d/2
        let ringDiameter = Self.chosenDiameter-Self.ringWidth
        ring.frame = body.bounds
        ring.path = CGPath(ellipseIn: CGRect(x: (bounds.width-ringDiameter)/2, y: (bounds.height-ringDiameter)/2,
                                             width: ringDiameter, height: ringDiameter), transform: nil)
        CATransaction.commit()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) { pressed = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        let inside = pressed && bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { onPick?() }
    }
    override func accessibilityPerformPress() -> Bool { onPick?(); return true }
}

/// An icon to pick, in its group's ink: lit under the pointer as a tab's close button is, and
/// chosen, in a box faintly its colour.
@MainActor final class GroupIconCell: FlippedView {
    static let box: CGFloat = 28
    /// The icon's box: the folder drawn on all of it, Tabler's on 20 points of it.
    static let side: CGFloat = 25
    let glyph: TabGroupIcons.Glyph
    let shade = CALayer()
    let icon = TabGroupIcon(side: GroupIconCell.side, lineWidth: 1.5)
    private(set) var isSelected = false
    var isHovered = false { didSet { if isHovered != oldValue { style(animated: false) } } }
    var onPick: (() -> Void)?
    private var color = 0, theme = RiseTheme.neutral
    private var pressed = false { didSet { if pressed != oldValue { PressScale.set(icon, to: pressed ? 0.86 : 1) } } }
    init(glyph: TabGroupIcons.Glyph) {
        self.glyph = glyph
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = false
        shade.cornerCurve = .continuous
        StyleSet.follow(self) { $0.shade.cornerRadius = Corner.control(7) }
        layer?.addSublayer(shade); layer?.addSublayer(icon)
        icon.show(glyph.name)
        setAccessibilityElement(true); setAccessibilityRole(.radioButton); setAccessibilityLabel(glyph.label)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// Its group's colour, at once.
    func apply(color: Int, theme: RiseTheme) {
        self.color = color; self.theme = theme
        icon.ink(TabGroupColor.ink(color, theme), dark: theme.isDark)
        style(animated: false)
    }
    /// Its group's colour, turning to it after `delay`, as its place in the wave comes.
    func recolour(_ color: Int, theme: RiseTheme, after delay: TimeInterval) {
        self.color = color; self.theme = theme
        icon.ink(TabGroupColor.ink(color, theme), dark: theme.isDark, after: delay)
        if isSelected { Recolour.fade(shade, "backgroundColor", to: TabGroupIconPicker.tint(color, theme).cgColor, after: delay) }
    }
    func setSelected(_ selected: Bool, animated: Bool) {
        guard selected != isSelected else { return }
        isSelected = selected
        setAccessibilityValue(selected ? 1 : 0)
        style(animated: animated)
    }
    private var shadeColor: CGColor? {
        if isSelected { return TabGroupIconPicker.tint(color, theme).cgColor }
        guard isHovered else { return nil }
        return (theme.isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.05)).cgColor
    }
    /// Choosing one fades its box in, and the last one's out; the pointer's shade is there at once.
    private func style(animated: Bool) {
        if animated, window != nil { Recolour.fade(shade, "backgroundColor", to: shadeColor, duration: 0.18); return }
        // A colour still on its way in the wave is left to arrive.
        guard shade.animation(forKey: TabGroupIcon.recolourKey+"backgroundColor") == nil || !isSelected else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shade.removeAnimation(forKey: TabGroupIcon.recolourKey+"backgroundColor")
        shade.backgroundColor = shadeColor
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        shade.bounds = CGRect(x: 0, y: 0, width: Self.box, height: Self.box); shade.position = middle
        icon.position = middle
        CATransaction.commit()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) { pressed = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        let inside = pressed && bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { onPick?() }
    }
    override func accessibilityPerformPress() -> Bool { onPick?(); return true }
}

@MainActor extension BrowserController {
    /// A click on a group's icon opens its icons and colours, or closes them again.
    func toggleGroupIconPicker(_ id: UUID) {
        if groupIconPicker?.groupID == id { closeGroupIconPicker(); return }
        showGroupIconPicker(id)
    }
    func showGroupIconPicker(_ id: UUID) {
        closeGroupIconPicker(animated: false)
        guard isSidebarShown, let group = tabGroups.first(where: { $0.id == id }), let header = sidebar.groupHeaders[id],
              header.window != nil, !header.isHiddenOrHasHiddenAncestor, !header.isRenaming else { return }
        giveWayToGroupIconPicker()
        let picker = TabGroupIconPicker(groupID: id, color: group.color, icon: group.icon, theme: theme)
        picker.onPickColour = { [weak self] color in self?.setGroupColor(id, color) }
        // Picking an icon is all there is to do: the card goes back into the header with it.
        picker.onPickIcon = { [weak self] icon in self?.setGroupIcon(id, icon); self?.closeGroupIconPicker() }
        let overlay = ClickAwayOverlay()
        overlay.frame = root.bounds; overlay.autoresizingMask = [.width, .height]
        overlay.card = picker; overlay.addSubview(picker)
        overlay.dismiss = { [weak self] in self?.closeGroupIconPicker() }
        root.addSubview(overlay, positioned: .below, relativeTo: dismissArea)
        picker.place(left: sidebar.frame.maxX+TabHoverCards.gap, anchorTop: previewAnchor(header).top, maxBottom: root.bounds.height-8)
        groupIconPicker = picker
        header.holdsIconHover = true
        picker.present()
        NSAccessibility.post(element: picker, notification: .created)
    }
    /// Back into its header, or gone at once.
    func closeGroupIconPicker(animated: Bool = true) {
        guard let picker = groupIconPicker else { return }
        groupIconPicker = nil
        sidebar.groupHeaders[picker.groupID]?.holdsIconHover = false
        let overlay = picker.superview as? ClickAwayOverlay
        // Clicks reach what's under it again while it goes.
        overlay?.dismiss = nil
        guard animated else { overlay?.removeFromSuperview(); return }
        picker.dismiss { overlay?.removeFromSuperview() }
    }
    func setGroupIcon(_ id: UUID, _ icon: String?) {
        guard let index = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        let name = TabGroupIcons.glyph(icon).name == TabGroupIcons.folder.name ? nil : icon
        guard tabGroups[index].icon != name else { return }
        tabGroups[index].icon = name
        update(); scheduleSave()
    }
    /// Its group gone, or its header out of sight, it goes.
    func refreshGroupIconPicker() {
        guard let picker = groupIconPicker else { return }
        guard tabGroups.contains(where: { $0.id == picker.groupID }), let header = sidebar.groupHeaders[picker.groupID],
              header.window != nil, !header.isHiddenOrHasHiddenAncestor, isSidebarShown, picker.theme == theme else { closeGroupIconPicker(animated: false); return }
    }
}
