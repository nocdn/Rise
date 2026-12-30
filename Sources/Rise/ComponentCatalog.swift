import AppKit
import EventKit
import RiseCore

/// What the components on `rise://components` are made with: the theme, the window they're in, and
/// made-up tabs, icons and messages to fill them. It keeps whatever has to outlive its view.
@MainActor final class ComponentKit {
    let theme: RiseTheme
    weak var browser: BrowserController?
    private var kept: [AnyObject] = [], endings: [() -> Void] = []
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Rise Components \(UUID().uuidString)", isDirectory: true)
    init(theme: RiseTheme, browser: BrowserController?) {
        self.theme = theme; self.browser = browser
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    @discardableResult func keep<T: AnyObject>(_ object: T) -> T { kept.append(object); return object }
    func atEnd(_ body: @escaping () -> Void) { endings.append(body) }
    func tearDown() {
        endings.forEach { $0() }; endings = []; kept = []
        try? FileManager.default.removeItem(at: folder)
    }

    /// The page bar's inks over the theme's page.
    var ink: PlainNavBar.Ink { .on(theme.page) }
    var chat: AIChatColors { AIChatColors(theme) }

    // MARK: Poses

    func one(_ view: NSView, _ width: CGFloat, _ height: CGFloat, _ label: String? = nil) -> ComponentPose {
        view.setFrameSize(NSSize(width: width, height: height)); view.needsLayout = true
        return ComponentPose(label: label, view: view)
    }
    /// A button at rest and as it is under the pointer.
    func button(_ width: CGFloat, _ height: CGFloat, rest: String = "Rest", _ make: () -> ChromeButton) -> [ComponentPose] {
        let hovered = make(); hovered.holdsHover = true
        return [one(make(), width, height, rest), one(hovered, width, height, "Hover")]
    }
    /// A card that puts itself in place, in room of its own.
    func card(_ view: NSView, room: NSSize = NSSize(width: 700, height: 760), label: String? = nil, _ present: () -> Void) -> ComponentPose {
        let host = FlippedView(frame: NSRect(origin: .zero, size: room))
        let shadows = KeptShadows(of: view)
        host.addSubview(view); present(); shadows.restore()
        return ComponentPose(label: label, view: view, host: host)
    }

    // MARK: Samples

    struct Site { let title: String, host: String, letter: String, color: UInt32 }
    static let sites = [
        Site(title: "Quarterly roadmap", host: "docs.example.com", letter: "D", color: 0x3D7BF0),
        Site(title: "Inbox", host: "mail.example.com", letter: "M", color: 0xE0533D),
        Site(title: "Design review notes", host: "notes.example.com", letter: "N", color: 0x2F9E6E),
        Site(title: "Trail running in Zermatt", host: "trails.example.com", letter: "T", color: 0x8A5CE6),
        Site(title: "localhost:3000", host: "localhost:3000", letter: "L", color: 0x1F1F24),
    ]
    static func icon(_ site: Site) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { bounds in
            NSColor(hex: site.color).setFill(); bounds.fill()
            let text = NSAttributedString(string: site.letter, attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .bold), .foregroundColor: NSColor.white])
            let size = text.size(); text.draw(at: NSPoint(x: (bounds.width-size.width)/2, y: (bounds.height-size.height)/2)); return true
        }
    }
    /// Held still, as a tab's row and tile tell whether an icon is new by which one it is.
    private lazy var icons = Self.sites.map(Self.icon)
    func icon(_ index: Int) -> NSImage { icons[index] }
    /// A tab that was never loaded: no page, and nothing running.
    func tab(_ index: Int, title: String? = nil) -> BrowserTab {
        let site = Self.sites[index]
        let tab = BrowserTab(saved: SavedTab(url: "https://\(site.host)/", title: title ?? site.title))
        tab.favicon = icons[index]
        return keep(tab)
    }
    func page(_ index: Int) -> AIChatAttachment {
        let site = Self.sites[index]
        return AIChatAttachment(tabID: nil, title: site.title, url: URL(string: "https://\(site.host)/"), favicon: icons[index])
    }
    func bookmark(_ index: Int) -> Bookmark {
        let site = Self.sites[index]
        return Bookmark(id: UUID(), url: URL(string: "https://\(site.host)/")!, title: site.title)
    }
    func row(_ index: Int, selected: Bool = false, configuration: TabRowConfiguration? = nil) -> TabRow {
        let tab = tab(index), row = TabRow(tab: tab, onClose: {})
        row.update(tab: tab, selected: selected, theme: theme, configuration: configuration ?? TabRowConfiguration())
        return row
    }
    /// A page's picture, for what shows one.
    func picture(_ size: NSSize) -> NSImage {
        let theme = theme
        return NSImage(size: size, flipped: true) { bounds in
            theme.page.setFill(); bounds.fill()
            let ink = theme.isDark ? NSColor.white : NSColor.black
            ink.withAlphaComponent(0.5).setFill(); NSRect(x: 24, y: 24, width: bounds.width*0.45, height: 12).fill()
            ink.withAlphaComponent(0.12).setFill()
            for line in 0..<max(1, Int((bounds.height-70)/18)) { NSRect(x: 24, y: 54+CGFloat(line)*18, width: (bounds.width-48)*(line%3 == 2 ? 0.6 : 1), height: 7).fill() }
            return true
        }
    }
}

/// Everything on `rise://components`. Each is the app's own class, given what the app gives it;
/// a new piece of interface goes in here as it's made.
@MainActor enum ComponentCatalog {
    static let sections = [buttons, tabs, bars, address, cards, popovers, floating, chat, media, small]
    private static let sidebarWidth: CGFloat = 236

    // MARK: Buttons

    static let buttons = ComponentSection(title: "Buttons", components: [
        Component("Page bar button", "SidebarHoverButton") { kit in
            kit.button(28, 28) {
                let button = SidebarHoverButton(symbol: "slider.horizontal.3", size: 14, title: "Site controls", action: {})
                button.image = PlainNavBar.siteControlsImage
                button.allowsInteraction = true; button.setHoverHint("Site controls")
                button.contentTintColor = kit.ink.strong; button.hoverColor = kit.ink.hover
                return button
            }
        },
        Component("Navigation buttons", "HistoryArrowButton, ReloadButton") { kit in
            @MainActor func style(_ button: ChromeButton) -> ChromeButton {
                button.contentTintColor = kit.ink.strong; button.hoverColor = kit.ink.hover; return button
            }
            let hovered = style(ReloadButton(title: "Reload", action: {})); hovered.holdsHover = true
            return [kit.one(style(HistoryArrowButton(direction: .back, title: "Back", action: {})), 28, 28, "Back"),
                    kit.one(style(HistoryArrowButton(direction: .forward, title: "Forward", action: {})), 28, 28, "Forward"),
                    kit.one(style(ReloadButton(title: "Reload", action: {})), 28, 28, "Reload"), kit.one(hovered, 28, 28, "Hover")]
        },
        Component("Peek buttons", "PeekControl") { kit in
            PeekControl.Glyph.allCases.enumerated().map { index, glyph in
                let button = PeekControl(glyph: glyph)
                button.contentTintColor = kit.ink.strong; button.hoverColor = kit.ink.hover; button.holdsHover = index == 2
                return kit.one(button, 28, 28, ["Close", "Expand", "Split, hover"][index])
            }
        },
        Component("Sidebar buttons", "DownloadsButton, SidebarSortButton", on: .sidebar) { kit in
            @MainActor func style(_ button: ChromeButton) -> ChromeButton {
                button.contentTintColor = kit.theme.sidebarIcon; button.hoverColor = kit.theme.text.withAlphaComponent(0.07); return button
            }
            let hovered = style(SidebarSortButton(action: {})); hovered.holdsHover = true
            return [kit.one(style(DownloadsButton(title: "Downloads", action: {})), 28, 28, "Downloads"),
                    kit.one(style(SidebarSortButton(action: {})), 28, 28, "Sort"), kit.one(hovered, 28, 28, "Hover")]
        },
        Component("Tab close button", "ChromeButton", on: .sidebar) { kit in
            kit.button(24, 24) {
                // A real row's, as it has styled it.
                let close = kit.keep(kit.row(0)).close
                close.removeFromSuperview(); close.isHidden = false
                return close
            }
        },
        Component("Find button", "ChromeButton") { kit in
            kit.button(26, 28) {
                let bar = kit.keep(FindBar()); bar.applyTheme(kit.theme)
                bar.close.removeFromSuperview(); return bar.close
            }
        },
        Component("More button", "MenuButton") { kit in
            kit.button(26, 22) {
                let button = MenuButton(); button.contentTintColor = kit.theme.muted; button.hoverColor = kit.theme.text.withAlphaComponent(0.07); return button
            }
        },
        Component("Allow and Don’t Allow", "PermissionChoiceButton") { kit in
            let panel = kit.keep(PermissionPanel()); panel.applyTheme(kit.theme)
            return [(panel.allowButton, "Allow, hover"), (panel.denyButton, "Don’t Allow")].enumerated().map { index, item in
                item.0.removeFromSuperview(); item.0.holdsHover = index == 0
                return kit.one(item.0, 26, 28, item.1)
            }
        },
        Component("Popover button", "PopoverActionButton", on: .popover) { kit in
            kit.button(50, 33) { PopoverActionButton(label: "JPEG", scale: CaptureChoicesView.scale, title: "JPEG", theme: kit.theme, action: {}) }
        },
        Component("New Tab row", "NewTabButton", on: .sidebar) { kit in
            let button = NewTabButton(); button.theme = kit.theme
            return [kit.one(button, sidebarWidth, TabAppearance.height)]
        },
        Component("Current tab pill", "ChosenTabPill", on: .sidebar) { kit in
            let pill = ChosenTabPill(); pill.apply(kit.theme); pill.isHidden = false; pill.alphaValue = 1
            pill.icon.image = kit.icon(0); pill.arrow.image = TablerIcon.image("M12 19V5m6 6l-6-6m-6 6l6-6", size: 16, strokeWidth: 1.25)
            return [ComponentPose(view: pill)]
        },
        Component("Chat filled button", "AIChatCardPillButton") { kit in
            kit.button(52, 26) { let button = AIChatCardPillButton(title: "Add"); button.applyColors(kit.chat); return button }
        },
        Component("Chat menu button", "AIChatCardMenuButton") { kit in
            kit.button(132, 28) { let button = AIChatCardMenuButton(title: "Google Calendar"); button.applyColors(kit.chat); return button }
        },
        Component("Chat send button", "AIChatSendButton") { kit in
            [("Empty", false, AIChatSendButton.Mode.send), ("Ready", true, .send), ("Answering", true, .stop)].map { name, active, mode in
                let button = AIChatSendButton(frame: .zero); button.applyColors(kit.chat); button.isActive = active; button.mode = mode
                return kit.one(button, AIChatStyle.sendSize, AIChatStyle.sendSize, name)
            }
        },
        Component("Media buttons", "GlyphButton", on: .sidebar) { kit in
            let ink = TabAppearance.text(kit.theme, selected: true), hover = kit.theme.isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.05)
            let play = PlayPauseButton(frame: .zero); play.pointSize = 13; play.color = ink; play.hoverColor = hover
            let audio = TabAudioButton(frame: .zero); audio.color = ink; audio.hoverColor = hover
            let skip = NowPlayingSkipButton(forward: true); skip.color = ink; skip.hoverColor = hover
            return [kit.one(play, 26, 26, "Play"), kit.one(audio, 26, 26, "Mute"), kit.one(skip, 26, 26, "Skip")]
        },
        Component("macOS buttons", "NSButton", on: .popover) { kit in
            let plain = NSButton(title: "Cancel", target: nil, action: nil), main = NSButton(title: "Add", target: nil, action: nil)
            main.keyEquivalent = "\r"; let check = NSButton(checkboxWithTitle: "All-day", target: nil, action: nil)
            return [(plain, "Button"), (main, "Default"), (check, "Checkbox")].map { button, name in button.sizeToFit(); return ComponentPose(label: name, view: button) }
        },
    ])

    // MARK: Tabs and sidebar

    static let tabs = ComponentSection(title: "Tabs and sidebar", components: [
        Component("Tab", "TabRow", on: .sidebar) { kit in
            let hovered = kit.row(1); hovered.scrollFocus = true
            return [kit.one(kit.row(0), sidebarWidth, TabAppearance.height, "Rest"), kit.one(hovered, sidebarWidth, TabAppearance.height, "Hover"),
                    kit.one(kit.row(2, selected: true), sidebarWidth, TabAppearance.height, "Selected")]
        },
        Component("Tab with more to show", "TabRow", on: .sidebar) { kit in
            let peek = kit.row(0, configuration: .init(peek: .init(favicon: kit.icon(3), title: "Trail running")))
            let event = kit.row(1); event.setBadge("in 17m")
            let detail = kit.row(2, configuration: .init(subtitle: .init(text: "rise/rise")))
            let developer = kit.row(4, selected: true, configuration: .init(subtitle: .init(text: "localhost:3000"), constructionBorder: true))
            return [kit.one(peek, sidebarWidth, TabAppearance.height, "Holding a Peek"), kit.one(event, sidebarWidth, TabAppearance.height, "With a countdown"),
                    kit.one(detail, sidebarWidth, TabAppearance.subtitleRowHeight, "With a subtitle"),
                    kit.one(developer, sidebarWidth, TabAppearance.subtitleRowHeight, "Developer mode, selected")]
        },
        Component("Split tab", "SplitTabRow", on: .sidebar) { kit in
            [false, true].map { selected in
                let halves = [kit.row(0), kit.row(2)]; halves.forEach { $0.isSplitMember = true }
                let row = SplitTabRow(group: SplitTabGroup(leftID: halves[0].tabID, rightID: halves[1].tabID), left: halves[0], right: halves[1])
                row.update(selected: selected, theme: kit.theme)
                return kit.one(row, sidebarWidth, TabAppearance.height, selected ? "Selected" : "Rest")
            }
        },
        Component("Pinned tab", "PinnedTabTile", on: .sidebar) { kit in
            ["Rest", "Hover", "Selected", "Split", "Peek"].enumerated().map { index, name in
                let tab = kit.tab(index%4), tile = PinnedTabTile(tabID: tab.id)
                tile.update(tab: tab, selected: index >= 2 && index < 4, theme: kit.theme)
                if index == 1 { tile.scrollFocus = true }
                if index == 3 { tile.setCompanion(split: kit.icon(1), partnerOnLeft: false, peek: nil, theme: kit.theme) }
                if index == 4 { tile.setCompanion(split: nil, partnerOnLeft: false, peek: kit.icon(2), theme: kit.theme) }
                return kit.one(tile, 68, PinnedLayout.compactHeight, name)
            }
        },
        Component("Tab group", "TabGroupHeader, TabGroupBackground", on: .sidebar) { kit in
            let box = FlippedView(); box.wantsLayer = true
            let rows = [kit.row(0), kit.row(2, selected: true)]
            let group = TabGroup(title: "Planning", tabIDs: rows.map(\.tabID), color: 0)
            let back = TabGroupBackground(groupID: group.id), header = TabGroupHeader(group: group)
            back.apply(color: 0, theme: kit.theme); header.apply(group: group, theme: kit.theme)
            [back, header].forEach(box.addSubview)
            header.frame = NSRect(x: 0, y: 0, width: sidebarWidth, height: TabGroupLayout.headerHeight)
            var y = header.frame.maxY+TabGroupLayout.topPadding
            for row in rows {
                row.listRadius = TabGroupLayout.radius(inset: TabGroupLayout.indent)
                row.frame = NSRect(x: TabGroupLayout.indent, y: y, width: sidebarWidth-TabGroupLayout.indent-TabGroupLayout.trailing, height: TabAppearance.height)
                box.addSubview(row); y = row.frame.maxY+TabAppearance.spacing
            }
            let height = y-TabAppearance.spacing+TabGroupLayout.bottomPadding
            back.frame = NSRect(x: 0, y: 0, width: sidebarWidth, height: height)
            return [kit.one(box, sidebarWidth, height)]
        },
        Component("Tab group colours", "TabGroupBackground", on: .sidebar, counts: false) { kit in
            TabGroupColor.all.indices.map { index in
                let group = TabGroup(title: TabGroupColor.all[index].name, tabIDs: [UUID()], collapsed: true, color: index)
                let back = TabGroupBackground(groupID: group.id), header = TabGroupHeader(group: group)
                back.apply(color: index, theme: kit.theme); header.apply(group: group, theme: kit.theme)
                header.frame = NSRect(x: 0, y: 0, width: 112, height: TabGroupLayout.headerHeight); header.autoresizingMask = [.width, .height]
                back.addSubview(header)
                return kit.one(back, 112, TabGroupLayout.headerHeight)
            }
        },
        Component("Sidebar bookmark", "SidebarBookmarkRow", on: .sidebar) { kit in
            let bookmark = kit.bookmark(3), row = SidebarBookmarkRow(id: bookmark.id)
            row.show(bookmark, icon: kit.icon(3), theme: kit.theme)
            return [kit.one(row, sidebarWidth, TabAppearance.height)]
        },
        Component("Tab search", "TabSearchRow", on: .sidebar) { kit in
            let row = TabSearchRow(); row.apply(kit.theme)
            return [kit.one(row, sidebarWidth, TabAppearance.height)]
        },
        Component("Now Playing", "NowPlayingCard", on: .sidebar) { kit in
            let card = NowPlayingCard(frame: .zero); card.apply(kit.theme)
            card.show(title: "Clair de lune", artist: "Claude Debussy", artwork: kit.icon(3), icon: nil, muted: false)
            card.showPosition(time: 84, duration: 312); card.setPlayback(paused: true); card.setShown(true); card.alphaValue = 1; card.isHidden = false
            return [kit.one(card, sidebarWidth, NowPlayingCard.collapsedHeight, "Hover it to open it")]
        },
        Component("Scroll-to-choose arrow", "TabScrollArrow", on: .sidebar) { kit in
            let arrow = TabScrollArrow(); arrow.apply(kit.theme); return [ComponentPose(view: arrow)]
        },
        Component("Floating sidebar", "SidebarFloatAppearance") { kit in
            // Drawn with the floating sidebar's own measurements: there's one sidebar, and it's in use.
            let dark = kit.theme.isDark, shadow = SidebarShadowView(), face = Surface(color: kit.theme.background, radius: SidebarFloatAppearance.radius)
            face.layer?.cornerCurve = .continuous; face.layer?.borderWidth = 0.5
            face.layer?.borderColor = SidebarFloatAppearance.border(dark: dark).cgColor
            let box = FlippedView(); box.wantsLayer = true; box.layer?.masksToBounds = false
            for view in [shadow, face] as [NSView] { view.frame = NSRect(x: 0, y: 0, width: 200, height: 150); box.addSubview(view) }
            shadow.wantsLayer = true
            if let layer = shadow.layer {
                layer.masksToBounds = false; SidebarFloatAppearance.castShadow(from: shadow, dark: dark)
                layer.shadowPath = PageOutline.path(in: shadow.bounds, radius: SidebarFloatAppearance.radius, continuous: true)
            }
            return [kit.one(box, 200, 150)]
        },
    ])

    // MARK: Page bar and what comes out of it

    static let bars = ComponentSection(title: "Page bar", components: [
        Component("Page bar", "PlainNavBar") { kit in
            let bar = PlainNavBar(copy: {}, settings: {}, zoom: {})
            bar.navigation = [HistoryArrowButton(direction: .back, title: "Back", action: {}), HistoryArrowButton(direction: .forward, title: "Forward", action: {}),
                              ReloadButton(title: "Reload", action: {})]
            let room = PlainNavBar.Metrics.navigationCentres[1]-PlainNavBar.Metrics.navigationCentres[0]
            bar.navigationCentres = PlainNavBar.Metrics.navigationCentres.dropFirst().map { $0-room }; bar.leadingRoom = room
            bar.setColor(kit.theme.page, animated: false)
            bar.show(url: URL(string: "https://docs.example.com/roadmap"), title: "Quarterly roadmap")
            return [kit.one(bar, 600, PlainNavBar.Metrics.height)]
        },
        Component("Bookmarks bar item", "BookmarkBarItem") { kit in
            [0, 2].map { index in
                let bookmark = kit.bookmark(index), item = BookmarkBarItem(id: bookmark.id)
                item.show(bookmark, icon: kit.icon(index), ink: kit.ink, on: kit.theme.page)
                if index == 2 { item.isLifted = true }
                return kit.one(item, item.fittingWidth, 26, index == 0 ? "Rest" : "Dragged")
            }
        },
        Component("Page bar notice", "BarNotice") { kit in
            let copied = BarNotice(BarNotice.copied, image: BarNotice.linkImage)
            let saved = BarNotice("Saved to", image: BarNotice.photoImage, link: .init(text: "Downloads", perform: {}))
            return [copied, saved].map { $0.tint(kit.ink.strong); return kit.one($0, $0.width, PlainNavBar.Metrics.height) }
        },
        Component("Find on page", "FindBar") { kit in
            let bar = FindBar(); bar.applyTheme(kit.theme); bar.frame.size = NSSize(width: 500, height: 200)
            return [ComponentCatalog.panel(bar.panel, in: bar, kit) { bar.present() }]
        },
        Component("Permission request", "PermissionCard") { kit in
            let asks: [(String, [SiteCapability], Bool)] = [("Camera and microphone", [.camera, .microphone], false), ("Camera", [.camera], false), ("Microphone", [.microphone], false),
                                                            ("Location", [.location], false), ("Notifications", [.notifications], false), ("Several downloads", [.downloads], false), ("Clipboard", [.clipboard], false), ("Devices on the network", [.localNetwork], false), ("Apps on this Mac", [.thisMac], false), ("On a developer mode page", [.camera, .microphone], true)]
            return asks.map { name, capabilities, developer in
                let card = PermissionCard(); card.applyTheme(kit.theme); card.frame.size = NSSize(width: 520, height: 320)
                card.ask(PermissionQuestion(host: "meet.example.com", capabilities: capabilities), offersThisTime: true) { _ in kit.icon(0) }
                card.developer = developer
                return ComponentCatalog.panel(card.panel, in: card, kit, label: name) { card.present() }
            }
        },
        Component("Passkey request", "PasskeyCard") { kit in
            PasskeyDemo.steps.map { name, step in
                let card = PasskeyCard(); card.applyTheme(kit.theme); card.frame.size = NSSize(width: 520, height: 480)
                card.show(step)
                return ComponentCatalog.panel(card.panel, in: card, kit, label: name) { card.present() }
            }
        },
        Component("Page notice", "PermissionPanel") { kit in
            let panel = PermissionPanel(); panel.applyTheme(kit.theme); panel.frame.size = NSSize(width: 520, height: 200)
            panel.tell(PermissionPanel.Notice(image: TablerIcon.coinsImage(size: PermissionPanel.iconSize), accent: { $0.text },
                                              text: { NSAttributedString(string: "Prices are in GBP", attributes: [.font: $1, .foregroundColor: $0.text]) }, message: "Prices are in GBP"))
            return [ComponentCatalog.panel(panel.panel, in: panel, kit) { panel.present() }]
        },
    ])
    /// A panel that slides out inside a view over the whole page: the view is its room.
    private static func panel(_ panel: NSView, in view: NSView, _ kit: ComponentKit, label: String? = nil, _ present: () -> Void) -> ComponentPose {
        present(); view.layoutSubtreeIfNeeded()
        view.layer?.masksToBounds = false
        return ComponentPose(label: label, view: panel, host: view)
    }

    // MARK: Address palette

    static let address = ComponentSection(title: "Address palette", components: [
        Component("Address palette", "AddressPalette") { kit in
            let palette = AddressPalette()
            let list = [
                AddressSuggestion(title: "Quarterly roadmap", subtitle: "docs.example.com", symbol: "globe", url: URL(string: "https://docs.example.com/"), command: nil, favicon: kit.icon(0), fetchFavicon: false),
                AddressSuggestion(title: "trail running shoes", subtitle: "Google Search", symbol: "magnifyingglass", url: nil, command: nil, fetchFavicon: false),
                AddressSuggestion(title: "Trail running in Zermatt", subtitle: "trails.example.com", symbol: "globe", url: URL(string: "https://trails.example.com/"), command: nil, favicon: kit.icon(3), fetchFavicon: false),
                AddressSuggestion(title: "Settings", subtitle: "Command", symbol: "gearshape", url: nil, command: "settings", fetchFavicon: false),
            ]
            palette.queryChanged = { _ in list }
            return [kit.card(palette, room: NSSize(width: 680, height: 520)) {
                palette.place(centeredAt: NSPoint(x: 340, y: 20), width: CenteredPaletteStyle.width)
                palette.show(text: "", theme: kit.theme, createsTab: true, centered: true)
                palette.replaceSuggestions(list); palette.selectResult(0)
            }]
        },
        Component("Search a site", "SiteSearchHint") { kit in
            let hint = SiteSearchHint(); hint.fontOverride = CenteredPaletteStyle.siteSearchFont; hint.applyFont()
            hint.configure(site: "Hacker News", color: NSColor(hex: 0xFF6600), theme: kit.theme)
            return [kit.one(hint, hint.preferredWidth, 22)]
        },
        Component("Colour swatch", "CalculationSwatch", counts: false) { kit in
            [(76, 141, 246), (245, 245, 245), (20, 20, 24)].map { red, green, blue in
                let swatch = CalculationSwatch()
                swatch.show(AddressCalculation.Color(red: red, green: green, blue: blue), on: CenteredPaletteStyle.background(kit.theme))
                return kit.one(swatch, 16, 16)
            }
        },
    ])

    // MARK: Hover cards

    static let cards = ComponentSection(title: "Hover cards", components: [
        Component("Tab title", "TabTitleTooltip") { kit in
            let card = TabTitleTooltip(frame: .zero)
            return [kit.card(card) {
                card.present(title: "Trail running in Zermatt: routes, huts and trains", beside: NSRect(x: 0, y: 100, width: 0, height: 34), left: 8, pinned: false, theme: kit.theme)
            }]
        },
        Component("Mail", "GmailTooltip") { kit in
            let card = GmailTooltip()
            return [kit.card(card) {
                card.present(key: "mail", items: [
                    GmailEmail(id: "a", sender: "Maya Lindqvist", subject: "Photos from Saturday", preview: "I’ve put them all in the shared album. The one by the lake came out best.", unread: true),
                    GmailEmail(id: "b", sender: "Northwind Rail", subject: "Your tickets to Zürich", preview: "Your booking is confirmed. Show this code on the train.", unread: false),
                    GmailEmail(id: "c", sender: "Oskar Bell", subject: "Re: Dinner on Friday", preview: "Seven works for us. Shall I book the table?", unread: false),
                ], left: 8, anchorTop: 8, maxBottom: 740, theme: kit.theme)
            }]
        },
        Component("Chat messages", "GoogleChatTooltip") { kit in
            let card = GoogleChatTooltip(), now = Date().timeIntervalSince1970*1000
            return [kit.card(card) {
                card.present(key: "chat", items: [
                    ChatConversation(id: "a", name: "Maya Lindqvist", message: "Can you look at the draft before lunch?", time: now-600_000, unread: true),
                    ChatConversation(id: "b", name: "Oskar Bell", message: "You: Sounds good, see you there", time: now-90_000_000),
                    ChatConversation(id: "c", name: "Priya Raman", message: "The build is green again", time: now-180_000_000),
                ], left: 8, anchorTop: 8, maxBottom: 740, theme: kit.theme)
            }]
        },
        Component("Tab group’s tabs", "TabGroupCard") { kit in
            let card = TabGroupCard()
            return [kit.card(card) {
                card.present(key: "group", items: [0, 2, 3].map { index in
                    GroupTabItem(id: UUID().uuidString, title: ComponentKit.sites[index].title, icon: kit.icon(index), current: index == 2)
                }, left: 8, anchorTop: 8, maxBottom: 740, theme: kit.theme)
            }]
        },
        Component("Tab group’s icon and colour", "TabGroupIconPicker") { kit in
            let picker = TabGroupIconPicker(groupID: UUID(), color: 0, icon: "briefcase", theme: kit.theme)
            return [kit.card(picker) { picker.place(left: 8, anchorTop: 8, maxBottom: 740) }]
        },
        Component("Calendar", "CalendarTooltip") { kit in
            let agenda = CalendarAgenda(), card = CalendarTooltip()
            let calendar = Calendar.current, now = Date()
            let minute = Double(calendar.component(.hour, from: now)*60)
            agenda.load = { _ in
                [CalendarDay(key: CalendarDay.key(calendar.dateComponents([.year, .month, .day], from: now)), height: 1440, chips: [
                    CalendarDay.Chip(id: "a", title: "Design review", label: "", allDay: false, top: min(1300, minute+30), height: 58, fill: "rgb(3, 155, 229)"),
                    CalendarDay.Chip(id: "b", title: "Lunch with Maya", label: "", allDay: false, top: max(0, minute-60), height: 45, fill: "rgb(11, 128, 67)"),
                    CalendarDay.Chip(id: "c", title: "Public holiday", label: "", allDay: true, top: 0, height: 0, fill: "rgb(142, 36, 170)")])]
            }
            agenda.onChange = { [weak card, weak agenda] in if let agenda { card?.update(agenda) } }
            kit.keep(agenda)
            kit.atEnd { card.dismiss(animated: false); agenda.tearDown() }
            return [kit.card(card) {
                agenda.show(CalendarAccount(url: URL(string: "https://calendar.google.com/calendar/u/0/r"))!)
                card.present(key: "calendar", agenda: agenda, left: 8, anchorTop: 8, maxBottom: 740, theme: kit.theme)
            }]
        },
        Component("Pull request", "PullRequestTooltip") { kit in
            let card = PullRequestTooltip()
            var details = PullRequestDetails(title: "Keep the sidebar’s width when it floats", state: .open, commits: 4, changedFiles: 7, additions: 182, deletions: 46)
            details.breakdown = breakdown
            kit.atEnd { card.dismiss() }
            return [kit.card(card) {
                card.present(key: "pr", content: .init(title: details.title, reference: "#214", details: details,
                                                       summary: "Saves the width the sidebar was dragged to, and gives it back when the sidebar slides out over the page.", phase: .done),
                             left: 8, placement: .beside(top: 8, maxBottom: 740), theme: kit.theme)
            }]
        },
        Component("Changed lines", "ChangeBreakdownCard") { kit in
            let card = ChangeBreakdownCard()
            return [kit.card(card) {
                card.show(breakdown, loading: false, total: .init(additions: 182, deletions: 46), below: NSRect(x: 40, y: 20, width: 60, height: 14),
                          in: NSRect(x: 0, y: 0, width: 700, height: 700), theme: kit.theme,
                          background: kit.theme.isDark ? kit.theme.popup : TabAppearance.selectedFill(kit.theme), text: kit.theme.text)
            }]
        },
        Component("Extension popup", "ExtensionPopupCard") { kit in
            let card = ExtensionPopupCard(); card.apply(kit.theme)
            let words = label("The extension’s own page", size: 13, color: kit.theme.muted); words.sizeToFit()
            words.setFrameOrigin(NSPoint(x: 18, y: 18)); card.content.addSubview(words)
            return [kit.one(card, 240, 130)]
        },
        Component("Button hint", "ButtonHoverHint") { kit in
            let button = ChromeButton(symbol: "sidebar.left", size: 15, title: "Hide sidebar", action: {})
            button.contentTintColor = kit.ink.strong; button.hoverColor = kit.ink.hover; button.setHoverHint("Hide sidebar", shortcut: "⌘B")
            return [kit.one(button, 28, 28, "Rest the pointer here: it’s a macOS popover")]
        },
    ])
    private static let breakdown: ChangeBreakdown = {
        var lines = ChangeBreakdown()
        lines.code = .init(additions: 120, deletions: 40); lines.tests = .init(additions: 54, deletions: 6); lines.docs = .init(additions: 8, deletions: 0)
        return lines
    }()

    // MARK: macOS popovers

    static let popovers = ComponentSection(title: "Popovers", components: [
        Component("Downloads", "DownloadsController", on: .popover) { kit in
            let files = ["Zermatt map.pdf", "Lake at dawn.jpg"].map { kit.folder.appendingPathComponent($0) }
            files.forEach { try? Data(count: 2_400_000).write(to: $0) }
            let store = kit.folder.appendingPathComponent("downloads.json")
            try? JSONEncoder().encode(files.map { DownloadRecord(path: $0.path) }).write(to: store)
            let list = kit.keep(DownloadList(storeURL: store)), progress = Progress(totalUnitCount: 48_000_000)
            progress.completedUnitCount = 18_000_000
            list.begin(kit.folder.appendingPathComponent("Film.mov"), progress: progress)
            let controller = kit.keep(DownloadsController(list: list)), view = controller.view
            return [kit.one(view, controller.preferredContentSize.width, controller.preferredContentSize.height)]
        },
        Component("Archived tabs", "ArchivedTabsController", on: .popover) { kit in
            let archive = ArchivedTabs(storageURL: kit.folder.appendingPathComponent("archived.json"))
            archive.add([0, 2, 3].map { SavedTab(url: "https://\(ComponentKit.sites[$0].host)/", title: ComponentKit.sites[$0].title) }, at: Date(timeIntervalSinceNow: -90_000))
            let controller = kit.keep(ArchivedTabsController(archive: kit.keep(archive))); _ = controller.view
            return [kit.one(controller.view, controller.preferredContentSize.width, controller.preferredContentSize.height)]
        },
        Component("Capture the page", "CaptureChoicesView", on: .popover) { kit in
            [ComponentPose(view: CaptureChoicesView(theme: kit.theme, choose: { _ in }, cancel: {}))]
        },
        Component("New event", "SelectionEventEditor", on: .popover) { kit in
            let start = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: Date(timeIntervalSinceNow: 172_800)) ?? Date()
            let event = SelectionEvent(title: "Dinner at Dishoom", start: start, end: start.addingTimeInterval(7200), location: "Dishoom, Covent Garden", notes: "Dinner on Friday at 7pm at Dishoom")
            // Without access, it makes the event without asking for any calendar.
            let view = kit.keep(SelectionEventEditor(kind: .event, event: event, source: nil, store: EKEventStore(), access: .writeOnly, preferences: UserDefaults(), theme: kit.theme)).view
            view.layoutSubtreeIfNeeded()
            return [kit.one(view, view.fittingSize.width, view.fittingSize.height)]
        },
        Component("Look Up", "LookUpContentView", on: .popover) { kit in
            let view = LookUpContentView()
            view.configure(entry: DictionaryEntry(headword: "ser·en·dip·i·ty", pronunciation: "| ˌserənˈdipədē |", wordClass: "noun", labels: [], sense: "the occurrence of events by chance in a happy or beneficial way"), openDictionary: {})
            view.setUnavailable("Add an API key in Settings to explain it in context")
            return [kit.one(view, view.size.width, view.size.height)]
        },
        Component("Site information", "SiteInformationController", on: .popover) { kit in
            let controller = kit.keep(SiteInformationController(url: URL(string: "https://docs.example.com/roadmap")!)), view = controller.view
            view.layoutSubtreeIfNeeded()
            let size = controller.preferredContentSize.width > 0 ? controller.preferredContentSize : view.fittingSize.width > 0 ? view.fittingSize : view.frame.size
            return [kit.one(view, max(240, size.width), max(80, size.height))]
        },
    ])

    // MARK: Over the page

    static let floating = ComponentSection(title: "Over the page", components: [
        Component("Peek", "PageSurface") { kit in
            // The card `showPeek` makes, with a picture in the page's place.
            let (card, clip) = BrowserController.makePeekCard(theme: kit.theme), size = NSSize(width: 420, height: 270)
            let picture = NSImageView(image: kit.picture(size)); picture.frame.size = size
            card.frame.size = size; clip.frame = card.bounds; clip.addSubview(picture)
            return [ComponentPose(view: card)]
        },
        Component("QR code", "QRCodeCard") { kit in
            guard let code = SelectionQRCode.image(for: "https://docs.example.com/roadmap"),
                  let content = QRCodeCard.content(code: code, payload: "https://docs.example.com/roadmap", theme: kit.theme, scale: kit.browser?.window?.backingScaleFactor ?? 2) else { return [] }
            let card = kit.keep(QRCodeCard(content: content, frame: NSRect(origin: .zero, size: content.size), page: nil, theme: kit.theme, recedes: false))
            card.ghost.place(NSRect(origin: .zero, size: content.size)); BrowserController.setQRCodeRadius(card.ghost, QRCodeCard.radius, along: nil)
            return [ComponentPose(view: card.ghost)]
        },
        Component("Tab switcher", "TabSwitcherView, TabPreviewCard") { kit in
            let view = TabSwitcherView(), tabs = [0, 2, 3].map { index -> BrowserTab in
                let tab = kit.tab(index); if index != 3 { tab.thumbnail = kit.picture(NSSize(width: 320, height: 200)) }; return tab
            }
            view.isHidden = false
            return [kit.card(view, room: NSSize(width: 820, height: 420)) {
                view.update(tabs: tabs, selected: tabs[0].id); view.place(in: NSRect(x: 0, y: 0, width: 820, height: 420))
            }]
        },
        Component("Split targets", "SplitDropPanel") { kit in
            [false, true].map { lit in
                let panel = SplitDropPanel(side: lit ? .right : .left), unit: CGFloat = 0.5
                panel.setLit(lit); panel.scale = .init(value: 1); panel.opacity = .init(value: 1)
                panel.size(unit: unit, contentsScale: kit.browser?.window?.backingScaleFactor ?? 2, dark: kit.theme.isDark)
                let size = NSSize(width: SplitDropPanel.restSize.width*unit, height: SplitDropPanel.restSize.height*unit)
                panel.center = SpringPoint(x: .init(value: size.width/2), y: .init(value: size.height/2)); panel.render()
                let host = FlippedView(); host.wantsLayer = true; host.layer?.masksToBounds = false; host.layer?.addSublayer(panel.layer)
                return kit.one(host, size.width, size.height, lit ? "Lit" : "Waiting")
            }
        },
        Component("Dragged tab", "SplitDragPreview") { kit in
            let tab = kit.tab(0); tab.thumbnail = kit.picture(NSSize(width: 400, height: 260))
            return [ComponentPose(view: SplitDragPreview(tab: tab, page: NSSize(width: 1200, height: 780), theme: kit.theme))]
        },
        Component("Annotation", "AnnotationCollapse") { kit in
            let view = AnnotationCollapse(number: 1, theme: kit.theme, snapshot: nil)
            // Its end: the surface as the number it shrinks into.
            return [kit.card(view, room: NSSize(width: 80, height: 60)) {
                view.start(from: NSRect(x: 20, y: 20, width: 21, height: 21), to: NSRect(x: 20, y: 20, width: 21, height: 21), arrived: {}, done: {})
            }]
        },
        Component("Split handle", "SplitHandle") { kit in [kit.one(SplitHandle(frame: .zero), 14, 60)] },
        Component("Tester’s label", "CardMotionLabel") { kit in
            let label = CardMotionLabel()
            label.show(position: 1, of: 6, motion: CardMotion.selected, delay: CardMotion.hoverDelay, theme: kit.theme)
            return [kit.one(label, label.fittingSize.width, label.fittingSize.height)]
        },
    ])

    // MARK: AI chat

    static let chat = ComponentSection(title: "AI chat", components: [
        Component("Question", "AIChatBubble") { kit in
            let bubble = AIChatBubble([.text("What changed in "), .mention(kit.page(0)), .text(" since Monday?")]); bubble.applyColors(kit.chat)
            let size = bubble.fit(maxWidth: 340)
            return [kit.one(bubble, size.width, size.height)]
        },
        Component("Attached page", "AIChatPageChip") { kit in
            let chip = AIChatPageChip(kit.page(0), removable: true); chip.applyColors(kit.chat)
            return [kit.one(chip, AIChatStyle.chipSize.width, AIChatStyle.chipSize.height)]
        },
        Component("Composer", "AIChatComposer") { kit in
            [false, true].map { filled in
                let composer = AIChatComposer(frame: .zero); composer.applyColors(kit.chat)
                if filled { composer.setAttachments([kit.page(2)]) }
                composer.settle()
                return kit.one(composer, 420, composer.targetHeight, filled ? "With a page" : "Empty")
            }
        },
        Component("Mention menu", "AIChatMentionMenu") { kit in
            let menu = AIChatMentionMenu(frame: .zero); menu.applyColors(kit.chat); menu.show([kit.page(0), kit.page(2), kit.page(3)])
            return [ComponentPose(view: menu)]
        },
        Component("Steps", "AIChatStepRow") { kit in
            [AIChatStep(text: "Searched the web for “Zermatt huts”", symbol: "magnifyingglass", state: .done),
             AIChatStep(text: "Reading trails.example.com", favicon: kit.icon(3), state: .running),
             AIChatStep(text: "Couldn’t open the page", symbol: "exclamationmark.triangle", state: .failed)].enumerated().map { index, step in
                let row = AIChatStepRow(id: "\(index)", step: step); row.applyColors(kit.chat)
                return kit.one(row, 280, AIChatStepRow.height)
            }
        },
        Component("Email draft", "AIChatEmailCard") { kit in
            let card = AIChatEmailCard(AIChatEmailDraft(to: "maya@example.com", subject: "Friday", body: "Hi Maya,\n\nSeven works. I’ve booked the table by the window."))
            card.applyColors(kit.chat)
            return [kit.one(card, 420, card.height(for: 420))]
        },
        Component("Event draft", "AIChatEventCard") { kit in
            let start = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: Date(timeIntervalSinceNow: 172_800)) ?? Date()
            let card = AIChatEventCard(AIChatEventDraft(title: "Dinner with Maya", start: start, end: start.addingTimeInterval(7200), location: "Dishoom, Covent Garden"), preferences: UserDefaults())
            card.applyColors(kit.chat)
            return [kit.one(card, 420, card.height(for: 420))]
        },
        Component("Chat panel", "AIChatView") { kit in
            let view = AIChatView(frame: .zero); view.applyColors(kit.chat); view.setCurrentPage(kit.page(0)); view.composer.settle()
            let ground = Surface(color: kit.chat.panel); ground.frame = NSRect(x: 0, y: 0, width: 420, height: 360)
            view.frame = ground.bounds; view.autoresizingMask = [.width, .height]; ground.addSubview(view)
            return [kit.one(ground, 420, 360)]
        },
    ])

    // MARK: Video

    static let media = ComponentSection(title: "Video", components: [
        Component("Video controls", "FloatingVideoOverlay", on: .video) { kit in
            let overlay = FloatingVideoOverlay(frame: .zero); overlay.progress.show(time: 84, duration: 312)
            overlay.setControlsVisible(true)
            return [kit.one(overlay, 360, 202)]
        },
        Component("Corner buttons", "FloatingVideoControl", on: .video) { kit in
            [kit.one(FloatingVideoControl(glyph: .cross, title: "Close"), 30, 30, "Close"), kit.one(FloatingVideoControl(glyph: .arrows, title: "Return to tab"), 30, 30, "Return")]
        },
        Component("Progress", "FloatingVideoProgressBar", on: .video) { kit in
            let bar = FloatingVideoProgressBar(frame: .zero); bar.show(time: 84, duration: 312)
            return [kit.one(bar, 260, 24)]
        },
    ])

    // MARK: Small parts

    static let small = ComponentSection(title: "Small parts", components: [
        Component("Countdown", "TabBadge", on: .sidebar) { kit in
            [false, true].map { selected in
                let badge = TabBadge(frame: .zero); badge.text = "in 17m"; badge.apply(kit.theme, selected: selected)
                return kit.one(badge, badge.fittingSize.width, badge.fittingSize.height, selected ? "Selected" : "Rest")
            }
        },
        Component("Open Peek’s icon", "PeekFaviconIndicator", on: .sidebar) { kit in
            let icon = PeekFaviconIndicator(frame: .zero); icon.update(image: kit.icon(3), theme: kit.theme)
            return [kit.one(icon, PeekFaviconIndicator.side, PeekFaviconIndicator.side)]
        },
        Component("Extension button", "SidebarExtensionButton") { kit in
            kit.button(28, 28) {
                let button = SidebarExtensionButton(extensionID: "sample", action: {}); button.allowsInteraction = true; button.hoverColor = kit.ink.hover
                button.show(icon: kit.icon(2), title: "Extension", shortcut: "⌥⇧1", badge: "3", badgeColor: NSColor(hex: 0xD93025), enabled: true)
                return button
            }
        },
        Component("Private badge", "PrivateBadge", on: .privateWindow) { kit in
            let badge = PrivateBadge(frame: .zero); return [kit.one(badge, badge.intrinsicContentSize.width, PrivateBadge.height)]
        },
        Component("Favicon", "FaviconView") { kit in
            let icon = FaviconView(frame: .zero), empty = FaviconView(frame: .zero)
            icon.show(kit.icon(0), theme: kit.theme); empty.showEmptyPlaceholder(theme: kit.theme)
            return [kit.one(icon, 16, 16, "Icon"), kit.one(empty, 16, 16, "None")]
        },
        Component("Waiting", "SpinnerView, DownloadProgressRing") { kit in
            let spinner = SpinnerView(frame: .zero); spinner.color = kit.theme.muted
            let ring = DownloadProgressRing(); ring.update(fraction: 0.4, paused: false)
            return [kit.one(spinner, 16, 16, "Spinner"), kit.one(ring, 28, 28, "Download")]
        },
        Component("Loading line", "SkeletonLine") { kit in [kit.one(SkeletonLine(frame: .zero), 180, 9)] },
    ])
}
