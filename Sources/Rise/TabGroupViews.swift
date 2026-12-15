import AppKit
import RiseCore

/// The colours a tab group can take, each with an ink for its title on Light and on Dark.
@MainActor enum TabGroupColor {
    struct Swatch { let name: String; let base: NSColor; let lightInk: NSColor; let darkInk: NSColor }
    static let all: [Swatch] = [
        Swatch(name: "Blue", base: NSColor(hex: 0x4C8DF6), lightInk: NSColor(hex: 0x1F5FD1), darkInk: NSColor(hex: 0x9CC2FF)),
        Swatch(name: "Green", base: NSColor(hex: 0x3FB26B), lightInk: NSColor(hex: 0x1D7A42), darkInk: NSColor(hex: 0x8EDDAA)),
        Swatch(name: "Purple", base: NSColor(hex: 0x9B6CF0), lightInk: NSColor(hex: 0x6A3CCB), darkInk: NSColor(hex: 0xC7AEFF)),
        Swatch(name: "Orange", base: NSColor(hex: 0xF08A3C), lightInk: NSColor(hex: 0xB0550F), darkInk: NSColor(hex: 0xFFBE8A)),
        Swatch(name: "Pink", base: NSColor(hex: 0xEC5F9A), lightInk: NSColor(hex: 0xB32E67), darkInk: NSColor(hex: 0xFFA3C9)),
        Swatch(name: "Teal", base: NSColor(hex: 0x2FAFB8), lightInk: NSColor(hex: 0x117A82), darkInk: NSColor(hex: 0x86DCE2)),
        Swatch(name: "Yellow", base: NSColor(hex: 0xE0B323), lightInk: NSColor(hex: 0x876600), darkInk: NSColor(hex: 0xF2D57A)),
        Swatch(name: "Grey", base: NSColor(hex: 0x8E8E93), lightInk: NSColor(hex: 0x55555A), darkInk: NSColor(hex: 0xC7C7CC)),
    ]
    static func swatch(_ index: Int) -> Swatch { all[(index % all.count + all.count) % all.count] }
    /// Its title's ink, and its chevron's, fainter.
    static func ink(_ index: Int, _ theme: RiseTheme) -> NSColor { theme.isDark ? swatch(index).darkInk : swatch(index).lightInk }
    /// The group's card: its colour, faintly, with a fine edge of it.
    static func fill(_ index: Int, _ theme: RiseTheme) -> NSColor { swatch(index).base.withAlphaComponent(theme.isDark ? 0.09 : 0.07) }
    static func edge(_ index: Int, _ theme: RiseTheme) -> NSColor { swatch(index).base.withAlphaComponent(theme.isDark ? 0.14 : 0.16) }
    /// The colour a new group takes: the first no group has, or the next round.
    static func next(after groups: [TabGroup]) -> Int {
        let used = Set(groups.map(\.color))
        return all.indices.first { !used.contains($0) } ?? groups.count
    }
}

/// A group in the sidebar, as Dia draws a folder: a header a tab's height, with its title and a
/// chevron, over its tabs on a faint card of its colour rounded as a tab is, open or folded. Folded,
/// the card is round its header, and the current tab when it's in the group.
@MainActor enum TabGroupLayout {
    static let headerHeight = TabAppearance.height
    static var radius: CGFloat { TabAppearance.radius }
    /// A row or card set in from the list's edge by `inset` is rounded to follow the card round it,
    /// its corners' curves running alongside: a group's tabs, a selection's, and a selection's card
    /// in a group.
    static func radius(inset: CGFloat) -> CGFloat { max(0, radius-max(0, inset)) }
    /// Room in the card between the header and the first tab, as between tabs, and under the last.
    static let topPadding = TabAppearance.spacing, bottomPadding: CGFloat = 2
    /// How far in the group's tabs sit from the card's left and right edges.
    static let indent: CGFloat = 2, trailing: CGFloat = 2
    /// Room over and under the card, apart from the tabs round it.
    static let margin: CGFloat = 3
    /// The chevron's turn, Dia's spring: quick, and all but settled at once.
    static func turn() -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: "transform.rotation.z")
        spring.mass = 1; spring.stiffness = 1980; spring.damping = 81
        return spring
    }
}

/// A group's header: its icon, its title, and at its end, where a tab's close button is, a chevron,
/// which fold the group away or open it. It has no fill of its own: it sits on its card, open or
/// folded. Its icon is a button, lit under the pointer as a tab's close button is, that opens the
/// group's icons and colours beside it.
@MainActor final class TabGroupHeader: FlippedView, NSTextFieldDelegate {
    let groupID: UUID
    let title = NSTextField(labelWithString: "")
    /// A folder before its title, where its tabs' favicons are, drawn in its ink and filled with
    /// it faintly, as Dia's folders have; or the icon it's been given.
    let icon = TabGroupIcon()
    /// Behind the icon: a tab's close button's shade, under the pointer or while its icons show.
    let iconShade = CALayer()
    /// Whether the pointer is over the icon.
    private(set) var isIconHovered = false
    /// Lit as if hovered while the icons it opened show.
    var holdsIconHover = false { didSet { if holdsIconHover != oldValue { shadeIcon() } } }
    private lazy var iconElement = TabGroupIconElement(header: self)
    private let chevron = CAShapeLayer()
    private var theme = RiseTheme.neutral
    private(set) var group: TabGroup
    private(set) var isRenaming = false
    private var hasInk = false
    /// Whether the pointer is over it.
    private(set) var isHovered = false
    /// Whether it has taken its place in the list yet, which a new one fades in at.
    var hasBeenPlaced = false
    var onToggle: (() -> Void)?
    var onMenu: ((NSEvent) -> Void)?
    var onRename: ((String) -> Void)?
    var onHover: ((Bool) -> Void)?
    /// A click on its icon.
    var onIconClick: (() -> Void)?
    /// Dragged, it takes its whole group along.
    var onDragStart: ((NSEvent) -> Void)?
    var onDragMove: ((NSEvent) -> Void)?
    var onDragEnd: ((NSEvent) -> Void)?
    static let turnKey = "Rise.GroupChevronTurn"
    /// The folder's centre, on its tabs' favicons'; where the title starts, its text in line with
    /// theirs; and the chevron's centre from the end, in line with their close buttons.
    static let iconX: CGFloat = TabGroupLayout.indent+16, titleX: CGFloat = TabGroupLayout.indent+30
    /// The icon's button, as big as a tab's close button.
    static let iconButtonSide: CGFloat = 24
    static let chevronInset: CGFloat = TabGroupLayout.trailing+16.5
    init(group: TabGroup) {
        groupID = group.id; self.group = group
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = false
        chevron.fillColor = nil; chevron.lineCap = .round; chevron.lineJoin = .round; chevron.lineWidth = 1.4
        chevron.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
        var scale = CGAffineTransform(scaleX: 0.75, y: 0.75)
        chevron.path = TablerIcon.path(TablerIcon.chevronDown).copy(using: &scale)
        chevron.setAffineTransform(Self.chevronTransform(folded: group.collapsed))
        layer?.addSublayer(chevron)
        iconShade.bounds = CGRect(x: 0, y: 0, width: Self.iconButtonSide, height: Self.iconButtonSide)
        iconShade.cornerCurve = .continuous
        // A tab's close button's corners, worked out again when the style set's switched.
        StyleSet.follow(self) { $0.iconShade.cornerRadius = Corner.control(6) }
        layer?.addSublayer(iconShade)
        layer?.addSublayer(icon)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingTail; title.cell?.usesSingleLineMode = true
        title.delegate = self; title.focusRingType = .none
        addSubview(title)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// Folded, the chevron points along the title, as a closed disclosure does.
    static func chevronAngle(folded: Bool) -> CGFloat { folded ? -.pi/2 : 0 }
    static func chevronTransform(folded: Bool) -> CGAffineTransform { CGAffineTransform(rotationAngle: chevronAngle(folded: folded)) }
    /// The chevron's angle on screen, mid-turn included.
    var shownChevronAngle: CGFloat {
        ((chevron.presentation() ?? chevron).value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0
    }
    var isChevronTurning: Bool { chevron.animation(forKey: Self.turnKey) != nil }
    /// The chevron's centre, in its own coordinates.
    var chevronCentre: CGPoint { chevron.position }

    func apply(group: TabGroup, theme: RiseTheme) {
        let folding = group.collapsed != self.group.collapsed
        let moves = window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // A colour picked turns it, as the icons it was picked among turn; a new theme is simply there.
        let inked = hasInk && theme == self.theme && group.color == self.group.color
        let recolouring = moves && hasInk && theme == self.theme && group.color != self.group.color
        hasInk = true
        let swapping = TabGroupIcons.glyph(group.icon).name != icon.glyph.name
        let start = shownChevronAngle
        self.group = group; self.theme = theme
        if !isRenaming { title.stringValue = group.title }
        let ink = TabGroupColor.ink(group.color, theme)
        if recolouring { title.layer?.add(Self.crossfade(), forKey: Self.recolourKey) }
        title.textColor = ink
        if swapping { swapIcon(to: group.icon, animated: moves && hasBeenPlaced) }
        if recolouring {
            icon.ink(ink, dark: theme.isDark, after: 0)
            Recolour.fade(chevron, "strokeColor", to: ink.withAlphaComponent(0.75).cgColor)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // Inked already, it's left as it is, a colour still fading in included.
        if !recolouring, !inked { chevron.strokeColor = ink.withAlphaComponent(0.75).cgColor; icon.ink(ink, dark: theme.isDark) }
        let end = Self.chevronAngle(folded: group.collapsed)
        chevron.setAffineTransform(Self.chevronTransform(folded: group.collapsed))
        CATransaction.commit()
        // It turns by angle from where it shows, so a quick second click turns it back from there.
        if folding, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let spring = TabGroupLayout.turn()
            spring.fromValue = start; spring.toValue = end
            spring.duration = spring.settlingDuration
            chevron.add(spring, forKey: Self.turnKey)
        } else if folding { chevron.removeAnimation(forKey: Self.turnKey) }
        let count = group.tabIDs.count
        setAccessibilityLabel("\(group.displayTitle), \(count) tab\(count == 1 ? "" : "s"), \(group.collapsed ? "collapsed" : "expanded")")
        shadeIcon()
        needsLayout = true
    }
    static let recolourKey = "Rise.GroupHeaderRecolour", swapKey = "Rise.GroupIconSwap", popKey = "Rise.GroupIconPop"
    static func crossfade() -> CATransition {
        let fade = CATransition(); fade.type = .fade; fade.duration = Recolour.duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return fade
    }
    /// A new icon comes in where the last was, crossfading as it springs up from a little smaller.
    private func swapIcon(to name: String?, animated: Bool) {
        icon.show(name)
        guard animated else { return }
        let fade = CATransition(); fade.type = .fade; fade.duration = 0.15
        icon.add(fade, forKey: Self.swapKey)
        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.mass = 1; pop.stiffness = 520; pop.damping = 2*0.6*sqrt(520)
        pop.fromValue = 0.7; pop.toValue = 1; pop.duration = pop.settlingDuration
        icon.add(pop, forKey: Self.popKey)
    }
    /// Where its icon's button is, in its own coordinates.
    var iconFrame: NSRect {
        let side = Self.iconButtonSide
        return NSRect(x: Self.iconX-side/2, y: bounds.midY-side/2, width: side, height: side)
    }
    private func shadeIcon() {
        let lit = (isIconHovered || holdsIconHover) && !isRenaming
        let shade = theme.isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.05)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        iconShade.backgroundColor = lit ? shade.cgColor : nil
        CATransaction.commit()
    }
    private func setIconHovered(_ hovered: Bool) {
        guard hovered != isIconHovered else { return }
        isIconHovered = hovered; shadeIcon()
    }
    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        let titleHeight = ceil(title.intrinsicContentSize.height)
        let titleX = Self.titleX, room = max(0, w-titleX-Self.chevronInset-12)
        let textWidth = ceil(title.attributedStringValue.size().width)
        title.frame = NSRect(x: titleX, y: (h-titleHeight)/2, width: isRenaming ? room : min(textWidth+4, room), height: titleHeight)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        chevron.position = CGPoint(x: w-Self.chevronInset, y: h/2)
        icon.position = CGPoint(x: Self.iconX, y: h/2)
        iconShade.position = icon.position
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        removeOwnTrackingAreas()
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        refreshHover()
    }
    override func mouseEntered(with event: NSEvent) { pointerMoved(to: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { pointerMoved(to: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { setHovered(false); setIconHovered(false) }
    private func pointerMoved(to location: NSPoint) {
        let frontmost = window == nil || isFrontmost(at: location)
        setHovered(frontmost)
        setIconHovered(frontmost && iconFrame.contains(convert(location, from: nil)))
    }
    /// Moving or folding can leave its tracking state at the old geometry.
    func refreshHover() {
        guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor, alphaValue > 0.01 else { setHovered(false); setIconHovered(false); return }
        let location = window.mouseLocationOutsideOfEventStream, point = convert(location, from: nil)
        let over = visibleRect.intersection(bounds).contains(point) && isFrontmost(at: location)
        setHovered(over); setIconHovered(over && iconFrame.contains(point))
    }
    /// Under the pointer, folded, its tabs show in a card beside it (`TabGroupCard.swift`).
    func setHovered(_ hovered: Bool) {
        let hovered = hovered && !isRenaming
        guard hovered != isHovered else { return }
        isHovered = hovered
        onHover?(hovered)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, frame.contains(point) else { return nil }
        let local = convert(point, from: superview)
        if isRenaming, title.frame.contains(local) { return title.hitTest(convert(local, to: title.superview)) ?? title }
        return self
    }
    /// A click folds or opens it in a window in the background too, as one on a tab switches to it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// A click away from the title folds or opens it at once, however quickly they come. One on the
    /// title waits a double-click's time: a second there renames it instead.
    private var pendingToggle: DispatchWorkItem?
    private var pressedTitle = false, pressRenamed = false
    /// A press on the icon, which shrinks it a little until it's let go, as a button's glyph does.
    private var pressedIcon = false
    private var pressEvent: NSEvent?, dragging = false
    private func isOnTitle(_ event: NSEvent) -> Bool {
        !group.title.isEmpty && title.frame.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseDown(with event: NSEvent) {
        pressRenamed = false; cancelPress()
        if event.modifierFlags.contains(.control) { onMenu?(event); return }
        pressedTitle = isOnTitle(event)
        if pressedTitle, event.clickCount >= 2, pendingToggle != nil { pressRenamed = true; beginRename(); return }
        if !isRenaming { pressEvent = event }
        if !isRenaming, iconFrame.contains(convert(event.locationInWindow, from: nil)) { pressIcon(true) }
    }
    private func pressIcon(_ pressed: Bool) {
        guard pressed != pressedIcon else { return }
        pressedIcon = pressed
        PressScale.set(icon, to: pressed ? 0.86 : 1)
    }
    override var mouseDownCanMoveWindow: Bool { false }
    /// As far as a tab is pulled before it's dragged rather than clicked.
    override func mouseDragged(with event: NSEvent) {
        guard let pressEvent else { return }
        let from = pressEvent.locationInWindow, to = event.locationInWindow
        if !dragging, abs(to.y-from.y) >= 3 || to.x-from.x >= 3 {
            // A click just before, still waiting to see if it was a double-click's first, was this drag's.
            pendingToggle?.cancel(); pendingToggle = nil
            pressIcon(false)
            dragging = true; onDragStart?(pressEvent)
        }
        if dragging { onDragMove?(event) }
    }
    func cancelPress() { pressEvent = nil; dragging = false; pressIcon(false) }
    override func mouseUp(with event: NSEvent) {
        let pressed = pressEvent != nil, wasDragging = dragging, onIcon = pressedIcon
        cancelPress()
        if wasDragging { onDragEnd?(event); return }
        guard pressed, !event.modifierFlags.contains(.control), !pressRenamed, !isRenaming,
              bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        // Its icon opens its icons and colours; it doesn't fold or open the group.
        if onIcon { if iconFrame.contains(convert(event.locationInWindow, from: nil)) { onIconClick?() }; return }
        guard pressedTitle, event.clickCount == 1 else { onToggle?(); return }
        if let earlier = pendingToggle { earlier.cancel(); pendingToggle = nil; onToggle?() }
        let toggle = DispatchWorkItem { [weak self] in self?.pendingToggle = nil; self?.onToggle?() }
        pendingToggle = toggle
        DispatchQueue.main.asyncAfter(deadline: .now()+NSEvent.doubleClickInterval, execute: toggle)
    }
    override func rightMouseDown(with event: NSEvent) { onMenu?(event) }
    override func accessibilityPerformPress() -> Bool { onToggle?(); return true }
    override func accessibilityChildren() -> [Any]? { (super.accessibilityChildren() ?? [])+[iconElement] }

    func beginRename() {
        pendingToggle?.cancel(); pendingToggle = nil
        guard !isRenaming else { return }
        setHovered(false); isRenaming = true; shadeIcon()
        title.isEditable = true; title.isSelectable = true
        title.stringValue = group.title
        needsLayout = true; layoutSubtreeIfNeeded()
        window?.makeFirstResponder(title)
        title.currentEditor()?.selectAll(nil)
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        guard isRenaming else { return }
        isRenaming = false
        title.isEditable = false; title.isSelectable = false
        let text = title.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, text != group.title { onRename?(text) } else { title.stringValue = group.title }
        needsLayout = true
        refreshHover()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(cancelOperation(_:)) {
            title.stringValue = group.title; window?.makeFirstResponder(nil); return true
        }
        return false
    }
}

/// A group's card, behind its header and tabs; or, with no group yet, Shift-selected tabs' card,
/// which becomes their group's when they're grouped. It's drawn under every row, those fading
/// in or out of a group as it opens or folds included.
@MainActor final class TabGroupBackground: FlippedView {
    var groupID: UUID
    /// The Shift-selected rows a selection's card is round.
    var rowIDs = Set<UUID>()
    init(groupID: UUID) {
        self.groupID = groupID
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerCurve = .continuous; layer?.cornerRadius = TabGroupLayout.radius
        layer?.borderWidth = 0.5; layer?.zPosition = -2
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    var radius: CGFloat { layer?.cornerRadius ?? 0 }
    static let roundKey = "Rise.GroupCardRadius"
    private var shown: (color: Int, theme: RiseTheme)?
    /// A group's colour; a selection's, the colour its group will take. A colour picked for it
    /// fades in, as its header's ink does.
    func apply(color: Int, theme: RiseTheme) {
        guard let layer, shown.map({ $0.color != color || $0.theme != theme }) ?? true else { return }
        let fades = shown?.theme == theme && window != nil
        shown = (color, theme)
        let fill = TabGroupColor.fill(color, theme).cgColor, edge = TabGroupColor.edge(color, theme).cgColor
        guard fades else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.removeAnimation(forKey: TabGroupIcon.recolourKey+"backgroundColor"); layer.removeAnimation(forKey: TabGroupIcon.recolourKey+"borderColor")
            layer.backgroundColor = fill; layer.borderColor = edge
            CATransaction.commit()
            return
        }
        Recolour.fade(layer, "backgroundColor", to: fill)
        Recolour.fade(layer, "borderColor", to: edge)
    }
    /// Its corners for where it sits, on the rows' curve as it glides there, from what shows.
    func round(to radius: CGFloat, animated: Bool) {
        guard let layer, layer.cornerRadius != radius else { return }
        let shown = layer.presentation()?.cornerRadius ?? layer.cornerRadius
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.cornerRadius = radius
        CATransaction.commit()
        guard animated else { layer.removeAnimation(forKey: Self.roundKey); return }
        layer.add(TabListMotion.animation("cornerRadius", from: shown, to: radius), forKey: Self.roundKey)
    }
}

extension TabGroup {
    /// Its title, or what it's called in menus while it has none.
    var displayTitle: String { title.isEmpty ? "Untitled Group" : title }
}

/// A group's icon to VoiceOver: a button of its own in its header, that opens its icons and colours.
@MainActor final class TabGroupIconElement: NSAccessibilityElement {
    private weak var header: TabGroupHeader?
    init(header: TabGroupHeader) {
        self.header = header
        super.init()
        setAccessibilityRole(.button); setAccessibilityLabel("Icon and Colour")
        setAccessibilityParent(header)
    }
    override func accessibilityFrameInParentSpace() -> NSRect { header?.iconFrame ?? .zero }
    override func accessibilityPerformPress() -> Bool { header?.onIconClick?(); return header?.onIconClick != nil }
}
