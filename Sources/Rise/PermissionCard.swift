import AppKit

/// One of a card's answers, in words: quiet, or filled with the colour of what's asked for.
@MainActor final class PermissionButton: ChromeButton {
    static let height: CGFloat = 30
    /// Other answers of its kind, from a right-click.
    var makeMenu: (() -> NSMenu?)?
    private(set) var text: String
    init(_ text: String, action: @escaping () -> Void) {
        self.text = text
        super.init(symbol: "", title: text, action: action)
        image = nil; imagePosition = .noImage; layer?.cornerCurve = .continuous
        setHoverHint(text)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }
    /// Other words for it, as a passkey's card goes from step to step.
    func setText(_ text: String) { self.text = text; setHoverHint(text, shortcut: shortcut); applyColors(fill: colors.fill, hover: colors.hover, ink: colors.ink) }
    private var colors = (fill: NSColor.clear, hover: NSColor.clear, ink: NSColor.black)
    /// Its keys, shown as it's pointed at.
    var shortcut: String { get { hoverHint?.shortcut ?? "" } set { hoverHint?.setShortcut(newValue) } }
    func applyColors(fill: NSColor, hover: NSColor, ink: NSColor) {
        colors = (fill, hover, ink); baseColor = fill; hoverColor = hover
        let middle = NSMutableParagraphStyle(); middle.alignment = .center
        attributedTitle = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: ink, .paragraphStyle: middle])
        refreshHoverState()
    }
    enum Style { case quiet, filled(NSColor) }
    /// Quiet, or filled with what's asked for's colour, `hue`.
    func style(_ style: Style, _ theme: RiseTheme) {
        let dark = theme.isDark
        switch style {
        case .quiet: applyColors(fill: PageBarCard.quiet(theme), hover: PageBarCard.quiet(theme, 1.6), ink: PageBarCard.ink(theme))
        case .filled(let hue):
            let fill = dark ? hue : hue.blended(withFraction: 0.12, of: .black) ?? hue
            applyColors(fill: fill, hover: fill.blended(withFraction: 0.12, of: dark ? .white : .black) ?? fill, ink: dark ? NSColor(hex: 0x141414) : .white)
        }
    }
}

/// A site asking to use something, as a card under its icon in the page bar: a picture of what
/// saying yes gives it, the question, the site, and two answers. Only they answer it; the icon puts
/// it away and brings it back.
@MainActor final class PermissionCard: PageBarCard {
    enum Answer { case allow, allowThisTime, deny }
    /// Down to the middles of the question and the site's name, and to the answers.
    static let asksMid: CGFloat = 157, siteMid: CGFloat = 178, buttonsTop: CGFloat = 204
    static let height = buttonsTop+PermissionButton.height+inset
    let picture = PermissionPicture()
    private let asks = NSTextField(labelWithString: ""), site = NSTextField(labelWithString: "")
    /// Allow This Time is on its right-click, where it's offered.
    private(set) lazy var allowButton = PermissionButton("Allow") { [weak self] in self?.pick(.allow) }
    private(set) lazy var denyButton = PermissionButton("Don’t Allow") { [weak self] in self?.pick(.deny) }
    private var offersThisTime = false
    var answer: ((Answer) -> Void)?
    private(set) var question: PermissionQuestion?
    private var favicon: (RiseTheme) -> NSImage? = { _ in nil }

    override init() {
        super.init()
        asks.font = .systemFont(ofSize: 15, weight: .semibold); site.font = .systemFont(ofSize: 12)
        // The end of a long address is what says whose it is.
        asks.lineBreakMode = .byTruncatingTail; site.lineBreakMode = .byTruncatingHead
        for field in [asks, site] { field.cell?.usesSingleLineMode = true; field.alignment = .center }
        ([picture, asks, site, denyButton, allowButton] as [NSView]).forEach(content.addSubview)
        let corner = Self.innerCorner
        picture.layer?.cornerRadius = corner
        for button in [denyButton, allowButton] { button.round(corner) }
        allowButton.makeMenu = { [weak self] in self?.makeAllowMenu() }
        setShortcuts(allow: KeyboardShortcut("Command+Alt+Enter")?.display ?? "", deny: KeyboardShortcut("Command+Alt+Backspace")?.display ?? "")
    }
    required init?(coder: NSCoder) { fatalError() }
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
    override func applyTheme(_ theme: RiseTheme) {
        super.applyTheme(theme)
        asks.textColor = Self.ink(theme); site.textColor = Self.muted(theme)
        denyButton.style(.quiet, theme)
        allowButton.style(.filled((question?.capabilities.first ?? .camera).hue(theme)), theme)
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
    override func height(for width: CGFloat) -> CGFloat { Self.height }
    override func layoutContent(_ size: NSSize) {
        picture.frame = NSRect(x: Self.inset, y: Self.inset, width: max(0, size.width-2*Self.inset), height: PermissionPicture.size.height)
        for (field, middle) in [(asks, Self.asksMid), (site, Self.siteMid)] {
            let height = ceil(field.intrinsicContentSize.height)
            field.frame = NSRect(x: Self.textInset, y: (middle-height/2).rounded(), width: max(0, size.width-2*Self.textInset), height: height)
        }
        let each = max(0, (size.width-3*Self.inset)/2)
        for (index, button) in [denyButton, allowButton].enumerated() {
            button.frame = NSRect(x: Self.inset+CGFloat(index)*(each+Self.inset), y: Self.buttonsTop, width: each, height: PermissionButton.height)
            button.refreshHoverState()
        }
    }
}
