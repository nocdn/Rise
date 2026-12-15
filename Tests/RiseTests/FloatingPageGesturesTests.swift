import AppKit
import XCTest
@testable import Rise

@MainActor final class FloatingPageGesturesTests: XCTestCase {
    func testOnlyChromesFloatingWindowsMove() {
        // Rise's own windows, and any window that isn't Chrome's picture in picture, keep their scrolls.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 240), styleMask: [.titled], backing: .buffered, defer: true)
        window.level = .floating
        XCTAssertFalse(FloatingPageGestures.isFloatingPage(window))
        XCTAssertFalse(FloatingPageGestures.isFloatingVideo(window))
        XCTAssertFalse(FloatingPageGestures.isFloatingWindow(window))
        XCTAssertFalse(FloatingPageGestures.startsMove(at: NSPoint(x: 100, y: 230), in: window))
    }

    func testFloatingPagesMoveFromTheirBarWhileFloatingVideosMoveFromAnywhere() {
        let height: CGFloat = 240
        XCTAssertTrue(FloatingPageGestures.startsMove(at: NSPoint(x: 100, y: 220), height: height, holdsPage: true))
        XCTAssertFalse(FloatingPageGestures.startsMove(at: NSPoint(x: 100, y: 120), height: height, holdsPage: true))
        XCTAssertTrue(FloatingPageGestures.startsMove(at: NSPoint(x: 100, y: 220), height: height, holdsPage: false))
        XCTAssertTrue(FloatingPageGestures.startsMove(at: NSPoint(x: 100, y: 120), height: height, holdsPage: false))
        XCTAssertTrue(FloatingPageGestures.startsMove(at: NSPoint(x: 100, y: 20), height: height, holdsPage: false))
    }

    func testResetUsesTheCaptionAndKeepsTheCurrentLocationWhenItFits() {
        let current = NSRect(x: 180, y: 200, width: 450, height: 300)
        // A bar with the caption from x 36 to 300 below its 10-point resize border, as Chromium
        // would report it, and buttons around it.
        var asked: [NSPoint] = []
        func reset(_ point: NSPoint) -> Bool {
            FloatingPageResize.isResetArea(point, size: current.size) { asked.append($0); return $0.x >= 36 && $0.x < 300 && $0.y < 290 }
        }
        for point in [NSPoint(x: 90, y: 280), NSPoint(x: 90, y: 299), NSPoint(x: 299, y: 270)] { XCTAssertTrue(reset(point)) }
        XCTAssertEqual(asked[1], NSPoint(x: 90, y: 289), "Over the top resize border, the caption just below it is asked about")
        for point in [NSPoint(x: 20, y: 280), NSPoint(x: 370, y: 280), NSPoint(x: 445, y: 299), NSPoint(x: 90, y: 120)] {
            XCTAssertFalse(reset(point))
        }
        let screen = NSRect(x: 0, y: 0, width: 900, height: 720)
        XCTAssertEqual(FloatingPageResize.resetFrame(size: NSSize(width: 550, height: 350), from: current, within: screen),
                       NSRect(x: 180, y: 150, width: 550, height: 350))
        XCTAssertEqual(FloatingPageResize.resetFrame(size: NSSize(width: 800, height: 600), from: current, within: screen),
                       NSRect(x: 100, y: 0, width: 800, height: 600))
    }
}
