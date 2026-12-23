import AppKit
import RiseCore

/// The screens of `rise://onboarding`, in their order. Each can be passed over: nothing here has to
/// be done to use Rise.
enum OnboardingStep: String, CaseIterable {
    case welcome, defaultBrowser, bringIn, sync, look, features, ready
    /// The button that goes on from it.
    var onward: String { self == .welcome ? "Get Started" : self == .ready ? "Start Browsing" : "Continue" }
    @MainActor func make(_ page: OnboardingView) -> OnboardingScreen {
        switch self {
        case .welcome: WelcomeScreen(page)
        case .defaultBrowser: DefaultBrowserScreen(page)
        case .bringIn: BringInScreen(page)
        case .sync: SyncScreen(page)
        case .look: LookScreen(page)
        case .features: FeaturesScreen(page)
        case .ready: ReadyScreen(page)
        }
    }
}

/// One screen: a picture where it has one, what it's about, and what to do there, in a column.
@MainActor class OnboardingScreen: FlippedView {
    weak var page: OnboardingView?
    let title: NSTextField, subtitle: NSTextField
    var art: OnboardingArt?
    /// What's under the words, from the top, each with the space over it. A piece says how tall it is
    /// for a width, and how wide it wants to be, or nil for all there is.
    struct Piece { let view: NSView, gap: CGFloat, width: CGFloat?, height: (CGFloat) -> CGFloat }
    private(set) var pieces: [Piece] = []
    private(set) var theme = RiseTheme.neutral
    init(_ page: OnboardingView, title: String, subtitle: String, art: OnboardingArt? = nil) {
        self.page = page; self.art = art
        self.title = onboardingText(title, size: 27, weight: .semibold, alignment: .center)
        self.subtitle = onboardingText(subtitle, size: 14, alignment: .center)
        super.init(frame: .zero)
        wantsLayer = true; clipsToBounds = false
        if let art { addSubview(art) }
        addSubview(self.title); addSubview(self.subtitle)
        self.title.setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { fatalError() }
    func add(_ view: NSView, gap: CGFloat, width: CGFloat? = nil, height: @escaping (CGFloat) -> CGFloat) {
        pieces.append(Piece(view: view, gap: gap, width: width, height: height)); addSubview(view)
    }
    func add(_ card: OnboardingCard, gap: CGFloat = 24) { add(card, gap: gap) { [unowned card] in card.height(width: $0) } }
    /// Small print under the rest.
    func addNote(_ text: String, gap: CGFloat = 14) {
        let note = onboardingText(text, size: 12, alignment: .center); notes.append(note)
        add(note, gap: gap, width: 440) { [unowned note] in note.height(within: $0) }
    }
    private var notes: [NSTextField] = []
    func setNote(_ text: String) {
        guard let note = notes.first, note.stringValue != text else { return }
        note.stringValue = text; applyTheme(theme); resized()
    }
    var note: String { notes.first?.stringValue ?? "" }
    /// Something in it has grown or shrunk.
    func resized() { page?.needsLayout = true; needsLayout = true }
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        let colors = OnboardingColors(theme)
        title.textColor = colors.title; subtitle.textColor = colors.muted; notes.forEach { $0.textColor = colors.muted }
        art?.applyTheme(theme)
        for piece in pieces { (piece.view as? OnboardingCard)?.applyTheme(theme); (piece.view as? OnboardingArt)?.applyTheme(theme); OnboardingRow.theme(piece.view, theme) }
    }
    /// About to show, or Rise has come to the front again: what it says may have changed elsewhere.
    func refresh() {}

    private static let wordsWidth: CGFloat = 440
    func height(width: CGFloat) -> CGFloat { arrange(width: width, place: false) }
    override func layout() { super.layout(); _ = arrange(width: bounds.width, place: true) }
    private func arrange(width: CGFloat, place: Bool) -> CGFloat {
        var y: CGFloat = 0
        func put(_ view: NSView, _ wide: CGFloat, _ height: CGFloat) {
            if place { view.frame = NSRect(x: ((width-wide)/2).rounded(), y: y, width: wide, height: height) }
            y += height
        }
        if let art { put(art, width, art.frame.height); y += 26 }
        put(title, width, title.height(within: width)); y += 8
        let words = subtitle.evenWidth(within: min(width, Self.wordsWidth))
        put(subtitle, words, subtitle.height(within: words))
        for piece in pieces where !piece.view.isHidden {
            y += piece.gap
            var wide = min(width, piece.width ?? width)
            if let note = piece.view as? NSTextField { wide = note.evenWidth(within: wide) }
            put(piece.view, wide, piece.height(wide))
        }
        return y
    }
}

@MainActor final class WelcomeScreen: OnboardingScreen {
    init(_ page: OnboardingView) {
        super.init(page, title: "Welcome to Rise", subtitle: "A quiet browser that keeps your tabs at the side and your pages in front. Setting it up takes a minute, and you can skip anything.",
                   art: OnboardingIconArt(side: 116))
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Whether Rise is the default browser, and making it so.
@MainActor final class DefaultBrowserScreen: OnboardingScreen {
    private let button = OnboardingButton("Make Rise the Default", style: .outlined)
    private let state = OnboardingDone("Rise is your default browser")
    init(_ page: OnboardingView) {
        super.init(page, title: "Open links in Rise", subtitle: "Make Rise your default browser, and links in Mail, Messages and your other apps open here.", art: OnboardingLinksArt())
        button.actionBlock = { [weak self] in self?.choose() }
        add(button, gap: 26, width: button.fittingWidth+12) { _ in OnboardingButton.height+2 }
        add(state, gap: 26, width: state.fittingWidth) { _ in OnboardingButton.height+2 }
        addNote("macOS asks you to confirm. You can change it later in System Settings.")
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    var isDone: Bool { !state.isHidden }
    override func refresh() {
        let isDefault = page?.system.isDefaultBrowser() ?? false
        button.isHidden = isDefault; state.isHidden = !isDefault
        resized()
    }
    func choose() {
        button.isEnabled = false
        page?.system.makeDefaultBrowser { [weak self] in self?.button.isEnabled = true; self?.refresh() }
    }
    override func applyTheme(_ theme: RiseTheme) { super.applyTheme(theme); state.applyTheme(theme) }
}

/// A tick and what's been done.
@MainActor final class OnboardingDone: FlippedView {
    private let tick = NSImageView(), words: NSTextField
    init(_ text: String) {
        words = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        words.font = .systemFont(ofSize: 13.5, weight: .medium)
        tick.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
        addSubview(tick); addSubview(words)
    }
    required init?(coder: NSCoder) { fatalError() }
    var fittingWidth: CGFloat { ceil(words.intrinsicContentSize.width)+28 }
    func applyTheme(_ theme: RiseTheme) { words.textColor = OnboardingColors(theme).text; tick.contentTintColor = OnboardingColors(theme).done }
    override func layout() {
        super.layout()
        let size = words.intrinsicContentSize
        tick.frame = NSRect(x: 0, y: (bounds.height-20)/2, width: 20, height: 20)
        words.frame = NSRect(x: 26, y: ((bounds.height-size.height)/2).rounded(), width: ceil(size.width)+2, height: size.height)
    }
}

/// The other browsers on this Mac, each with a button that brings its bookmarks and history in.
@MainActor final class BringInScreen: OnboardingScreen {
    private let choices = OnboardingChecks(["Bookmarks", "History"])
    private(set) var card: OnboardingCard
    private var rows: [String: OnboardingRow] = [:]
    private let sources: [ImportSource]
    /// Where the bookmarks came to, said once there are some.
    private(set) var results: [String: BrowserController.Imported] = [:]
    static let fileID = "file"
    init(_ page: OnboardingView) {
        sources = page.system.importSources()
        let file = OnboardingRow(icon: NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 16, weight: .regular)),
                                 title: sources.isEmpty ? "A bookmarks file" : "Another browser", detail: "Choose the bookmarks file it exported", tintsIcon: true)
        rows[Self.fileID] = file
        let list = sources.map { source -> OnboardingRow in
            let row = OnboardingRow(icon: page.system.icon(source), title: source.name, detail: "")
            return row
        }
        card = OnboardingCard(list+[file])
        super.init(page, title: "Bring your things along", subtitle: "Rise copies them straight from your other browser, and changes nothing there.")
        for (source, row) in zip(sources, list) { rows[source.id] = row; offer(source) }
        file.accessory = OnboardingButton("Choose…", style: .outlined, small: true) { [weak self] in self?.chooseFile() }
        add(choices, gap: 24, width: choices.fittingWidth) { _ in 26 }
        add(card, gap: 14)
        addNote("Bookmarks come in as one list, without their folders. Rise keeps the 2,000 pages you visited last, so they come up as you type an address.")
        choices.onChange = { [weak self] in self?.choicesChanged() }
    }
    required init?(coder: NSCoder) { fatalError() }
    var bringsBookmarks: Bool { choices.isOn(0) }
    var bringsHistory: Bool { choices.isOn(1) }
    func row(_ id: String) -> OnboardingRow? { rows[id] }
    private func choicesChanged() { for row in rows.values { (row.accessory as? OnboardingButton)?.isEnabled = bringsBookmarks || bringsHistory } }
    override func applyTheme(_ theme: RiseTheme) { super.applyTheme(theme); choices.applyTheme(theme) }

    private func offer(_ source: ImportSource, _ text: String = "Import") {
        rows[source.id]?.accessory = themed(OnboardingButton(text, style: .outlined, small: true) { [weak self] in self?.bringIn(source) })
    }
    private func themed<V: NSView>(_ view: V) -> V { OnboardingRow.theme(view, theme); return view }
    private func say(_ words: String, _ tone: OnboardingRow.Tone = .plain, in id: String) { rows[id]?.say(words, tone: tone); resized(); card.needsLayout = true }

    /// Reads the browser's files off the main thread. Where macOS keeps them private, the person is
    /// asked to allow it, once.
    func bringIn(_ source: ImportSource, isAllowed: Bool = false) {
        guard let page, let row = rows[source.id] else { return }
        let spinner = SpinnerView(frame: NSRect(x: 0, y: 0, width: 16, height: 16)); row.accessory = themed(OnboardingSpinner(spinner))
        say("Reading \(source.name)…", in: source.id)
        let reader = page.system.reader
        Task { [weak self] in
            let read = await Task.detached(priority: .userInitiated) { Result { try reader.profiles(of: source) }.mapError(BrowserImport.problem) }.value
            guard let self else { return }
            switch read {
            case .success(let profiles) where profiles.count > 1: choose(among: profiles, of: source)
            case .success(let profiles): keep(profiles[0], from: source.id, named: source.name)
            case .failure(.notAllowed) where !isAllowed: allow(source)
            case .failure(let problem): explain(problem, source)
            }
        }
    }
    private func allow(_ source: ImportSource) {
        say("Click Allow in the panel to let Rise in", in: source.id)
        page?.system.allowFolder(source) { [weak self] allowed in
            guard let self else { return }
            if allowed { return bringIn(source, isAllowed: true) }
            offer(source, "Try Again"); say("Rise can’t read \(source.name)’s folder until you allow it", in: source.id)
        }
    }
    /// A browser used with more than one profile, such as work and home: whose to bring. A button
    /// each, or a menu where they wouldn't fit.
    private func choose(among profiles: [ImportedProfile], of source: ImportSource) {
        if profiles.count > 3 {
            rows[source.id]?.accessory = themed(OnboardingButton("Choose…", style: .outlined, small: true) { [weak self] in
                guard let self, let button = rows[source.id]?.accessory else { return }
                profileMenu(profiles, of: source).popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY+4), in: button)
            })
        } else {
            rows[source.id]?.accessory = themed(OnboardingButtons(profiles.map { profile in
                OnboardingButton(profile.name.count > 14 ? String(profile.name.prefix(13))+"…" : profile.name, style: .outlined, small: true) { [weak self] in self?.keep(profile, from: source.id, named: source.name) }
            }))
        }
        say("Which profile?", in: source.id)
    }
    func profileMenu(_ profiles: [ImportedProfile], of source: ImportSource) -> NSMenu {
        let menu = NSMenu()
        for profile in profiles {
            guard let item = page?.browser?.menuItem(profile.name, action: { [weak self] in self?.keep(profile, from: source.id, named: source.name) }) else { continue }
            menu.addItem(item)
        }
        return menu
    }
    private func keep(_ profile: ImportedProfile, from id: String, named name: String) {
        guard let browser = page?.browser else { return }
        let imported = browser.bringIn(profile, bookmarks: bringsBookmarks, history: bringsHistory && id != Self.fileID)
        results[id] = imported
        rows[id]?.accessory = themed(OnboardingTick())
        say(Self.summary(imported), .done, in: id)
        if imported.bookmarks > 0 { sayWhereBookmarksAre(browser) }
    }
    /// The sidebar shows tabs until it's asked for bookmarks, so someone new would think none had come.
    private func sayWhereBookmarksAre(_ browser: BrowserController) {
        if browser.bookmarkPlacement == .bar { return setNote("Your bookmarks are in the bar under the address.") }
        let shortcut = browser.keyboardShortcuts.bindings("toggleSidebarBookmarks").first?.display
        setNote("Your bookmarks take the place of your tabs when you \(shortcut.map { "press \($0)" } ?? "choose Bookmarks\u{A0}▸\u{A0}Show\u{A0}Bookmarks\u{A0}in\u{A0}Sidebar"). Do it again to go back to your tabs.")
    }
    static func summary(_ imported: BrowserController.Imported) -> String {
        let parts = [(imported.bookmarks, "bookmark"), (imported.pages, "page")].filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.1)\($0.0 == 1 ? "" : "s")" }
        return parts.isEmpty ? "Nothing new to add" : "Added \(parts.joined(separator: " and "))\(imported.pages > 0 ? " of history" : "")"
    }
    private func explain(_ problem: ImportProblem, _ source: ImportSource) {
        offer(source, "Try Again")
        switch problem {
        case .nothing: say("No bookmarks or history to bring in", in: source.id)
        case .unreadable: say("\(source.name)’s files couldn’t be read. Quit it and try again.", .warning, in: source.id)
        // Another folder was picked, or macOS says no even so.
        case .notAllowed:
            say("macOS still keeps \(source.name)’s files private. Try again, or turn Rise on in Full Disk Access.", .warning, in: source.id)
            rows[source.id]?.accessory = themed(OnboardingButtons([
                OnboardingButton("Try Again", style: .outlined, small: true) { [weak self] in self?.bringIn(source) },
                OnboardingButton("Open Settings", style: .outlined, small: true) { [weak self] in self?.page?.system.openFullDiskAccess() },
            ]))
        }
    }
    private func chooseFile() {
        page?.system.chooseBookmarksFile { [weak self] file in
            guard let self, let file else { return }
            guard let html = (try? String(contentsOf: file, encoding: .utf8)) ?? (try? String(contentsOf: file, encoding: .isoLatin1)) else {
                return say("That file couldn’t be read", .warning, in: Self.fileID)
            }
            let pages = BrowserImport.bookmarksFile(html)
            guard !pages.isEmpty else { return say("There are no bookmarks in that file", .warning, in: Self.fileID) }
            keep(ImportedProfile(name: file.lastPathComponent, source: Self.fileID, bookmarks: pages), from: Self.fileID, named: file.lastPathComponent)
        }
    }
}

/// The spinner, at a size of its own in a row.
@MainActor final class OnboardingSpinner: FlippedView {
    private let spinner: SpinnerView
    init(_ spinner: SpinnerView) { self.spinner = spinner; super.init(frame: .zero); addSubview(spinner) }
    required init?(coder: NSCoder) { fatalError() }
    override var fittingSize: NSSize { NSSize(width: 16, height: 16) }
    override func layout() { super.layout(); spinner.frame = bounds }
}
@MainActor final class OnboardingTick: FlippedView {
    private let tick = NSImageView()
    init() {
        super.init(frame: .zero)
        tick.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Done")?.withSymbolConfiguration(.init(pointSize: 17, weight: .medium))
        addSubview(tick)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var fittingSize: NSSize { NSSize(width: 20, height: 20) }
    override func layout() { super.layout(); tick.frame = bounds; tick.contentTintColor = OnboardingColors(effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .neutral).done }
}

/// Checkboxes side by side.
@MainActor final class OnboardingChecks: FlippedView {
    private let boxes: [NSButton]
    var onChange: (() -> Void)?
    init(_ names: [String]) {
        boxes = names.map { NSButton(checkboxWithTitle: $0, target: nil, action: nil) }
        super.init(frame: .zero)
        for box in boxes { box.state = .on; box.target = self; box.action = #selector(changed); addSubview(box) }
        applyTheme(.neutral)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func changed() { onChange?() }
    func isOn(_ index: Int) -> Bool { boxes[index].state == .on }
    func set(_ index: Int, on: Bool) { boxes[index].state = on ? .on : .off; changed() }
    func applyTheme(_ theme: RiseTheme) {
        for box in boxes { box.attributedTitle = NSAttributedString(string: " "+box.title.trimmingCharacters(in: .whitespaces), attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: OnboardingColors(theme).text]) }
        needsLayout = true
    }
    var fittingWidth: CGFloat { boxes.reduce(0) { $0+ceil($1.fittingSize.width) }+CGFloat(boxes.count-1)*22 }
    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for box in boxes { let size = box.fittingSize; box.frame = NSRect(x: x, y: ((bounds.height-size.height)/2).rounded(), width: ceil(size.width), height: size.height); x = box.frame.maxX+22 }
    }
}

/// Rise's tabs on the person's other devices, through iCloud.
@MainActor final class SyncScreen: OnboardingScreen {
    private let toggle = NSSwitch(), row: OnboardingRow
    init(_ page: OnboardingView) {
        row = OnboardingRow(icon: NSImage(systemSymbolName: "icloud", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 18, weight: .regular)),
                            title: "Sync tabs with iCloud", tintsIcon: true)
        super.init(page, title: "Your tabs, wherever you are", subtitle: "Rise keeps the same tabs on your Macs and your iPhone. Open one here, and it’s there too.", art: OnboardingDevicesArt())
        toggle.target = self; toggle.action = #selector(switched); toggle.setAccessibilityLabel("Sync tabs with iCloud")
        row.accessory = toggle
        add(OnboardingCard([row]), gap: 26)
        addNote("Your history and the sites you search come along. It all goes through your own iCloud account, and nowhere else.")
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func switched() { page?.browser?.setTabSync(toggle.state == .on); refresh() }
    var isOn: Bool { toggle.state == .on }
    var status: String { row.detail.stringValue }
    override func refresh() {
        guard let browser = page?.browser else { return }
        toggle.state = browser.isTabSyncOn ? .on : .off
        let status = browser.tabSyncStatus
        row.say(status.message, tone: browser.isTabSyncOn && [.noAccount, .unavailable, .accountChanged, .storageFull].contains(status) ? .warning : .plain)
        resized()
    }
}

/// Light or dark, ads, and where a few things go, each changing Rise round the page as it's chosen.
@MainActor final class LookScreen: OnboardingScreen {
    private let themes = OnboardingThemes()
    private let ads = NSSwitch(), minimal = NSSwitch(), places = OnboardingSegments(["Sidebar", "Bar"], small: true)
    init(_ page: OnboardingView) {
        super.init(page, title: "Make it yours", subtitle: "Pick a look. You can change any of this later.")
        themes.onPick = { [weak self] theme in self?.page?.window.flatMap { $0.windowController as? BrowserController }?.chooseTheme(theme); self?.refresh() }
        for (control, name) in [(ads, "Block ads and trackers"), (minimal, "Minimal New Tab button")] { control.target = self; control.setAccessibilityLabel(name) }
        ads.action = #selector(adsSwitched); minimal.action = #selector(minimalSwitched)
        places.onPick = { [weak self] in self?.page?.browser?.setBookmarkPlacement($0 == 0 ? .sidebar : .bar); self?.refresh() }
        func symbol(_ name: String) -> NSImage? { NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 16, weight: .regular)) }
        let rows = [
            (OnboardingRow(icon: symbol("shield.lefthalf.filled"), title: "Block ads and trackers", detail: "With uBlock Origin, which is built in. You can let a site through at any time", tintsIcon: true), ads as NSView),
            (OnboardingRow(icon: symbol("plus"), title: "Minimal New Tab button", detail: "A plus beside the window buttons, in place of a row above your tabs", tintsIcon: true), minimal),
            (OnboardingRow(icon: symbol("bookmark"), title: "Bookmarks", detail: "In the sidebar, or in a bar under the address", tintsIcon: true), places),
        ]
        for (row, control) in rows { row.accessory = control }
        add(themes, gap: 28) { OnboardingThemes.height(width: $0) }
        add(OnboardingCard(rows.map(\.0)), gap: 22)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func adsSwitched() { if let browser = page?.browser, browser.adBlocker.enabled != (ads.state == .on) { browser.toggleAdBlocking() } }
    @objc private func minimalSwitched() { page?.browser?.setMinimalNewTab(minimal.state == .on) }
    override func applyTheme(_ theme: RiseTheme) { super.applyTheme(theme); themes.applyTheme(theme); places.applyTheme(theme) }
    override func refresh() {
        guard let browser = page?.browser else { return }
        themes.choose(browser.automaticTheme ? nil : browser.theme)
        ads.state = browser.adBlocker.enabled ? .on : .off; minimal.state = browser.minimalNewTab ? .on : .off
        places.choose(browser.bookmarkPlacement == .sidebar ? 0 : 1, animated: false)
    }
}

/// Automatic, Light and Dark, each a little Rise window.
@MainActor final class OnboardingThemes: FlippedView {
    private static let gap: CGFloat = 14, label: CGFloat = 28
    private let choices: [(theme: RiseTheme?, name: String)] = [(nil, "Automatic"), (.neutral, "Light"), (.dark, "Dark")]
    private var pictures: [OnboardingThemePicture] = [], names: [NSTextField] = [], rings: [CALayer] = []
    private var chosen = 0
    private var theme = RiseTheme.neutral
    var onPick: ((RiseTheme?) -> Void)?
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for choice in choices {
            let ring = CALayer(); ring.cornerCurve = .continuous; ring.cornerRadius = 14; ring.borderWidth = 2; layer?.addSublayer(ring); rings.append(ring)
            let picture = OnboardingThemePicture(choice.theme)
            picture.layer?.cornerRadius = 10; picture.layer?.cornerCurve = .continuous; picture.layer?.masksToBounds = true; picture.layer?.borderWidth = 0.5
            pictures.append(picture); addSubview(picture)
            let name = NSTextField(labelWithString: choice.name); name.alignment = .center; names.append(name); addSubview(name)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    private static func picture(width: CGFloat) -> NSSize { let wide = floor((width-2*gap)/3); return NSSize(width: wide, height: floor(wide*0.66)) }
    static func height(width: CGFloat) -> CGFloat { picture(width: width).height+label }
    func choose(_ theme: RiseTheme?) { chosen = choices.firstIndex { $0.theme == theme } ?? 0; applyTheme(self.theme) }
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        let colors = OnboardingColors(theme)
        OnboardingArt.still {
            for index in choices.indices {
                rings[index].borderColor = index == chosen ? colors.accent.cgColor : NSColor.clear.cgColor
                pictures[index].layer?.borderColor = colors.edge.cgColor
            }
        }
        for (index, name) in names.enumerated() {
            name.font = .systemFont(ofSize: 12.5, weight: index == chosen ? .semibold : .regular); name.textColor = index == chosen ? colors.text : colors.muted
        }
    }
    override func layout() {
        super.layout()
        let size = Self.picture(width: bounds.width)
        for index in choices.indices {
            let frame = NSRect(x: CGFloat(index)*(size.width+Self.gap), y: 0, width: size.width, height: size.height)
            pictures[index].frame = frame.insetBy(dx: 4, dy: 4)
            OnboardingArt.still { rings[index].frame = frame }
            names[index].frame = NSRect(x: frame.minX, y: frame.maxY+7, width: frame.width, height: 17)
        }
    }
    private func index(at point: NSPoint) -> Int? { choices.indices.first { NSRect(x: rings[$0].frame.minX, y: 0, width: rings[$0].frame.width, height: bounds.height).contains(point) } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if let index = index(at: convert(event.locationInWindow, from: nil)) { pick(index) } }
    func pick(_ index: Int) { chosen = index; applyTheme(theme); onPick?(choices[index].theme) }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
}

/// One of a few, side by side, with a pill behind the one chosen.
@MainActor final class OnboardingSegments: FlippedView {
    private var labels: [NSTextField] = []
    private let pill = CALayer(), small: Bool
    private(set) var chosen = 0
    private var theme = RiseTheme.neutral
    var onPick: ((Int) -> Void)?
    init(_ names: [String], small: Bool = false) {
        self.small = small
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerCurve = .continuous; pill.cornerCurve = .continuous
        StyleSet.follow(self) { let own: CGFloat = $0.small ? 8 : 10; $0.layer?.cornerRadius = own; $0.pill.cornerRadius = own-2 }
        layer?.addSublayer(pill)
        labels = names.map { name in
            let label = NSTextField(labelWithString: name); label.font = .systemFont(ofSize: small ? 12 : 13, weight: .medium); label.alignment = .center
            addSubview(label); return label
        }
        applyTheme(.neutral)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var room: CGFloat { small ? 22 : 34 }
    private func width(_ label: NSTextField) -> CGFloat { ceil(label.intrinsicContentSize.width)+room }
    override var fittingSize: NSSize { NSSize(width: labels.reduce(4) { $0+width($1) }, height: small ? 26 : 32) }
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        let colors = OnboardingColors(theme), dark = theme.isDark
        OnboardingArt.still {
            layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.07) : .black.withAlphaComponent(0.055)).cgColor
            pill.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.16) : .white).cgColor
            pill.cast(CastShadow(dark ? 0.3 : 0.12, blur: 3, y: 1))
        }
        for (index, label) in labels.enumerated() { label.textColor = index == chosen ? colors.text : colors.muted }
    }
    func choose(_ index: Int, animated: Bool) {
        chosen = index; applyTheme(theme)
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let frame = pillFrame
            OnboardingArt.spring(pill, "position", to: NSValue(point: NSPoint(x: frame.midX, y: frame.midY)), duration: 0.32)
            OnboardingArt.spring(pill, "bounds", to: NSValue(rect: NSRect(origin: .zero, size: frame.size)), duration: 0.32)
        } else { pill.removeAllAnimations(); needsLayout = true }
    }
    private var pillFrame: NSRect {
        guard labels.indices.contains(chosen) else { return .zero }
        let x = labels.prefix(chosen).reduce(2) { $0+width($1) }
        return NSRect(x: x, y: 2, width: width(labels[chosen]), height: bounds.height-4)
    }
    override func layout() {
        super.layout()
        var x: CGFloat = 2
        for label in labels {
            let size = label.intrinsicContentSize
            label.frame = NSRect(x: x, y: ((bounds.height-size.height)/2).rounded(), width: width(label), height: size.height); x += width(label)
        }
        if pill.animation(forKey: "position") == nil { OnboardingArt.still { pill.frame = pillFrame } }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        if let index = labels.lastIndex(where: { $0.frame.minX <= x }), index != chosen { pick(index) }
    }
    func pick(_ index: Int) { choose(index, animated: true); onPick?(index) }
}

/// Peek, tab groups and the address bar, each at work, with a button to try it for real.
@MainActor final class FeaturesScreen: OnboardingScreen {
    enum Feature: Int, CaseIterable {
        case peek, groups, address
        var name: String { ["Peek", "Tab Groups", "Address Bar"][rawValue] }
        var heading: String { ["Look before you leave the page", "Keep related tabs together", "One place to type anything"][rawValue] }
        var words: String {
            ["Shift-click a link to open it in a card over the page. Press Escape to put it away, or keep it as a tab.",
             "Right-click a tab and choose Add to New Group. Click the group’s name to fold it, and its icon to change its look.",
             "Press ⌘T, then type an address, a search or a sum. Type a site’s name and press Tab to search there, or / for commands."][rawValue]
        }
        var attempt: String { ["Peek at a Page", "Make a Group", "Open It"][rawValue] }
        @MainActor func demo() -> OnboardingDemo { switch self { case .peek: OnboardingPeekDemo(); case .groups: OnboardingGroupsDemo(); case .address: OnboardingAddressDemo() } }
    }
    private let picker = OnboardingSegments(Feature.allCases.map(\.name)), stage = FlippedView()
    private let caption = OnboardingCaption()
    private(set) var feature = Feature.peek
    private(set) var demo: OnboardingDemo?
    /// Tried, and what came of it, for a feature whose result is off this page.
    private var made = Set<Feature>()
    init(_ page: OnboardingView) {
        super.init(page, title: "Three things to try", subtitle: "They’re what makes Rise feel like Rise.")
        caption.button.actionBlock = { [weak self] in self?.tryIt() }
        picker.onPick = { [weak self] in self?.show(Feature(rawValue: $0) ?? .peek) }
        add(picker, gap: 22, width: picker.fittingSize.width) { _ in 32 }
        add(stage, gap: 16) { _ in OnboardingDemo.height }
        add(caption, gap: 16) { [unowned caption] in caption.height(width: $0) }
        show(.peek)
    }
    required init?(coder: NSCoder) { fatalError() }
    func pick(_ feature: Feature) { picker.choose(feature.rawValue, animated: false); show(feature) }
    private func show(_ feature: Feature) {
        self.feature = feature
        let next = feature.demo(), old = demo
        next.frame = stage.bounds; next.autoresizingMask = [.width, .height]; next.applyTheme(theme)
        stage.addSubview(next); demo = next
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = old == nil ? 0 : 0.22
            next.alphaValue = old == nil ? 1 : 0; next.animator().alphaValue = 1; old?.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { old?.removeFromSuperview() } })
        write()
    }
    private func write() {
        caption.set(feature.heading, made.contains(feature) ? "It’s in your sidebar. Click its name to fold it away, and drag tabs in and out." : feature.words, made.contains(feature) ? "Added" : feature.attempt)
        caption.button.isEnabled = !made.contains(feature); resized()
    }
    func tryIt() {
        guard let browser = page?.window?.windowController as? BrowserController else { return }
        switch feature {
        case .peek: browser.showPeek(url: URL(string: "https://en.wikivoyage.org/wiki/Lisbon")!)
        case .groups: browser.addPracticeGroup(); made.insert(.groups); write()
        case .address: browser.newTab()
        }
    }
    override func applyTheme(_ theme: RiseTheme) { super.applyTheme(theme); picker.applyTheme(theme); caption.applyTheme(theme); demo?.applyTheme(theme) }
    override func refresh() {
        // The group it made has been closed or taken apart: it can make another.
        guard made.contains(.groups), let browser = page?.window?.windowController as? BrowserController, !browser.hasPracticeGroup else { return }
        made.remove(.groups); write()
    }
}

/// What a feature is for and how it's used, with a button at the end to try it.
@MainActor final class OnboardingCaption: FlippedView {
    let button = OnboardingButton("", style: .outlined)
    private let heading = NSTextField(labelWithString: ""), words = onboardingText("", size: 13)
    init() {
        super.init(frame: .zero)
        heading.font = .systemFont(ofSize: 13.5, weight: .semibold)
        [heading, words, button].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ heading: String, _ words: String, _ button: String) {
        self.heading.stringValue = heading; self.words.stringValue = words; self.button.setText(button); needsLayout = true
    }
    func applyTheme(_ theme: RiseTheme) {
        heading.textColor = OnboardingColors(theme).text; words.textColor = OnboardingColors(theme).muted; button.applyTheme(theme)
    }
    private func textWidth(_ width: CGFloat) -> CGFloat { width-button.fittingWidth-28 }
    /// Room for two lines whatever it says, so the page keeps still from one feature to the next.
    func height(width: CGFloat) -> CGFloat { max(20+34, 20+words.height(within: textWidth(width))) }
    override func layout() {
        super.layout()
        let wide = textWidth(bounds.width)
        heading.frame = NSRect(x: 0, y: 0, width: wide, height: 17)
        words.frame = NSRect(x: 0, y: 20, width: wide, height: words.height(within: wide))
        button.frame = NSRect(x: bounds.width-button.fittingWidth, y: 4, width: button.fittingWidth, height: OnboardingButton.height)
    }
}

/// The shortcuts worth knowing, as they're set now, and the way out.
@MainActor final class ReadyScreen: OnboardingScreen {
    private let grid = OnboardingShortcuts()
    /// A command's own name for itself, where the menu's says too much or too little.
    private static let commands: [(id: String, name: String)] = [
        ("newTab", "New tab"), ("focusAddress", "Edit the address"), ("tabSwitcherNext", "Switch between tabs"), ("searchTabs", "Search your tabs"),
        ("toggleSidebar", "Hide the sidebar"), ("reopenTab", "Reopen a closed tab"), ("showFind", "Find or ask about a page"), ("toggleAIChat", "Chat beside the page"),
    ]
    init(_ page: OnboardingView) {
        super.init(page, title: "You’re ready", subtitle: "A few shortcuts worth knowing.\nYou can change them all in Settings.", art: OnboardingIconArt(side: 72))
        add(grid, gap: 26) { [unowned grid] _ in grid.height }
        addNote("To come back here, choose Help\u{A0}▸\u{A0}Welcome\u{A0}to\u{A0}Rise, or go to rise:\u{2060}/\u{2060}/\u{2060}onboarding.", gap: 18)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func refresh() {
        guard let shortcuts = page?.browser?.keyboardShortcuts else { return }
        grid.set(Self.commands.compactMap { command in shortcuts.bindings(command.id).first.map { (command.name, OnboardingKeys.split($0.display)) } })
        grid.applyTheme(theme); resized()
    }
    override func applyTheme(_ theme: RiseTheme) { super.applyTheme(theme); grid.applyTheme(theme) }
}

/// Shortcuts in two columns on a card, each a name and its keys.
@MainActor final class OnboardingShortcuts: FlippedView {
    private static let row: CGFloat = 42, padding: CGFloat = 16
    private var items: [(name: NSTextField, keys: OnboardingKeys)] = [], lines: [CALayer] = []
    init() {
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerCurve = .continuous; layer?.borderWidth = 0.5
        StyleSet.follow(self) { $0.layer?.cornerRadius = Corner.card(12) }
    }
    required init?(coder: NSCoder) { fatalError() }
    private var rowCount: Int { (items.count+1)/2 }
    var height: CGFloat { CGFloat(rowCount)*Self.row }
    func set(_ list: [(String, [String])]) {
        items.forEach { $0.name.removeFromSuperview(); $0.keys.removeFromSuperview() }; lines.forEach { $0.removeFromSuperlayer() }
        items = list.map { name, keys in
            let label = NSTextField(labelWithString: name); label.font = .systemFont(ofSize: 13); label.lineBreakMode = .byTruncatingTail
            let caps = OnboardingKeys(keys); addSubview(label); addSubview(caps); return (label, caps)
        }
        // One between each row, and one down the middle.
        lines = (0..<max(1, rowCount)).map { _ in let line = CALayer(); layer?.addSublayer(line); return line }
        needsLayout = true
    }
    func applyTheme(_ theme: RiseTheme) {
        let colors = OnboardingColors(theme)
        OnboardingArt.still {
            layer?.backgroundColor = colors.card.cgColor; layer?.borderColor = colors.edge.cgColor
            lines.forEach { $0.backgroundColor = colors.line.cgColor }
        }
        for item in items { item.name.textColor = colors.text; item.keys.applyTheme(theme) }
    }
    override func layout() {
        super.layout()
        let half = bounds.width/2
        for (index, item) in items.enumerated() {
            let x = CGFloat(index%2)*half, y = CGFloat(index/2)*Self.row, keys = item.keys.fittingWidth
            item.keys.frame = NSRect(x: x+half-Self.padding-keys, y: y+(Self.row-item.keys.fittingHeight)/2, width: keys, height: item.keys.fittingHeight)
            item.name.frame = NSRect(x: x+Self.padding-2, y: y+(Self.row-17)/2, width: item.keys.frame.minX-x-Self.padding-4, height: 17)
        }
        OnboardingArt.still {
            lines.first?.frame = CGRect(x: half-0.25, y: 0, width: 0.5, height: bounds.height)
            for (index, line) in lines.dropFirst().enumerated() { line.frame = CGRect(x: 0, y: CGFloat(index+1)*Self.row-0.25, width: bounds.width, height: 0.5) }
        }
    }
}
