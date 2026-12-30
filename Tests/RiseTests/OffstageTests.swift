import AppKit
import Offstage
import XCTest

/// The tests' windows never come up on the screen of whoever's at the Mac (Tests/Offstage/Offstage.m).
@MainActor final class OffstageTests: XCTestCase {
    func testWindowsStayUnderTheDesktopPictureAndLeaveTheAppInFrontBe() throws {
        _ = NSApplication.shared
        try XCTSkipUnless(OffstageIsOn(), "RISE_ONSCREEN=1")
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let first = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 120, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        let panel = NSPanel(contentRect: NSRect(x: 60, y: 200, width: 90, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        for window in [first, panel] { window.isReleasedWhenClosed = false }
        defer { first.close(); panel.close() }
        first.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        panel.level = .floating; panel.orderFrontRegardless()
        RunLoop.main.run(until: Date()+0.1)
        XCTAssertTrue(first.isVisible && first.occlusionState.contains(.visible) && panel.isVisible)
        XCTAssertTrue(NSApp.isActive && first.isKeyWindow, "As they would be in front")
        let shown = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let levels = shown.filter { [first.windowNumber, panel.windowNumber].contains($0[kCGWindowNumber as String] as? Int ?? 0) }.compactMap { $0[kCGWindowLayer as String] as? Int }
        XCTAssertEqual(levels.count, 2)
        XCTAssertTrue(levels.allSatisfy { $0 < Int(CGWindowLevelForKey(.desktopWindow))-1 }, "Under the desktop picture: \(levels)")
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, front)
        first.orderOut(nil)
        XCTAssertFalse(first.isKeyWindow)
    }
    func testNoOtherAppOpens() throws {
        _ = NSApplication.shared
        try XCTSkipUnless(OffstageIsOn(), "RISE_ONSCREEN=1")
        // Nothing opens these, so macOS itself would say it couldn't.
        let url = try XCTUnwrap(URL(string: "rise-offstage-test://nothing")), app = URL(fileURLWithPath: "/nowhere/Nothing.app"), done = expectation(description: "Told"); done.expectedFulfillmentCount = 2
        XCTAssertTrue(NSWorkspace.shared.open(url), "It's as if it had")
        NSWorkspace.shared.open(url, configuration: .init()) { opened, error in XCTAssertNil(opened); XCTAssertEqual((error as? CocoaError)?.code, .userCancelled); done.fulfill() }
        NSWorkspace.shared.openApplication(at: app, configuration: .init()) { _, error in XCTAssertEqual((error as? CocoaError)?.code, .userCancelled); done.fulfill() }
        XCTAssertTrue(NSWorkspace.shared.selectFile("/nowhere", inFileViewerRootedAtPath: ""))
        wait(for: [done], timeout: 5)
    }
}
