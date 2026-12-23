import AppKit
import RiseCore

/// `rise://onboarding`: setting Rise up, a screen at a time. A new Rise opens it in its first tab;
/// anyone can come back to it from Help ▸ Welcome to Rise. Rise draws it itself (`NativePage`), as
/// what it sets are the app's own settings, and what it shows the app's own views.
@MainActor final class OnboardingPage: NativePage {
    let onboarding = OnboardingView()
    init() { super.init(RisePages.onboarding, name: "Welcome to Rise", content: onboarding) }
    override var theme: RiseTheme { onboarding.theme }
    override func setTheme(_ theme: RiseTheme) { onboarding.theme = theme }
    /// The screen it's on, made afresh.
    override func reload() { onboarding.remake() }
}

/// What onboarding asks of macOS, all in one place so that a test can stand in for it: some of it
/// puts up the system's own questions.
@MainActor struct OnboardingSystem {
    static var shared = OnboardingSystem()
    var isDefaultBrowser: () -> Bool = { BrowserController.isDefaultBrowser }
    var makeDefaultBrowser: (@escaping @MainActor () -> Void) -> Void = { done in
        guard let browser = AppDelegate.shared?.browser else { return done() }
        browser.makeDefaultBrowser(done)
    }
    var importSources: () -> [ImportSource] = { ImportSource.installed() }
    var icon: (ImportSource) -> NSImage? = { $0.icon }
    var reader = BrowserImport()
    /// Lets Rise into a browser's folder that macOS keeps to itself: picked by the person in macOS's own
    /// panel, which opens there, it's Rise's to read from then on. False if they'd rather not.
    var allowFolder: (ImportSource, @escaping @MainActor (Bool) -> Void) -> Void = { source, done in
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.directoryURL = source.place(in: BrowserImport().library)
        panel.message = "macOS keeps \(source.name)’s folder private. Click Allow to let Rise copy your bookmarks and history from it."
        panel.prompt = "Allow"
        // The access comes with the folder's address, only once that's asked for.
        let finish: (NSApplication.ModalResponse) -> Void = { response in done(response == .OK && panel.url != nil) }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: finish) } else { panel.begin(completionHandler: finish) }
    }
    var openFullDiskAccess: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
    }
    var chooseBookmarksFile: (@escaping @MainActor (URL?) -> Void) -> Void = { done in
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html]; panel.message = "Choose the bookmarks file your other browser exported"; panel.prompt = "Import"
        let finish: (NSApplication.ModalResponse) -> Void = { response in done(response == .OK ? panel.url : nil) }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: finish) } else { panel.begin(completionHandler: finish) }
    }
}

/// The page itself: one screen at a time in the middle, with Back, the dots and the way on under it.
@MainActor final class OnboardingView: FlippedView {
    static let width: CGFloat = 560, margin: CGFloat = 32, footer: CGFloat = 78
    let system: OnboardingSystem
    private let scroll = NSScrollView(), content = FlippedView()
    /// Over the buttons, where a small window has more under them to scroll to.
    private let line = Surface()
    private let back = OnboardingButton("Back", style: .plain), onward = OnboardingButton("Get Started", style: .filled)
    private let dots = OnboardingDots(count: OnboardingStep.allCases.count)
    private var screens: [OnboardingStep: OnboardingScreen] = [:]
    private(set) var step = OnboardingStep.welcome
    private(set) var screen: OnboardingScreen!
    private var activation: NSObjectProtocol?
    private var hasStarted = false
    var theme = RiseTheme.neutral {
        didSet {
            guard theme != oldValue || !hasStarted else { return }
            applyTheme()
            (window?.windowController as? BrowserController)?.samplePlainBarColor()
        }
    }
    init(system: OnboardingSystem? = nil) {
        self.system = system ?? .shared
        super.init(frame: .zero)
        wantsLayer = true
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none; scroll.documentView = content
        content.wantsLayer = true; content.clipsToBounds = false
        [scroll, line, back, dots, onward].forEach(addSubview)
        back.actionBlock = { [weak self] in self?.goBack() }
        onward.actionBlock = { [weak self] in self?.goOn() }
        dots.onPick = { [weak self] in self?.show(OnboardingStep.allCases[$0]) }
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        applyTheme()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let activation { NotificationCenter.default.removeObserver(activation) } }
    override var acceptsFirstResponder: Bool { true }

    /// The browser it sets up: this window's, or the main one's from a private window.
    var browser: BrowserController? {
        guard let here = window?.windowController as? BrowserController else { return AppDelegate.shared?.browser }
        return here.isPrivate ? AppDelegate.shared?.browser ?? here : here
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        if !hasStarted {
            hasStarted = true
            // Where it was left: allowing Full Disk Access, for one, has macOS open Rise again.
            show(browser?.onboardingStep ?? .welcome, animated: false)
        } else { refresh() }
    }
    /// What the screen says, as things are now.
    func refresh() { if window != nil { screen?.refresh() } }
    func remake() { screens = [:]; show(step, animated: false) }

    func goOn() {
        let steps = OnboardingStep.allCases
        guard let index = steps.firstIndex(of: step), index+1 < steps.count else { finish(); return }
        show(steps[index+1])
    }
    /// From the first screen, there's nothing to go back to: it leaves instead.
    func goBack() {
        let steps = OnboardingStep.allCases
        guard let index = steps.firstIndex(of: step), index > 0 else { finish(); return }
        show(steps[index-1])
    }
    private func finish() { (window?.windowController as? BrowserController)?.finishOnboarding() }

    func show(_ next: OnboardingStep, animated: Bool = true) {
        let steps = OnboardingStep.allCases, old = screen
        let forward = (steps.firstIndex(of: next) ?? 0) >= (steps.firstIndex(of: step) ?? 0)
        guard next != step || old == nil || screens.isEmpty else { return }
        let new = screens[next] ?? next.make(self)
        screens[next] = new; screen = new; step = next
        browser?.onboardingStep = next
        new.applyTheme(theme); new.refresh()
        content.addSubview(new)
        back.setText(next == .welcome ? "Skip Setup" : "Back"); onward.setText(next.onward)
        dots.show(steps.firstIndex(of: next) ?? 0, animated: animated)
        needsLayout = true; layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
        slide(new, in: old, forward: forward, animated: animated)
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }
    /// The next screen comes in from the side it's on as the last fades out the other way.
    private func slide(_ new: OnboardingScreen, in old: OnboardingScreen?, forward: Bool, animated: Bool) {
        guard animated, let old, old !== new, let came = new.layer, let went = old.layer else {
            if old !== new { old?.removeFromSuperview() }
            new.layer?.removeAllAnimations(); new.alphaValue = 1
            return
        }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, distance: CGFloat = still ? 0 : forward ? 28 : -28
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak old] in
            // Gone back to before it had left.
            guard let old, self?.screen !== old else { return }
            old.removeFromSuperview()
        }
        for (layer, from, to, fade) in [(came, distance, 0, (0, 1)), (went, 0, -distance*0.6, (1, 0))] as [(CALayer, CGFloat, CGFloat, (Float, Float))] {
            let move = CASpringAnimation(keyPath: "transform.translation.x")
            move.mass = 1; move.stiffness = 260; move.damping = 30; move.fromValue = from; move.toValue = to
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = fade.0; show.toValue = fade.1; show.duration = fade.1 == 1 ? 0.26 : 0.14; show.timingFunction = CAMediaTimingFunction(name: .easeOut)
            show.fillMode = .forwards; show.isRemovedOnCompletion = false
            move.duration = fade.1 == 1 ? move.settlingDuration : 0.14; move.fillMode = .forwards; move.isRemovedOnCompletion = fade.1 == 1
            layer.add(move, forKey: "slide"); layer.add(show, forKey: "fade")
        }
        CATransaction.commit()
    }

    private func applyTheme() {
        appearance = theme.appearance
        layer?.backgroundColor = theme.page.cgColor
        [back, onward].forEach { $0.applyTheme(theme) }; line.fill = OnboardingColors(theme).edge
        dots.applyTheme(theme); screen?.applyTheme(theme)
    }
    override func layout() {
        super.layout()
        guard bounds.width > 0, let screen else { return }
        let room = max(0, bounds.height-Self.footer)
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: room)
        let width = min(Self.width, bounds.width-2*Self.margin), height = screen.height(width: width)
        // A little above the middle, where it looks centred, and scrolling where there isn't room.
        let top = max(36, ((room-height)*0.46).rounded())
        content.setFrameSize(NSSize(width: bounds.width, height: max(room, top+height+24)))
        line.frame = NSRect(x: 0, y: room, width: bounds.width, height: 0.5); line.isHidden = content.frame.height <= room
        screen.frame = NSRect(x: ((bounds.width-width)/2).rounded(), y: top, width: width, height: height)
        let middle = room+(Self.footer-OnboardingButton.height)/2-6
        back.frame = NSRect(x: Self.margin-14, y: middle, width: back.fittingWidth, height: OnboardingButton.height)
        onward.frame = NSRect(x: bounds.width-Self.margin-onward.fittingWidth, y: middle, width: onward.fittingWidth, height: OnboardingButton.height)
        dots.frame = NSRect(x: ((bounds.width-dots.fittingWidth)/2).rounded(), y: middle, width: dots.fittingWidth, height: OnboardingButton.height)
    }
    /// Return and the arrows go from screen to screen, while nothing on one has the keyboard.
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 36, 76: goOn()
        case 124: if step != .ready { goOn() }
        case 123: if step != .welcome { goBack() }
        default: super.keyDown(with: event)
        }
    }
}

/// When a new Rise opens it.
enum Onboarding {
    static let stepKey = "Rise.OnboardingStep", seenKey = "Rise.OnboardingSeen"
    /// Whether this is Rise's first launch: nothing saved beside `session` by one before it, and never
    /// asked before. From then on it's never due again, whoever has used it since.
    static func isDue(session: URL, preferences: UserDefaults) -> Bool {
        guard !preferences.bool(forKey: seenKey) else { return false }
        preferences.set(true, forKey: seenKey)
        let folder = session.deletingLastPathComponent()
        return ![session, folder.appendingPathComponent("history.json")].contains { FileManager.default.fileExists(atPath: $0.path) }
    }
}

@MainActor extension BrowserController {
    /// Help ▸ Welcome to Rise: in the tab already showing it, or a new one.
    @objc func showOnboarding() { showNativePage(RisePages.onboarding) }
    /// The screen it was left on, until it's finished.
    var onboardingStep: OnboardingStep? {
        get { preferences.string(forKey: Onboarding.stepKey).flatMap(OnboardingStep.init) }
        set { preferences.set(newValue?.rawValue, forKey: Onboarding.stepKey) }
    }
    /// Its tab goes, without a place among those to reopen, and the address comes up for the first page.
    func finishOnboarding() {
        (isPrivate ? AppDelegate.shared?.browser ?? self : self).onboardingStep = nil
        guard let tab = tabs.first(where: { $0.page is OnboardingPage }) else { return }
        closeTab(tab.id, remembering: false)
        if tabs.isEmpty || selectedTab?.url == nil { newTab() }
    }
    /// What the page says, once something it shows has changed under it.
    func refreshOnboarding() { for tab in tabs { (tab.page as? OnboardingPage)?.onboarding.refresh() } }

    var isTabSyncOn: Bool { tabSync?.isEnabled ?? preferences.object(forKey: SharedTabsSync.preferenceKey) as? Bool ?? SharedTabsSync.isEnabledByDefault }
    var tabSyncStatus: SharedTabsSync.Status { tabSync?.status ?? (isTabSyncOn ? .ready : .disabled) }
    func setTabSync(_ on: Bool) {
        guard on != isTabSyncOn else { return }
        // Not started yet, or a profile of its own, which doesn't sync: it's what sync will start with.
        guard let tabSync else { preferences.set(on, forKey: SharedTabsSync.preferenceKey); return }
        tabSync.setEnabled(on); applyPendingSharedTabs()
    }

    private static let practicePages = [("https://en.wikivoyage.org/wiki/Lisbon", "Lisbon"), ("https://en.wikivoyage.org/wiki/Sintra", "Sintra")]
    private static let practiceTitle = "Portugal"
    var hasPracticeGroup: Bool { tabGroups.contains { $0.title == Self.practiceTitle } }
    /// A group with two pages in it, to fold and drag about. They load only once they're opened.
    func addPracticeGroup() {
        guard !hasPracticeGroup else { return }
        let new = Self.practicePages.map { configure(BrowserTab(saved: SavedTab(url: $0.0, title: $0.1), isPrivate: isPrivate)) }
        tabs += new
        let group = groupTabs(new.map(\.id), title: Self.practiceTitle, rename: false)
        if let index = tabGroups.firstIndex(where: { $0.id == group }) { tabGroups[index].icon = "plane"; update() }
    }
}
