import XCTest
import AppKit
@testable import Rise

final class DownloadFlightTests: XCTestCase {
    @MainActor private func browser() -> BrowserController {
        _ = NSApplication.shared
        let browser = BrowserController(sessionURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("session.json"), restore: false)
        browser.showWindow(nil); return browser
    }
    @MainActor private func clean(_ browser: BrowserController) {
        browser.downloadFlight?.finish(); browser.saveWork?.cancel(); browser.tabs.forEach { $0.cancelLoad() }; browser.window?.orderOut(nil)
        try? FileManager.default.removeItem(at: browser.sessionURL.deletingLastPathComponent())
    }

    /// The iOS app's flight, arcing over the top: it pops out at the click, rises, sweeps
    /// into the button and is gone as it arrives, the button jolting along the way it came.
    func testTheCardFollowsTheIOSFlight() {
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let path = DownloadFlightPath(from: CGPoint(x: 900, y: 400), to: CGPoint(x: 130, y: 780), within: bounds)
        XCTAssertEqual(path.pose(at: 0).position, path.origin)
        XCTAssertEqual(path.pose(at: path.duration).position, path.destination)
        XCTAssertEqual(path.pose(at: 0).scale, 0.86*0.42, accuracy: 0.001, "It starts small and pops up")
        XCTAssertGreaterThan(path.pose(at: 0.15).scale, 0.8)
        XCTAssertEqual(path.pose(at: path.duration).scale, 0.025, accuracy: 0.002, "and collapses into the button")
        XCTAssertEqual(path.pose(at: path.duration).opacity, 0, accuracy: 0.001)
        XCTAssertEqual(path.pose(at: path.duration/2).opacity, 1)
        XCTAssertGreaterThan(path.pose(at: path.duration/2).rotation, 0, "Heading left over the top, it leans right")
        XCTAssertTrue((0.34...0.54).contains(path.duration))
        XCTAssertLessThan(path.control.y, 400+(780-400)*0.35, "It rises first")
        XCTAssertLessThan(path.control.x, 900+(130-900)*0.35, "and bows over the top")
        XCTAssertTrue(bounds.insetBy(dx: 12, dy: 12).contains(path.control))
        XCTAssertTrue(CATransform3DIsIdentity(path.impact(at: 0)))
        XCTAssertFalse(CATransform3DIsIdentity(path.impact(at: 0.05)), "The button jolts as it lands")
        XCTAssertTrue(CATransform3DIsIdentity(path.impact(at: DownloadFlightPath.reactionDuration)))
    }

    /// The button's ring shows how much of the downloads in progress has come.
    @MainActor func testTheButtonFollowsDownloadsInProgress() async throws {
        let browser = browser(); defer { clean(browser) }
        let glyph = browser.sidebar.archiveButton.glyph
        browser.updateDownloadsButton()
        XCTAssertEqual(glyph.state, .idle)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let progress = Progress(totalUnitCount: 200); progress.completedUnitCount = 50
        let id = browser.downloads.begin(folder.appendingPathComponent("a.zip"), progress: progress)
        XCTAssertEqual(glyph.state, .progress(0.25))
        let unknown = browser.downloads.begin(folder.appendingPathComponent("b.zip"), progress: Progress(totalUnitCount: -1))
        XCTAssertEqual(glyph.state, .indeterminate, "A download of unknown size turns the loop")
        browser.downloads.fail(unknown)
        XCTAssertEqual(glyph.state, .progress(0.25))
        browser.downloads.finish(id)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertEqual(glyph.state, .progress(1), "Completion fills before the icon returns to idle")
            try await Task.sleep(for: .milliseconds(800))
        }
        XCTAssertEqual(glyph.state, .idle, "Done, the circle is whole again")
    }

    @MainActor func testInstantCompletionAndFirstProgressNeverJumpAndNewTransfersInterruptTheFinish() async throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Reduce Motion") }
        let browser = browser(); defer { clean(browser) }
        browser.window?.setFrameOrigin(NSPoint(x: 80, y: 80))
        let glyph = browser.sidebar.archiveButton.glyph
        glyph.setState(.progress(1))
        XCTAssertEqual(glyph.displayed.state, .progress(0), "A first update at 100% must start at zero")
        glyph.complete(); glyph.setState(.idle)
        try await Task.sleep(for: .milliseconds(50))
        guard case .progress(let fraction) = glyph.displayed.state else { return XCTFail("Completion disappeared early") }
        XCTAssertGreaterThan(fraction, 0); XCTAssertLessThan(fraction, 1)
        glyph.setState(.progress(0.3))
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(glyph.state, .progress(0.3), "An old completion must not hide a new download")
        glyph.setState(.idle)
        XCTAssertEqual(glyph.state, .idle, "Cancellation does not play a success animation")
        let id = browser.downloads.begin(URL(fileURLWithPath: "/tmp/instant-download.bin"), progress: nil)
        browser.downloads.finish(id)
        XCTAssertEqual(glyph.state, .progress(1), "Unknown-size instant downloads also animate their completion")
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(glyph.state, .idle)
    }

    /// A download starting turns the track from the icon's grey to its faint grey over 0.35 s,
    /// eased as a finished ring turns from blue back to grey, not at once, and the blue fills meanwhile.
    @MainActor func testAStartingDownloadFadesTheTrackRatherThanSnapping() async throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Reduce Motion") }
        let browser = browser(); defer { clean(browser) }
        browser.window?.setFrameOrigin(NSPoint(x: 80, y: 80))
        let glyph = browser.sidebar.archiveButton.glyph
        XCTAssertEqual(glyph.trackFaintness, 0, "Idle, the track is the icon's grey")
        glyph.setState(.progress(0.2))
        XCTAssertLessThan(glyph.trackFaintness, 0.1, "It doesn't snap faint")
        try await Task.sleep(for: .milliseconds(175))
        XCTAssertGreaterThan(glyph.trackFaintness, 0.2); XCTAssertLessThan(glyph.trackFaintness, 0.95)
        guard case .progress(let filled) = glyph.displayed.state else { return XCTFail("No progress") }
        XCTAssertGreaterThan(filled, 0.2*0.9, "The blue has filled in meanwhile")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(glyph.trackFaintness, 1, "Faint within 0.35 s")
        glyph.setState(.progress(0.5))
        XCTAssertEqual(glyph.trackFaintness, 1, "Progress along the way leaves it faint")
        glyph.setState(.idle); glyph.setState(.indeterminate)
        XCTAssertLessThan(glyph.trackFaintness, 0.1, "An unknown size fades in too")
        glyph.setState(.idle)
    }

    /// A download's flight hides the icon under a stand-in the moment the download starts: the
    /// stand-in shows the track still in the icon's grey. Its card's impact starts the fade
    /// (the live downloads menu check); without one, the fade waits until the icon shows again,
    /// where it can be seen, with the ring gliding on from where the stand-in had it.
    @MainActor func testTheTrackFadesOnceTheFlightHasLandedNotUnderIt() async throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Reduce Motion") }
        let browser = browser(); defer { clean(browser) }
        browser.window?.setFrameOrigin(NSPoint(x: 80, y: 80))
        let button = browser.sidebar.archiveButton, glyph = button.glyph
        // As a download begins: the icon takes its progress, then the flight takes its picture and hides it.
        glyph.setState(.progress(0.6))
        XCTAssertLessThan(glyph.displayed.faint, 0.1, "The stand-in is drawn with the track still grey")
        button.isGlyphHidden = true
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(glyph.trackFaintness, 0, "Under the flight, the fade waits")
        button.isGlyphHidden = false
        XCTAssertLessThan(glyph.trackFaintness, 0.1, "Landed, it starts from grey")
        guard case .progress(let fraction) = glyph.displayed.state else { return XCTFail("No progress") }
        XCTAssertLessThan(fraction, 0.2, "The ring glides on from the stand-in's, rather than jumping")
        try await Task.sleep(for: .milliseconds(175))
        XCTAssertGreaterThan(glyph.trackFaintness, 0.2); XCTAssertLessThan(glyph.trackFaintness, 0.95)
        guard case .progress(let filled) = glyph.displayed.state else { return XCTFail("No progress") }
        XCTAssertGreaterThan(filled, 0.6*0.9, "The blue doesn't wait for the fade")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(glyph.trackFaintness, 1)
        glyph.setState(.idle)
    }

    @MainActor func testCompletionUnderAFlightClosesTheRingOnceTheIconShowsAgainWithinThreeQuartersOfASecond() async throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Reduce Motion") }
        let browser = browser(); defer { clean(browser) }
        browser.window?.setFrameOrigin(NSPoint(x: 80, y: 80))
        let button = browser.sidebar.archiveButton, glyph = button.glyph
        button.isGlyphHidden = true
        glyph.complete(); glyph.setState(.idle)
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(glyph.displayed.state, .idle, "Hidden under the flight, the ring waits rather than closing unseen")
        button.isGlyphHidden = false
        XCTAssertEqual(glyph.state, .progress(1), "Shown again, it closes the ring")
        try await Task.sleep(for: .milliseconds(300))
        guard case .progress(let fraction) = glyph.displayed.state else { return XCTFail("The closing ended early") }
        XCTAssertGreaterThan(fraction, 0)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(glyph.state, .idle, "Even from idle, the ring closes and turns grey within 0.75 s")
    }

    @MainActor func testFastCompletedRowRetainsItsRingUntilTheFillFinishes() async throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Reduce Motion") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("tiny.txt"); try Data("tiny".utf8).write(to: file)
        let list = DownloadList(storeURL: folder.appendingPathComponent("downloads.json"))
        let id = list.begin(file, progress: Progress(totalUnitCount: 100))
        let controller = DownloadsController(list: list)
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = controller.view; window.orderFront(nil)
        defer { window.orderOut(nil) }
        let row = try XCTUnwrap(controller.rows.first)
        list.onChange = { controller.reload() }
        list.finish(id)
        XCTAssertTrue(controller.rows.first === row)
        XCTAssertFalse(row.progressRing.isHidden)
        XCTAssertEqual(row.progressRing.fraction, 1)
        let fill = try XCTUnwrap(row.progressRing.layer?.sublayers?.last as? CAShapeLayer)
        let animation = try XCTUnwrap(fill.animation(forKey: "progress") as? CABasicAnimation)
        XCTAssertEqual(animation.fromValue as? Double, 0)
        XCTAssertEqual(animation.toValue as? Double, 1)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(row.progressRing.isHidden, "Only the completed ring gives way to the file icon")
    }

    /// A download's card flies into a stand-in for the button, which shows again after.
    @MainActor func testADownloadFliesIntoTheButtonAndTheFlightClearsAway() async throws {
        let browser = browser(); defer { clean(browser) }
        browser.window?.setFrameOrigin(NSPoint(x: 80, y: 80))
        browser.root.layoutSubtreeIfNeeded()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let progress = Progress(totalUnitCount: 4_000_000); progress.completedUnitCount = 900_000
        let id = browser.downloads.begin(folder.appendingPathComponent("Quarterly report.pdf"), progress: progress)
        let item = try XCTUnwrap(browser.downloads.items.first { $0.record.id == id })
        browser.launchDownloadFlight(item)
        let flight = try XCTUnwrap(browser.downloadFlight)
        XCTAssertTrue(flight.superview === browser.root)
        XCTAssertFalse(flight.usesTray)
        XCTAssertTrue(browser.sidebar.archiveButton.isGlyphHidden, "A stand-in takes the jolt")
        XCTAssertEqual(flight.flights, 1)
        if let shots = ProcessInfo.processInfo.environment["RISE_FLIGHT_SHOTS"], let number = browser.window?.windowNumber {
            for (index, delay) in [80, 200, 330].enumerated() {
                try await Task.sleep(for: .milliseconds(index == 0 ? delay : delay-[80, 200, 330][index-1]))
                let shot = Process(); shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                shot.arguments = ["-x", "-o", "-l", "\(number)", "\(shots)/flight-\(index).png"]
                try shot.run(); shot.waitUntilExit()
            }
        }
        try await Task.sleep(for: .milliseconds(1400))
        XCTAssertNil(browser.downloadFlight)
        XCTAssertNil(flight.superview)
        XCTAssertFalse(browser.sidebar.archiveButton.isGlyphHidden)
    }
}
