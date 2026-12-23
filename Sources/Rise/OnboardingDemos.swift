import AppKit
import RiseCore

/// One of the features `rise://onboarding` shows at work, on a stage of its own.
@MainActor class OnboardingDemo: OnboardingArt {
    static let height: CGFloat = 268
    let pointer = CALayer()
    init() {
        super.init(height: Self.height)
        layer?.cornerCurve = .continuous; layer?.masksToBounds = true; clipsToBounds = true; layer?.borderWidth = 0.5
        StyleSet.follow(self) { $0.layer?.cornerRadius = Corner.card(14) }
        let image = NSCursor.arrow.image
        pointer.contents = image.layerContents(forContentsScale: 2); pointer.bounds.size = image.size; pointer.anchorPoint = CGPoint(x: 0.2, y: 0.12)
        pointer.zPosition = 50
    }
    required init?(coder: NSCoder) { fatalError() }
    override func applyTheme(_ theme: RiseTheme) {
        super.applyTheme(theme)
        let colors = OnboardingColors(theme)
        Self.still { layer?.backgroundColor = theme.background.cgColor; layer?.borderColor = colors.edge.cgColor }
    }
    func move(_ point: CGPoint, duration: Double = 0.8) { Self.ease(pointer, "position", to: NSValue(point: point), duration: duration) }
    /// The pointer dips as it clicks.
    func click() async {
        Self.ease(pointer, "transform.scale", to: 0.86, duration: 0.08)
        await Self.wait(0.09)
        Self.spring(pointer, "transform.scale", to: 1, duration: 0.3, bounce: 0.3)
    }
}

/// A Shift-click on a link: its page comes up in a card, and Escape puts it back.
@MainActor final class OnboardingPeekDemo: OnboardingDemo {
    private let page = CALayer(), shade = CALayer(), card = CALayer(), cardClip = CALayer(), link = CALayer(), sky = CAGradientLayer()
    private let hills = CAShapeLayer(), nearHills = CAShapeLayer(), sun = CALayer()
    private var words: [CALayer] = [], cardWords: [CALayer] = []
    private let shift = OnboardingKeys(["⇧", "Click"], large: true), escape = OnboardingKeys(["esc"], large: true)
    private let keysBack = CALayer()
    private static let cardSize = CGSize(width: 330, height: 206)
    override init() {
        super.init()
        for layer in [page, card, cardClip] { layer.cornerCurve = .continuous }
        page.cornerRadius = 12; page.borderWidth = 0.5; page.masksToBounds = true
        card.cornerRadius = 13; cardClip.cornerRadius = 13; cardClip.masksToBounds = true; cardClip.borderWidth = 0.5
        layer?.addSublayer(page); page.addSublayer(shade); layer?.addSublayer(card); card.addSublayer(cardClip)
        for part in [sky, sun, hills, nearHills] as [CALayer] { cardClip.addSublayer(part) }
        layer?.addSublayer(pointer)
        keysBack.cornerCurve = .continuous; keysBack.cornerRadius = 12; keysBack.borderWidth = 0.5; keysBack.zPosition = 20
        layer?.addSublayer(keysBack)
        for keys in [shift, escape] { addSubview(keys); keys.wantsLayer = true; keys.layer?.zPosition = 21; keys.layer?.opacity = 0 }
        shade.opacity = 0; card.opacity = 0; keysBack.opacity = 0
    }
    required init?(coder: NSCoder) { fatalError() }
    private var linkPlace: CGPoint { CGPoint(x: page.frame.minX+link.frame.midX, y: page.frame.minY+link.frame.midY) }
    private var middle: CGPoint { CGPoint(x: bounds.midX, y: 22+Self.cardSize.height/2) }
    override func applyTheme(_ theme: RiseTheme) {
        super.applyTheme(theme)
        let colors = OnboardingColors(theme), dark = theme.isDark, ink = dark ? NSColor.white : .black
        Self.still {
            page.backgroundColor = theme.page.cgColor; page.borderColor = colors.edge.cgColor
            shade.backgroundColor = theme.background.withAlphaComponent(0.6).cgColor
            card.backgroundColor = theme.page.cgColor; cardClip.backgroundColor = theme.page.cgColor; cardClip.borderColor = colors.edge.cgColor
            card.cast(CastShadow(dark ? 0.55 : 0.22, blur: 36, y: 10))
            keysBack.backgroundColor = CenteredPaletteStyle.background(theme).cgColor; keysBack.borderColor = colors.edge.cgColor
            keysBack.cast(CastShadow(dark ? 0.4 : 0.12, blur: 14, y: 4))
            sky.colors = (dark ? [NSColor(hex: 0x24324F), NSColor(hex: 0x8A5F6B)] : [NSColor(hex: 0x9CC7F5), NSColor(hex: 0xFCE3C8)]).map(\.cgColor)
            sun.backgroundColor = NSColor(hex: dark ? 0xF1D9B5 : 0xFFF6E0).cgColor
            hills.fillColor = NSColor(hex: dark ? 0x3F4A6B : 0x7E9CC4).cgColor; nearHills.fillColor = NSColor(hex: dark ? 0x252D46 : 0x4F6F9E).cgColor
            (words+cardWords).forEach { $0.removeFromSuperlayer() }; link.removeFromSuperlayer()
            words = [(0.42, 10.0, 0.42), (1, 6, 0.13), (0.94, 6, 0.13), (0.34, 6, 0.13), (0.98, 6, 0.13), (0.9, 6, 0.13), (0.6, 6, 0.13), (0.97, 6, 0.13), (0.7, 6, 0.13)].enumerated().map { index, line in
                Self.bar(ink.withAlphaComponent(line.2), CGRect(x: 34, y: index == 0 ? 30 : 42+CGFloat(index)*19, width: 372*line.0, height: line.1))
            }
            words.forEach { page.insertSublayer($0, below: shade) }
            // The link carries on the third line.
            link.backgroundColor = colors.accent.cgColor; link.cornerRadius = 3
            link.frame = CGRect(x: 34+372*0.34+10, y: 42+3*19, width: 104, height: 6); page.insertSublayer(link, below: shade)
            cardWords = [(0.5, 9.0, 0.42), (0.94, 5.5, 0.13), (0.88, 5.5, 0.13), (0.6, 5.5, 0.13)].enumerated().map { index, line in
                Self.bar(ink.withAlphaComponent(line.2), CGRect(x: 22, y: index == 0 ? 134 : 141+CGFloat(index)*15, width: (Self.cardSize.width-44)*line.0, height: line.1))
            }
            cardWords.forEach(cardClip.addSublayer)
        }
        [shift, escape].forEach { $0.applyTheme(theme) }
    }
    override func layout() {
        super.layout()
        Self.still {
            page.bounds = CGRect(x: 0, y: 0, width: 440, height: bounds.height+30); page.position = CGPoint(x: bounds.midX, y: 26+page.bounds.height/2)
            shade.frame = page.bounds
            card.bounds = CGRect(origin: .zero, size: Self.cardSize); cardClip.frame = card.bounds
            card.shadowPath = CGPath(roundedRect: card.bounds, cornerWidth: 13, cornerHeight: 13, transform: nil)
            let picture = CGRect(x: 0, y: 0, width: Self.cardSize.width, height: 116)
            sky.frame = picture; sun.frame = CGRect(x: 232, y: 26, width: 26, height: 26); sun.cornerRadius = 13
            hills.path = Self.ridge([0.62, 0.4, 0.55, 0.3, 0.5, 0.42, 0.66], in: picture); nearHills.path = Self.ridge([0.86, 0.72, 0.8, 0.62, 0.74, 0.68, 0.84], in: picture)
            if card.opacity == 0 { card.position = linkPlace; card.setValue(0.3, forKeyPath: "transform.scale") }
            if pointer.position == .zero { pointer.position = rest }
            for keys in [shift, escape] {
                let size = NSSize(width: keys.fittingWidth, height: keys.fittingHeight)
                keys.frame = NSRect(x: ((bounds.width-size.width)/2).rounded(), y: bounds.height-size.height-20, width: size.width, height: size.height)
            }
            keysBack.frame = shift.frame.insetBy(dx: -8, dy: -7)
        }
    }
    private var rest: CGPoint { CGPoint(x: bounds.midX+150, y: 196) }
    private static func ridge(_ heights: [CGFloat], in rect: CGRect) -> CGPath {
        let path = CGMutablePath(); path.move(to: CGPoint(x: 0, y: rect.maxY))
        let step = rect.width/CGFloat(heights.count-1), points = heights.enumerated().map { CGPoint(x: CGFloat($0)*step, y: rect.height*$1) }
        path.addLine(to: points[0])
        for (from, to) in zip(points, points.dropFirst()) {
            path.addCurve(to: to, control1: CGPoint(x: from.x+step/2, y: from.y), control2: CGPoint(x: to.x-step/2, y: to.y))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY)); path.closeSubpath(); return path
    }
    private func show(_ keys: OnboardingKeys?) {
        for one in [shift, escape] { one.layer.map { Self.ease($0, "opacity", to: one === keys ? 1 : 0, duration: 0.18) } }
        if let keys { Self.still { keysBack.frame = keys.frame.insetBy(dx: -8, dy: -7) } }
        Self.ease(keysBack, "opacity", to: keys == nil ? 0 : 1, duration: 0.18)
    }
    private func open() {
        Self.spring(card, "position", to: NSValue(point: middle)); Self.spring(card, "transform.scale", to: 1)
        Self.ease(card, "opacity", to: 1, duration: 0.14); Self.ease(shade, "opacity", to: 1, duration: 0.25)
        Self.spring(page, "transform.scale", to: 0.965)
    }
    override func play() async {
        settle(open: false)
        guard await Self.wait(0.6) else { return }
        move(CGPoint(x: linkPlace.x+12, y: linkPlace.y+4))
        guard await Self.wait(0.75) else { return }
        show(shift)
        guard await Self.wait(0.55) else { return }
        await click()
        open()
        guard await Self.wait(0.7) else { return }
        show(nil)
        guard await Self.wait(1.9) else { return }
        show(escape)
        guard await Self.wait(0.6) else { return }
        Self.spring(card, "position", to: NSValue(point: linkPlace), duration: 0.38, bounce: 0); Self.spring(card, "transform.scale", to: 0.3, duration: 0.38, bounce: 0)
        Self.ease(card, "opacity", to: 0, duration: 0.22); Self.ease(shade, "opacity", to: 0, duration: 0.25)
        Self.spring(page, "transform.scale", to: 1)
        guard await Self.wait(0.5) else { return }
        show(nil); move(rest, duration: 0.7)
        await Self.wait(0.9)
    }
    override func settle() { settle(open: true) }
    private func settle(open: Bool) {
        Self.still {
            for layer in [card, shade, page, pointer, keysBack] { layer.removeAllAnimations() }
            card.position = open ? middle : linkPlace; card.setValue(open ? 1 : 0.3, forKeyPath: "transform.scale"); card.opacity = open ? 1 : 0
            shade.opacity = open ? 1 : 0; page.setValue(open ? 0.965 : 1, forKeyPath: "transform.scale")
            pointer.position = open ? CGPoint(x: linkPlace.x+12, y: linkPlace.y+4) : rest; keysBack.opacity = 0
            for keys in [shift, escape] { keys.layer?.opacity = 0 }
        }
    }
}

/// Tabs gathered into a group, which folds away and opens again: the sidebar's own rows and header.
@MainActor final class OnboardingGroupsDemo: OnboardingDemo {
    private let list = FlippedView(), rows: [TabRow], tabs: [BrowserTab]
    private let back: TabGroupBackground, header: TabGroupHeader
    private var group: TabGroup
    private static let width: CGFloat = 256
    /// Loose, gathered in a group, or in one that's folded.
    private enum Stage { case loose, open, folded }
    private var stage = Stage.loose
    override init() {
        tabs = OnboardingSample.sites.enumerated().map { index, site in
            let tab = BrowserTab(saved: SavedTab(url: "https://\(site.host)/", title: site.title)); tab.favicon = OnboardingSample.icons[index]; return tab
        }
        rows = tabs.map { TabRow(tab: $0, onClose: {}) }
        group = TabGroup(title: "Lisbon", tabIDs: tabs.prefix(3).map(\.id), color: 0, icon: "plane")
        back = TabGroupBackground(groupID: group.id); header = TabGroupHeader(group: group)
        super.init()
        addSubview(list); list.wantsLayer = true
        ([back, header] as [NSView]+rows).forEach(list.addSubview)
        layer?.addSublayer(pointer)
        back.alphaValue = 0; header.alphaValue = 0
    }
    required init?(coder: NSCoder) { fatalError() }
    override func applyTheme(_ theme: RiseTheme) {
        super.applyTheme(theme)
        back.apply(color: group.color, theme: theme); header.apply(group: group, theme: theme)
        for (row, tab) in zip(rows, tabs) { row.update(tab: tab, selected: tab === tabs[3], theme: theme, configuration: TabRowConfiguration()) }
    }
    override func layout() {
        super.layout()
        list.frame = NSRect(x: ((bounds.width-Self.width)/2).rounded(), y: 34, width: Self.width, height: bounds.height-34)
        if pointer.position == .zero { Self.still { pointer.position = rest } }
        place(stage)
    }
    private var rest: CGPoint { CGPoint(x: list.frame.maxX+62, y: 150) }
    private func place(_ stage: Stage) {
        self.stage = stage
        let height = TabAppearance.height, step = height+TabAppearance.spacing, width = Self.width
        let top = TabGroupLayout.headerHeight+TabGroupLayout.topPadding
        let inside = top+3*step-TabAppearance.spacing+TabGroupLayout.bottomPadding
        header.frame = NSRect(x: 0, y: 0, width: width, height: TabGroupLayout.headerHeight)
        back.frame = NSRect(x: 0, y: 0, width: width, height: stage == .open ? inside : stage == .folded ? TabGroupLayout.headerHeight : 3*step-TabAppearance.spacing)
        for (index, row) in rows.enumerated() {
            let member = index < 3
            switch stage {
            case .loose: row.frame = NSRect(x: 0, y: CGFloat(index)*step, width: width, height: height)
            case .open where member:
                row.frame = NSRect(x: TabGroupLayout.indent, y: top+CGFloat(index)*step, width: width-TabGroupLayout.indent-TabGroupLayout.trailing, height: height)
            // Folded, its tabs tuck up under its header.
            case .folded where member:
                row.frame = NSRect(x: TabGroupLayout.indent, y: top+CGFloat(index)*step-26, width: width-TabGroupLayout.indent-TabGroupLayout.trailing, height: height)
            default: row.frame = NSRect(x: 0, y: back.frame.maxY+TabGroupLayout.margin+TabAppearance.spacing, width: width, height: height)
            }
        }
    }
    private func fade(_ stage: Stage) {
        back.animator().alphaValue = stage == .loose ? 0 : 1; header.animator().alphaValue = stage == .loose ? 0 : 1
        for row in rows.prefix(3) { row.animator().alphaValue = stage == .folded ? 0 : 1 }
    }
    private func go(_ stage: Stage) {
        group.collapsed = stage == .folded
        header.apply(group: group, theme: theme)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.36; context.allowsImplicitAnimation = true
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.1, 0.35, 1)
            place(stage)
        }
        NSAnimationContext.runAnimationGroup { context in context.duration = stage == .folded ? 0.14 : 0.24; fade(stage) }
    }
    override func play() async {
        guard await Self.wait(1.1) else { return }
        go(.open)
        guard await Self.wait(1.5) else { return }
        move(CGPoint(x: list.frame.minX+128, y: list.frame.minY+20), duration: 0.7)
        guard await Self.wait(0.85) else { return }
        await click(); go(.folded)
        guard await Self.wait(1.4) else { return }
        await click(); go(.open)
        guard await Self.wait(0.8) else { return }
        move(rest, duration: 0.7)
        guard await Self.wait(2) else { return }
        go(.loose)
        await Self.wait(0.6)
    }
    override func settle() { place(.open); back.alphaValue = 1; header.alphaValue = 1 }
}

/// The address palette taking an address, a site's own search and a sum.
@MainActor final class OnboardingAddressDemo: OnboardingDemo {
    private struct Result { let icon: NSImage?, title: String, detail: String }
    private let panel = FlippedView(), glass = NSImageView(), typed = NSTextField(labelWithString: ""), hint = SiteSearchHint()
    private let caret = CALayer(), line = CALayer()
    private var results: [(back: CALayer, icon: NSImageView, title: NSTextField, detail: NSTextField)] = []
    private var shown: [Result] = []
    /// Searching a site: what's typed goes after "Search YouTube".
    private var isSearchingSite = false
    private static let width: CGFloat = 436, field: CGFloat = 50, row: CGFloat = 38
    override init() {
        super.init()
        addSubview(panel)
        panel.wantsLayer = true; panel.layer?.cornerCurve = .continuous; panel.layer?.masksToBounds = false; panel.clipsToBounds = false
        StyleSet.follow(self) { $0.panel.layer?.cornerRadius = CenteredPaletteStyle.cornerRadius }
        glass.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        typed.font = CenteredPaletteStyle.fieldFont
        hint.fontOverride = CenteredPaletteStyle.siteSearchFont; hint.applyFont(); hint.isHidden = true
        panel.layer?.addSublayer(line); panel.layer?.addSublayer(caret); caret.cornerRadius = 0.75
        [glass, typed, hint].forEach(panel.addSubview)
        results = (0..<3).map { _ in
            let back = CALayer(), icon = NSImageView(), title = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: "")
            back.cornerCurve = .continuous; back.cornerRadius = CenteredPaletteStyle.rowRadius; panel.layer?.addSublayer(back)
            title.font = CenteredPaletteStyle.titleFont; detail.font = CenteredPaletteStyle.detailFont; icon.imageScaling = .scaleProportionallyUpOrDown
            [icon, title, detail].forEach { panel.addSubview($0); $0.isHidden = true }
            return (back, icon, title, detail)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func applyTheme(_ theme: RiseTheme) {
        super.applyTheme(theme)
        let style = CenteredPaletteStyle.self, border = style.border(theme)
        Self.still {
            panel.layer?.backgroundColor = style.background(theme).cgColor
            panel.layer?.borderColor = border.color.cgColor; panel.layer?.borderWidth = border.width
            caret.backgroundColor = style.accent(theme).cgColor; line.backgroundColor = OnboardingColors(theme).line.cgColor
            for (index, result) in results.enumerated() { result.back.backgroundColor = index == 0 ? style.selection(theme).cgColor : nil }
        }
        panel.cast(CastShadow(theme.isDark ? 0.5 : 0.16, blur: 34, y: 12))
        glass.contentTintColor = style.fieldIcon(theme); typed.textColor = style.fieldText(theme)
        for result in results { result.title.textColor = style.title(theme); result.detail.textColor = style.detail(theme); result.icon.contentTintColor = style.detail(theme) }
        hint.configure(site: "YouTube", color: NSColor(hex: 0xFF0033), theme: theme)
        if isSearchingSite { hint.setSearching(true, animated: false) }
    }
    override func layout() { super.layout(); place() }
    private func place() {
        let height = Self.field+(shown.isEmpty ? 0 : 12+CGFloat(shown.count)*Self.row)
        panel.frame = NSRect(x: ((bounds.width-Self.width)/2).rounded(), y: 40, width: Self.width, height: height)
        glass.frame = NSRect(x: 16, y: 16, width: 18, height: 18)
        let size = typed.intrinsicContentSize, words = ceil((typed.stringValue as NSString).size(withAttributes: [.font: CenteredPaletteStyle.fieldFont]).width)
        let start = isSearchingSite ? 44+hint.preferredWidth-hintKeyWidth+4 : 44
        typed.frame = NSRect(x: start-2, y: ((Self.field-size.height)/2).rounded(), width: words+8, height: size.height)
        hint.frame = NSRect(x: isSearchingSite ? 44 : 44+words+12, y: 14, width: hint.preferredWidth, height: 22)
        Self.still {
            caret.frame = CGRect(x: start+words+1, y: 16, width: 1.5, height: 18)
            line.frame = CGRect(x: 0, y: Self.field-0.5, width: Self.width, height: shown.isEmpty ? 0 : 0.5)
            for (index, result) in results.enumerated() {
                let there = index < shown.count, y = Self.field+6+CGFloat(index)*Self.row
                result.back.frame = CGRect(x: 6, y: y, width: Self.width-12, height: Self.row); result.back.isHidden = !there
                [result.icon, result.title, result.detail].forEach { $0.isHidden = !there }
                guard there else { continue }
                result.icon.frame = NSRect(x: 16, y: y+(Self.row-16)/2, width: 16, height: 16)
                let title = result.title.intrinsicContentSize, detail = result.detail.intrinsicContentSize
                result.title.frame = NSRect(x: 42, y: (y+(Self.row-title.height)/2).rounded(), width: ceil(title.width)+4, height: title.height)
                result.detail.frame = NSRect(x: result.title.frame.maxX+5, y: (y+(Self.row-detail.height)/2).rounded(), width: ceil(detail.width)+4, height: detail.height)
            }
        }
    }
    /// The keycap after the site's name, gone once Tab's been pressed.
    private var hintKeyWidth: CGFloat { SiteSearchHint.gap+ceil(("Tab" as NSString).size(withAttributes: [.font: SiteSearchHint.keyFont]).width)+2*SiteSearchHint.keyPadding }
    private func show(_ list: [Result]) {
        shown = list
        for (result, view) in zip(list, results) { view.icon.image = result.icon; view.title.stringValue = result.title; view.detail.stringValue = result.detail }
        place()
    }
    private func type(_ text: String) async -> Bool {
        for letter in text {
            typed.stringValue.append(letter); place()
            guard await Self.wait(letter == " " ? 0.11 : 0.075) else { return false }
        }
        return true
    }
    private func clear() { typed.stringValue = ""; isSearchingSite = false; hint.isHidden = true; hint.setSearching(false, animated: false); show([]) }
    private static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
    }
    private static var places: [Result] {
        [Result(icon: OnboardingSample.icons[1], title: "Lisbon tram map", detail: "Switch to tab"),
         Result(icon: OnboardingSample.icons[0], title: "Flights to Lisbon", detail: OnboardingSample.sites[0].host),
         Result(icon: symbol("magnifyingglass"), title: "lisbon weather", detail: "Google Search")]
    }
    override func play() async {
        clear()
        guard await Self.wait(0.7), await type("lis") else { return }
        show(Self.places)
        guard await Self.wait(2.4) else { return }
        clear()
        guard await Self.wait(0.4), await type("youtube") else { return }
        hint.isHidden = false; place()
        guard await Self.wait(1.1) else { return }
        // Tab: the site's name takes the field, and what's typed goes to its own search.
        typed.stringValue = ""; isSearchingSite = true; place(); hint.setSearching(true, animated: true)
        guard await Self.wait(0.5), await type("tram 28") else { return }
        guard await Self.wait(1.6) else { return }
        clear()
        let sum = "5 km in miles"
        guard await Self.wait(0.4), await type(sum) else { return }
        if let answer = AddressCalculation.evaluate(sum) { show([Result(icon: Self.symbol("equal.circle"), title: answer.text, detail: "Return copies it")]) }
        await Self.wait(2.2)
    }
    override func settle() { clear(); typed.stringValue = "lis"; show(Self.places) }
}
