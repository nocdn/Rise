import AppKit

/// A card under its icon in a page's bar, over the page that asks something: a permission, or a
/// passkey. It opens out of the icon and closes into it as an extension's popup does, on the cards'
/// motion. Covers the page, letting all but the card's own clicks through. What's on it, and how
/// tall that is, is each card's own.
@MainActor class PageBarCard: FlippedView, PageBarPanel {
    /// How near the card's edges what it holds is, and the buttons each other.
    static let width: CGFloat = 300, inset: CGFloat = 6, textInset: CGFloat = 10
    /// A press as it opens was meant for the page it's covering.
    static let deafFor: CFTimeInterval = 0.35
    let panel = CardPanel(darkShadow: 0.12)
    let content = FlippedView()
    private var stripes: DeveloperStripes!
    /// Asking for a developer mode page, it takes the page's bar's stripes, as Find's panel does.
    var developer = false { didSet { if developer != oldValue { applyTheme(theme) } } }
    /// The pointer coming onto the card, or leaving it, or the card going from under it.
    var onPointer: ((Bool) -> Void)?
    /// Once it has closed, as far as anyone can see.
    var onGone: (() -> Void)?
    private(set) var theme = RiseTheme.neutral
    private(set) var isPresented = false, isLeaving = false
    /// When it last opened.
    private(set) var presentedAt: CFTimeInterval = 0
    /// Its icon in the bar, across this view.
    var iconFrame: NSRect? { didSet { if iconFrame != oldValue { needsLayout = true } } }
    /// The bar over the page, and the bookmarks bar under it.
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { needsLayout = true } } }
    /// Clear of an open find panel, how far below its place the card goes.
    var stackOffset: CGFloat = 0 { didSet { if stackOffset != oldValue { moveAside() } } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true; isHidden = true
        stripes = FindBar.stylePanel(content: content)
        panel.addSubview(content); addSubview(panel)
        panel.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        panel.setAccessibilityElement(true); panel.setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// Only the card, and not as it goes.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isPresented else { return nil }
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
    override func mouseEntered(with event: NSEvent) { if isPresented { onPointer?(true) } }
    override func mouseExited(with event: NSEvent) { onPointer?(false) }

    // MARK: Each card's own

    /// How tall it is for what it holds, `width` across.
    func height(for width: CGFloat) -> CGFloat { 0 }
    func layoutContent(_ size: NSSize) {}

    // MARK: Looks

    /// The corners of what's inside, which run alongside the card's own.
    static var innerCorner: CGFloat { Corner.inside(FindBar.radius, by: inset) }
    static func ink(_ theme: RiseTheme) -> NSColor { NSColor(hex: theme.isDark ? 0xEDEDED : 0x262626) }
    static func muted(_ theme: RiseTheme) -> NSColor { theme.isDark ? theme.muted : NSColor(hex: 0x757575) }
    static func quiet(_ theme: RiseTheme, _ more: CGFloat = 1) -> NSColor { (theme.isDark ? NSColor.white : .black).withAlphaComponent((theme.isDark ? 0.08 : 0.05)*more) }
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        // An extension's popup's fill, and its shadow and edge.
        panel.fill = theme.isDark ? theme.popup : TabAppearance.selectedFill(theme); panel.applyTheme(theme)
        FindBar.showDeveloperStripes(stripes, developer, theme: theme)
    }

    // MARK: Opening and closing

    /// Opens out of its icon, or, back with its page's tab, is simply there.
    func present(animated: Bool = true) {
        guard !isPresented else { return }
        isPresented = true; isLeaving = false; isHidden = false; presentedAt = CACurrentMediaTime()
        render()
        if animated { CardMotionAnimator.animateIn(panel, CardMotion.selected, tab: growsFrom) }
    }
    /// Closes back into it.
    func hide() {
        guard isPresented else { return }
        isPresented = false; isLeaving = true
        onPointer?(false)
        let motion = CardMotion.selected, opened = presentedAt
        CardMotionAnimator.animateOut(panel, motion, tab: growsFrom) { [weak self] in self?.gone(since: opened) }
        // Even if the motion is cut short, as when its page goes from the window.
        DispatchQueue.main.asyncAfter(deadline: .now()+max(motion.outDuration, motion.fadeOut)+0.25) { [weak self] in self?.gone(since: opened) }
    }
    /// Goes at once, as its page's tab is left.
    func vanish() {
        guard isPresented else { return }
        isPresented = false; isHidden = true; onPointer?(false)
    }
    private func gone(since opened: CFTimeInterval) {
        guard isLeaving, opened == presentedAt else { return }
        isLeaving = false; isHidden = true
        onGone?()
    }
    /// The middle of the icon's bottom edge, in the card's coordinates, as an extension's popup
    /// comes out of its button.
    private var growsFrom: CGPoint {
        guard let iconFrame else { return CGPoint(x: panel.bounds.maxX-14, y: 0) }
        return CGPoint(x: iconFrame.midX-panel.frame.minX, y: iconFrame.maxY-panel.frame.minY)
    }
    /// Find opening or closing beside it: the card makes room, or comes back up to its icon.
    private func moveAside() {
        let from = panel.layer?.presentation()?.position
        render()
        guard isPresented, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = panel.layer, let from, from != layer.position else { return }
        let move = CASpringAnimation(perceptualDuration: FindMotion.swapResponse, bounce: 0)
        move.keyPath = "position"; move.fromValue = from; move.toValue = layer.position; move.duration = move.settlingDuration
        layer.add(move, forKey: "Rise.PermissionCardAside")
    }

    // MARK: Layout

    var cardSize: NSSize {
        let width = min(Self.width, max(0, bounds.width-2*ExtensionPopup.margin))
        return NSSize(width: width, height: height(for: width))
    }
    /// Under its icon, their right edges in line, as an extension's popup is under its button.
    private var cardFrame: NSRect {
        let size = cardSize, margin = ExtensionPopup.margin
        let right = min(bounds.width, iconFrame?.maxX ?? bounds.width-margin)
        let top = stackOffset > 0 ? topInset+FindBar.top+stackOffset : max(margin, (iconFrame?.maxY ?? topInset)+ExtensionPopup.gap)
        return NSRect(x: max(margin, right-size.width), y: top, width: size.width, height: size.height)
    }
    override func layout() { super.layout(); render() }
    func render() {
        let frame = cardFrame
        if panel.frame != frame {
            panel.frame = frame
            panel.layer?.shadowPath = PageOutline.path(in: panel.bounds, radius: FindBar.radius, continuous: true)
            // Moved as it opens, it still comes out of its icon.
            if isPresented { CardMotionAnimator.movePivotIn(panel, CardMotion.selected, tab: growsFrom) }
        }
        content.frame = panel.bounds
        layoutContent(frame.size)
    }
}
