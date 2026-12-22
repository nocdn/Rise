import XCTest
import UIKit
import WebKit
@testable import RiseiOS

@MainActor final class EncodedPanelTests: XCTestCase {
    private func host() throws -> (BrowserViewController, UIWindow) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let browser = BrowserViewController(startURL: nil, websiteDataStore: .nonPersistent())
        browser.bottomBar.search.allowsRemoteSuggestions = false
        let window = UIWindow(windowScene: scene)
        window.rootViewController = browser
        window.makeKeyAndVisible()
        browser.view.layoutIfNeeded()
        return (browser, window)
    }

    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Never settled")
    }

    func testQRCodeGrowsTheBarIntoEncodedAndItsXClosesIt() async throws {
        let (browser, window) = try host()
        defer { window.isHidden = true; window.rootViewController = nil }
        browser.showEncoded("https://example.com/a?b=1")
        try await wait { browser.isPanelOpen && browser.bottomBar.panel == .encoded }
        let panel = browser.bottomBar.encoded
        panel.layoutIfNeeded()
        XCTAssertEqual(panel.payload, "https://example.com/a?b=1")
        XCTAssertEqual(panel.plate.accessibilityValue, "https://example.com/a?b=1")
        // A square of whole-pixel modules, the same distance from its plate's edge all round.
        let code = try XCTUnwrap(SelectionQRCode.image(for: "https://example.com/a?b=1"))
        XCTAssertEqual(panel.code.frame.width, panel.code.frame.height)
        XCTAssertEqual(panel.code.image?.size.width ?? 0, panel.code.frame.width, accuracy: 0.01)
        let pixels = panel.code.frame.width*panel.traitCollection.displayScale/CGFloat(code.width)
        XCTAssertEqual(pixels, pixels.rounded(), accuracy: 0.001)
        XCTAssertEqual(panel.code.frame.minX, EncodedPanel.quietZone)
        XCTAssertEqual(panel.plate.bounds.width-panel.code.frame.maxX, EncodedPanel.quietZone, accuracy: 0.01)
        // Straight on the panel in Light; on white in Dark, where a camera needs it.
        let background = try XCTUnwrap(panel.plate.backgroundColor)
        XCTAssertEqual(background.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)), .clear)
        XCTAssertEqual(background.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)), .white)
        // Nothing under it: the code is all the panel holds.
        XCTAssertEqual(panel.naturalHeight(width: panel.bounds.width), PanelHeader.height+MenuPanel.top+EncodedPanel.largestPlate, accuracy: 0.5)
        // The bar is one sheet whatever it shows, its corners the same as for every other panel.
        XCTAssertEqual(browser.bottomBar.layer.cornerRadius, BottomBar.panelCornerRadius)
        XCTAssertGreaterThan(browser.bottomBar.frame.height, panel.plate.frame.height)
        panel.closeButton.sendActions(for: .primaryActionTriggered)
        try await wait { !browser.isPanelOpen }
    }

    func testEncodedWaitsForAHeldLinksMenuToGo() async throws {
        let (browser, window) = try host()
        defer { window.isHidden = true; window.rootViewController = nil }
        browser.beginLinkContextMenu(in: browser.webView)
        browser.showEncoded("tel:+442079460000")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(browser.isPanelOpen)
        browser.endLinkContextMenu(in: browser.webView)
        try await wait { browser.isPanelOpen && browser.bottomBar.panel == .encoded }
        XCTAssertEqual(browser.bottomBar.encoded.payload, "tel:+442079460000")
    }

    func testAHeldLinksMenuHasEncodeRightUnderCopyLink() throws {
        let link = try XCTUnwrap(URL(string: "https://example.com/page"))
        let webKit = UIMenu(title: "", children: [UIAction(title: "Open") { _ in },
                                                  UIMenu(options: .displayInline, children: [UIAction(title: "Copy Link") { _ in },
                                                                                             UIAction(title: "Share…") { _ in }])])
        let menu = LinkCopyMenu.menu(webKit, link: link)
        let section = try XCTUnwrap(menu.children.last as? UIMenu)
        XCTAssertEqual(section.children.map(\.title), ["Copy Link", "Encode", "Share…"])
        let encode = try XCTUnwrap(section.children[1] as? UIMenu)
        XCTAssertEqual(encode.children.map(\.title), ["Base64", "QR Code"])
        // A phone number's Copy becomes Copy Phone Number, Encode still under it, holding the whole link.
        let phone = try XCTUnwrap(URL(string: "tel:+442079460000"))
        let called = LinkCopyMenu.menu(UIMenu(title: "", children: [UIAction(title: "Copy Link") { _ in }]), link: phone)
        XCTAssertEqual(called.children.map(\.title), ["Copy Phone Number", "Encode"])
        // Where WebKit offers no Copy, Encode goes at the end, with a phone number's Copy where it has one.
        let bare = LinkCopyMenu.menu(UIMenu(title: "", children: [UIAction(title: "Open") { _ in }]), link: link)
        XCTAssertEqual((bare.children.last as? UIMenu)?.children.map(\.title), ["Encode"])
        let barePhone = LinkCopyMenu.menu(UIMenu(title: "", children: [UIAction(title: "Open") { _ in }]), link: phone)
        XCTAssertEqual((barePhone.children.last as? UIMenu)?.children.map(\.title), ["Copy Phone Number", "Encode"])
    }

    func testAutoOpenNewPageIsOffUntilTurnedOnExceptForWhoeverHadItOnBefore() async throws {
        let key = "OpensNewPageAutomatically", saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(BackgroundSearch.opensNewPage)
        let settings = AppSettingsPanel()
        XCTAssertFalse(settings.newPageRow.toggle.isOn)
        settings.newPageRow.sendActions(for: .primaryActionTriggered)
        XCTAssertTrue(BackgroundSearch.opensNewPage)
        BackgroundSearch.opensNewPage = false
        // Tabs saved from before it was off to start with keep it on, unless it had been turned off.
        let name = "AutoOpen-\(UUID())", preferences = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { preferences.removePersistentDomain(forName: name) }
        let session = URL.temporaryDirectory.appendingPathComponent(name)
        BackgroundSearch.keepEarlierDefault(session: session, preferences: preferences)
        XCTAssertFalse(preferences.bool(forKey: key), "A new installation has it off")
        try Data().write(to: session); defer { try? FileManager.default.removeItem(at: session) }
        BackgroundSearch.keepEarlierDefault(session: session, preferences: preferences)
        XCTAssertFalse(preferences.bool(forKey: key), "Settled once")
        preferences.removeObject(forKey: key)
        BackgroundSearch.keepEarlierDefault(session: session, preferences: preferences)
        XCTAssertTrue(preferences.bool(forKey: key), "Whoever had it on keeps it")
        XCTAssertNotNil(MenuIcons.openNewPage)
        // Off, five minutes away no longer opens New Page.
        let policy = BackgroundSearch(), start = ContinuousClock().now
        var openings = 0
        policy.enteredBackground(at: start)
        policy.becameActive(at: start.advanced(by: .seconds(3600))) { openings += 1 }
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        XCTAssertEqual(openings, 0)
        BackgroundSearch.opensNewPage = true
        policy.enteredBackground(at: start)
        policy.becameActive(at: start.advanced(by: .seconds(3600))) { openings += 1 }
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        XCTAssertEqual(openings, 1)
    }
}
