import AppKit
import RiseCore

/// What `rise://onboarding` draws itself with: the chat's inks, which are the app's quietest, on the
/// theme's page.
struct OnboardingColors {
    let theme: RiseTheme, chat: AIChatColors
    init(_ theme: RiseTheme) { self.theme = theme; chat = AIChatColors(theme) }
    var dark: Bool { theme.isDark }
    var title: NSColor { theme.selectedText }
    var text: NSColor { chat.text }
    var muted: NSColor { chat.muted }
    var card: NSColor { chat.composer }
    var edge: NSColor { dark ? .white.withAlphaComponent(0.1) : .black.withAlphaComponent(0.09) }
    var line: NSColor { dark ? .white.withAlphaComponent(0.07) : .black.withAlphaComponent(0.06) }
    /// The address palette's blue, for what's chosen.
    @MainActor var accent: NSColor { CenteredPaletteStyle.accent(theme) }
    /// A tick that something's done.
    var done: NSColor { NSColor(hex: dark ? 0x4CC38A : 0x2B9A66) }
    var warning: NSColor { NSColor(hex: dark ? 0xE5A84B : 0xA8650C) }
}

/// Text that wraps, sized for a width.
@MainActor func onboardingText(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, alignment: NSTextAlignment = .left) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.font = .systemFont(ofSize: size, weight: weight); field.alignment = alignment; field.isSelectable = false
    return field
}
extension NSTextField {
    /// The narrowest it can be without taking another line, so its lines come out about as long as
    /// each other rather than leaving a word or two on the last.
    @MainActor func evenWidth(within width: CGFloat) -> CGFloat {
        let height = self.height(within: width)
        var low = width/2, high = width
        guard height > 0, self.height(within: low) > height else { return width }
        while high-low > 2 { let middle = (low+high)/2; if self.height(within: middle) > height { low = middle } else { high = middle } }
        return ceil(high)
    }
    @MainActor func height(within width: CGFloat) -> CGFloat {
        stringValue.isEmpty ? 0 : ceil(sizeThatFits(NSSize(width: width, height: 1000)).height)
    }
}

/// The page's buttons: filled for the way on, outlined for what a screen offers, and plain for Back.
@MainActor final class OnboardingButton: ChromeButton {
    enum Style { case filled, outlined, plain }
    let style: Style
    static let height: CGFloat = 34, smallHeight: CGFloat = 28
    private(set) var text: String
    private var colors = OnboardingColors(.neutral)
    private let small: Bool
    init(_ text: String, style: Style, small: Bool = false, action: @escaping () -> Void = {}) {
        self.text = text; self.style = style; self.small = small
        super.init(symbol: "", title: text, action: action)
        image = nil; imagePosition = .noImage; toolTip = nil
        layer?.cornerCurve = .continuous; round(Corner.control(small ? 7 : 9))
        applyTheme(.neutral)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setText(_ text: String) {
        guard text != self.text else { return }
        self.text = text; write()
    }
    func applyTheme(_ theme: RiseTheme) {
        colors = OnboardingColors(theme)
        let dark = theme.isDark
        switch style {
        case .filled:
            baseColor = colors.chat.sendOn; hoverColor = baseColor.blended(withFraction: 0.14, of: dark ? .black : .white) ?? baseColor
        case .outlined:
            baseColor = dark ? .white.withAlphaComponent(0.06) : .white
            hoverColor = dark ? .white.withAlphaComponent(0.11) : NSColor(hex: 0xF4F4F5)
            layer?.borderWidth = 0.5; layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.16) : .black.withAlphaComponent(0.18)).cgColor
        case .plain: baseColor = .clear; hoverColor = colors.chat.hover
        }
        write(); refreshHoverState()
    }
    private func write() {
        let ink = style == .filled ? colors.chat.sendOnIcon : style == .plain ? colors.muted : colors.text
        let middle = NSMutableParagraphStyle(); middle.alignment = .center
        attributedTitle = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: small ? 12.5 : 13.5, weight: .medium), .foregroundColor: ink, .paragraphStyle: middle])
        setAccessibilityLabel(text)
    }
    var fittingWidth: CGFloat { ceil(attributedTitle.size().width)+(small ? 24 : style == .plain ? 28 : 36) }
    /// Presses in a little, as the chat's buttons do.
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let layer else { return }
        anchorAtCentre(layer); PressScale.set(layer, to: 0.97)
        super.mouseDown(with: event)
        PressScale.set(layer, to: 1)
    }
    private func anchorAtCentre(_ layer: CALayer) {
        guard layer.anchorPoint != CGPoint(x: 0.5, y: 0.5) else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let frame = layer.frame; layer.anchorPoint = CGPoint(x: 0.5, y: 0.5); layer.position = CGPoint(x: frame.midX, y: frame.midY)
        CATransaction.commit()
    }
}

/// Keys as they're printed on the keyboard, in the address palette's keycaps.
@MainActor final class OnboardingKeys: FlippedView {
    private var caps: [NSTextField] = []
    private let large: Bool
    private var theme = RiseTheme.neutral
    init(_ keys: [String], large: Bool = false) { self.large = large; super.init(frame: .zero); set(keys) }
    required init?(coder: NSCoder) { fatalError() }
    /// A shortcut such as ⇧⌘P, a key each.
    static func split(_ shortcut: String) -> [String] {
        let modifiers: Set<Character> = ["⌘", "⌃", "⌥", "⇧"]
        var keys = shortcut.prefix { modifiers.contains($0) }.map(String.init)
        let rest = String(shortcut.drop { modifiers.contains($0) })
        if !rest.isEmpty { keys.append(rest) }
        return keys
    }
    func set(_ keys: [String]) {
        caps.forEach { $0.removeFromSuperview() }
        caps = keys.map { key in
            let cap = NSTextField(labelWithString: key)
            cap.font = .systemFont(ofSize: large ? 13 : 11.5, weight: .medium); cap.alignment = .center
            cap.wantsLayer = true
            addSubview(cap); return cap
        }
        backs.forEach { $0.removeFromSuperlayer() }
        wantsLayer = true
        backs = caps.map { _ in let back = CALayer(); back.cornerCurve = .continuous; layer?.insertSublayer(back, at: 0); return back }
        StyleSet.follow(self) { keys in keys.backs.forEach { $0.cornerRadius = Corner.small(keys.large ? 6 : 5) } }
        applyTheme(theme); setAccessibilityLabel(keys.joined()); needsLayout = true
    }
    private var backs: [CALayer] = []
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        let colors = OnboardingColors(theme)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        caps.forEach { $0.textColor = colors.text }
        backs.forEach { $0.backgroundColor = SiteSearchHint.keyFill(theme).cgColor }
        CATransaction.commit()
    }
    private var side: CGFloat { large ? 26 : 21 }
    private func width(_ cap: NSTextField) -> CGFloat { max(side, ceil(cap.intrinsicContentSize.width)+(large ? 12 : 9)) }
    var fittingWidth: CGFloat { caps.reduce(0) { $0+width($1) }+CGFloat(max(0, caps.count-1))*3 }
    var fittingHeight: CGFloat { side }
    override func layout() {
        super.layout()
        var x: CGFloat = 0
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (cap, back) in zip(caps, backs) {
            let width = width(cap), height = ceil(cap.intrinsicContentSize.height)
            back.frame = CGRect(x: x, y: (bounds.height-side)/2, width: width, height: side)
            cap.frame = NSRect(x: x, y: ((bounds.height-height)/2).rounded(), width: width, height: height)
            x += width+3
        }
        CATransaction.commit()
    }
}

/// One line of a card: a picture, what it is, a word about it, and what to do about it.
@MainActor final class OnboardingRow: FlippedView {
    static let height: CGFloat = 58, padding: CGFloat = 14
    let icon = NSImageView()
    let title = NSTextField(labelWithString: ""), detail = onboardingText("", size: 12)
    /// At its end, vertically centred: a button, a switch, or nothing. Sizes itself.
    var accessory: NSView? {
        didSet { if oldValue !== accessory { oldValue?.removeFromSuperview(); if let accessory { addSubview(accessory) }; needsLayout = true } }
    }
    var accessorySize: NSSize { accessory.map(Self.size) ?? .zero }
    static func size(_ view: NSView) -> NSSize {
        switch view {
        case let button as OnboardingButton: NSSize(width: button.fittingWidth, height: OnboardingButton.smallHeight)
        case let stack as OnboardingButtons: NSSize(width: stack.fittingWidth, height: OnboardingButton.smallHeight)
        case let keys as OnboardingKeys: NSSize(width: keys.fittingWidth, height: keys.fittingHeight)
        default: view.fittingSize
        }
    }
    /// The detail in a colour of its own, such as a finished import's green.
    enum Tone { case plain, done, warning }
    private(set) var tone = Tone.plain
    private var theme = RiseTheme.neutral
    private let tintsIcon: Bool
    private let iconSide: CGFloat
    init(icon image: NSImage?, title text: String, detail words: String = "", tintsIcon: Bool = false) {
        self.tintsIcon = tintsIcon; iconSide = tintsIcon ? 20 : 30
        super.init(frame: .zero)
        icon.image = image; icon.imageScaling = .scaleProportionallyUpOrDown; icon.isHidden = image == nil
        title.stringValue = text; title.font = .systemFont(ofSize: 13.5, weight: .medium); title.lineBreakMode = .byTruncatingTail
        detail.stringValue = words
        [icon, title, detail].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    func say(_ words: String, tone: Tone = .plain) {
        detail.stringValue = words; self.tone = tone
        applyTheme(theme); needsLayout = true
    }
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        let colors = OnboardingColors(theme)
        title.textColor = colors.text
        detail.textColor = tone == .done ? colors.done : tone == .warning ? colors.warning : colors.muted
        if tintsIcon { icon.contentTintColor = colors.text }
        accessory.map { Self.theme($0, theme) }
    }
    static func theme(_ view: NSView, _ theme: RiseTheme) {
        (view as? OnboardingButton)?.applyTheme(theme); (view as? OnboardingButtons)?.applyTheme(theme)
        (view as? OnboardingKeys)?.applyTheme(theme); (view as? SpinnerView)?.color = OnboardingColors(theme).muted
    }
    private func textFrame(width: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let x = icon.isHidden ? Self.padding+2 : Self.padding+30+12
        let end = accessory == nil ? Self.padding : Self.padding+accessorySize.width+14
        return (x, max(60, width-x-end))
    }
    func height(width: CGFloat) -> CGFloat {
        let words = detail.height(within: textFrame(width: width).width)
        return max(Self.height, words == 0 ? 0 : 12+17+2+words+12)
    }
    override func layout() {
        super.layout()
        let place = textFrame(width: bounds.width), words = detail.height(within: place.width)
        icon.frame = NSRect(x: Self.padding+(30-iconSide)/2, y: ((bounds.height-iconSide)/2).rounded(), width: iconSide, height: iconSide)
        let block = 17+(words == 0 ? 0 : 2+words), top = ((bounds.height-block)/2).rounded()
        title.frame = NSRect(x: place.x-2, y: top, width: place.width+2, height: 17)
        detail.frame = NSRect(x: place.x-2, y: top+19, width: place.width+2, height: words)
        if let accessory {
            let size = accessorySize
            accessory.frame = NSRect(x: bounds.width-Self.padding-size.width, y: ((bounds.height-size.height)/2).rounded(), width: size.width, height: size.height)
        }
    }
}

/// Small buttons side by side, as another browser's profiles are.
@MainActor final class OnboardingButtons: FlippedView {
    let buttons: [OnboardingButton]
    init(_ buttons: [OnboardingButton]) { self.buttons = buttons; super.init(frame: .zero); buttons.forEach(addSubview) }
    required init?(coder: NSCoder) { fatalError() }
    var fittingWidth: CGFloat { buttons.reduce(0) { $0+$1.fittingWidth }+CGFloat(max(0, buttons.count-1))*6 }
    func applyTheme(_ theme: RiseTheme) { buttons.forEach { $0.applyTheme(theme) } }
    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for button in buttons { button.frame = NSRect(x: x, y: 0, width: button.fittingWidth, height: bounds.height); x = button.frame.maxX+6 }
    }
}

/// Rows on one rounded card, with a hairline between each.
@MainActor final class OnboardingCard: FlippedView {
    private(set) var rows: [OnboardingRow] = []
    private var lines: [CALayer] = []
    private var theme = RiseTheme.neutral
    /// A row has grown or shrunk, so what's round the card must move.
    var onResize: (() -> Void)?
    init(_ rows: [OnboardingRow]) {
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerCurve = .continuous; layer?.borderWidth = 0.5
        StyleSet.follow(self) { $0.layer?.cornerRadius = Corner.card(12) }
        self.rows = rows; rows.forEach(addSubview)
        lines = rows.dropFirst().map { _ in let line = CALayer(); layer?.addSublayer(line); return line }
    }
    required init?(coder: NSCoder) { fatalError() }
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        let colors = OnboardingColors(theme)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.backgroundColor = colors.card.cgColor; layer?.borderColor = colors.edge.cgColor
        lines.forEach { $0.backgroundColor = colors.line.cgColor }
        CATransaction.commit()
        rows.forEach { $0.applyTheme(theme) }
    }
    func height(width: CGFloat) -> CGFloat { rows.reduce(0) { $0+$1.height(width: width) } }
    override func layout() {
        super.layout()
        var y: CGFloat = 0
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: y, width: bounds.width, height: row.height(width: bounds.width))
            if index > 0 { lines[index-1].frame = CGRect(x: OnboardingRow.padding, y: y-0.5, width: bounds.width-2*OnboardingRow.padding, height: 0.5) }
            y = row.frame.maxY
        }
        CATransaction.commit()
    }
}

/// Where the person is among the screens: a dot for each, the one they're on drawn out. A click
/// goes to that screen.
@MainActor final class OnboardingDots: FlippedView {
    private let count: Int
    private var dots: [CALayer] = []
    private(set) var index = 0
    var onPick: ((Int) -> Void)?
    static let dot: CGFloat = 6, long: CGFloat = 20, gap: CGFloat = 7
    init(count: Int) {
        self.count = count
        super.init(frame: .zero)
        wantsLayer = true
        dots = (0..<count).map { _ in let dot = CALayer(); dot.cornerRadius = Self.dot/2; layer?.addSublayer(dot); return dot }
        setAccessibilityElement(true); setAccessibilityRole(.staticText); place()
    }
    required init?(coder: NSCoder) { fatalError() }
    var fittingWidth: CGFloat { CGFloat(count-1)*(Self.dot+Self.gap)+Self.long }
    func applyTheme(_ theme: RiseTheme) { self.theme = theme; place() }
    private var theme = RiseTheme.neutral
    func show(_ index: Int, animated: Bool) {
        self.index = index
        CATransaction.begin()
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            CATransaction.setAnimationDuration(0.35); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.3, 0.9, 0.3, 1))
        } else { CATransaction.setDisableActions(true) }
        place()
        CATransaction.commit()
    }
    private func place() {
        let ink = OnboardingColors(theme).text
        var x: CGFloat = 0
        for (at, dot) in dots.enumerated() {
            let width = at == index ? Self.long : Self.dot
            dot.bounds = CGRect(x: 0, y: 0, width: width, height: Self.dot); dot.position = CGPoint(x: x+width/2, y: bounds.midY)
            dot.backgroundColor = ink.withAlphaComponent(at == index ? 0.75 : 0.17).cgColor
            x += width+Self.gap
        }
        setAccessibilityLabel("Step \(index+1) of \(count)")
    }
    override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); place(); CATransaction.commit() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        if let near = dots.indices.min(by: { abs(dots[$0].position.x-x) < abs(dots[$1].position.x-x) }), near != index { onPick?(near) }
    }
}
