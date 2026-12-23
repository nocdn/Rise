// rise://onboarding in a real Rise window: every screen, forwards and back, in Light and Dark, with
// what each sets, an import from a made-up browser, and each feature tried for real. macOS is never
// asked anything: the default browser, the import's folder and the file chooser are stood in for.
// Where RISE_ONBOARDING_SHOTS names a folder, each screen is photographed there.
// Needs the network for the page Peek opens. Run:
// RISE_ONBOARDING_SHOTS=<folder> python3 scripts/test-chromium-live.py Tests/Live/ChromiumOnboardingChecks.swift
import AppKit
@testable import Rise
import RiseChromium
import RiseCore

@main @MainActor struct OnboardingMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+150) { print("FAIL onboarding checks timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!
        guard RCEngine.start(withCachePath: folder+"/chromium", keychain: false) else { exit(1) }
        let run = OnboardingRun(folder: URL(fileURLWithPath: folder))
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class OnboardingRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0, isDefault = false, askedMacOS = 0
    let shots = ProcessInfo.processInfo.environment["RISE_ONBOARDING_SHOTS"].map { URL(fileURLWithPath: $0) }
    init(folder: URL) { self.folder = folder }
    func check(_ value: Bool, _ name: String) { print(value ? "PASS" : "FAIL", name); if !value { failures += 1 } }
    func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    func waitUntil(_ seconds: Double, _ ready: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !ready(), Date() < deadline { await pause(0.05) }
        return ready()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await run(); print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1) }
    }
    func photograph(_ window: NSWindow, _ name: String) async {
        guard let shots else { return }
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", shots.appendingPathComponent(name+".png").path]
        try? capture.run()
        while capture.isRunning { await pause(0.02) }
    }
    /// Draws controls as in the window being used, which hidden windows aren't: a switch that's on is
    /// blue there and grey anywhere else.
    func drawAsActive() {
        let yes: @convention(block) (NSWindow) -> Bool = { _ in true }
        for name in ["_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus", "_hasActiveControls", "_hasKeyAppearance", "hasKeyAppearance", "hasMainAppearance", "_hasMainAppearance"] {
            for kind in [NSWindow.self, BrowserWindow.self] {
                if let method = class_getInstanceMethod(kind, Selector(name)) { class_replaceMethod(kind, Selector(name), imp_implementationWithBlock(yes), method_getTypeEncoding(method)) }
            }
        }
    }
    /// A click where a person's would land, through the window.
    func click(_ view: NSView, at point: NSPoint? = nil) async {
        guard let window = view.window else { return check(false, "\(view) is on screen to click") }
        let place = view.convert(point ?? NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: false); window.sendEvent(event(.leftMouseDown))
        await pause(0.4)
    }
    func find<V: NSView>(_ kind: V.Type, in view: NSView, _ matches: (V) -> Bool = { _ in true }) -> V? {
        if let view = view as? V, matches(view) { return view }
        for next in view.subviews { if let found = find(kind, in: next, matches) { return found } }
        return nil
    }
    func sql(_ statements: String, into file: URL) {
        let tool = Process(); tool.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3"); tool.arguments = [file.path, statements]
        try? tool.run(); tool.waitUntilExit()
    }
    /// A Library folder with one browser in it: two profiles of Chrome's.
    func makeLibrary() -> URL {
        let library = folder.appendingPathComponent("Library"), chrome = library.appendingPathComponent("Application Support/Google/Chrome")
        for (name, count) in [("Default", 214), ("Profile 1", 38)] {
            let profile = chrome.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
            let children = (0..<count).map { ["type": "url", "name": "Saved page \($0)", "url": "https://saved-\($0).example.com/\(name.count)"] }
            let bookmarks: [String: Any] = ["roots": ["bookmark_bar": ["type": "folder", "name": "Bar", "children": children]]]
            try? JSONSerialization.data(withJSONObject: bookmarks).write(to: profile.appendingPathComponent("Bookmarks"))
            sql("""
                CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, last_visit_time INTEGER, hidden INTEGER);
                WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM n WHERE i < 1499) INSERT INTO urls
                SELECT i+1, 'https://visited-'||i||'.example.com/', 'Visited '||i, 3, 1, (strftime('%s','now')+11644473600-i*600)*1000000, 0 FROM n;
                """, into: profile.appendingPathComponent("History"))
        }
        let state: [String: Any] = ["profile": ["last_used": "Default", "info_cache": ["Default": ["name": "Home"], "Profile 1": ["name": "Work"]]]]
        try? JSONSerialization.data(withJSONObject: state).write(to: chrome.appendingPathComponent("Local State"))
        return library
    }

    func run() async {
        let defaults = UserDefaults(suiteName: "Rise.Onboarding.\(UUID())")!
        let session = folder.appendingPathComponent("session.json")
        check(Onboarding.isDue(session: session, preferences: defaults), "A first launch opens onboarding")
        check(!Onboarding.isDue(session: session, preferences: defaults), "And no launch after it")
        let used = folder.appendingPathComponent("used"); try? FileManager.default.createDirectory(at: used, withIntermediateDirectories: true)
        try? Data("{}".utf8).write(to: used.appendingPathComponent("session.json"))
        check(!Onboarding.isDue(session: used.appendingPathComponent("session.json"), preferences: UserDefaults(suiteName: "Rise.Onboarding.\(UUID())")!), "Nor for anyone already using Rise")

        var system = OnboardingSystem()
        system.isDefaultBrowser = { [unowned self] in isDefault }
        system.makeDefaultBrowser = { [unowned self] done in askedMacOS += 1; isDefault = true; done() }
        system.reader = BrowserImport(library: makeLibrary())
        let names = ["com.google.Chrome", "company.thebrowser.Browser", "com.apple.Safari", "org.mozilla.firefox"]
        system.importSources = { names.compactMap { id in ImportSource.all.first { $0.id == id } }.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) != nil } }
        OnboardingSystem.shared = system

        let browser = BrowserController(sessionURL: session, preferences: defaults)
        let menus = AppDelegate(); menus.browser = browser; menus.buildMenu()
        drawAsActive()
        browser.showOnboarding()
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        let window = browser.window!
        window.setFrame(NSRect(x: 60, y: 60, width: 1240, height: 820), display: true)
        // Ordered in as the app is still launching, a hidden window may not count as on screen, and the
        // bar over a page nobody can see keeps its colour until they can.
        check(await waitUntil(5) { if !window.isVisible { window.orderFront(nil) }; return window.isVisible }, "The window is up")
        guard let page = browser.selectedTab?.page as? OnboardingPage else { return check(false, "It opens in a tab") }
        let view = page.onboarding
        check(browser.tabs.count == 1 && browser.selectedTab?.title == "Welcome to Rise", "It opens in a tab of the sidebar's")
        check(view.step == .welcome, "On its first screen")
        await pause(1.2)

        for theme in [RiseTheme.neutral, .dark] {
            let look = theme.isDark ? "dark" : "light"
            browser.chooseTheme(theme); await pause(0.4)
            check(view.theme == theme, "It follows \(look)")
            check(browser.navBar.color == theme.page.usingColorSpace(.sRGB), "And so does the bar over it (\(browser.navBar.color))")
            for (index, step) in OnboardingStep.allCases.enumerated() {
                view.show(step)
                check(view.step == step && view.screen.superview != nil, "\(step.rawValue) shows in \(look)")
                await pause(step == .sync ? 1 : 0.8)
                let frame = view.screen.frame
                check(frame.minX >= 0 && frame.width <= OnboardingView.width+0.5 && frame.height > 60, "\(step.rawValue) is laid out")
                await photograph(window, "\(look)-\(index+1)-\(step.rawValue)")
                if let features = view.screen as? FeaturesScreen {
                    // Each at its telling moment: the card up, the group open, the suggestions out.
                    for (feature, moment) in [(FeaturesScreen.Feature.peek, 3.6), (.groups, 2.0), (.address, 2.0)] {
                        features.pick(feature); await pause(moment)
                        check(features.demo != nil && features.feature == feature, "\(feature.name)'s demo plays")
                        await photograph(window, "\(look)-\(index+1)-features-\(feature.rawValue+1)")
                    }
                }
            }
        }

        // With the pointer: on, back, by the dots, and a look picked from its picture.
        view.show(.welcome); await pause(0.5)
        if let on = find(OnboardingButton.self, in: view, { $0.text == "Get Started" }) { await click(on) }
        check(view.step == .defaultBrowser, "Get Started goes on")
        if let back = find(OnboardingButton.self, in: view, { $0.text == "Back" }) { await click(back) }
        check(view.step == .welcome, "Back goes back")
        if let dots = find(OnboardingDots.self, in: view) { await click(dots, at: NSPoint(x: OnboardingDots.long+3*(OnboardingDots.gap+OnboardingDots.dot)+OnboardingDots.gap+3, y: dots.bounds.midY)) }
        check(view.step == .look, "A dot goes to its screen (\(view.step))")
        if let themes = find(OnboardingThemes.self, in: view) {
            await click(themes, at: NSPoint(x: themes.bounds.midX, y: 40)); check(browser.theme == .neutral && !browser.automaticTheme, "Light's picture picks Light")
            await click(themes, at: NSPoint(x: 40, y: 40)); check(browser.automaticTheme, "Automatic's picks Automatic")
            await click(themes, at: NSPoint(x: themes.bounds.maxX-40, y: 40)); check(browser.theme == .dark && !browser.automaticTheme, "And Dark's, Dark")
        }
        if let places = find(OnboardingSegments.self, in: view.screen) {
            await click(places, at: NSPoint(x: places.bounds.maxX-12, y: places.bounds.midY)); check(browser.bookmarkPlacement == .bar, "Bookmarks go to the bar")
            await click(places, at: NSPoint(x: 12, y: places.bounds.midY)); check(browser.bookmarkPlacement == .sidebar, "And back to the sidebar")
        }
        for on in [false, true] {
            if let ads = find(NSSwitch.self, in: view.screen, { $0.accessibilityLabel() == "Block ads and trackers" }) { ads.performClick(nil) }
            await pause(1.5)
            check(browser.adBlocker.enabled == on && view.step == .look, "Ads are \(on ? "blocked again" : "let through"), on the same screen")
        }

        // What each screen does.
        view.show(.defaultBrowser)
        (view.screen as? DefaultBrowserScreen)?.choose(); await pause(0.4)
        check(askedMacOS == 1 && (view.screen as? DefaultBrowserScreen)?.isDone == true, "The default browser is asked for once, and ticked off")
        await photograph(window, "dark-2-defaultBrowser-done")

        view.show(.bringIn); await pause(0.4)
        if let screen = view.screen as? BringInScreen, let chrome = ImportSource.all.first, let row = screen.row(chrome.id) {
            screen.bringIn(chrome)
            check(await waitUntil(8) { row.accessory is OnboardingButtons }, "A browser with two profiles asks which")
            await photograph(window, "dark-3-bringIn-profiles")
            (row.accessory as? OnboardingButtons)?.buttons.first?.runAction()
            check(browser.bookmarks.items.count == 214, "Its bookmarks come in (\(browser.bookmarks.items.count))")
            check(browser.browsingHistory.entries.count == 1500, "And its history (\(browser.browsingHistory.entries.count))")
            check(row.detail.stringValue == "Added 214 bookmarks and 1,500 pages of history", row.detail.stringValue)
            check(browser.browsingHistory.ranked(for: "visited-7").first != nil, "Typing finds a page from it")
            check(screen.note.contains("when you press ⌘⌥B"), "And it says where the bookmarks are: \(screen.note)")
            screen.bringIn(ImportSource.all[1])
            check(await waitUntil(5) { screen.row(ImportSource.all[1].id)?.detail.stringValue == "No bookmarks or history to bring in" }, "A browser with nothing says so")
            await pause(0.3); await photograph(window, "dark-3-bringIn-done")
            browser.chooseTheme(.neutral); await pause(0.4); await photograph(window, "light-3-bringIn-done"); browser.chooseTheme(.dark)
        } else { check(false, "The import screen lists Chrome") }

        view.show(.sync); await pause(0.4)
        if let sync = view.screen as? SyncScreen {
            check(sync.isOn, "Syncing starts on, as Rise has it")
            browser.setTabSync(false); view.refresh()
            check(!sync.isOn && sync.status == SharedTabsSync.Status.disabled.message, "Turned off, it says so")
            await photograph(window, "dark-4-sync-off"); browser.setTabSync(true)
        }
        view.show(.look); await pause(0.4)
        browser.setMinimalNewTab(false); view.refresh(); await pause(0.3)
        await photograph(window, "dark-5-look-row"); browser.setMinimalNewTab(true)

        view.show(.features); await pause(0.4)
        if let features = view.screen as? FeaturesScreen {
            features.pick(.groups); features.tryIt(); await pause(0.8)
            check(browser.tabGroups.count == 1 && browser.tabs.count == 3, "Make a Group makes one in the sidebar")
            check(browser.selectedTab?.page === page, "And stays on the page")
            await photograph(window, "dark-6-features-group-made")
            features.pick(.peek); features.tryIt()
            check(await waitUntil(15) { browser.peekTab?.isLoading == false && browser.peekTab?.title.contains("Lisbon") == true }, "Peek at a Page opens one over it")
            await pause(1); await photograph(window, "dark-6-features-peek-tried")
            browser.closePeek(animated: false); await pause(0.4)
            check(browser.selectedTab?.page === page && page.view.window != nil, "And closes back onto the page")
            features.pick(.address); features.tryIt(); await pause(0.4)
            check(browser.palette.isPresented, "Open It opens the address palette")
            browser.palette.dismiss?(); await pause(0.4)
        }

        // Left part way and opened again, it's where it was.
        browser.saveNow(); await pause(0.6)
        if let saved = SessionStorage.read(from: session) {
            let tab = BrowserTab(saved: saved.tabs.first { $0.url == RisePages.onboarding.absoluteString } ?? SavedTab(url: "", title: ""))
            tab.load(RisePages.onboarding)
            check(tab.page is OnboardingPage && browser.onboardingStep == .features, "Opened again, it's the same page on the same screen")
        } else { check(false, "The session has its tab") }

        // A small window scrolls what it hasn't room for.
        window.setFrame(NSRect(x: 60, y: 60, width: 760, height: 520), display: true); view.show(.look); await pause(0.7)
        check(view.screen.frame.minX >= 0 && view.screen.frame.maxX <= view.bounds.width, "It fits a small window's width")
        await photograph(window, "small-look"); view.show(.features); await pause(0.7); await photograph(window, "small-features")
        window.setFrame(NSRect(x: 60, y: 60, width: 1240, height: 820), display: true)

        view.show(.ready); await pause(0.4)
        view.goOn(); await pause(0.6)
        check(!browser.tabs.contains { $0.page is OnboardingPage }, "Start Browsing closes it")
        check(browser.onboardingStep == nil, "And forgets where it was")
        browser.showOnboarding(); await pause(0.3)
        check((browser.selectedTab?.page as? OnboardingPage)?.onboarding.step == .welcome, "Help brings it back, from the start")
        window.close()
    }
}
