import AppKit
import XCTest
@testable import Rise

@MainActor final class LinkStatusTests: XCTestCase {
    func testNearbyLinkMovesPillToTheRightAndClearingItRestoresTheLeft() {
        _ = NSApplication.shared
        let pill = LinkStatusPill()
        let page = NSRect(x: 245, y: 30, width: 700, height: 560)
        pill.show(URL(string: "https://example.com/destination")!, theme: .neutral)
        pill.place(in: page)
        let left = pill.frame
        let nearby = NSRect(x: left.minX, y: left.minY - 20, width: 30, height: 14)
        let pointer = NSPoint(x: nearby.midX, y: nearby.midY)

        pill.updatePosition(avoiding: [nearby], pointer: pointer)
        XCTAssertEqual(pill.frame.maxX, page.maxX - 10)
        XCTAssertEqual(pill.frame.size, left.size)
        XCTAssertEqual(pill.frame.minY, left.minY)

        pill.updatePosition(avoiding: [nearby.offsetBy(dx: 0, dy: -4)], pointer: pointer)
        XCTAssertEqual(pill.frame, left)
        pill.updatePosition(avoiding: [], pointer: NSPoint(x: left.minX - 4, y: left.midY))
        XCTAssertEqual(pill.frame.maxX, page.maxX - 10)
        pill.updatePosition(avoiding: [], pointer: NSPoint(x: page.maxX - 12, y: left.midY))
        XCTAssertEqual(pill.frame, left)
    }

    func testLongPillMakesRoomForLinkInNarrowPane() {
        _ = NSApplication.shared
        let pill = LinkStatusPill()
        let page = NSRect(x: 30, y: 15, width: 300, height: 400)
        pill.show(URL(string: "https://example.com/\(String(repeating: "destination/", count: 12))")!, theme: .neutral)
        pill.place(in: page)
        let left = pill.frame, text = pill.text.frame
        let link = NSRect(x: left.minX, y: left.minY, width: 140, height: 20)

        pill.updatePosition(avoiding: [link], pointer: nil)
        XCTAssertEqual(pill.frame.maxX, page.maxX - 10)
        XCTAssertGreaterThanOrEqual(pill.frame.minX, link.maxX + 8)
        XCTAssertLessThan(pill.text.frame.width, text.width)

        pill.updatePosition(avoiding: [], pointer: nil)
        XCTAssertEqual(pill.frame, left)
        XCTAssertEqual(pill.text.frame, text)
    }
}
