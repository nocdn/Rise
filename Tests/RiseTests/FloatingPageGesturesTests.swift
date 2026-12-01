import AppKit
import XCTest
@testable import Rise

@MainActor final class FloatingPageGesturesTests: XCTestCase {
    func testOnlyChromesFloatingPageWindowsMove() {
        // Rise's own windows, and any window that isn't Chrome's picture in picture, keep their scrolls.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 240), styleMask: [.titled], backing: .buffered, defer: true)
        window.level = .floating
        XCTAssertFalse(FloatingPageGestures.isFloatingPage(window))
        XCTAssertFalse(FloatingPageGestures.startsMove(at: NSPoint(x: 100, y: 230), in: window))
    }

    func testResetUsesTheCaptionAndKeepsTheCurrentLocationWhenItFits() {
        let current = NSRect(x: 180, y: 200, width: 450, height: 300)
        XCTAssertTrue(FloatingPageResize.isResetArea(NSPoint(x: 90, y: 280), size: current.size))
        for point in [NSPoint(x: 20, y: 280), NSPoint(x: 370, y: 280), NSPoint(x: 430, y: 280), NSPoint(x: 90, y: 120)] {
            XCTAssertFalse(FloatingPageResize.isResetArea(point, size: current.size))
        }
        let screen = NSRect(x: 0, y: 0, width: 900, height: 720)
        XCTAssertEqual(FloatingPageResize.resetFrame(size: NSSize(width: 550, height: 350), from: current, within: screen),
                       NSRect(x: 180, y: 150, width: 550, height: 350))
        XCTAssertEqual(FloatingPageResize.resetFrame(size: NSSize(width: 800, height: 600), from: current, within: screen),
                       NSRect(x: 100, y: 0, width: 800, height: 600))
    }
}
