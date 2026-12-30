import AppKit
import RiseCore

/// `rise://debug`: every permission a site can ask for, to see its card, answer it and start over.
/// The cards are the ones sites get, under the page's own bar, and the answers are kept as a site's
/// are, for an address that's no one's (`RisePages.debugOrigin`). Rise asks for them itself, so that
/// a yes turns nothing on. Under them is every step of a site asking for a passkey or a security
/// key (`PasskeyDemo`). Rise draws the page too (`NativePage`).
@MainActor final class DebugPage: NativePage {
    let debug = DebugView()
    init() { super.init(RisePages.debug, name: "Permissions", content: debug) }
    override var theme: RiseTheme { debug.theme }
    override func setTheme(_ theme: RiseTheme) { debug.theme = theme }
    override func reload() { debug.refresh() }
}

@MainActor final class DebugView: FlippedView {
    static let margin: CGFloat = 40, gap: CGFloat = 16
    static let asks: [(name: String, capabilities: [SiteCapability])] = [
        ("Camera and Microphone", [.camera, .microphone]), ("Camera", [.camera]), ("Microphone", [.microphone]), ("Location", [.location]), ("Notifications", [.notifications]),
        ("Several Downloads", [.downloads]), ("Clipboard", [.clipboard]), ("Devices on Your Network", [.localNetwork]), ("Apps on Your Mac", [.thisMac]),
    ]
    private let scroll = NSScrollView(), content = FlippedView()
    private let title = label("Permissions", size: 28, weight: .semibold)
    private let subtitle = NSTextField(wrappingLabelWithString: "These are the cards sites get, and Rise keeps your answers as it would for a site. Nothing is really turned on: no camera, no downloads.")
    private(set) lazy var askAll = OnboardingButton("Ask for Everything", style: .filled, small: true) { [weak self] in self?.askForEverything() }
    private(set) lazy var resetAll = OnboardingButton("Reset All", style: .outlined, small: true) { [weak self] in self?.reset() }
    private(set) lazy var tiles = Self.asks.map { ask in
        DebugTile(ask.name, ask.capabilities, ask: { [weak self] in self?.stop(); self?.ask($0) }, reset: { [weak self] in self?.reset($0) })
    }
    private let passkeysTitle = label("Passkeys and Security Keys", size: 20, weight: .semibold)
    private let passkeysSubtitle = NSTextField(wrappingLabelWithString: "What a site’s request for one looks like at each step. No key or phone is needed: these go on by themselves. The PIN 0000 is wrong, and any other is right.")
    private(set) lazy var passkeyTiles = PasskeyDemo.steps.map { one in PasskeyTile(one.name, one.step) { [weak self] in self?.showPasskey($0) } }
    private var demo: PasskeyDemo?
    /// Those still to be asked for, one card after another, while everything is.
    private(set) var waiting: [DebugTile]?
    /// Which card the last answer is to: one from a card since put away is no answer to this one.
    private var turn = 0
    private var browser: BrowserController? { window?.windowController as? BrowserController }
    private var hasStarted = false
    var theme = RiseTheme.neutral {
        didSet {
            guard theme != oldValue || !hasStarted else { return }
            applyTheme()
            browser?.samplePlainBarColor()
        }
    }
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
        scroll.documentView = content; addSubview(scroll)
        subtitle.font = .systemFont(ofSize: 13); passkeysSubtitle.font = .systemFont(ofSize: 13)
        ([title, subtitle, askAll, resetAll]+tiles+[passkeysTitle, passkeysSubtitle]+passkeyTiles).forEach(content.addSubview)
        applyTheme()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { waiting = nil }; refresh() }

    // MARK: Asking

    /// Asks as a site does, whatever's been answered: the tile's last answer is forgotten first.
    private func ask(_ tile: DebugTile) {
        guard let browser else { return }
        let coordinator = browser.permissionCoordinator
        // One still open, for this or another, is put away unanswered.
        endPasskey()
        turn += 1; let turn = turn
        coordinator.cancel(for: self)
        browser.sitePermissions.reset(origin: RisePages.debugOrigin, tile.capabilities); tile.refused = false
        coordinator.request(in: self, origin: RisePages.debugOrigin, capabilities: tile.capabilities) { [weak self, weak tile] granted in
            guard let self, self.turn == turn else { return }
            tile?.refused = !granted
            self.refresh()
            // After the coordinator's done with this one.
            DispatchQueue.main.async { [weak self] in if self?.turn == turn { self?.askNext() } }
        }
        refresh()
    }
    private func askForEverything() {
        if waiting != nil { stop(); turn += 1; browser?.permissionCoordinator.cancel(for: self); return }
        waiting = tiles; askNext()
    }
    /// The next one, while the page is still the one being looked at.
    private func askNext() {
        guard waiting != nil else { return }
        guard waiting?.isEmpty == false, let browser, browser.selectedTab?.page.view === self else { stop(); return }
        let next = waiting!.removeFirst()
        content.scrollToVisible(next.frame.insetBy(dx: 0, dy: -Self.gap)); ask(next)
    }
    private func stop() { waiting = nil; refresh() }
    /// `tile`'s answer, or every one, forgotten.
    private func reset(_ tile: DebugTile? = nil) {
        stop(); turn += 1
        browser?.permissionCoordinator.cancel(for: self)
        for tile in tile.map({ [$0] }) ?? tiles { browser?.sitePermissions.reset(origin: RisePages.debugOrigin, tile.capabilities); tile.refused = false }
        refresh()
    }
    private func showPasskey(_ step: PasskeyStep) {
        guard let browser else { return }
        stop(); turn += 1; browser.permissionCoordinator.cancel(for: self); refresh()
        demo = demo ?? PasskeyDemo(show: { [weak self] in if let self { self.browser?.passkeys.show($0, in: self) } }, end: { [weak self] in self?.endPasskey() })
        demo?.begin(step)
    }
    private func endPasskey() { demo = nil; browser?.passkeys.end(in: self) }
    /// What's been answered, here or in the site controls.
    func refresh() {
        askAll.setText(waiting == nil ? "Ask for Everything" : "Stop")
        for tile in tiles { tile.show(browser?.sitePermissions) }
        needsLayout = true
    }

    // MARK: Looks

    private func applyTheme() {
        hasStarted = true
        appearance = theme.appearance; layer?.backgroundColor = theme.page.cgColor
        title.textColor = theme.selectedText; subtitle.textColor = theme.muted
        askAll.applyTheme(theme); resetAll.applyTheme(theme); tiles.forEach { $0.applyTheme(theme) }
        passkeysTitle.textColor = theme.selectedText; passkeysSubtitle.textColor = theme.muted; passkeyTiles.forEach { $0.applyTheme(theme) }
    }
    override func layout() {
        super.layout()
        scroll.frame = bounds
        let size = DebugTile.size, room = max(size.width, bounds.width-2*Self.margin)
        let columns = max(1, min(3, Int((room+Self.gap)/(size.width+Self.gap)))), width = CGFloat(columns)*(size.width+Self.gap)-Self.gap
        let left = max(Self.margin/2, ((bounds.width-width)/2).rounded())
        title.sizeToFit(); title.setFrameOrigin(NSPoint(x: left-2, y: 36))
        let lines = min(width, 560), height = subtitle.height(within: lines)
        subtitle.frame = NSRect(x: left-2, y: title.frame.maxY+6, width: lines, height: height)
        askAll.frame = NSRect(x: left, y: subtitle.frame.maxY+18, width: askAll.fittingWidth, height: OnboardingButton.smallHeight)
        resetAll.frame = NSRect(x: askAll.frame.maxX+8, y: askAll.frame.minY, width: resetAll.fittingWidth, height: OnboardingButton.smallHeight)
        for (index, tile) in tiles.enumerated() {
            tile.frame = NSRect(origin: NSPoint(x: left+CGFloat(index%columns)*(size.width+Self.gap), y: askAll.frame.maxY+24+CGFloat(index/columns)*(size.height+Self.gap)), size: size)
        }
        passkeysTitle.sizeToFit(); passkeysTitle.setFrameOrigin(NSPoint(x: left-1, y: (tiles.last?.frame.maxY ?? 0)+40))
        passkeysSubtitle.frame = NSRect(x: left-2, y: passkeysTitle.frame.maxY+4, width: lines, height: passkeysSubtitle.height(within: lines))
        for (index, tile) in passkeyTiles.enumerated() {
            tile.frame = NSRect(origin: NSPoint(x: left+CGFloat(index%columns)*(size.width+Self.gap), y: passkeysSubtitle.frame.maxY+18+CGFloat(index/columns)*(size.height+Self.gap)), size: size)
        }
        content.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, (passkeyTiles.last?.frame.maxY ?? 0)+36))
    }
}

/// One permission: its card's picture, what was answered, and asking for it again.
@MainActor final class DebugTile: Surface {
    static let size = NSSize(width: PermissionCard.width, height: PermissionCard.inset+PermissionPicture.size.height+52)
    let capabilities: [SiteCapability]
    /// Its last answer was a no that Rise doesn't keep.
    var refused = false
    private let picture = PermissionPicture(), name: NSTextField, dot = Surface(radius: 3.5)
    let state = NSTextField(labelWithString: "")
    private(set) var askButton: OnboardingButton!, resetButton: OnboardingButton!
    private var theme = RiseTheme.neutral
    init(_ name: String, _ capabilities: [SiteCapability], ask: @escaping (DebugTile) -> Void, reset: @escaping (DebugTile) -> Void) {
        self.capabilities = capabilities; self.name = label(name, size: 13, weight: .medium)
        super.init(radius: FindBar.radius)
        askButton = OnboardingButton("Ask", style: .outlined, small: true) { [weak self] in self.map(ask) }
        resetButton = OnboardingButton("Reset", style: .plain, small: true) { [weak self] in self.map(reset) }
        layer?.cornerCurve = .continuous; layer?.borderWidth = 0.5
        picture.layer?.cornerRadius = Corner.inside(FindBar.radius, by: PermissionCard.inset)
        state.font = .systemFont(ofSize: 12)
        ([picture, self.name, dot, state, askButton, resetButton] as [NSView]).forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ permissions: SitePermissions?) {
        let origin = RisePages.debugOrigin, answers = capabilities.map { permissions?.permission($0, origin: origin) ?? .ask }
        let words: (String, NSColor)
        if answers.contains(.block) { words = ("Blocked", NSColor(hex: 0xE5484D)) }
        else if answers.allSatisfy({ $0 == .allow }) {
            words = (capabilities.contains { permissions?.isThisTime($0, origin: origin) == true } ? "Allowed this time" : "Allowed", OnboardingColors(theme).done)
        }
        else if refused { words = ("Not allowed, for now", OnboardingColors(theme).warning) }
        else { words = ("Not answered", theme.muted.withAlphaComponent(0.5)) }
        state.stringValue = words.0; dot.fill = words.1
        resetButton.isHidden = !refused && !capabilities.contains { permissions?.hasDecision($0, origin: origin) == true }
        needsLayout = true
    }
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        let colors = OnboardingColors(theme)
        fill = theme.isDark ? theme.popup : .white; layer?.borderColor = colors.edge.cgColor
        name.textColor = PermissionCard.ink(theme); state.textColor = PermissionCard.muted(theme)
        for (button, action) in [(askButton!, "Ask"), (resetButton!, "Reset")] { button.applyTheme(theme); button.setAccessibilityLabel("\(action): \(name.stringValue)") }
        picture.show(capabilities, host: PermissionQuestion.host(of: RisePages.debugOrigin), favicon: RisePages.icon, theme: theme)
        show((window?.windowController as? BrowserController)?.sitePermissions)
    }
    override func layout() {
        super.layout()
        let inset = PermissionCard.inset, top = inset+PermissionPicture.size.height
        picture.frame = NSRect(x: inset, y: inset, width: bounds.width-2*inset, height: PermissionPicture.size.height)
        askButton.frame = NSRect(x: bounds.width-12-askButton.fittingWidth, y: top+12, width: askButton.fittingWidth, height: OnboardingButton.smallHeight)
        resetButton.frame = NSRect(x: askButton.frame.minX-2-resetButton.fittingWidth, y: top+12, width: resetButton.fittingWidth, height: OnboardingButton.smallHeight)
        let room = (resetButton.isHidden ? askButton : resetButton).frame.minX-6
        for (field, x, middle) in [(name, CGFloat(12), top+17.5), (state, 25, top+35)] {
            let height = ceil(field.intrinsicContentSize.height)
            field.frame = NSRect(x: x, y: (middle-height/2).rounded(), width: max(0, room-x), height: height)
        }
        dot.frame = NSRect(x: 14, y: state.frame.midY-3, width: 7, height: 7)
    }
}

@MainActor extension BrowserController {
    /// View ▸ Developer Tools ▸ Permissions: in the tab already showing them, or a new one.
    @objc func showDebug() { showNativePage(RisePages.debug) }
    func refreshDebug() { for tab in tabs { (tab.page as? DebugPage)?.debug.refresh() } }
}
