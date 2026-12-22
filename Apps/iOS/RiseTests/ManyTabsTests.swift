import XCTest
import UIKit
import WebKit
@testable import RiseiOS

/// What keeps Rise quick with hundreds of tabs open.
final class ManyTabsTests: XCTestCase {
    @MainActor private func folder() -> URL {
        let folder = URL.temporaryDirectory.appending(path: "RiseManyTabs-\(UUID())", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
    @MainActor private func show(_ browser: BrowserViewController) throws -> UIWindow {
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = browser
        window.makeKeyAndVisible()
        browser.view.layoutIfNeeded()
        return window
    }
    private func picture(_ colour: UIColor, striped: Bool = true) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 60, height: 130)).image { context in
            colour.setFill(); context.fill(CGRect(x: 0, y: 0, width: 60, height: 130))
            if striped { UIColor.black.setFill(); context.fill(CGRect(x: 0, y: 60, width: 60, height: 40)) }
        }
    }
    @MainActor private func store(_ count: Int) -> (MobileBrowserSessionStore, MobileBrowserSession) {
        let store = MobileBrowserSessionStore(fileURL: folder().appending(path: "BrowserSession.json"))
        // No history goes with them, so opening one only asks for an address that never answers.
        let tabs = (0..<count).map { MobileBrowserSession.Tab(url: URL(string: "http://127.0.0.1:9/\($0)"), title: "Page \($0)") }
        let session = MobileBrowserSession(tabs: tabs, selectedTabID: tabs[3].id, recentTabIDs: tabs.map(\.id))
        store.save(session); store.flush()
        return (store, session)
    }

    @MainActor func testOnlyTheTabsOpenedHavePages() async throws {
        let (store, session) = store(200)
        let browser = BrowserViewController(sessionStore: store)
        XCTAssertEqual(browser.tabs.count, 200)
        XCTAssertEqual(browser.tabs.count { $0.livePage != nil }, 0, "Reading the session makes no pages")
        let window = try show(browser); defer { window.isHidden = true }
        XCTAssertEqual(browser.tabs.filter { $0.livePage != nil }.map(\.id), [session.selectedTabID], "Only the tab on screen has one")
        XCTAssertEqual(browser.tabs.map(\.title), session.tabs.map { $0.title ?? "" })
        XCTAssertEqual(browser.tabs.map(\.addressURL), session.tabs.map(\.url))
        browser.showTabSwitcher()
        XCTAssertEqual(browser.tabSwitcher.cells.count, 200)
        let deck = browser.tabSwitcher
        XCTAssertLessThan(deck.cells.count { $0.hasContents }, 12, "Only the cards near the front are drawn")
        XCTAssertLessThan(deck.grid.subviews.count, 12, "Nor are the rest in the way")
        for slot in [40, 120, 3, 60, 41, 199] { deck.focusTab(deck.displayOrder[slot]); deck.layoutIfNeeded() }
        let layered = deck.displayOrder.map { deck.cells[$0] }.filter { $0.superview != nil }
        XCTAssertGreaterThan(layered.count, 30)
        XCTAssertEqual(deck.grid.subviews, layered, "Whichever came into view first, the most recent is in front")
        XCTAssertEqual(browser.tabs.count { $0.livePage != nil }, 1, "The switcher needs none")
        browser.selectTab(10)
        XCTAssertEqual(browser.tabIndex, 10)
        XCTAssertTrue(browser.webView === browser.tabs[10].livePage)
        XCTAssertEqual(browser.tabs.count { $0.livePage != nil }, 2)
        XCTAssertTrue(browser.webView.navigationDelegate === browser, "A page made late is set up as the rest are")
        browser.saveSession(flush: true)
        XCTAssertEqual(store.load()?.tabs, session.tabs, "Unopened tabs are saved as they were")
    }

    @MainActor func testATabLeftBeforeItsPagePaintsKeepsItsPicture() async throws {
        let (store, _) = store(6)
        let browser = BrowserViewController(sessionStore: store)
        let window = try show(browser); defer { window.isHidden = true }
        let tab = browser.tabs[browser.tabIndex], kept = picture(.systemRed)
        tab.snapshot = kept
        XCTAssertFalse(tab.hasCommittedDocument)
        browser.showTabSwitcher()
        XCTAssertTrue(tab.snapshot === kept)
        browser.selectTab(0)
        XCTAssertTrue(tab.snapshot === kept)
        let blank = browser.tabs[0]
        for _ in 0..<100 where !browser.tabSwitcher.isHidden { try await Task.sleep(for: .milliseconds(20)) }
        browser.openLinks([URL(string: "http://127.0.0.1:9/new")!])
        XCTAssertNotNil(blank.snapshot, "One with no picture still gets one")
    }

    @MainActor func testAnEmptyPageStartsNoWebProcess() async throws {
        let page = BrowserViewController.makeWebView()
        let translation = MobilePageTranslation(presenter: { nil }, changed: {})
        translation.install(on: page)
        try await Task.sleep(for: .milliseconds(300))
        let process = page.value(forKey: "_webProcessIdentifier") as? Int32
        XCTAssertEqual(process, 0, "Each tab waiting to be opened would cost a process of its own")
    }

    @MainActor func testAnIconNeverCostsATabItsSavedPicture() async throws {
        let cache = TabPreviewCache(folder: folder()), id = UUID(), url = URL(string: "https://example.com/a")!
        cache.save(id: id, url: url, picture: picture(.systemRed), favicon: nil)
        cache.save(id: id, url: url, picture: nil, favicon: picture(.systemBlue))
        let both = await cache.load(id: id, url: url)
        XCTAssertNotNil(both?.picture, "The icon was added to the picture, not saved over it")
        XCTAssertNotNil(both?.favicon)
        cache.save(id: id, url: url, picture: picture(.systemGreen), favicon: nil)
        let again = await cache.load(id: id, url: url)
        XCTAssertNotNil(again?.favicon, "and the other way round")
        let next = URL(string: "https://example.com/b")!
        cache.save(id: id, url: next, picture: nil, favicon: picture(.systemBlue))
        let moved = await cache.load(id: id, url: next)
        XCTAssertNil(moved?.picture, "Another page's picture isn't kept")
        XCTAssertNotNil(moved?.favicon)
    }

    @MainActor func testABlankSavedPictureIsForgottenButItsIconKept() async throws {
        let cache = TabPreviewCache(folder: folder()), id = UUID(), url = URL(string: "https://example.com/a")!
        cache.save(id: id, url: url, picture: picture(.white, striped: false), favicon: picture(.systemBlue))
        let restored = await cache.restore(id: id, url: url, top: 0.07, soon: true)
        XCTAssertNil(restored?.picture)
        XCTAssertNotNil(restored?.favicon)
        let saved = await cache.load(id: id, url: url)
        XCTAssertNil(saved?.picture, "so its page is drawn again")
        XCTAssertNotNil(saved?.favicon)
    }

    @MainActor func testAPageThatDoesntLoadIsRememberedUntilItDoes() async throws {
        let cache = TabPreviewCache(folder: folder()), id = UUID(), url = URL(string: "https://example.com/gone")!
        cache.noteFailure(id: id, url: url)
        var restored = await cache.restore(id: id, url: url, top: 0.07, soon: true)
        XCTAssertNotNil(restored?.failedAt)
        cache.save(id: id, url: url, picture: nil, favicon: picture(.systemBlue))
        restored = await cache.restore(id: id, url: url, top: 0.07, soon: true)
        XCTAssertNotNil(restored?.failedAt, "Its icon says nothing about whether it loads")
        cache.save(id: id, url: url, picture: picture(.systemRed), favicon: nil)
        restored = await cache.restore(id: id, url: url, top: 0.07, soon: true)
        XCTAssertNil(restored?.failedAt)
        cache.noteFailure(id: id, url: url)
        restored = await cache.restore(id: id, url: url, top: 0.07, soon: true)
        XCTAssertNotNil(restored?.picture, "A picture it has stays")
        XCTAssertNil(restored?.failedAt)
        XCTAssertTrue(TabPreviewRenderer.isForGood(TabPreviewRenderer.Failure.unavailable))
        for passing in [NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost] {
            XCTAssertFalse(TabPreviewRenderer.isForGood(NSError(domain: NSURLErrorDomain, code: passing)))
        }
        XCTAssertFalse(TabPreviewRenderer.isForGood(TabPreviewRenderer.Failure.processEnded))
    }

    @MainActor func testPicturesAreDecodedNearTheCardInViewAndLetGoFarFromIt() async throws {
        let data = try XCTUnwrap(picture(.systemRed).jpegData(compressionQuality: 0.9)), saved = try XCTUnwrap(UIImage(data: data))
        let tab = BrowserTab(restoring: .init(url: URL(string: "https://example.com/"))) { WKWebView() }
        tab.restorePicture(saved)
        XCTAssertTrue(tab.snapshot === saved)
        XCTAssertNil(tab.shownSnapshot, "A card isn't given a picture it would have to decode itself")
        tab.readyPicture()
        for _ in 0..<200 where tab.shownSnapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(tab.shownSnapshot)
        XCTAssertFalse(tab.snapshot === saved)
        tab.restPicture()
        XCTAssertTrue(tab.snapshot === saved, "Only the JPEG is kept")
        XCTAssertNil(tab.livePage)
    }

    @MainActor func testTheLastTabsPictureStaysReadyOnceTheDeckIsClosed() async throws {
        let (store, _) = store(12)
        let browser = BrowserViewController(sessionStore: store)
        let window = try show(browser); defer { window.isHidden = true }
        let data = try XCTUnwrap(picture(.systemRed).jpegData(compressionQuality: 0.9))
        for tab in browser.tabs { tab.restorePicture(try XCTUnwrap(UIImage(data: data))) }
        let last = browser.tabs[browser.tabIndex]
        browser.showTabSwitcher()
        let deck = browser.tabSwitcher
        try await Task.sleep(for: .milliseconds(700))
        // Opened from the far end of the deck, still scrolling as it closes.
        deck.focusTab(deck.displayOrder[1], animated: true)
        browser.selectTab(deck.displayOrder[2])
        for _ in 0..<200 where !deck.isHidden { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(deck.isHidden)
        for _ in 0..<100 where last.shownSnapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        deck.focusTab(deck.displayOrder[0]); deck.setNeedsLayout(); deck.layoutIfNeeded()
        XCTAssertNotNil(last.shownSnapshot, "Tapping Tabs twice opens it, and it mustn't be decoded then")
    }

    /// Takes connections and never answers them, so a page stays loading. Closed after the test.
    private func silentServer() throws -> URL {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        addTeardownBlock { close(listener) }
        var address = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET); address.sin_addr.s_addr = inet_addr("127.0.0.1")
        try withUnsafeMutablePointer(to: &address) { pointer in
            try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                XCTAssertEqual(bind(listener, $0, length), 0); XCTAssertEqual(listen(listener, 8), 0)
                XCTAssertEqual(getsockname(listener, $0, &length), 0)
            }
        }
        return try XCTUnwrap(URL(string: "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/"))
    }

    @MainActor func testALaunchShowsTheTabsPictureRatherThanASpinner() async throws {
        let url = try silentServer()
        func launch(picture: Bool) async throws -> (cover: Bool, spinner: Bool, spun: Bool) {
            let folder = folder(), store = MobileBrowserSessionStore(fileURL: folder.appending(path: "BrowserSession.json"))
            let tab = MobileBrowserSession.Tab(url: url, title: "Page")
            store.save(MobileBrowserSession(tabs: [tab], selectedTabID: tab.id)); store.flush()
            let previews = folder.appending(path: "Previews")
            if picture {
                let size = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene).screen.bounds.size, cache = TabPreviewCache(folder: previews)
                cache.save(id: tab.id, url: url, picture: UIGraphicsImageRenderer(size: size).image { context in
                    UIColor.systemRed.setFill(); context.fill(CGRect(origin: .zero, size: size))
                    UIColor.black.setFill(); context.fill(CGRect(x: 0, y: size.height/2, width: size.width, height: 90))
                }, favicon: nil)
                cache.flush()
            }
            let browser = BrowserViewController(sessionStore: store, previewCacheURL: previews)
            let window = try show(browser); defer { window.isHidden = true }
            func covered() -> Bool { browser.content.subviews.contains { $0 is UIImageView } }
            var spun = !browser.navigationStatus.isHidden
            for _ in 0..<100 where !covered() && browser.navigationStatus.isHidden { try await Task.sleep(for: .milliseconds(10)) }
            spun = spun || !covered() && !browser.navigationStatus.isHidden
            return (covered(), !browser.navigationStatus.isHidden, spun)
        }
        let without = try await launch(picture: false)
        XCTAssertFalse(without.cover)
        XCTAssertTrue(without.spinner, "With no picture of it at all, the page says it's loading")
        let with = try await launch(picture: true)
        XCTAssertTrue(with.cover, "The card's picture stands in when no cover was saved")
        XCTAssertFalse(with.spun, "And no spinner comes first")
    }

    @MainActor func testAChosenTabsPictureStaysUntilItsPageHasLoaded() async throws {
        let url = try silentServer(), store = MobileBrowserSessionStore(fileURL: folder().appending(path: "BrowserSession.json"))
        let tabs = (0..<3).map { MobileBrowserSession.Tab(url: url.appending(path: "\($0)"), title: "Page \($0)") }
        store.save(MobileBrowserSession(tabs: tabs, selectedTabID: tabs[0].id, recentTabIDs: tabs.map(\.id))); store.flush()
        let browser = BrowserViewController(sessionStore: store)
        let window = try show(browser); defer { window.isHidden = true }
        func covers() -> [UIImageView] { browser.content.subviews.compactMap { $0 as? UIImageView } }
        browser.tabs[1].snapshot = picture(.systemGreen)
        browser.showTabSwitcher()
        try await Task.sleep(for: .milliseconds(600))
        browser.selectTab(1)
        for _ in 0..<200 where !browser.tabSwitcher.isHidden { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(covers().first?.image === browser.tabs[1].snapshot, "The page has nothing to show yet")
        XCTAssertEqual(browser.content.subviews.firstIndex { $0 is UIImageView }.map { $0 > browser.content.subviews.firstIndex(of: browser.navigationStatus)! }, true, "Over the spinner")
        // It loads, in effect, and gives way in a fade.
        PagePaintWatcher.shared.didPaint(browser.webView)
        browser.webView(browser.webView, didFinish: nil)
        XCTAssertEqual(covers().count, 1)
        try await Task.sleep(for: .milliseconds(380))
        XCTAssertEqual(covers().count, 1, "Still fading")
        XCTAssertEqual(covers().first?.alpha, 0)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(covers().count, 0)
        // One with no picture says it's loading.
        browser.showTabSwitcher()
        try await Task.sleep(for: .milliseconds(600))
        browser.selectTab(2)
        for _ in 0..<200 where !browser.tabSwitcher.isHidden { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(covers().count, 0)
        XCTAssertFalse(browser.navigationStatus.isHidden)
    }

    @MainActor func testSettingsAreMadeWhenTheyreFirstOpened() async throws {
        let browser = BrowserViewController(startURL: nil)
        let window = try show(browser); defer { window.isHidden = true }
        let bar = browser.bottomBar
        XCTAssertFalse(BottomBar.latePanels.contains { bar.isMade($0) }, "None hold a launch up")
        bar.moreButton.sendActions(for: .primaryActionTriggered)
        bar.menu.siteSettingsButton.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(bar.panel, .siteSettings)
        XCTAssertTrue(bar.siteSettings.isUserInteractionEnabled)
        XCTAssertFalse(bar.isMade(.appSettings))
        bar.siteSettings.appSettingsRow.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(bar.panel, .appSettings)
        XCTAssertGreaterThan(bar.appSettings.bounds.height, 0, "It's in place before it's shown")
        XCTAssertFalse(bar.appSettings.syncRow.toggle.isOn)
        bar.appSettings.aiOptionsRow.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(bar.panel, .aiOptions)
        bar.aiOptions.closeButton.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(bar.panel, .appSettings)
        while bar.makeNextLatePanel() {}
        XCTAssertTrue(BottomBar.latePanels.allSatisfy { bar.isMade($0) })
        let order = [bar.siteSettings, bar.appSettings, bar.aiOptions, bar.aiPrompt, bar.autofillInfo, bar.privacyPolicy, bar.fontInfo, bar.linkSummary, bar.encoded]
            .compactMap { bar.subviews.firstIndex(of: $0) }
        XCTAssertEqual(order, order.sorted(), "Whatever order they were made in, they're layered the same")
        XCTAssertEqual(bar.panel, .appSettings, "Making the others changes nothing on screen")
        XCTAssertEqual(bar.encoded.alpha, 0)
    }

    @MainActor func testATapGoesToTheCardDrawnUnderItWhileTheDeckMoves() async throws {
        let (store, _) = store(12)
        let browser = BrowserViewController(sessionStore: store)
        let window = try show(browser); defer { window.isHidden = true }
        browser.showTabSwitcher()
        try await Task.sleep(for: .milliseconds(700))
        let deck = browser.tabSwitcher, middle = CGPoint(x: deck.bounds.midX, y: deck.bounds.midY)
        let order = deck.displayOrder
        deck.focusTab(order[9]); deck.layoutIfNeeded(); CATransaction.flush()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(deck.drawnCell(at: middle) === deck.cells[order[9]])
        deck.focusTab(order[6], animated: true); CATransaction.flush()
        try await Task.sleep(for: .milliseconds(40))
        // Its cards are placed for where they're going already; on screen they've hardly left.
        XCTAssertTrue(deck.cells[order[6]].frame.contains(deck.grid.convert(middle, from: deck)))
        let drawn = try XCTUnwrap(deck.drawnCell(at: middle))
        let slot = try XCTUnwrap(order.firstIndex(of: XCTUnwrap(deck.cells.firstIndex(of: drawn))))
        XCTAssertGreaterThan(slot, 6, "A tap is for the card that can be seen")
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(deck.drawnCell(at: middle) === deck.cells[order[6]])
    }

    @MainActor func testATabJustOpenedSurvivesChangesArrivingFromAnotherDevice() async throws {
        let suite = "RiseManyTabs-\(UUID())", preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sync = SharedTabsSync(cacheURL: folder().appending(path: "sync.json"), preferences: preferences, cloudAvailable: false)
        sync.setEnabled(true)
        let (store, _) = store(4)
        let browser = BrowserViewController(sessionStore: store, tabSync: sync)
        let window = try show(browser); defer { window.isHidden = true }
        browser.saveSession(flush: true)
        XCTAssertEqual(sync.tabs.count, 4)
        browser.openLinks([URL(string: "http://127.0.0.1:9/new")!])
        XCTAssertEqual(browser.tabs.count, 5)
        let opened = browser.tabs[browser.tabIndex].id
        // The file waits for the page to settle, but the list others' changes are merged into doesn't.
        XCTAssertNotEqual(store.load()?.tabs.count, 5)
        XCTAssertEqual(sync.tabs.count, 5)
        sync.onTabsChange?(sync.tabs)
        XCTAssertEqual(browser.tabs.count, 5)
        XCTAssertTrue(browser.tabs.contains { $0.id == opened })
    }

    @MainActor func testScreenPicturesMatchUIKitsOwn() throws {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 40, height: 60))
        func draw() {
            UIColor.systemRed.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 40, height: 60))
            UIColor.systemBlue.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }
        let ours = ScreenBitmap.draw(view.bounds.size, scale: 2, like: view, draw)
        XCTAssertEqual(ours.size, view.bounds.size)
        XCTAssertEqual(ours.scale, 2)
        XCTAssertEqual(ours.cgImage?.bitsPerComponent, 8)
        func colour(_ image: UIImage, _ x: Int, _ y: Int) throws -> [Int] {
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let cropped = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return pixel.map(Int.init)
        }
        let format = UIGraphicsImageRendererFormat(); format.scale = 2
        let theirs = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { _ in draw() }
        for (x, y) in [(10, 10), (70, 10), (10, 100), (70, 100)] {
            for (a, b) in zip(try colour(ours, x, y), try colour(theirs, x, y)) { XCTAssertEqual(a, b, accuracy: 3, "at \(x), \(y)") }
        }
        // Blurred, an even colour stays exactly itself, to the edges.
        let soft = ScreenBitmap.draw(view.bounds.size, scale: 1, isOpaque: false, like: view, blur: 4) { UIColor.systemRed.setFill(); UIRectFill(view.bounds) }
        for (a, b) in zip(try colour(soft, 0, 0), try colour(soft, 20, 30)) { XCTAssertEqual(a, b, accuracy: 1) }
    }
}
