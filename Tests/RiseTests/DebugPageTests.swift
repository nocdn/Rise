import AppKit
import XCTest
@testable import Rise

/// `rise://debug`: every permission's card, to ask for, answer and reset.
@MainActor final class DebugPageTests: XCTestCase {
    private var browser: BrowserController!, defaults: UserDefaults!
    private let suite = "Rise.DebugPageTests.\(UUID())"
    override func setUp() async throws {
        _ = NSApplication.shared
        defaults = UserDefaults(suiteName: suite)
        browser = BrowserController(sessionURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), restore: false, preferences: defaults)
        browser.sitePermissions.tellChrome = { _, _, _ in }
        browser.permissionCoordinator.requestNotificationAuthorization = { $0(true) }
        browser.window?.setFrameAutosaveName(""); browser.window?.setContentSize(NSSize(width: 1100, height: 760)); browser.showWindow(nil)
        browser.showDebug(); browser.update(); browser.root.layoutSubtreeIfNeeded()
    }
    override func tearDown() async throws {
        browser.permissionCoordinator.cancel(); browser.saveWork?.cancel(); browser.window?.orderOut(nil); defaults.removePersistentDomain(forName: suite); browser = nil
    }
    private var coordinator: PermissionCoordinator { browser.permissionCoordinator }
    private var permissions: SitePermissions { browser.sitePermissions }
    private func wait(_ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(3)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return done()
    }
    private func page() throws -> DebugView { try XCTUnwrap(browser.selectedTab?.page as? DebugPage).debug }
    private func opens(_ tile: DebugTile) -> Bool {
        wait { coordinator.isShowingPrompt && coordinator.panel.question?.capabilities == tile.capabilities && CACurrentMediaTime()-coordinator.panel.presentedAt > PermissionCard.deafFor }
    }

    func testEveryPermissionHasATileThatAsksAndForgets() throws {
        let page = try page(), origin = RisePages.debugOrigin
        XCTAssertEqual(browser.selectedTab?.url, RisePages.debug)
        XCTAssertEqual(Set(page.tiles.flatMap(\.capabilities)), Set(SiteCapability.allCases), "A new permission needs a tile of its own")
        for tile in page.tiles { XCTAssertFalse(tile.frame.isEmpty); XCTAssertEqual(tile.state.stringValue, "Not answered"); XCTAssertTrue(tile.resetButton.isHidden) }
        let camera = page.tiles[1], network = page.tiles[7]
        camera.askButton.performClick(nil)
        XCTAssertTrue(opens(camera)); XCTAssertEqual(coordinator.panel.question?.host, "debug.rise")
        XCTAssertFalse(browser.selectedBar.permissionButton.isHidden, "With its icon in the page's bar")
        coordinator.panel.allowButton.performClick(nil)
        XCTAssertEqual(camera.state.stringValue, "Allowed"); XCTAssertEqual(permissions.permission(.camera, origin: origin), .allow)
        XCTAssertTrue(browser.makeSiteControlsMenu().items.contains { $0.title == "Camera" }, "As a site's, in the site controls")
        // Asked again, it's forgotten first, so the card always comes.
        XCTAssertFalse(camera.resetButton.isHidden); camera.askButton.performClick(nil)
        XCTAssertTrue(opens(camera)); coordinator.panel.denyButton.performClick(nil)
        XCTAssertEqual(camera.state.stringValue, "Not allowed, for now"); XCTAssertEqual(permissions.permission(.camera, origin: origin), .ask)
        // Another asked for while a card's open takes its place.
        network.askButton.performClick(nil); page.tiles[8].askButton.performClick(nil); XCTAssertTrue(opens(page.tiles[8]))
        network.askButton.performClick(nil); XCTAssertTrue(opens(network)); XCTAssertEqual(page.tiles[8].state.stringValue, "Not answered")
        coordinator.panel.denyButton.performClick(nil); XCTAssertEqual(network.state.stringValue, "Blocked")
        network.resetButton.performClick(nil)
        XCTAssertEqual(network.state.stringValue, "Not answered"); XCTAssertFalse(permissions.hasDecision(.localNetwork, origin: origin)); XCTAssertEqual(camera.state.stringValue, "Not allowed, for now", "Only its own")
        // Changed from elsewhere, the page follows.
        browser.setSitePermission(.allow, for: .clipboard, origin: origin); XCTAssertEqual(page.tiles[6].state.stringValue, "Allowed")
        page.resetAll.performClick(nil)
        XCTAssertTrue(page.tiles.allSatisfy { $0.state.stringValue == "Not answered" && $0.resetButton.isHidden })
    }
    func testAllowThisTimeLastsWhileThePageIsOpen() throws {
        let page = try page(), camera = page.tiles[1], origin = RisePages.debugOrigin
        camera.askButton.performClick(nil); XCTAssertTrue(opens(camera)); coordinator.resolve(.allowThisTime)
        XCTAssertEqual(camera.state.stringValue, "Allowed this time")
        browser.update(); XCTAssertTrue(permissions.isThisTime(.camera, origin: origin))
        camera.resetButton.performClick(nil); XCTAssertEqual(camera.state.stringValue, "Not answered")
        camera.askButton.performClick(nil); XCTAssertTrue(opens(camera)); coordinator.resolve(.allowThisTime)
        browser.closeTab(try XCTUnwrap(browser.selectedTab).id); browser.update()
        XCTAssertFalse(permissions.isThisTime(.camera, origin: origin))
    }
    func testEverythingIsAskedForOneCardAfterAnother() throws {
        let page = try page()
        page.askAll.performClick(nil); XCTAssertEqual(page.askAll.text, "Stop")
        for tile in page.tiles { XCTAssertTrue(opens(tile), tile.capabilities.map(\.title).joined()); coordinator.panel.allowButton.performClick(nil) }
        XCTAssertTrue(wait { page.waiting == nil }); XCTAssertEqual(page.askAll.text, "Ask for Everything")
        XCTAssertTrue(page.tiles.allSatisfy { $0.state.stringValue == "Allowed" })
        // Stopped, the card open goes and no other comes.
        page.askAll.performClick(nil); XCTAssertTrue(opens(page.tiles[0])); page.askAll.performClick(nil)
        XCTAssertTrue(wait { !coordinator.panel.isPresented && !coordinator.panel.isLeaving }); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(coordinator.isShowingPrompt); XCTAssertNil(page.waiting)
    }
    func testPictures() throws {
        guard let folder = ProcessInfo.processInfo.environment["SHEET_OUT"] else { throw XCTSkip("SHEET_OUT=<folder> photographs it") }
        let page = try page(), window = try XCTUnwrap(browser.window)
        permissions.set(.allow, for: .clipboard, origin: RisePages.debugOrigin); permissions.set(.block, for: .localNetwork, origin: RisePages.debugOrigin)
        for theme in [RiseTheme.neutral, .dark] {
            browser.chooseTheme(theme); page.tiles[5].askButton.performClick(nil); XCTAssertTrue(opens(page.tiles[5])); RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            let image = try XCTUnwrap(CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]))
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(theme.isDark ? "debug-dark.png" : "debug-light.png"))
        }
    }
}
