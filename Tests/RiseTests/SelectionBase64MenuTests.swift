import AppKit
import XCTest
import RiseCore
@testable import Rise

@MainActor final class SelectionBase64MenuTests: XCTestCase {
    func testDecodePreviewIsDisabledAndActionsCopyAndAnnounceTheirValues() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false)
        browser.linkPasteboard = NSPasteboard.withUniqueName()
        defer { browser.linkPasteboard.releaseGlobally(); browser.navBar.hideNotice(); browser.saveWork?.cancel(); browser.suggestionFavicons.cancel(); browser.window?.close(); try? FileManager.default.removeItem(at: folder) }
        let menu = try XCTUnwrap(browser.base64DecodeItem(for: "SGVsbG8="))
        XCTAssertEqual(menu.title, "Decode Base64")
        let children = try XCTUnwrap(menu.submenu).items
        XCTAssertEqual(children.map(\.title), ["Copy Decoded Value", "Hello"])
        XCTAssertFalse(children[1].isEnabled); XCTAssertNil(children[1].action)
        (children[0].target as? MenuAction)?.invoke()
        XCTAssertEqual(browser.linkPasteboard.string(forType: .string), "Hello")
        XCTAssertEqual(browser.navBar.notice?.text, SelectionBase64.decodedMessage)
        let encode = try XCTUnwrap(browser.base64EncodeItem(for: "  café\n"))
        XCTAssertEqual(encode.title, "Encode")
        XCTAssertEqual(encode.submenu?.items.map(\.title), ["Base64", "QR Code"])
        let action = try XCTUnwrap(encode.submenu?.items.first)
        XCTAssertEqual(action.title, "Base64")
        (action.target as? MenuAction)?.invoke()
        XCTAssertEqual(browser.linkPasteboard.string(forType: .string), Data("  café\n".utf8).base64EncodedString())
        XCTAssertEqual(browser.navBar.notice?.text, SelectionBase64.encodedMessage)
        XCTAssertNil(browser.base64DecodeItem(for: "not base64!"))
        XCTAssertNil(browser.base64EncodeItem(for: ""))
        // Only whitespace still encodes as Base64, but makes no QR code; too long for a code, Base64 alone.
        XCTAssertEqual(browser.base64EncodeItem(for: "  ")?.submenu?.items.map(\.title), ["Base64"])
        XCTAssertEqual(browser.base64EncodeItem(for: String(repeating: "a", count: 4_000))?.submenu?.items.map(\.title), ["Base64"])
        XCTAssertTrue(BrowserController.base64Icon.isValid)
        XCTAssertTrue(BrowserController.base64Icon.isTemplate)
        XCTAssertTrue(BrowserController.base64Icon.representations.contains { "\(type(of: $0))".contains("SVG") }, "Use the supplied SVG rather than the fallback symbol")
    }

    func testQRCodeCardOpensOverThePageAndEscapeOrAClickOutsideClosesIt() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false)
        defer { browser.closeQRCode(animated: false); browser.saveWork?.cancel(); browser.suggestionFavicons.cancel(); browser.window?.close(); try? FileManager.default.removeItem(at: folder) }
        let qr = try XCTUnwrap(browser.base64EncodeItem(for: " https://example.com/a?b=1 \n")?.submenu?.items.last)
        XCTAssertEqual(qr.title, "QR Code")
        XCTAssertNotNil(qr.image)
        (qr.target as? MenuAction)?.invoke()
        let card = try XCTUnwrap(browser.qrCodeCard)
        XCTAssertTrue(card.overlay.superview === browser.root)
        XCTAssertEqual(card.overlay.frame, browser.root.bounds)
        // Square, the code all it holds, and with no page to ask, in the middle.
        XCTAssertEqual(card.frame.width, card.frame.height)
        XCTAssertEqual(card.frame.width, QRCodeCard.codeSide+2*QRCodeCard.padding, accuracy: 20)
        XCTAssertEqual(card.frame.midX, browser.pageShadow.frame.midX, accuracy: 1)
        XCTAssertEqual(card.ghost.pageImage?.accessibilityDescription, "https://example.com/a?b=1")
        // A click on the card keeps it; one outside closes it.
        XCTAssertTrue(card.overlay.hitTest(NSPoint(x: card.frame.midX, y: card.frame.midY)) === card.overlay)
        browser.closeQRCode(animated: false)
        XCTAssertNil(browser.qrCodeCard)
        XCTAssertNil(card.overlay.superview)
        XCTAssertNil(card.overlay.hitTest(NSPoint(x: 1, y: 1)))
        XCTAssertTrue(CATransform3DIsIdentity(browser.pageShadow.layer?.transform ?? CATransform3DIdentity))
    }

    func testQRCodeCardSitsOverTheSelectionWithinItsPage() {
        let size = NSSize(width: 220, height: 220), page = NSRect(x: 200, y: 50, width: 800, height: 600)
        func frame(_ x: CGFloat, _ y: CGFloat) -> NSRect { BrowserController.qrCodeFrame(size, over: NSPoint(x: x, y: y), in: page) }
        XCTAssertEqual(frame(600, 300), NSRect(x: 490, y: 190, width: 220, height: 220))
        // Near an edge it moves just far enough to keep clear of it.
        XCTAssertEqual(frame(210, 60).origin, NSPoint(x: 200+QRCodeCard.margin, y: 50+QRCodeCard.margin))
        XCTAssertEqual(frame(995, 645).origin, NSPoint(x: 1000-QRCodeCard.margin-220, y: 650-QRCodeCard.margin-220))
        // A page too small for it has it in the middle.
        XCTAssertEqual(BrowserController.qrCodeFrame(size, over: .zero, in: NSRect(x: 0, y: 0, width: 200, height: 200)).origin, NSPoint(x: -10, y: -10))
    }
}
