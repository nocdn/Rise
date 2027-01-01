import XCTest
import UIKit
@testable import RiseiOS

/// New Page's panel keeps its height while a keyboard comes up in steps, as another maker's does.
@MainActor final class SearchKeyboardTests: XCTestCase {
    private static let suite = "Rise.SearchKeyboard.Tests"
    private var savedPreferences: UserDefaults!

    override func setUp() async throws {
        savedPreferences = SearchKeyboard.preferences
        SearchKeyboard.preferences = UserDefaults(suiteName: Self.suite)!
        SearchKeyboard.preferences.removePersistentDomain(forName: Self.suite)
    }
    override func tearDown() async throws {
        SearchKeyboard.preferences.removePersistentDomain(forName: Self.suite)
        SearchKeyboard.preferences = savedPreferences
    }

    private func settled(at height: CGFloat, width: CGFloat = 393) -> SearchKeyboard {
        var keyboard = SearchKeyboard()
        keyboard.begin(width: width)
        XCTAssertTrue(keyboard.change(to: height))
        keyboard.settle(at: height)
        return keyboard
    }

    func testTheFirstKeyboardIsFollowedOnceItIsAWholeOne() {
        var keyboard = SearchKeyboard()
        keyboard.begin(width: 393)
        XCTAssertEqual(keyboard.height, 0, "Nothing to go by yet")
        XCTAssertFalse(keyboard.change(to: 75))
        XCTAssertEqual(keyboard.height, 0, "A sliver of a keyboard isn't one")
        XCTAssertTrue(keyboard.change(to: 300))
        XCTAssertEqual(keyboard.height, 300)
        XCTAssertTrue(keyboard.change(to: 336))
        XCTAssertEqual(keyboard.height, 336)
        XCTAssertEqual(SearchKeyboard.usualHeight(forWidth: 393), 0, "Kept only once it has settled")
        keyboard.settle(at: 336)
        XCTAssertEqual(SearchKeyboard.usualHeight(forWidth: 393), 336)
    }

    func testTheUsualHeightHoldsWhateverTheKeyboardDoesOnItsWayUp() {
        _ = settled(at: 301)
        var keyboard = SearchKeyboard()
        keyboard.begin(width: 393)
        XCTAssertEqual(keyboard.height, 301, "The height from last time, before there's a keyboard")
        for step: CGFloat in [0, 34, 75, 216, 325, 301] {
            _ = keyboard.change(to: step)
            XCTAssertEqual(keyboard.height, 301, "Held at \(step)")
            XCTAssertTrue(keyboard.isHolding)
        }
        keyboard.settle(at: 301)
        XCTAssertFalse(keyboard.isHolding)
    }

    func testASettledKeyboardIsFollowedAndAnotherHeightIsKept() {
        var keyboard = settled(at: 336)
        XCTAssertTrue(keyboard.change(to: 291))
        XCTAssertEqual(keyboard.height, 291, "Nothing is held once the keyboard is up")
        keyboard.settle(at: 291)
        keyboard.begin(width: 393)
        XCTAssertEqual(keyboard.height, 291)
        // Switching to another maker's puts one keyboard away and brings the next up in steps.
        XCTAssertFalse(keyboard.change(to: 75))
        XCTAssertTrue(keyboard.change(to: 216))
        XCTAssertEqual(keyboard.height, 291)
    }

    func testEachWayRoundHasItsOwnKeyboard() {
        _ = settled(at: 336, width: 393)
        _ = settled(at: 200, width: 852)
        var keyboard = SearchKeyboard()
        keyboard.begin(width: 852)
        XCTAssertEqual(keyboard.height, 200)
        keyboard.begin(width: 393)
        XCTAssertEqual(keyboard.height, 336)
        keyboard.begin(width: 430)
        XCTAssertEqual(keyboard.height, 0)
    }

    private func host() throws -> (BrowserViewController, UIWindow) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let browser = InteractionAudit.makeBrowser()
        window.rootViewController = browser
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return (browser, window)
    }

    private func post(_ height: CGFloat, in window: UIWindow) {
        let frame = CGRect(x: 0, y: window.bounds.height-height, width: window.bounds.width, height: height)
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [
            UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: window.convert(frame, to: window.screen.coordinateSpace)),
            UIResponder.keyboardAnimationDurationUserInfoKey: 0.25])
    }

    /// Opens New Page under a keyboard that shows a sliver of itself, waits, and comes up, watching
    /// where the panel's top is drawn.
    func testThePanelNeverDropsUnderASlowKeyboard() async throws {
        let (browser, window) = try host()
        defer { window.isHidden = true }
        let usual: CGFloat = 336, full = usual+BottomBar.searchTop+SearchPanel.height
        var known = SearchKeyboard()
        known.begin(width: browser.view.bounds.width)
        known.settle(at: usual)
        for open in [{ browser.openPanel() }, { browser.openPanel(.menu); browser.editAddress() }] {
            open()
            post(75, in: window)
            XCTAssertEqual(browser.bottomBar.bounds.height, full, accuracy: 1, "As tall as with the whole keyboard")
            var highest: CGFloat = 0, drop: CGFloat = 0
            func watch(for seconds: TimeInterval) async throws {
                let until = CACurrentMediaTime()+seconds
                while CACurrentMediaTime() < until {
                    let shown = browser.bottomBar.layer.presentation()?.bounds.height ?? browser.bottomBar.bounds.height
                    highest = max(highest, shown); drop = max(drop, highest-shown)
                    try await Task.sleep(for: .milliseconds(8))
                }
            }
            try await watch(for: 0.4)
            post(216, in: window)
            try await watch(for: 0.2)
            post(usual, in: window)
            try await watch(for: 0.5)
            XCTAssertEqual(browser.bottomBar.bounds.height, full, accuracy: 1)
            // The opening spring's own small overshoot, which it settles back from, is all there is.
            XCTAssertLessThan(drop, full*0.03, "The panel dropped and rose again")
            browser.closePanel()
            try await Task.sleep(for: .milliseconds(700))
        }
    }

    /// A keyboard of another height is taken up once it has stopped moving, and is the usual one
    /// from then on. Without a keyboard of its own, the window hears only of the one made up here.
    func testThePanelSettlesOnADifferentKeyboard() async throws {
        let (browser, window) = try host()
        defer { window.isHidden = true }
        let width = browser.view.bounds.width, above = BottomBar.searchTop+SearchPanel.height
        var known = SearchKeyboard()
        known.begin(width: width)
        known.settle(at: 336)
        browser.openPanel()
        try await Task.sleep(for: .milliseconds(600))
        post(280, in: window)
        XCTAssertEqual(browser.bottomBar.bounds.height, 336+above, accuracy: 1)
        try await Task.sleep(for: .seconds(SearchKeyboard.patience+0.5))
        XCTAssertEqual(browser.bottomBar.bounds.height, 280+above, accuracy: 1)
        XCTAssertEqual(SearchKeyboard.usualHeight(forWidth: width), 280)
        post(0, in: window)
        XCTAssertEqual(browser.bottomBar.bounds.height, 280+above, accuracy: 1, "It stays put as a keyboard goes")
        browser.closePanel()
        try await Task.sleep(for: .milliseconds(700))
        browser.openPanel()
        XCTAssertEqual(browser.bottomBar.bounds.height, 280+above, accuracy: 1, "The next New Page opens at it")
        browser.closePanel()
    }
}
