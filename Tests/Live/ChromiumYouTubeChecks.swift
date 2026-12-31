// Rise's floating YouTube player on Chromium, on a YouTube page served locally. Ported from Tests/RiseTests's XCTest cases to run on Chromium; see Tests/Live/LiveXCTest.swift.
import AppKit
import RiseCore
@testable import Rise
import RiseChromium

@main @MainActor struct ChromiumYouTubeRunMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+1500) { print("DONE timeout"); exit(0) }
        let app = RCApplication.shared
        _ = RCEngine.start(withCachePath: LiveFixtures.folder.path + "/chromium", keychain: false)
        let run = ChromiumYouTubeRun()
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class ChromiumYouTubeRun: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        Task {
            let only = ProcessInfo.processInfo.environment["RISE_CASES"]?.split(separator: ",").map(String.init)
            if only?.contains("OriginalVideoKeepsPlayingThroughPiPAndReturnWithoutReload") ?? true { await liveCase("OriginalVideoKeepsPlayingThroughPiPAndReturnWithoutReload") { try await self.testOriginalVideoKeepsPlayingThroughPiPAndReturnWithoutReload(); self.tearDown() } }
            if only?.contains("SixtyFPSVideoPaintsWithoutTheJPEGFrameCapAndKeepsScreenGapsEqual") ?? true { await liveCase("SixtyFPSVideoPaintsWithoutTheJPEGFrameCapAndKeepsScreenGapsEqual") { try await self.testSixtyFPSVideoPaintsWithoutTheJPEGFrameCapAndKeepsScreenGapsEqual(); self.tearDown() } }
            if only?.contains("LiveYouTubeFramesWhenRequested") ?? true { await liveCase("LiveYouTubeFramesWhenRequested") { try await self.testLiveYouTubeFramesWhenRequested(); self.tearDown() } }
            if only?.contains("ClosePausesAndClosingSourceTabRemovesFloatingPlayer") ?? true { await liveCase("ClosePausesAndClosingSourceTabRemovesFloatingPlayer") { try await self.testClosePausesAndClosingSourceTabRemovesFloatingPlayer(); self.tearDown() } }
            if only?.contains("PausedAndBlockedVideosDoNotFloatAndSplitVisibilityIsRespected") ?? true { await liveCase("PausedAndBlockedVideosDoNotFloatAndSplitVisibilityIsRespected") { try await self.testPausedAndBlockedVideosDoNotFloatAndSplitVisibilityIsRespected(); self.tearDown() } }
            if only?.contains("RapidSwitchDuringPresentationAndReturnKeepsOnePlayerAndCorrectOwner") ?? true { await liveCase("RapidSwitchDuringPresentationAndReturnKeepsOnePlayerAndCorrectOwner") { try await self.testRapidSwitchDuringPresentationAndReturnKeepsOnePlayerAndCorrectOwner(); self.tearDown() } }
            if only?.contains("NavigationAndVideoEndCleanUpPiPAndOtherSitesStayInline") ?? true { await liveCase("NavigationAndVideoEndCleanUpPiPAndOtherSitesStayInline") { try await self.testNavigationAndVideoEndCleanUpPiPAndOtherSitesStayInline(); self.tearDown() } }
            if only?.contains("AutoplayAfterTheVideoEndsFloatsAgain") ?? true { await liveCase("AutoplayAfterTheVideoEndsFloatsAgain") { try await self.testAutoplayAfterTheVideoEndsFloatsAgain(); self.tearDown() } }
            if only?.contains("NavigationDuringReturnReattachesThePageAndZoomedCanvasFitsThePicture") ?? true { await liveCase("NavigationDuringReturnReattachesThePageAndZoomedCanvasFitsThePicture") { try await self.testNavigationDuringReturnReattachesThePageAndZoomedCanvasFitsThePicture(); self.tearDown() } }
            if only?.contains("ReturningPageIsBackInItsTabWhileTheFrozenPictureFades") ?? true { await liveCase("ReturningPageIsBackInItsTabWhileTheFrozenPictureFades") { try await self.testReturningPageIsBackInItsTabWhileTheFrozenPictureFades(); self.tearDown() } }
            if only?.contains("SwitchingAwayDuringTheReturnFadeFloatsTheLivePageAgain") ?? true { await liveCase("SwitchingAwayDuringTheReturnFadeFloatsTheLivePageAgain") { try await self.testSwitchingAwayDuringTheReturnFadeFloatsTheLivePageAgain(); self.tearDown() } }
            if only?.contains("AbandonedTwoFingerDragSettlesWithoutItsLiftOff") ?? true { await liveCase("AbandonedTwoFingerDragSettlesWithoutItsLiftOff") { try await self.testAbandonedTwoFingerDragSettlesWithoutItsLiftOff(); self.tearDown() } }
            if only?.contains("PinchOverThePictureResizesItWhenDeliveredToTheBrowserWindow") ?? true { await liveCase("PinchOverThePictureResizesItWhenDeliveredToTheBrowserWindow") { try await self.testPinchOverThePictureResizesItWhenDeliveredToTheBrowserWindow(); self.tearDown() } }
            if only?.contains("ATrackpadPinchReachesWhicheverPartOfThePictureIsUnderThePointer") ?? true { await liveCase("ATrackpadPinchReachesWhicheverPartOfThePictureIsUnderThePointer") { try await self.testATrackpadPinchReachesWhicheverPartOfThePictureIsUnderThePointer(); self.tearDown() } }
            if only?.contains("TheShadowMarginPassesClicksAndHoverToTheWindowsBeneath") ?? true { await liveCase("TheShadowMarginPassesClicksAndHoverToTheWindowsBeneath") { try await self.testTheShadowMarginPassesClicksAndHoverToTheWindowsBeneath(); self.tearDown() } }
            if only?.contains("DraggingAnEdgeResizesThePictureAndThePageRedrawsItThere") ?? true { await liveCase("DraggingAnEdgeResizesThePictureAndThePageRedrawsItThere") { try await self.testDraggingAnEdgeResizesThePictureAndThePageRedrawsItThere(); self.tearDown() } }
            if only?.contains("ATuckedPicturesMenuPlaysAndPausesTheVideoAndUntucksItToWhereItWas") ?? true { await liveCase("ATuckedPicturesMenuPlaysAndPausesTheVideoAndUntucksItToWhereItWas") { try await self.testATuckedPicturesMenuPlaysAndPausesTheVideoAndUntucksItToWhereItWas(); self.tearDown() } }
            if only?.contains("SpaceTogglesPlaybackOnlyWhileThePointerIsOverThePicture") ?? true { await liveCase("SpaceTogglesPlaybackOnlyWhileThePointerIsOverThePicture") { try await self.testSpaceTogglesPlaybackOnlyWhileThePointerIsOverThePicture(); self.tearDown() } }
            if only?.contains("SpaceOverThePictureNeverScrollsThePageBehindIt") ?? true { await liveCase("SpaceOverThePictureNeverScrollsThePageBehindIt") { try await self.testSpaceOverThePictureNeverScrollsThePageBehindIt(); self.tearDown() } }
            if only?.contains("MinimizeHidesThePictureAndKeepsPlayingUntilTheTabIsShownAgain") ?? true { await liveCase("MinimizeHidesThePictureAndKeepsPlayingUntilTheTabIsShownAgain") { try await self.testMinimizeHidesThePictureAndKeepsPlayingUntilTheTabIsShownAgain(); self.tearDown() } }
            if only?.contains("TabPlayButtonPlaysAndPausesItsVideoShownOrInTheBackground") ?? true { await liveCase("TabPlayButtonPlaysAndPausesItsVideoShownOrInTheBackground") { try await self.testTabPlayButtonPlaysAndPausesItsVideoShownOrInTheBackground(); self.tearDown() } }
            if only?.contains("TheYouTubeNotificationCountSettingIsOnByDefaultAndCanBeTurnedOff") ?? true { await liveCase("TheYouTubeNotificationCountSettingIsOnByDefaultAndCanBeTurnedOff") { try await self.testTheYouTubeNotificationCountSettingIsOnByDefaultAndCanBeTurnedOff(); self.tearDown() } }
            if only?.contains("ProgressFollowsPlaybackSeeksAndThePlayButtonFollowsThePage") ?? true { await liveCase("ProgressFollowsPlaybackSeeksAndThePlayButtonFollowsThePage") { try await self.testProgressFollowsPlaybackSeeksAndThePlayButtonFollowsThePage(); self.tearDown() } }
            if only?.contains("SlowTrackpadMovesKeepTheirPlacementWhileVideoKeepsPlaying") ?? true { await liveCase("SlowTrackpadMovesKeepTheirPlacementWhileVideoKeepsPlaying") { try await self.testSlowTrackpadMovesKeepTheirPlacementWhileVideoKeepsPlaying(); self.tearDown() } }
            if only?.contains("TrackpadFingerPhaseFlicksTheRealWindowAndSystemMomentumDoesNotDismissIt") ?? true { await liveCase("TrackpadFingerPhaseFlicksTheRealWindowAndSystemMomentumDoesNotDismissIt") { try await self.testTrackpadFingerPhaseFlicksTheRealWindowAndSystemMomentumDoesNotDismissIt(); self.tearDown() } }
            if only?.contains("QuickPinchesShowOnlyThePictureInEveryFrame") ?? true { await liveCase("QuickPinchesShowOnlyThePictureInEveryFrame") { try await self.testQuickPinchesShowOnlyThePictureInEveryFrame(); self.tearDown() } }
            if only?.contains("PinchingStretchesThePictureUntilItSettlesAndNeverShowsThePage") ?? true { await liveCase("PinchingStretchesThePictureUntilItSettlesAndNeverShowsThePage") { try await self.testPinchingStretchesThePictureUntilItSettlesAndNeverShowsThePage(); self.tearDown() } }
            if only?.contains("PinchResizesTheRealWindowAndRestoresBothLimitsWithoutChangingPlayback") ?? true { await liveCase("PinchResizesTheRealWindowAndRestoresBothLimitsWithoutChangingPlayback") { try await self.testPinchResizesTheRealWindowAndRestoresBothLimitsWithoutChangingPlayback(); self.tearDown() } }
            if only?.contains("SwitchCanProbePlaybackBeforeMediaStateArrivesAndNewVideoReplacesOldPiP") ?? true { await liveCase("SwitchCanProbePlaybackBeforeMediaStateArrivesAndNewVideoReplacesOldPiP") { try await self.testSwitchCanProbePlaybackBeforeMediaStateArrivesAndNewVideoReplacesOldPiP(); self.tearDown() } }
            if only?.contains("OpenedVideosWaitForPlayUntilYouClickOrTurnAutoplayOn") ?? true { await liveCase("OpenedVideosWaitForPlayUntilYouClickOrTurnAutoplayOn") { try await self.testOpenedVideosWaitForPlayUntilYouClickOrTurnAutoplayOn(); self.tearDown() } }
            liveFinish()
        }
    }
    private var preferenceSuites: [String] = []
    func tearDown() {
        preferenceSuites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        preferenceSuites = []
    }
    @MainActor private func browser() -> BrowserController {
        _ = NSApplication.shared
        let suite = "Rise.PiPTests.\(UUID().uuidString)"
        preferenceSuites.append(suite)
        let preferences = UserDefaults(suiteName: suite)!
        let browser = BrowserController(sessionURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("session.json"), restore: false, preferences: preferences)
        browser.window?.setFrameAutosaveName("")
        browser.window?.center()
        browser.showWindow(nil); browser.pictureInPicture.reduceMotion = { true }
        return browser
    }
    @MainActor private func clean(_ browser: BrowserController) {
        browser.pictureInPicture.tearDown(); browser.saveWork?.cancel()
        browser.tabs.forEach { $0.cancelLoad() }; browser.window?.orderOut(nil)
        try? FileManager.default.removeItem(at: browser.sessionURL.deletingLastPathComponent())
    }
    @MainActor private func wait(_ description: String, timeout: TimeInterval = 10, until predicate: @escaping () async throws -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if try await predicate() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("Timed out: \(description)")
        throw NSError(domain: "PiPTests", code: 1)
    }
    @MainActor private func fixture(in browser: BrowserController, url: String = "https://www.youtube.com/watch?v=rise-fixture") async throws -> BrowserTab {
        let tab = browser.addTab()
        let file = LiveFixtures.repository("Tests/RiseTests/Resources/PiPTestVideo.mp4")
        let video = try Data(contentsOf: file).base64EncodedString()
        tab.iconOrigin = SitePermissions.origin(URL(string: url))
        tab.web.loadHTMLString("""
          <!doctype html><title>PiP fixture</title><style>body{background:#905040}#container{transform:translate(0,0);overflow:hidden;width:600px;height:300px}video{width:600px;height:300px}</style>
          <p id="original">Original page</p><div id="container"><video style="width:600px;height:300px" loop muted autoplay playsinline src="data:video/mp4;base64,\(video)"></video></div>
          """, baseURL: URL(string: url))
        try await wait("fixture playing at its YouTube URL") {
            guard !tab.web.isLoading, tab.web.url?.host == URL(string: url)?.host else { return false }
            return try await tab.web.evaluateJavaScript("document.querySelector('video')?.currentTime > 0.1") as? Bool == true
        }
        if YouTubeVideoPage.containsVideo(tab.url) {
            try await wait("media state bridge") { browser.pictureInPicture.isPlaying(tab) }
        }
        return tab
    }
    @MainActor private func value(_ script: String, in tab: BrowserTab) async throws -> Any? { try await tab.web.evaluateJavaScript(script) }
    @MainActor private func assertValue<T: Equatable>(_ script: String, in tab: BrowserTab, equals expected: T, file: StaticString = #filePath, line: UInt = #line) async throws {
        let result = try await value(script, in: tab) as? T
        XCTAssertEqual(result, expected, file: file, line: line)
    }

    @MainActor private func picture(in tab: BrowserTab, panel: FloatingVideoWindow) async throws -> CGImage {
        // Where the page draws the picture the window shows.
        let image = try await tab.web.takeSnapshot(rect: panel.videoHost.bounds)
        return try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    private func pixels(_ image: CGImage) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 32*18*4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 32, height: 18, bitsPerComponent: 8,
                bytesPerRow: 32*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 18))
        }
        return Data(bytes)
    }
    private func hasVisibleColor(_ pixels: Data) -> Bool {
        // Ignore alpha: opaque black contains 255-valued alpha bytes too.
        pixels.enumerated().contains { $0.offset % 4 != 3 && $0.element > 40 }
    }

    @MainActor private func pinch(_ phase: Int64, _ value: Double, at point: NSPoint, in window: NSWindow?) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(source: nil))
        event.type = try XCTUnwrap(CGEventType(rawValue: 29)) // gesture
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 110)), value: 8) // zoom
        event.setDoubleValueField(try XCTUnwrap(CGEventField(rawValue: 113)), value: value)
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 132)), value: phase) // 1 began, 2 changed, 4 ended
        let primary = try XCTUnwrap(NSScreen.screens.first).frame
        event.location = CGPoint(x: point.x, y: primary.maxY-point.y)
        let pinch = try XCTUnwrap(NSEvent(cgEvent: event))
        XCTAssertEqual(pinch.type, .magnify)
        return pinch
    }

    @MainActor func testOriginalVideoKeepsPlayingThroughPiPAndReturnWithoutReload() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        let originalViewport = source.web.frame.size
        let originalInlineStyle = try await value("document.querySelector('video').getAttribute('style') || ''", in: source) as? String
        _ = try await value("window.originalVideo = document.querySelector('video'); originalVideo.playbackRate = 1.25; originalVideo.volume = 0.4; originalVideo.currentTime = 1", in: source)
        let other = browser.addTab()
        try await wait("floating player appears") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        XCTAssertEqual(browser.selectedID, other.id)
        let visible = FloatingVideoMotion.placementArea(visibleFrame: try XCTUnwrap(panel.screen).visibleFrame, browserFrame: browser.window?.frame)
        XCTAssertEqual(visible.maxX-panel.videoFrame.maxX, panel.videoFrame.minY-visible.minY, accuracy: 0.5, "Opens bottom right, with equal right and bottom gaps")
        XCTAssertTrue(source.web.window === panel)
        XCTAssertTrue(source.web.superview === panel.videoHost)
        XCTAssertEqual(source.web.frame.size, originalViewport, "The page viewport must stay stable throughout PiP")
        let beforeValue = try await value("originalVideo.currentTime", in: source) as? Double
        let before = try XCTUnwrap(beforeValue)
        try await Task.sleep(for: .milliseconds(200))
        let afterValue = try await value("originalVideo.currentTime", in: source) as? Double
        let after = try XCTUnwrap(afterValue)
        XCTAssertGreaterThan(after, before)
        try await assertValue("originalVideo === document.querySelector('video')", in: source, equals: true)
        try await assertValue("originalVideo.playbackRate", in: source, equals: 1.25)
        try await assertValue("originalVideo.volume", in: source, equals: 0.4)
        // Assert the picture itself, not just the HTML video clock: a remote
        // video layer can be black while audio/currentTime keep advancing.
        let firstFrame = try await picture(in: source, panel: panel)
        let firstPixels = try pixels(firstFrame)
        XCTAssertTrue(hasVisibleColor(firstPixels), "The synthetic color chart must not render black")
        let frameCount = panel.renderedFrameCount
        try await wait("new video frames reach the native picture") { panel.renderedFrameCount > frameCount+2 }
        let laterPixels = try pixels(await picture(in: source, panel: panel))
        XCTAssertNotEqual(firstPixels, laterPixels, "The PiP image must advance with the moving chart")
        try await assertValue("originalVideo.getAttribute('style') || ''", in: source, equals: originalInlineStyle ?? "")
        let dimensions = try await value("[innerWidth, innerHeight]", in: source) as? [Double]
        XCTAssertEqual(dimensions?[0], Double(originalViewport.width)); XCTAssertEqual(dimensions?[1], Double(originalViewport.height))
        browser.update(); browser.attachVisiblePages()
        XCTAssertTrue(source.web.window === panel, "Background updates must not detach PiP")

        browser.pictureInPicture.returnToTab()
        try await wait("original tab restored") { browser.pictureInPicture.panel == nil && source.web.superview === browser.pageClip }
        XCTAssertEqual(browser.selectedID, source.id)
        XCTAssertTrue((browser.window?.firstResponder as? NSView)?.isDescendant(of: source.web) == true, "The returned page takes keyboard focus")
        try await assertValue("originalVideo.paused", in: source, equals: false)
        try await assertValue("document.documentElement.hasAttribute('data-rise-video-pip')", in: source, equals: false)
        try await assertValue("document.querySelector('#original').textContent", in: source, equals: "Original page")
        try await assertValue("originalVideo === document.querySelector('video')", in: source, equals: true)
        try await assertValue("originalVideo.getAttribute('style') || ''", in: source, equals: originalInlineStyle ?? "")
    }

    @MainActor func testSixtyFPSVideoPaintsWithoutTheJPEGFrameCapAndKeepsScreenGapsEqual() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("60fps PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        try await Task.sleep(for: .seconds(1)) // Allow the offscreen test player to warm up.
        let count = panel.renderedFrameCount
        let before = try await value("document.querySelector('video').getVideoPlaybackQuality().totalVideoFrames", in: source) as? Int ?? 0
        try await Task.sleep(for: .seconds(2))
        let after = try await value("document.querySelector('video').getVideoPlaybackQuality().totalVideoFrames", in: source) as? Int ?? 0
        let intervals = panel.videoFrameIntervals.sorted()
        let percentile95 = try XCTUnwrap(intervals.isEmpty ? nil : intervals[min(intervals.count-1, Int(Double(intervals.count)*0.95))])
        print("PiP cadence over 2s: \(panel.renderedFrameCount-count) paints; \(after-before) source frames; 95th-percentile interval \(percentile95)")
        XCTAssertGreaterThan(panel.renderedFrameCount-count, 90)
        XCTAssertGreaterThan(after-before, 0, "The original video decoder must keep advancing")
        XCTAssertLessThan(percentile95, 1.0/30, "Frame pacing must remain smooth rather than periodically halving the cadence")
        let area = FloatingVideoMotion.placementArea(visibleFrame: try XCTUnwrap(panel.screen).visibleFrame, browserFrame: browser.window?.frame)
        XCTAssertEqual(area.maxX-panel.videoFrame.maxX, panel.videoFrame.minY-area.minY, accuracy: 0.5)
        let beforeImage = try pixels(await picture(in: source, panel: panel))
        try await Task.sleep(for: .milliseconds(100))
        let afterImage = try pixels(await picture(in: source, panel: panel))
        XCTAssertNotEqual(beforeImage, afterImage)
    }

    @MainActor func testLiveYouTubeFramesWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["RISE_TEST_LIVE_YOUTUBE"] == "1" else {
            throw XCTSkip("Set RISE_TEST_LIVE_YOUTUBE=1 for the opt-in network playback check")
        }
        let browser = browser(); defer { clean(browser) }
        let source = browser.addTab()
        source.load(URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ")!)
        try await wait("real YouTube movie after preroll ads", timeout: 30) {
            try await self.value("""
              (() => {
                const video = document.querySelector('video');
                const movie = !!video && video.readyState >= 2 && Number.isFinite(video.duration) && video.duration > 600;
                if (!movie) [...document.querySelectorAll('button')].find(button => /^Skip(\\s+Ads?)?$/i.test(button.textContent.trim()))?.click();
                return movie;
              })()
              """, in: source) as? Bool == true
        }
        _ = try await value("document.querySelector('video').muted = true; document.querySelector('video').play(); true", in: source)
        try await wait("real YouTube playback") { browser.pictureInPicture.isPlaying(source) }
        _ = browser.addTab()
        try await wait("real YouTube frame in PiP") { browser.pictureInPicture.panel?.hasVideoFrame == true }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        try await Task.sleep(for: .milliseconds(500))
        let before = try pixels(await picture(in: source, panel: panel))
        let count = panel.renderedFrameCount
        try await Task.sleep(for: .seconds(2))
        XCTAssertGreaterThan(panel.renderedFrameCount-count, 80, "PiP must paint at display cadence, without the former 30fps cap")
        let after = try pixels(await picture(in: source, panel: panel))
        XCTAssertNotEqual(before, after)
        XCTAssertTrue(hasVisibleColor(after))
        browser.pictureInPicture.returnToTab()
        try await wait("real YouTube restored") { browser.pictureInPicture.panel == nil && source.web.superview === browser.pageClip }
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
    }

    @MainActor func testClosePausesAndClosingSourceTabRemovesFloatingPlayer() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        let other = browser.addTab()
        try await wait("first PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        browser.pictureInPicture.closeVideo()
        try await wait("PiP closes") { browser.pictureInPicture.panel == nil }
        XCTAssertEqual(browser.selectedID, other.id)
        try await assertValue("document.querySelector('video').paused", in: source, equals: true)
        XCTAssertNil(source.web.superview)
        browser.select(source.id)
        _ = try await value("document.querySelector('video').play(); true", in: source)
        try await Task.sleep(for: .milliseconds(100))
        browser.select(other.id)
        try await wait("second PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        browser.closeTab(source.id)
        XCTAssertNil(browser.pictureInPicture.panel)
        XCTAssertNil(browser.pictureInPicture.sourceTabID)
    }

    @MainActor func testPausedAndBlockedVideosDoNotFloatAndSplitVisibilityIsRespected() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = try await value("document.querySelector('video').pause()", in: source)
        try await Task.sleep(for: .milliseconds(100))
        let other = browser.addTab()
        XCTAssertNil(browser.pictureInPicture.panel)
        browser.select(source.id)
        _ = try await value("document.querySelector('video').play(); true", in: source)
        try await Task.sleep(for: .milliseconds(100))
        browser.sitePermissions.setAutomaticPictureInPicture(false, origin: SitePermissions.origin(source.url)!)
        browser.select(other.id)
        XCTAssertNil(browser.pictureInPicture.panel)
        browser.sitePermissions.setAutomaticPictureInPicture(true, origin: SitePermissions.origin(source.url)!)
        browser.select(source.id); browser.showSplit(other)
        browser.select(other.id)
        XCTAssertNil(browser.pictureInPicture.panel, "A visible split video remains inline")
        let third = browser.addTab()
        try await wait("leaving split starts PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        XCTAssertEqual(browser.selectedID, third.id)
        browser.select(other.id)
        try await wait("returning to visible split restores video") { browser.pictureInPicture.panel == nil }
        XCTAssertTrue(source.web.superview === browser.pageClip)
    }

    @MainActor func testRapidSwitchDuringPresentationAndReturnKeepsOnePlayerAndCorrectOwner() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        let other = browser.addTab()
        browser.select(source.id); browser.select(other.id)
        try await wait("PiP survives an interrupted entry") { browser.pictureInPicture.panel?.alphaValue == 1 && browser.pictureInPicture.panel?.isDismissing == false }
        XCTAssertEqual(browser.pictureInPicture.sourceTabID, source.id)
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        browser.pictureInPicture.returnToTab()
        XCTAssertTrue(source.web.window === panel, "The returning player stays live until its picture is frozen")
        browser.select(other.id)
        try await wait("PiP reopens after an interrupted return") { browser.pictureInPicture.panel?.alphaValue == 1 && browser.pictureInPicture.panel?.isDismissing == false }
        XCTAssertTrue(source.web.window === browser.pictureInPicture.panel)
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
        browser.select(source.id)
        try await wait("final return") { browser.pictureInPicture.panel == nil }
        XCTAssertTrue(source.web.superview === browser.pageClip)
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
    }

    @MainActor func testNavigationAndVideoEndCleanUpPiPAndOtherSitesStayInline() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("navigation PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        source.web.loadHTMLString("<title>Navigated</title><p>No video</p>", baseURL: URL(string: "https://www.youtube.com/"))
        try await wait("navigation cleans up PiP") { browser.pictureInPicture.panel == nil && !source.web.isLoading }
        XCTAssertNil(browser.pictureInPicture.sourceTabID)

        let ended = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("ending PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        _ = try await value("const v = document.querySelector('video'); v.loop = false; v.currentTime = v.duration-0.1; true", in: ended)
        try await wait("ended video closes PiP") { browser.pictureInPicture.panel == nil }
        _ = try await fixture(in: browser, url: "https://vimeo.com/123")
        _ = browser.addTab()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(browser.pictureInPicture.panel)
    }

    @MainActor func testAutoplayAfterTheVideoEndsFloatsAgain() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP before end") { browser.pictureInPicture.panel?.alphaValue == 1 }
        _ = try await value("const v = document.querySelector('video'); v.loop = false; v.currentTime = v.duration-0.1; true", in: source)
        try await wait("ended video closes PiP") { browser.pictureInPicture.panel == nil && source.web.superview == nil }
        // YouTube's countdown autoplays the next video well after ended.
        _ = try await value("(() => { const v = document.querySelector('video'); v.loop = true; v.currentTime = 0; v.play(); return true })()", in: source)
        try await wait("next video floats again") { browser.pictureInPicture.panel?.alphaValue == 1 }
        XCTAssertEqual(browser.pictureInPicture.sourceTabID, source.id)
        XCTAssertTrue(source.web.window === browser.pictureInPicture.panel)
    }

    @MainActor func testNavigationDuringReturnReattachesThePageAndZoomedCanvasFitsThePicture() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        source.web.pageZoom = 1.5
        _ = browser.addTab()
        try await wait("zoomed PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        try await wait("canvas draws the picture size") { panel.canvasSize == panel.videoFrame.size }
        // Zoomed CSS pixels still cover the whole viewport, so the page never shows around the picture.
        let width = try await self.value("parseFloat(document.querySelector('html > canvas[aria-hidden]')?.style.width)", in: source) as? Double
        XCTAssertGreaterThanOrEqual((width ?? 0)*1.5, Double(source.web.frame.width)-0.5)
        browser.pictureInPicture.returnToTab()
        XCTAssertTrue(source.web.window === panel, "Still fading back")
        browser.pictureInPicture.navigationStarted(in: source.web)
        XCTAssertNil(browser.pictureInPicture.panel)
        XCTAssertTrue(source.web.superview === browser.pageClip, "A page interrupted mid-return must not leave the tab blank")
    }

    @MainActor func testReturningPageIsBackInItsTabWhileTheFrozenPictureFades() async throws {
        let browser = browser(); defer { clean(browser) }
        browser.pictureInPicture.reduceMotion = { false }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        try await wait("frames") { panel.renderedFrameCount > 3 }
        browser.pictureInPicture.returnToTab()
        try await wait("page returns", timeout: 2) { source.web.superview === browser.pageClip }
        XCTAssertTrue(panel.isVisible && panel.isDismissing, "The page must not wait for the fade")
        XCTAssertTrue(panel.showsFrozenFrame)
        XCTAssertTrue((browser.window?.firstResponder as? NSView)?.isDescendant(of: source.web) == true)
        try await assertValue("document.querySelector('html > canvas[aria-hidden]') === null", in: source, equals: true)
        try await wait("fade finishes") { browser.pictureInPicture.panel == nil }
        XCTAssertTrue(source.web.superview === browser.pageClip)
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
    }

    @MainActor func testSwitchingAwayDuringTheReturnFadeFloatsTheLivePageAgain() async throws {
        let browser = browser(); defer { clean(browser) }
        browser.pictureInPicture.reduceMotion = { false }
        let source = try await fixture(in: browser)
        let other = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        browser.pictureInPicture.returnToTab()
        try await wait("page returns", timeout: 2) { source.web.superview === browser.pageClip }
        browser.select(other.id)
        try await wait("PiP resumes") { panel.alphaValue == 1 && !panel.isDismissing && !panel.showsFrozenFrame }
        XCTAssertTrue(browser.pictureInPicture.panel === panel)
        XCTAssertTrue(source.web.window === panel)
        let frames = panel.renderedFrameCount
        try await wait("live frames again") { panel.renderedFrameCount > frames+2 }
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
    }

    @MainActor func testAbandonedTwoFingerDragSettlesWithoutItsLiftOff() async throws {
        _ = NSApplication.shared
        let panel = FloatingVideoWindow(aspectRatio: 16.0/9, screen: try XCTUnwrap(NSScreen.main)); defer { panel.closeImmediately() }
        panel.orderFrontRegardless(); panel.alphaValue = 1; panel.abandonedDragTimeout = 0.6
        panel.handleGesture(.init(phase: .began, timestamp: 10))
        panel.handleGesture(.init(phase: .changed, translation: CGVector(dx: 40, dy: 40), timestamp: 10.01))
        XCTAssertTrue(panel.isDragging)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(panel.isDragging, "Resting fingers keep the drag")
        try await Task.sleep(for: .milliseconds(100))
        let placed = panel.frame
        try await Task.sleep(for: .milliseconds(1800))
        XCTAssertFalse(panel.isDragging)
        let screen = try XCTUnwrap(panel.screen ?? NSScreen.main)
        let limits = FloatingVideoMotion.originBounds(size: panel.frame.size, visibleFrame: screen.visibleFrame, contentInset: FloatingVideoWindow.shadowInset)
        XCTAssertEqual(panel.frame.minX, min(limits.maxX, max(limits.minX, placed.minX)), accuracy: 0.5)
        XCTAssertEqual(panel.frame.minY, min(limits.maxY, max(limits.minY, placed.minY)), accuracy: 0.5, "Without lift-off momentum it keeps the placement within screen bounds")
    }

    /// A real magnify event, as the window server delivers it: to the key
    /// browser window rather than the floating panel under the pointer.
    @MainActor func testPinchOverThePictureResizesItWhenDeliveredToTheBrowserWindow() async throws {
        let browser = browser(); defer { clean(browser) }
        _ = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        let original = panel.videoFrame
        let center = NSPoint(x: original.midX, y: original.midY)
        // Through AppKit's own queue and event monitors.
        for event in [try pinch(1, 0, at: center, in: browser.window), try pinch(2, 0.2, at: center, in: browser.window)] {
            NSApp.postEvent(event, atStart: false)
        }
        while let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        XCTAssertEqual(panel.videoFrame.width, original.width*1.2, accuracy: 1, "A pinch over the picture resizes it")
        // Ends even though the picture grew out from under the pointer.
        XCTAssertNil(panel.routePinch(try pinch(4, 0, at: NSPoint(x: -50000, y: -50000), in: nil)))
        try await wait("pinch settles") { !panel.isDragging }
        let elsewhere = try pinch(1, 0.2, at: NSPoint(x: panel.videoFrame.maxX+300, y: panel.videoFrame.maxY+300), in: nil)
        if !panel.videoFrame.contains(NSEvent.mouseLocation) {
            XCTAssertNotNil(panel.routePinch(elsewhere), "Pinches elsewhere stay with their window")
        }
    }

    @MainActor func testATrackpadPinchReachesWhicheverPartOfThePictureIsUnderThePointer() async throws {
        let browser = browser(); defer { clean(browser) }
        _ = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        let content = try XCTUnwrap(panel.contentView)
        // A real pinch reaches the panel as a raw gesture, which AppKit turns
        // into magnify(with:) on the view under the pointer.
        let video = panel.videoFrame
        let points = [NSPoint(x: video.midX, y: video.midY), NSPoint(x: video.minX+26, y: video.maxY-26),
                      NSPoint(x: video.midX, y: video.minY+17), NSPoint(x: video.minX+70, y: video.midY+20)]
        for (index, point) in points.enumerated() {
            let view = try XCTUnwrap(content.hitTest(panel.convertPoint(fromScreen: point)))
            XCTAssertFalse(view is RCBrowserView || NSStringFromClass(type(of: view)).contains("RenderWidgetHostView"))
            let before = panel.videoFrame.width, delta = index.isMultiple(of: 2) ? 0.1 : -0.1
            for (phase, value) in [(Int64(1), 0.0), (2, delta), (4, 0)] {
                view.magnify(with: try pinch(phase, value, at: point, in: panel))
            }
            XCTAssertEqual(panel.videoFrame.width, before*(1+delta), accuracy: 1, "A pinch over \(type(of: view)) resizes the picture")
        }
    }

    @MainActor func testTheShadowMarginPassesClicksAndHoverToTheWindowsBeneath() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        let video = panel.videoFrame
        func takesMouse(at point: NSPoint) -> Bool {
            panel.pointerLocation = { point }; panel.updateMousePassThrough()
            return !panel.ignoresMouseEvents
        }
        XCTAssertTrue(takesMouse(at: NSPoint(x: video.midX, y: video.midY)))
        XCTAssertTrue(takesMouse(at: NSPoint(x: video.minX+1, y: video.midY)))
        // Its edges and corners take the pointer a few points out, to resize it from there.
        XCTAssertTrue(takesMouse(at: NSPoint(x: video.minX-2, y: video.midY)), "The edge, just outside")
        XCTAssertTrue(takesMouse(at: NSPoint(x: video.minX+1, y: video.minY+1)), "The corner, outside its rounding")
        XCTAssertFalse(takesMouse(at: NSPoint(x: video.minX-FloatingVideoEdgeResize.outside-2, y: video.midY)), "The shadow margin beside the picture")
        XCTAssertFalse(takesMouse(at: NSPoint(x: video.maxX+30, y: video.maxY+30)))
        XCTAssertTrue(takesMouse(at: NSPoint(x: video.maxX-26, y: video.maxY-26)), "The return button")
        XCTAssertGreaterThan(panel.frame.width, video.width, "The shadow keeps its margin")
        browser.select(source.id)
        try await wait("PiP returns") { panel.isDismissing || !panel.isVisible }
        XCTAssertFalse(takesMouse(at: NSPoint(x: video.midX, y: video.midY)), "A fading picture never takes clicks")
    }

    @MainActor func testDraggingAnEdgeResizesThePictureAndThePageRedrawsItThere() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        try await wait("first picture") { panel.canvasSize != nil }
        let original = panel.videoFrame, before = try XCTUnwrap(panel.canvasSize)
        var pointer = NSPoint(x: original.minX+1, y: original.midY)
        panel.pointerLocation = { pointer }
        XCTAssertTrue(panel.contentView?.hitTest(panel.convertPoint(fromScreen: pointer)) is FloatingResizeEdges, "The left edge takes the press")
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        panel.handleEdgeResize(try mouse(.leftMouseDown))
        pointer.x -= 80
        panel.handleEdgeResize(try mouse(.leftMouseDragged))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(panel.canvasSize, before, "Mid-drag, the page keeps its picture, stretched")
        panel.handleEdgeResize(try mouse(.leftMouseUp))
        XCTAssertEqual(panel.videoFrame.width, original.width+80, accuracy: 1)
        XCTAssertEqual(panel.videoFrame.maxX, original.maxX, accuracy: 1, "The right side stays")
        XCTAssertEqual(panel.videoFrame.width/panel.videoFrame.height, original.width/original.height, accuracy: 0.01)
        try await wait("page redraws at the new size") { panel.canvasSize == panel.videoFrame.size }
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
    }

    @MainActor func testATuckedPicturesMenuPlaysAndPausesTheVideoAndUntucksItToWhereItWas() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        let screen = try XCTUnwrap(panel.screen)
        let edges = FloatingTuckLook.tuckableEdges(of: screen)
        let edge: FloatingVideoMotion.Edge = edges.contains(.right) ? .right : .left
        // With displays on both sides of this one, it can't tuck.
        guard !edges.isEmpty else { print("NOTE no side of this display to tuck past"); return }
        var time = 10.0
        func move(by dx: CGFloat, steps: Int, every interval: Double) async throws {
            panel.handleGesture(.init(phase: .began, timestamp: time))
            for _ in 1...steps {
                time += interval
                panel.handleGesture(.init(phase: .changed, translation: CGVector(dx: dx, dy: 0), timestamp: time))
                try await Task.sleep(for: .milliseconds(9))
            }
            time += 1.0/120; panel.handleGesture(.init(phase: .ended, timestamp: time)); time += 1
        }
        if edge == .left {
            // It opens on the right: slowly over to the left first.
            try await move(by: -40, steps: 60, every: 0.2)
            try await wait("over on the left") { !panel.isDragging }
            try await Task.sleep(for: .milliseconds(600))
        }
        let home = panel.videoFrame
        try await move(by: edge == .right ? 40 : -40, steps: 4, every: 1.0/120)
        try await wait("tucked", timeout: 5) { panel.tuckedEdge == edge && panel.tuckProgress > 0.99 }
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let playing = try XCTUnwrap(panel.tuckHandle.menu(for: click))
        XCTAssertEqual(playing.items.map(\.title), ["Pause", "Untuck"])
        playing.performActionForItem(at: 0)
        try await wait("video pauses") { try await self.value("document.querySelector('video').paused", in: source) as? Bool == true }
        let paused = try XCTUnwrap(panel.tuckHandle.menu(for: click))
        XCTAssertEqual(paused.items.first?.title, "Play")
        paused.performActionForItem(at: 0)
        try await wait("video plays") { try await self.value("document.querySelector('video').paused", in: source) as? Bool == false }
        try XCTUnwrap(panel.tuckHandle.menu(for: click)).performActionForItem(at: 1)
        XCTAssertNil(panel.tuckedEdge)
        try await wait("back where it was", timeout: 5) { abs(panel.videoFrame.minX-home.minX) < 1 && abs(panel.videoFrame.minY-home.minY) < 1 }
    }

    @MainActor func testSpaceTogglesPlaybackOnlyWhileThePointerIsOverThePicture() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        func space(repeat isARepeat: Bool = false, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: browser.window?.windowNumber ?? 0,
                context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: isARepeat, keyCode: 49))
        }
        let inside = NSPoint(x: panel.videoFrame.midX, y: panel.videoFrame.minY+8)
        let outside = NSPoint(x: panel.videoFrame.maxX+40, y: panel.videoFrame.midY)
        XCTAssertNotNil(panel.routeSpace(try space(), pointer: outside), "Space elsewhere belongs to the browser")
        XCTAssertNotNil(panel.routeSpace(try space(modifiers: .command), pointer: inside))
        XCTAssertNil(panel.routeSpace(try space(), pointer: inside))
        XCTAssertTrue(panel.overlay.playButton.paused)
        try await wait("video pauses") { try await self.value("document.querySelector('video').paused", in: source) as? Bool == true }
        XCTAssertNil(panel.routeSpace(try space(repeat: true), pointer: inside), "Held Space is consumed without toggling again")
        try await Task.sleep(for: .milliseconds(100))
        try await assertValue("document.querySelector('video').paused", in: source, equals: true)
        XCTAssertNil(panel.routeSpace(try space(), pointer: inside))
        try await wait("video resumes") { try await self.value("document.querySelector('video').paused", in: source) as? Bool == false }
    }

    @MainActor func testSpaceOverThePictureNeverScrollsThePageBehindIt() async throws {
        let browser = browser(); defer { clean(browser) }
        _ = try await fixture(in: browser)
        let page = browser.addTab()
        page.web.loadHTMLString("<body style='height:5000px'>Tall</body>", baseURL: URL(string: "https://example.com/"))
        try await wait("page loads") { !page.web.isLoading && page.web.url != nil }
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        browser.window?.makeKeyAndOrderFront(nil); browser.window?.makeFirstResponder(page.web)
        func press(pointer: NSPoint) throws {
            panel.pointerLocation = { pointer }
            // Through AppKit's queue and event monitors, as the keyboard delivers it.
            for type in [NSEvent.EventType.keyDown, .keyDown, .keyUp] {
                NSApp.postEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: browser.window?.windowNumber ?? 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                    isARepeat: false, keyCode: 49)), atStart: false)
            }
            while let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        }
        try press(pointer: NSPoint(x: panel.videoFrame.midX, y: panel.videoFrame.minY+8))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(panel.overlay.playButton.paused, "Two presses toggled twice")
        try await assertValue("scrollY", in: page, equals: 0)
        // The same presses with the pointer elsewhere do scroll, so the check above is meaningful.
        try press(pointer: NSPoint(x: panel.videoFrame.maxX+400, y: panel.videoFrame.maxY+400))
        // Keys only reach a page while Rise is in front.
        guard NSApp.isActive else { XCTFail("Space scrolling the page wasn't checked: Rise's window wasn't in front"); return }
        try await wait("Space scrolls the page when not over the picture") {
            (try await self.value("scrollY", in: page) as? Double ?? 0) > 0
        }
    }

    @MainActor func testMinimizeHidesThePictureAndKeepsPlayingUntilTheTabIsShownAgain() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        let other = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        browser.pictureInPicture.minimizeVideo()
        try await wait("PiP hides") { browser.pictureInPicture.panel == nil }
        XCTAssertNil(source.web.superview)
        let before = try await value("document.querySelector('video').currentTime", in: source) as? Double ?? 0
        try await Task.sleep(for: .milliseconds(300))
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
        let after = try await value("document.querySelector('video').currentTime", in: source) as? Double ?? 0
        XCTAssertGreaterThan(after, before, "Minimized video keeps playing in its hidden tab")
        let third = browser.addTab(); browser.select(other.id); browser.select(third.id)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(browser.pictureInPicture.panel, "Switching among other tabs does not bring it back")
        browser.select(source.id); browser.select(other.id)
        try await wait("floats again after the tab was shown") { browser.pictureInPicture.panel?.alphaValue == 1 }
    }

    @MainActor func testTabPlayButtonPlaysAndPausesItsVideoShownOrInTheBackground() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        let row = try XCTUnwrap(browser.sidebar.rows[source.id])
        try await wait("row knows the video plays") { row.playbackPaused == false }
        // Over the row itself: a row hovers only where it's in front.
        func hover(_ row: NSView) throws -> NSEvent {
            try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        }
        XCTAssertTrue(row.playback.isHidden, "Only on hover")
        row.mouseEntered(with: try hover(row)); row.layoutSubtreeIfNeeded()
        XCTAssertFalse(row.playback.isHidden); XCTAssertFalse(row.close.isHidden)
        XCTAssertEqual(row.playback.frame.size, row.close.frame.size)
        XCTAssertEqual(row.playback.frame.midY, row.close.frame.midY)
        XCTAssertLessThan(row.playback.frame.maxX, row.close.frame.minX, "Just left of the close button")
        XCTAssertTrue(row.hitTest(row.convert(NSPoint(x: row.playback.frame.midX, y: row.playback.frame.midY), to: row.superview)) === row.playback)
        func video(paused: Bool) async throws {
            try await wait(paused ? "video pauses" : "video plays") {
                try await self.value("document.querySelector('video').paused", in: source) as? Bool == paused
            }
        }
        XCTAssertFalse(row.playback.paused)
        _ = row.playback.accessibilityPerformPress()
        XCTAssertTrue(row.playback.paused, "The button swaps at once")
        try await video(paused: true)
        _ = row.playback.accessibilityPerformPress()
        try await video(paused: false)

        // In a background tab, its page out of the window.
        let other = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        browser.pictureInPicture.minimizeVideo()
        try await wait("PiP hides") { browser.pictureInPicture.panel == nil }
        XCTAssertNil(source.web.superview)
        _ = row.playback.accessibilityPerformPress()
        try await video(paused: true)
        XCTAssertTrue(row.playbackPaused == true)
        _ = row.playback.accessibilityPerformPress()
        try await video(paused: false)
        try await wait("row follows") { row.playbackPaused == false && !row.playback.paused }

        let plain = try XCTUnwrap(browser.sidebar.rows[other.id])
        plain.mouseEntered(with: try hover(plain))
        XCTAssertFalse(plain.close.isHidden); XCTAssertTrue(plain.playback.isHidden, "Tabs without a video have no play button")
    }

    @MainActor func testTheYouTubeNotificationCountSettingIsOnByDefaultAndCanBeTurnedOff() async throws {
        let browser = browser(); defer { clean(browser) }
        XCTAssertTrue(browser.hidesNotificationCounts)
        let tab = browser.addTab()
        tab.web.loadHTMLString("<title>(7) Some Video - YouTube</title>", baseURL: URL(string: "https://www.youtube.com/watch?v=abc"))
        try await wait("title") { tab.web.title == "(7) Some Video - YouTube" }
        tab.changed()
        XCTAssertEqual(tab.title, "Some Video - YouTube")
        browser.setHidesNotificationCounts(false)
        XCTAssertFalse(browser.hidesNotificationCounts)
        XCTAssertEqual(tab.title, "(7) Some Video - YouTube")
        XCTAssertEqual(browser.makeMoreSiteMenu().items.first { $0.title == "Hide Notification Counts" }?.state, .off)
        browser.setHidesNotificationCounts(true)
        XCTAssertEqual(tab.title, "Some Video - YouTube")
        XCTAssertEqual(browser.makeMoreSiteMenu().items.first { $0.title == "Hide Notification Counts" }?.state, .on)
    }

    /// The player is played at load, as YouTube plays its own, beside another video on the page. Both are muted, which
    /// Chromium lets play by itself, so only Rise holds one back.
    @MainActor func testOpenedVideosWaitForPlayUntilYouClickOrTurnAutoplayOn() async throws {
        let browser = browser(); defer { clean(browser) }
        XCTAssertFalse(browser.youTubeAutoplay.isEnabled, "Videos wait by default")
        let video = try Data(contentsOf: LiveFixtures.repository("Tests/RiseTests/Resources/PiPTestVideo.mp4")).base64EncodedString()
        func load(_ url: String = "https://www.youtube.com/watch?v=rise-fixture") async throws -> BrowserTab {
            let tab = browser.addTab()
            tab.web.loadHTMLString("""
              <!doctype html><title>Autoplay fixture</title>
              <div id="movie_player"><video id="main" muted style="width:400px;height:200px" src="data:video/mp4;base64,\(video)"></video></div>
              <video id="other" muted loop style="width:100px;height:50px" src="data:video/mp4;base64,\(video)"></video>
              <button id="play" style="width:200px;height:60px" onclick="main.play().then(() => clicked = 'played', e => clicked = e.name)">Play</button>
              <script>
                var outcome, other, clicked;
                main.play().then(() => outcome = 'played', e => outcome = e.name);
                document.querySelector('#other').play().then(() => other = 'played', e => other = e.name);
              </script>
              """, baseURL: URL(string: url))
            try await wait("the page's own play() settled") {
                guard !tab.web.isLoading, tab.web.url?.host == URL(string: url)?.host else { return false }
                return try await tab.web.evaluateJavaScript("outcome !== undefined && other !== undefined") as? Bool == true
            }
            return tab
        }
        let held = try await load()
        try await assertValue("outcome", in: held, equals: "NotAllowedError")
        try await assertValue("main.paused", in: held, equals: true)
        try await assertValue("other", in: held, equals: "played")
        // Rise's own scripts run with a user gesture; that isn't you choosing to play.
        try await assertValue("main.play().then(() => 'played', e => e.name)", in: held, equals: "NotAllowedError")

        // A real click in the page is.
        browser.select(held.id); NSApp.activate(ignoringOtherApps: true)
        browser.window?.makeKeyAndOrderFront(nil); browser.window?.makeFirstResponder(held.page.view)
        try await Task.sleep(for: .milliseconds(300))
        // In points: an earlier check can leave youtube.com zoomed.
        let box = try await value("(() => { const r = play.getBoundingClientRect(); return [r.x + r.width/2, r.y + r.height/2, innerWidth] })()", in: held)
        let xy = try XCTUnwrap(box as? [Double]), view = held.page.view, zoom = view.bounds.width/xy[2]
        let point = view.convert(NSPoint(x: xy[0]*zoom, y: view.isFlipped ? xy[1]*zoom : view.bounds.height-xy[1]*zoom), to: nil)
        for type in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            if type == .leftMouseDown { try await Task.sleep(for: .milliseconds(100)) }
            browser.window!.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: browser.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                         pressure: type == .leftMouseDown ? 1 : 0)!)
        }
        try await wait("the clicked video plays") { try await self.value("clicked", in: held) as? String == "played" }
        try await assertValue("main.paused", in: held, equals: false)

        // Turned on, YouTube plays as it would, in pages open and to come.
        let waiting = try await load()
        browser.setRiseSetting("youTubeAutoplay", true)
        XCTAssertTrue(browser.youTubeAutoplay.isEnabled)
        try await wait("the open page is told") { try await self.value("main.play().then(() => 'played', e => e.name)", in: waiting) as? String == "played" }
        try await assertValue("outcome", in: try await load(), equals: "played")
        // And off again, a page opened next waits.
        browser.setRiseSetting("youTubeAutoplay", false)
        try await assertValue("outcome", in: try await load(), equals: "NotAllowedError")
        // Other sites' videos are theirs.
        try await assertValue("outcome", in: try await load("https://videos.example/watch"), equals: "played")
    }

    @MainActor func testProgressFollowsPlaybackSeeksAndThePlayButtonFollowsThePage() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        let progress = panel.overlay.progress
        try await wait("progress shows") { !progress.isHidden && progress.fraction > 0 }
        let durationValue = try await value("document.querySelector('video').duration", in: source) as? Double
        let duration = try XCTUnwrap(durationValue)
        panel.onSeek?(0.25, false); panel.onSeek?(0.6, true)
        try await wait("seek lands") {
            let time = try await self.value("document.querySelector('video').currentTime", in: source) as? Double ?? 0
            return abs(time-duration*0.6) < 0.4
        }
        try await wait("progress follows") { abs(progress.fraction-0.6) < 0.1 }
        _ = try await value("document.querySelector('video').pause(); true", in: source)
        try await wait("button shows play") { panel.overlay.playButton.paused }
        panel.onTogglePlayback?()
        try await wait("video resumes") { try await self.value("document.querySelector('video').paused", in: source) as? Bool == false }
        try await wait("button shows pause") { !panel.overlay.playButton.paused }
    }

    @MainActor func testSlowTrackpadMovesKeepTheirPlacementWhileVideoKeepsPlaying() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("gesture PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        let original = panel.frame
        let frames = panel.renderedFrameCount
        var time = 10.0
        // Both moves stay clear of the screen's edges, which a move into would stop short of.
        for translation in [CGVector(dx: -8, dy: 8), CGVector(dx: -3, dy: 2)] {
            let start = panel.frame
            panel.handleGesture(.init(phase: .began, timestamp: time))
            for step in 1...20 {
                panel.handleGesture(.init(phase: .changed, translation: translation, timestamp: time+Double(step)*0.05))
                try await Task.sleep(for: .milliseconds(12))
            }
            panel.handleGesture(.init(phase: .ended, timestamp: time+1.01))
            let destination = start.offsetBy(dx: translation.dx*20, dy: translation.dy*20)
            try await wait("slow placement settles", timeout: 3) {
                !panel.isDragging && abs(panel.frame.minX-destination.minX) <= 1 && abs(panel.frame.minY-destination.minY) <= 1
            }
            try await Task.sleep(for: .milliseconds(250))
            XCTAssertEqual(panel.frame.minX, destination.minX, accuracy: 1)
            XCTAssertEqual(panel.frame.minY, destination.minY, accuracy: 1)
            time += 2
        }
        XCTAssertNotEqual(panel.frame.origin, original.origin)
        XCTAssertGreaterThan(panel.renderedFrameCount, frames)
        XCTAssertTrue(source.web.window === panel)
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
    }

    @MainActor func testTrackpadFingerPhaseFlicksTheRealWindowAndSystemMomentumDoesNotDismissIt() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("gesture PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        let original = panel.frame
        panel.handleGesture(.init(phase: .began, timestamp: 10))
        for step in 1...8 {
            panel.handleGesture(.init(phase: .changed, translation: CGVector(dx: 150, dy: 150), timestamp: 10+Double(step)/120))
            try await Task.sleep(for: .milliseconds(9))
        }
        panel.handleGesture(.init(phase: .ended, momentumPhase: .began, timestamp: 10.07))
        // Some devices include a changed phase in momentum events. This must
        // not start another drag or replace the custom corner spring.
        panel.handleGesture(.init(phase: .changed, momentumPhase: .changed, translation: CGVector(dx: 10000, dy: -10000), timestamp: 10.08))
        let visible = try XCTUnwrap(panel.screen).visibleFrame
        let area = FloatingVideoMotion.placementArea(visibleFrame: visible, browserFrame: browser.window?.frame)
        let limits = FloatingVideoMotion.originBounds(size: panel.frame.size, visibleFrame: area, contentInset: FloatingVideoWindow.shadowInset)
        // A busy machine can stretch the spring's frames, so wait for it to land.
        try await wait("flick settles in a corner", timeout: 5) {
            (abs(panel.frame.minX-limits.minX) < 0.5 || abs(panel.frame.minX-limits.maxX) < 0.5)
                && (abs(panel.frame.minY-limits.minY) < 0.5 || abs(panel.frame.minY-limits.maxY) < 0.5)
        }
        XCTAssertNotEqual(panel.frame.origin, original.origin)
        XCTAssertTrue(visible.contains(panel.videoFrame))
        XCTAssertTrue(panel.isVisible); XCTAssertFalse(panel.isDismissing)
        XCTAssertTrue(source.web.window === panel)
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
    }

    @MainActor func testPinchingStretchesThePictureUntilItSettlesAndNeverShowsThePage() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        let canvas = "[...document.documentElement.children].find(e => e.tagName === 'CANVAS')"
        let coversViewport = "(() => { const r = \(canvas).getBoundingClientRect(); return r.left === 0 && r.top === 0 && r.width >= innerWidth && r.height >= innerHeight })()"
        try await assertValue(coversViewport, in: source, equals: true)
        let before = try XCTUnwrap(panel.canvasSize), beforeOrigin = panel.canvasOrigin
        panel.handleMagnification(0, phase: .began)
        panel.handleMagnification(0.25, phase: .changed)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(panel.canvasSize, before, "Mid-pinch, the page keeps its picture")
        XCTAssertEqual(panel.videoHost.frame.size, panel.videoFrame.size, "and the window stretches it")
        XCTAssertEqual(panel.videoHost.bounds.size, before)
        panel.handleMagnification(0, phase: .ended)
        try await wait("page redraws at the settled size") { panel.canvasSize == panel.videoFrame.size }
        XCTAssertEqual(panel.videoHost.bounds.width, panel.videoHost.frame.width, accuracy: 0.001)
        XCTAssertEqual(panel.videoHost.bounds.height, panel.videoHost.frame.height, accuracy: 0.001)
        XCTAssertNotEqual(panel.canvasOrigin, beforeOrigin, "The new size is drawn beside the old picture, which stays intact until the switch")
        XCTAssertEqual(panel.videoHost.bounds.origin, panel.canvasOrigin)
        try await assertValue(coversViewport, in: source, equals: true)
        // The page itself (#905040) never shows around the picture.
        let image = try await picture(in: source, panel: panel)
        let bytes = try pixels(image)
        func near(_ value: UInt8, _ target: Int) -> Bool { abs(Int(value)-target) < 12 }
        let brown = stride(from: 0, to: bytes.count, by: 4).contains { (i: Int) -> Bool in
            near(bytes[i], 0x90) && near(bytes[i+1], 0x50) && near(bytes[i+2], 0x40)
        }
        XCTAssertFalse(brown, "Only the canvas shows inside the picture")
    }

    /// Pinched quickly from small to large and back, as fingers do, every frame the window shows
    /// is the picture filling it: never the page's own colour, nor the window's blank surface
    /// around a picture drawn at another size.
    @MainActor func testQuickPinchesShowOnlyThePictureInEveryFrame() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        let pageSize = try await source.web.evaluateJavaScript("innerWidth+'x'+innerHeight") as? String
        _ = browser.addTab()
        try await wait("PiP") { browser.pictureInPicture.panel?.alphaValue == 1 && browser.pictureInPicture.panel?.canvasSize != nil }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        try await Task.sleep(for: .milliseconds(400))
        /// The share of the picture's area, as the screen shows it, that isn't the picture: the
        /// page's colour, a blank surface, or a canvas not yet painted.
        func stray() -> (page: Double, blank: Double, black: Double)? {
            // On the screen: a capture of the window alone leaves out what Chromium composites.
            let video = panel.videoFrame.insetBy(dx: 10, dy: 10)
            let top = NSScreen.screens[0].frame.height
            guard let area = CGWindowListCreateImage(CGRect(x: video.minX, y: top-video.maxY, width: video.width, height: video.height),
                                                     .optionOnScreenOnly, kCGNullWindowID, .bestResolution) else { return nil }
            let width = 48, height = 27
            var bytes = [UInt8](repeating: 0, count: width*height*4)
            bytes.withUnsafeMutableBytes { buffer in
                CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width*4,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(area, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            func near(_ value: UInt8, _ target: Int) -> Bool { abs(Int(value)-target) < 14 }
            var page = 0, blank = 0, black = 0
            for i in stride(from: 0, to: bytes.count, by: 4) {
                if near(bytes[i], 0x90) && near(bytes[i+1], 0x50) && near(bytes[i+2], 0x40) { page += 1 }
                if bytes[i] > 225 && bytes[i+1] > 225 && bytes[i+2] > 225 { blank += 1 }
                if bytes[i] < 20 && bytes[i+1] < 20 && bytes[i+2] < 20 { black += 1 }
            }
            let all = Double(width*height)
            return (Double(page)/all, Double(blank)/all, Double(black)/all)
        }
        let resting = try XCTUnwrap(stray())
        print("NOTE at rest: page \(resting.page), blank \(resting.blank), black \(resting.black)")
        var worst = (page: 0.0, blank: 0.0, black: 0.0), frames = 0, label = ""
        func watch(for seconds: Double) async {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if let share = stray() {
                    frames += 1
                    if share.page > worst.page+0.02 || share.blank > worst.blank+0.02 || share.black > worst.black+0.02 {
                        print("NOTE \(label): frame \(frames) at width \(Int(panel.videoFrame.width)), canvas \(panel.canvasSize.map { "\(Int($0.width))" } ?? "none"): page \(share.page), blank \(share.blank), black \(share.black)")
                    }
                    worst = (max(worst.page, share.page), max(worst.blank, share.blank), max(worst.black, share.black))
                }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        for (name, step) in [("grow", 0.06), ("shrink", -0.06), ("grow from the smallest", 0.08), ("shrink to the smallest", -0.08)] {
            label = name
            panel.handleMagnification(0, phase: .began)
            for _ in 0..<12 { panel.handleMagnification(step, phase: .changed); await watch(for: 0.012) }
            panel.handleMagnification(0, phase: .ended)
            let viewport = try await source.web.evaluateJavaScript("innerWidth+'x'+innerHeight") as? String
            XCTAssertEqual(viewport, pageSize, "The page keeps its own size however big the window shows it (\(name))")
            await watch(for: 1.2)
            print("NOTE after \(name): width \(Int(panel.videoFrame.width)), worst so far page \(worst.page), blank \(worst.blank), black \(worst.black), \(frames) frames")
        }
        XCTAssertGreaterThan(frames, 100, "The window was watched frame by frame")
        XCTAssertLessThanOrEqual(worst.page, resting.page+0.01, "The page never shows in the picture")
        XCTAssertLessThanOrEqual(worst.blank, resting.blank+0.02, "Nor the window's blank surface around a picture at another size")
        XCTAssertLessThanOrEqual(worst.black, resting.black+0.05, "Nor a canvas not yet painted")
    }

    @MainActor func testPinchResizesTheRealWindowAndRestoresBothLimitsWithoutChangingPlayback() async throws {
        let browser = browser(); defer { clean(browser) }
        let source = try await fixture(in: browser)
        let viewport = source.web.frame.size
        _ = browser.addTab()
        try await wait("pinch PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        let panel = try XCTUnwrap(browser.pictureInPicture.panel)
        let original = panel.videoFrame
        panel.handleMagnification(0, phase: .began)
        panel.handleMagnification(0.3, phase: .changed)
        XCTAssertEqual(panel.videoFrame.width, original.width*1.3, accuracy: 0.01)
        XCTAssertEqual(panel.videoFrame.maxX, original.maxX, accuracy: 0.01, "Grows from its bottom-right corner")
        XCTAssertEqual(panel.videoFrame.minY, original.minY, accuracy: 0.01)
        panel.handleMagnification(0, phase: .ended)
        let visible = try XCTUnwrap(panel.screen).visibleFrame
        for delta: CGFloat in [100, -100] {
            let sizing = FloatingVideoResizeMotion(videoFrame: panel.videoFrame, visibleFrame: visible)
            let limit = delta > 0 ? sizing.maximumWidth : sizing.minimumWidth
            panel.handleMagnification(0, phase: .began)
            panel.handleMagnification(delta, phase: .changed)
            XCTAssertGreaterThan(abs(panel.videoFrame.width-limit), 0)
            XCTAssertLessThanOrEqual(abs(panel.videoFrame.width-limit), 20.5)
            panel.handleMagnification(0, phase: .ended)
            try await wait("pinch spring restores limit") { abs(panel.videoFrame.width-limit) <= 0.5 }
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertEqual(panel.videoFrame.width, limit, accuracy: 0.5)
            XCTAssertTrue(visible.contains(panel.videoFrame))
        }
        XCTAssertEqual(source.web.frame.size, viewport)
        let frames = panel.renderedFrameCount
        try await wait("frames still update after pinching") { panel.renderedFrameCount > frames+2 }
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
        browser.pictureInPicture.returnToTab()
        try await wait("pinched player returns") { browser.pictureInPicture.panel == nil && source.web.superview === browser.pageClip }
        try await assertValue("document.querySelector('video').paused", in: source, equals: false)
    }

    @MainActor func testSwitchCanProbePlaybackBeforeMediaStateArrivesAndNewVideoReplacesOldPiP() async throws {
        let browser = browser(); defer { clean(browser) }
        let first = try await fixture(in: browser)
        browser.pictureInPicture.navigationStarted(in: first.web)
        XCTAssertFalse(browser.pictureInPicture.isPlaying(first))
        _ = browser.addTab()
        try await wait("DOM probe starts PiP") { browser.pictureInPicture.panel?.alphaValue == 1 }
        XCTAssertEqual(browser.pictureInPicture.sourceTabID, first.id)
        let second = try await fixture(in: browser)
        let other = browser.addTab()
        try await wait("new video replaces the old floating player") {
            browser.pictureInPicture.sourceTabID == second.id && browser.pictureInPicture.panel?.alphaValue == 1
        }
        XCTAssertEqual(browser.selectedID, other.id)
        try await wait("old player finishes its return") { first.web.superview == nil }
        try await assertValue("document.querySelector('video').paused", in: first, equals: true)
        try await assertValue("document.querySelector('video').paused", in: second, equals: false)
        XCTAssertTrue(second.web.window === browser.pictureInPicture.panel)
    }
}
