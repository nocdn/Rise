import AppKit
import XCTest
import RiseCore
@testable import Rise

@MainActor final class OnboardingTests: XCTestCase {
    private var folder: URL!, preferences: UserDefaults!, browser: BrowserController!
    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        preferences = UserDefaults(suiteName: "Rise.OnboardingTests.\(UUID())")!
        var system = OnboardingSystem(); system.isDefaultBrowser = { false }; system.makeDefaultBrowser = { $0() }; system.importSources = { [] }
        OnboardingSystem.shared = system
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: preferences)
    }
    override func tearDown() async throws {
        browser.saveWork?.cancel(); browser.suggestionFavicons.cancel(); browser.window?.close(); browser = nil
        OnboardingSystem.shared = OnboardingSystem(); try? FileManager.default.removeItem(at: folder)
    }
    private var view: OnboardingView { (browser.selectedTab!.page as! OnboardingPage).onboarding }

    func testOnlyANewRiseOpensIt() throws {
        let session = folder.appendingPathComponent("New/session.json")
        XCTAssertTrue(Onboarding.isDue(session: session, preferences: preferences))
        XCTAssertFalse(Onboarding.isDue(session: session, preferences: preferences), "Once")
        for left in ["session.json", "history.json"] {
            let used = folder.appendingPathComponent("Used \(left)"), fresh = UserDefaults(suiteName: "Rise.OnboardingTests.\(UUID())")!
            try FileManager.default.createDirectory(at: used, withIntermediateDirectories: true); try Data().write(to: used.appendingPathComponent(left))
            XCTAssertFalse(Onboarding.isDue(session: used.appendingPathComponent("session.json"), preferences: fresh), "Rise has been used here")
            try FileManager.default.removeItem(at: used)
            XCTAssertFalse(Onboarding.isDue(session: used.appendingPathComponent("session.json"), preferences: fresh), "And stays so, should its files go")
        }
    }

    func testRisesOwnPagesAreKeptApart() throws {
        browser.showComponents(); browser.showOnboarding()
        XCTAssertEqual(browser.tabs.count, 2, "Neither stands in for the other")
        let tab = try XCTUnwrap(browser.selectedTab)
        XCTAssertTrue(tab.page is OnboardingPage); XCTAssertEqual(tab.title, "Welcome to Rise"); XCTAssertTrue(tab.favicon === RisePages.icon)
        XCTAssertTrue(BrowserTab(saved: SavedTab(url: "rise://onboarding", title: "")).favicon === RisePages.icon, "Before it's opened again too")
        browser.showOnboarding(); XCTAssertEqual(browser.tabs.count, 2)
        tab.load(RisePages.components); XCTAssertTrue(tab.page is ComponentsPage)
        tab.load(RisePages.onboarding); XCTAssertTrue(tab.page is OnboardingPage)
        tab.load(URL(string: "about:blank")!); XCTAssertFalse(tab.page is NativePage); tab.changed(); XCTAssertNil(tab.favicon)
        XCTAssertFalse(try XCTUnwrap(browser.sharedTabs(from: [SavedTab(url: "rise://onboarding", title: "")]).isEmpty ? false : true), "It isn't sent to other devices")
    }

    func testItGoesThroughItsScreensAndOut() {
        browser.showOnboarding()
        XCTAssertEqual(view.step, .welcome)
        for step in OnboardingStep.allCases.dropFirst() { view.goOn(); XCTAssertEqual(view.step, step); XCTAssertEqual(browser.onboardingStep, step) }
        view.goBack(); XCTAssertEqual(view.step, .features)
        view.goOn(); view.goOn()
        XCTAssertFalse(browser.tabs.contains { $0.page is OnboardingPage }); XCTAssertNil(browser.onboardingStep)
    }

    func testItOpensWhereItWasLeft() {
        browser.onboardingStep = .sync; browser.showOnboarding()
        XCTAssertEqual(view.step, .sync)
        (browser.selectedTab!.page as! OnboardingPage).reload(); XCTAssertEqual(view.step, .sync, "Reloaded, it keeps its place")
    }

    func testEveryScreenFitsWhatItSaysInBothThemes() throws {
        browser.showOnboarding()
        for theme in [RiseTheme.neutral, .dark] {
            browser.chooseTheme(theme); XCTAssertEqual(view.theme, theme)
            for width in [CGFloat(440), 1100] {
                view.frame.size = NSSize(width: width, height: 700)
                for step in OnboardingStep.allCases {
                    view.show(step, animated: false); view.needsLayout = true; view.layoutSubtreeIfNeeded()
                    let screen = try XCTUnwrap(view.screen)
                    XCTAssertGreaterThanOrEqual(screen.frame.minX, 0); XCTAssertLessThanOrEqual(screen.frame.maxX, width)
                    let pieces = screen.subviews.filter { !$0.isHidden && $0.frame.height > 0 }.sorted { $0.frame.minY < $1.frame.minY }
                    for (above, below) in zip(pieces, pieces.dropFirst()) {
                        XCTAssertGreaterThanOrEqual(below.frame.minY, above.frame.maxY-0.5, "\(step) at \(width): nothing overlaps")
                    }
                    for piece in pieces { XCTAssertGreaterThanOrEqual(piece.frame.minX, -0.5, "\(step)"); XCTAssertLessThanOrEqual(piece.frame.maxX, screen.bounds.width+0.5, "\(step)") }
                }
            }
        }
    }

    func testSwitchesSetWhatSettingsWould() {
        XCTAssertTrue(browser.isTabSyncOn)
        browser.setTabSync(false); XCTAssertFalse(browser.isTabSyncOn); XCTAssertEqual(browser.tabSyncStatus, .disabled)
        XCTAssertEqual(preferences.object(forKey: SharedTabsSync.preferenceKey) as? Bool, false)
        browser.showOnboarding()
        browser.addPracticeGroup(); browser.addPracticeGroup()
        XCTAssertEqual(browser.tabGroups.count, 1); XCTAssertEqual(browser.tabGroups.first?.tabIDs.count, 2)
        XCTAssertTrue(browser.selectedTab?.page is OnboardingPage)
    }

    /// macOS keeps Chrome's folder and Safari's to themselves: it's asked for once, and brought in after.
    func testAFolderMacOSKeepsPrivateIsAskedFor() async throws {
        let library = folder.appendingPathComponent("Library"), chrome = ImportSource.all[0], place = chrome.place(in: library)
        try FileManager.default.createDirectory(at: place.appendingPathComponent("Default"), withIntermediateDirectories: true)
        let bookmarks: [String: Any] = ["roots": ["bookmark_bar": ["type": "folder", "children": [["type": "url", "name": "One", "url": "https://one.example.com/"]]]]]
        try JSONSerialization.data(withJSONObject: bookmarks).write(to: place.appendingPathComponent("Default/Bookmarks"))
        func lock(_ locked: Bool) { try? FileManager.default.setAttributes([.posixPermissions: locked ? 0 : 0o700], ofItemAtPath: place.path) }
        lock(true); defer { lock(false) }
        var asked = 0, answer: (says: Bool, opens: Bool) = (false, false)
        var system = OnboardingSystem(); system.isDefaultBrowser = { false }; system.importSources = { [chrome] }; system.reader = BrowserImport(library: library)
        system.allowFolder = { source, done in XCTAssertEqual(source, chrome); asked += 1; if answer.opens { lock(false) }; done(answer.says) }
        let before = OnboardingSystem.shared; OnboardingSystem.shared = system; defer { OnboardingSystem.shared = before }
        browser.showOnboarding()
        let view = try XCTUnwrap(browser.selectedTab?.page as? OnboardingPage).onboarding
        view.show(.bringIn)
        let screen = try XCTUnwrap(view.screen as? BringInScreen), row = try XCTUnwrap(screen.row(chrome.id))
        func press(_ text: String) async throws -> String {
            let buttons = (row.accessory as? OnboardingButtons)?.buttons ?? [row.accessory as? OnboardingButton].compactMap { $0 }
            try XCTUnwrap(buttons.first { $0.text == text }, "\(text) is there").runAction()
            for _ in 0..<200 where !(row.accessory is OnboardingButton || row.accessory is OnboardingButtons || row.accessory is OnboardingTick) { try await Task.sleep(for: .milliseconds(10)) }
            return row.detail.stringValue
        }
        var said = try await press("Import")
        XCTAssertEqual(said, "Rise can’t read Google Chrome’s folder until you allow it"); XCTAssertEqual(asked, 1)
        answer = (true, false); said = try await press("Try Again")
        XCTAssertEqual(asked, 2, "It isn't asked for over and over"); XCTAssertTrue(said.contains("Full Disk Access"), said)
        answer = (true, true); said = try await press("Try Again")
        XCTAssertEqual(said, "Added 1 bookmark"); XCTAssertEqual(browser.bookmarks.items.map(\.title), ["One"])
        XCTAssertTrue(screen.note.hasPrefix("Your bookmarks take the place of your tabs when you "), "It says where they are: \(screen.note)")
        // More profiles than there's room for a button each.
        let many = (1...5).map { ImportedProfile(name: "Person \($0)", source: "x/\($0)", bookmarks: [.init(url: URL(string: "https://\($0).example.com/")!, title: "P\($0)", icon: nil)]) }
        let menu = screen.profileMenu(many, of: chrome)
        XCTAssertEqual(menu.items.map(\.title), many.map(\.name)); menu.performActionForItem(at: 3)
        XCTAssertEqual(browser.bookmarks.items.last?.title, "P4")
    }

    func testWhatAnImportSays() {
        XCTAssertEqual(BringInScreen.summary(.init(bookmarks: 1, pages: 0)), "Added 1 bookmark")
        XCTAssertEqual(BringInScreen.summary(.init(bookmarks: 2, pages: 1)), "Added 2 bookmarks and 1 page of history")
        XCTAssertEqual(BringInScreen.summary(.init()), "Nothing new to add")
    }

    func testAShortcutIsAKeyEach() {
        XCTAssertEqual(OnboardingKeys.split("⇧⌘A"), ["⇧", "⌘", "A"]); XCTAssertEqual(OnboardingKeys.split("⌃Tab"), ["⌃", "Tab"])
    }
}
