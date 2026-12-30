import AppKit

/// One of a permission's answers, in words: quiet, or filled with the colour of what's asked for.
@MainActor final class PermissionButton: ChromeButton {
    static let height: CGFloat = 30
    /// Other answers of its kind, from a right-click.
    var makeMenu: (() -> NSMenu?)?
    private let text: String
    init(_ text: String, action: @escaping () -> Void) {
        self.text = text
        super.init(symbol: "", title: text, action: action)
        image = nil; imagePosition = .noImage; layer?.cornerCurve = .continuous
        setHoverHint(text)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }
    /// Its keys, shown as it's pointed at.
    var shortcut: String { get { hoverHint?.shortcut ?? "" } set { hoverHint?.setShortcut(newValue) } }
    func applyColors(fill: NSColor, hover: NSColor, ink: NSColor) {
        baseColor = fill; hoverColor = hover
        let middle = NSMutableParagraphStyle(); middle.alignment = .center
        attributedTitle = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: ink, .paragraphStyle: middle])
        refreshHoverState()
    }
}

/// A site asking to use something, as a card under its icon in the page bar: a picture of what
/// saying yes gives it, the question, the site, and two answers. Only they answer it; the icon puts
/// it away and brings it back. It opens out of the icon and closes into it as an extension's popup
/// does, on the cards' motion. Covers the asking page, letting all but the card's own clicks through.
@MainActor final class PermissionCard: FlippedView, PageBarPanel {
    enum Answer { case allow, allowThisTime, deny }
    /// How near the card's edges the picture and the answers are, and the answers each other.
    static let width: CGFloat = 300, inset: CGFloat = 6, textInset: CGFloat = 10
    /// Down to the middles of the question and the site's name, and to the answers.
    static let asksMid: CGFloat = 157, siteMid: CGFloat = 178, buttonsTop: CGFloat = 204
    static let height = buttonsTop+PermissionButton.height+inset
    /// A press as it opens was meant for the page it's covering.
    static let deafFor: CFTimeInterval = 0.35
    let panel = CardPanel(darkShadow: 0.12)
    private let content = FlippedView()
    private var stripes: DeveloperStripes!
    /// Asking for a developer mode page, it takes the page's bar's stripes, as Find's panel does.
    var developer = false { didSet { if developer != oldValue { applyTheme(theme) } } }
    let picture = PermissionPicture()
    private let asks = NSTextField(labelWithString: ""), site = NSTextField(labelWithString: "")
    /// Allow This Time is on its right-click, where it's offered.
    private(set) lazy var allowButton = PermissionButton("Allow") { [weak self] in self?.pick(.allow) }
    private(set) lazy var denyButton = PermissionButton("Don’t Allow") { [weak self] in self?.pick(.deny) }
    private var offersThisTime = false
    var answer: ((Answer) -> Void)?
    /// The pointer coming onto the card, or leaving it, or the card going from under it.
    var onPointer: ((Bool) -> Void)?
    /// Once it has closed, as far as anyone can see.
    var onGone: (() -> Void)?
    private(set) var question: PermissionQuestion?
    private var favicon: (RiseTheme) -> NSImage? = { _ in nil }
    private var theme = RiseTheme.neutral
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
        asks.font = .systemFont(ofSize: 15, weight: .semibold); site.font = .systemFont(ofSize: 12)
        // The end of a long address is what says whose it is.
        asks.lineBreakMode = .byTruncatingTail; site.lineBreakMode = .byTruncatingHead
        for field in [asks, site] { field.cell?.usesSingleLineMode = true; field.alignment = .center }
        ([picture, asks, site, denyButton, allowButton] as [NSView]).forEach(content.addSubview)
        // Their corners run alongside the card's own.
        let corner = Corner.inside(FindBar.radius, by: Self.inset)
        picture.layer?.cornerRadius = corner
        for button in [denyButton, allowButton] { button.round(corner) }
        allowButton.makeMenu = { [weak self] in self?.makeAllowMenu() }
        panel.addSubview(content); addSubview(panel)
        panel.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        panel.setAccessibilityElement(true); panel.setAccessibilityRole(.group)
        setShortcuts(allow: KeyboardShortcut("Command+Alt+Enter")?.display ?? "", deny: KeyboardShortcut("Command+Alt+Backspace")?.display ?? "")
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
    /// The keys that answer while it shows.
    func setShortcuts(allow: String, deny: String) { allowButton.shortcut = allow; denyButton.shortcut = deny }
    /// `favicon` is the site's own, if it's the page's; `offersThisTime` is whether it can be let for
    /// now alone.
    func ask(_ question: PermissionQuestion, offersThisTime: Bool, favicon: @escaping (RiseTheme) -> NSImage?) {
        self.question = question; self.favicon = favicon; self.offersThisTime = offersThisTime
        asks.stringValue = question.asks; site.stringValue = question.host
        panel.setAccessibilityLabel(question.message)
        for (button, name) in [(allowButton, "Allow"), (denyButton, "Don’t Allow")] { button.setAccessibilityLabel("\(name): \(question.message)") }
        applyTheme(theme); needsLayout = true
    }
    /// The picture, with the site's icon, which can come in after it asks.
    func refreshPicture() {
        guard let question else { return }
        picture.show(question.capabilities, host: question.host, favicon: favicon(theme), theme: theme)
    }
    static func ink(_ theme: RiseTheme) -> NSColor { NSColor(hex: theme.isDark ? 0xEDEDED : 0x262626) }
    static func muted(_ theme: RiseTheme) -> NSColor { theme.isDark ? theme.muted : NSColor(hex: 0x757575) }
    static func quiet(_ theme: RiseTheme, _ more: CGFloat = 1) -> NSColor { (theme.isDark ? NSColor.white : .black).withAlphaComponent((theme.isDark ? 0.08 : 0.05)*more) }
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        let dark = theme.isDark, accent = (question?.capabilities.first ?? .camera).hue(theme)
        // An extension's popup's fill, and its shadow and edge.
        panel.fill = dark ? theme.popup : TabAppearance.selectedFill(theme); panel.applyTheme(theme)
        FindBar.showDeveloperStripes(stripes, developer, theme: theme)
        asks.textColor = Self.ink(theme); site.textColor = Self.muted(theme)
        denyButton.applyColors(fill: Self.quiet(theme), hover: Self.quiet(theme, 1.6), ink: Self.ink(theme))
        let fill = dark ? accent : accent.blended(withFraction: 0.12, of: .black) ?? accent
        allowButton.applyColors(fill: fill, hover: fill.blended(withFraction: 0.12, of: dark ? .white : .black) ?? fill, ink: dark ? NSColor(hex: 0x141414) : .white)
        refreshPicture()
    }
    private func makeAllowMenu() -> NSMenu? {
        guard isPresented, offersThisTime else { return nil }
        let menu = NSMenu(), item = NSMenuItem(title: "Allow This Time", action: #selector(MenuAction.invoke), keyEquivalent: "")
        let handler = MenuAction { [weak self] in self?.pick(.allowThisTime) }; item.target = handler; item.representedObject = handler
        menu.addItem(item)
        return menu
    }
    private func pick(_ choice: Answer) {
        guard isPresented, CACurrentMediaTime()-presentedAt > Self.deafFor else { return }
        answer?(choice)
    }

    // MARK: Opening and closing

    /// Opens out of its icon.
    func present() {
        guard !isPresented else { return }
        isPresented = true; isLeaving = false; isHidden = false; presentedAt = CACurrentMediaTime()
        render()
        CardMotionAnimator.animateIn(panel, CardMotion.selected, tab: growsFrom)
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

    var cardSize: NSSize { NSSize(width: min(Self.width, max(0, bounds.width-2*ExtensionPopup.margin)), height: Self.height) }
    /// Under its icon, their right edges in line, as an extension's popup is under its button.
    private var cardFrame: NSRect {
        let size = cardSize, margin = ExtensionPopup.margin
        let right = min(bounds.width, iconFrame?.maxX ?? bounds.width-margin)
        let top = stackOffset > 0 ? topInset+FindBar.top+stackOffset : max(margin, (iconFrame?.maxY ?? topInset)+ExtensionPopup.gap)
        return NSRect(x: max(margin, right-size.width), y: top, width: size.width, height: size.height)
    }
    override func layout() { super.layout(); render() }
    private func render() {
        let frame = cardFrame
        if panel.frame != frame {
            panel.frame = frame
            panel.layer?.shadowPath = PageOutline.path(in: panel.bounds, radius: FindBar.radius, continuous: true)
            // Moved as it opens, it still comes out of its icon.
            if isPresented { CardMotionAnimator.movePivotIn(panel, CardMotion.selected, tab: growsFrom) }
        }
        content.frame = panel.bounds
        let width = frame.width, room = max(0, width-2*Self.inset)
        picture.frame = NSRect(x: Self.inset, y: Self.inset, width: room, height: PermissionPicture.size.height)
        for (field, middle) in [(asks, Self.asksMid), (site, Self.siteMid)] {
            let height = ceil(field.intrinsicContentSize.height)
            field.frame = NSRect(x: Self.textInset, y: (middle-height/2).rounded(), width: max(0, width-2*Self.textInset), height: height)
        }
        let each = max(0, (width-3*Self.inset)/2)
        for (index, button) in [denyButton, allowButton].enumerated() {
            button.frame = NSRect(x: Self.inset+CGFloat(index)*(each+Self.inset), y: Self.buttonsTop, width: each, height: PermissionButton.height)
            button.refreshHoverState()
        }
    }
}
