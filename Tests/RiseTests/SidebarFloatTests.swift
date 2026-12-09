import XCTest
import AppKit
@testable import Rise

@MainActor final class SidebarFloatTests: XCTestCase {
    private func collapsedBrowser() -> BrowserController {
        let browser = BrowserController(sessionURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), restore: false)
        browser.toggleSidebar()
        XCTAssertFalse(browser.sidebarVisible)
        XCTAssertTrue(browser.sidebar.isHidden)
        return browser
    }
    private func sidebarIsOverPage(_ browser: BrowserController) -> Bool {
        let views = browser.root.subviews
        return views.firstIndex(of: browser.sidebar)! > views.firstIndex(of: browser.pageShadow)!
    }

    private func titlebarControls(_ browser: BrowserController) -> [NSRect] {
        let close = browser.window!.standardWindowButton(.closeButton)!
        return [close.convert(close.bounds, to: nil)]
    }

    func testTheEdgeSlidesTheSidebarOutOverThePageWithoutMovingIt() {
        let docked = titlebarControls(BrowserController(sessionURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), restore: false))
        let browser = collapsedBrowser()
        let page = browser.pageShadow.frame
        let toggle = browser.toolbarButtons[0]
        XCTAssertTrue(toggle.superview === browser.navBar)
        XCTAssertFalse(browser.sidebarFloat.edge.isHidden, "A collapsed sidebar watches the window's edge")

        browser.revealFloatingSidebar()
        XCTAssertTrue(browser.isSidebarFloating)
        XCTAssertFalse(browser.sidebar.isHidden)
        XCTAssertTrue(browser.sidebarFloat.edge.isHidden)
        XCTAssertEqual(browser.pageShadow.frame, page, "The page stays put under a floating sidebar")
        let inset = SidebarFloatAppearance.inset
        XCTAssertEqual(browser.sidebar.frame, NSRect(x: inset, y: inset, width: SidebarWidth.ideal, height: browser.root.bounds.height-2*inset))
        XCTAssertEqual(browser.sidebar.cornerRadius, SidebarFloatAppearance.radius)
        XCTAssertTrue(sidebarIsOverPage(browser), "A floating sidebar takes the clicks over the page")
        XCTAssertTrue(browser.grip.isHidden)
        let plus = browser.sidebar.titlebarNewTab
        XCTAssertTrue(toggle.superview === plus.superview, "The page-bar toggle moves into the native titlebar")
        XCTAssertEqual(toggle.frame.maxX, plus.frame.minX-2)
        XCTAssertEqual(toggle.frame.midY, plus.frame.midY)
        // Window coordinates run upward, so the sidebar's drop by the inset is a negative y.
        XCTAssertEqual(titlebarControls(browser), docked.map { $0.offsetBy(dx: inset, dy: -inset) },
                       "The traffic lights ride with the sidebar")
        XCTAssertTrue(browser.window!.standardWindowButton(.closeButton)!.isEnabled)

        browser.tuckFloatingSidebar()
        XCTAssertFalse(browser.isSidebarFloating)
        XCTAssertTrue(browser.sidebar.isHidden)
        XCTAssertFalse(browser.sidebarFloat.edge.isHidden)
        XCTAssertEqual(browser.pageShadow.frame, page)
        XCTAssertTrue(toggle.superview === browser.navBar, "The same toggle goes back beside the Back button")
        browser.window?.close()
    }

    func testTogglingAFloatingSidebarDocksIt() {
        let browser = collapsedBrowser()
        browser.revealFloatingSidebar()
        let toggle = browser.toolbarButtons[0]
        let point = toggle.convert(NSPoint(x: toggle.bounds.midX, y: toggle.bounds.midY), to: nil)
        let frameView = browser.window?.contentView?.superview
        XCTAssertTrue(frameView?.hitTest(point) === toggle, "The native titlebar delivers clicks to the floating toggle")
        toggle.performClick(nil)
        XCTAssertTrue(browser.sidebarVisible)
        XCTAssertTrue(toggle.superview === browser.navBar)
        XCTAssertFalse(browser.isSidebarFloating)
        XCTAssertEqual(browser.sidebar.frame, NSRect(x: 0, y: 0, width: browser.sidebarWidth, height: browser.root.bounds.height))
        XCTAssertEqual(browser.sidebar.cornerRadius, 0)
        XCTAssertEqual(browser.sidebar.layer?.shadowOpacity, 0)
        XCTAssertEqual(browser.pageShadow.frame.minX, browser.sidebarWidth, "The page makes room beside the docked sidebar")
        XCTAssertFalse(sidebarIsOverPage(browser))
        XCTAssertFalse(browser.grip.isHidden)
        XCTAssertEqual(titlebarControls(browser), titlebarControls(BrowserController(sessionURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), restore: false)),
                       "Docked, the titlebar controls are back in AppKit's own places")

        browser.toggleSidebar()
        XCTAssertTrue(browser.sidebar.isHidden, "Collapsing in a hidden window lands at once")
        XCTAssertFalse(browser.sidebarFloat.isVisible)
        XCTAssertEqual(browser.pageShadow.frame.minX, PageAppearance.inset)
        browser.window?.close()
    }

    func testTheSidebarCarriesTheToggleAcrossThePageAsItSlidesOut() async throws {
        try XCTSkipIf(CGDisplayIsAsleep(CGMainDisplayID()) != 0 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                      "A visible display and motion are needed to sample the slide")
        let browser = collapsedBrowser()
        defer { browser.window?.close() }
        browser.showWindow(nil)
        // A palette holds the sidebar out independently of the physical pointer during the test.
        browser.newTab()
        let button = browser.toolbarButtons[0]
        func centre() -> CGFloat { browser.root.convert(button.bounds, from: button).midX }
        let start = centre()
        browser.revealFloatingSidebar()
        var positions: [CGFloat] = []
        let deadline = ContinuousClock.now + .seconds(1)
        while button.superview !== browser.toolbarHost && ContinuousClock.now < deadline {
            if button.superview === browser.root { positions.append(centre()) }
            try await Task.sleep(for: .milliseconds(4))
        }
        XCTAssertTrue(button.superview === browser.toolbarHost)
        let end = centre()
        XCTAssertTrue(positions.contains { $0 > start+1 && $0 < end-1 }, "The same button passes between its two resting slots")
    }

    func testItFloatsAtTheIdealWidthAndDocksAtItsOwn() {
        let browser = collapsedBrowser()
        browser.sidebarWidth = 320
        browser.revealFloatingSidebar()
        XCTAssertEqual(browser.sidebar.frame.width, SidebarWidth.ideal, "Floating, it's the width resizing snaps to")
        browser.toggleSidebar()
        XCTAssertEqual(browser.sidebar.frame.width, 320, "Docked, it's the width it was given")
        XCTAssertEqual(browser.pageShadow.frame.minX, 320)
        browser.window?.close()
    }

    func testTheEdgeDoesNothingWhileTheSidebarIsDocked() {
        let browser = BrowserController(sessionURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), restore: false)
        var clicks = 0
        browser.sidebarFloat.revealClick = { clicks += 1 }
        XCTAssertTrue(browser.sidebarFloat.edge.isHidden)
        browser.sidebarEdgeTouched(isKey: true)
        browser.revealFloatingSidebar()
        XCTAssertFalse(browser.isSidebarFloating)
        XCTAssertEqual(clicks, 0)
        XCTAssertEqual(browser.sidebar.frame.minX, 0)
        browser.window?.close()
    }

    func testTouchingTheLeftEdgeGivesHapticFeedbackWhenOpening() {
        let browser = collapsedBrowser()
        defer { browser.window?.close() }
        var clicks = 0
        var floatingAtClick = false
        browser.sidebarFloat.revealClick = {
            clicks += 1
            floatingAtClick = browser.isSidebarFloating
        }

        // Inactive window or open palette ignores the edge without a tap.
        browser.sidebarEdgeTouched(isKey: false)
        XCTAssertFalse(browser.isSidebarFloating)
        XCTAssertEqual(clicks, 0)

        browser.newTab()
        browser.sidebarEdgeTouched(isKey: true)
        XCTAssertFalse(browser.isSidebarFloating)
        XCTAssertEqual(clicks, 0)
        browser.hidePalette()

        // Entering the edge opens the sidebar and taps once as it starts opening.
        browser.sidebarEdgeTouched(isKey: true)
        XCTAssertTrue(browser.isSidebarFloating)
        XCTAssertTrue(floatingAtClick)
        XCTAssertEqual(clicks, 1)

        // Repeated edge events while already out do not tap again.
        browser.sidebarEdgeTouched(isKey: true)
        XCTAssertEqual(clicks, 1)

        // Tucking doesn't tap; returning to the edge after it tucks taps again.
        browser.tuckFloatingSidebar()
        XCTAssertEqual(clicks, 1)
        browser.sidebarEdgeTouched(isKey: true)
        XCTAssertEqual(clicks, 2)

        // Non-edge reveals (e.g. shortcuts) do not fire the edge haptic.
        browser.tuckFloatingSidebar()
        browser.revealFloatingSidebar()
        XCTAssertTrue(browser.isSidebarFloating)
        XCTAssertEqual(clicks, 2)
    }
}
