import CoreImage
import XCTest
@testable import RiseCore

final class SelectionQRCodeTests: XCTestCase {
    func testPayloadDropsSurroundingWhitespaceAndRefusesWhatACodeCannotHold() {
        XCTAssertEqual(SelectionQRCode.payload("  https://example.com/a?b=1\n"), "https://example.com/a?b=1")
        XCTAssertEqual(SelectionQRCode.payload("tel:+44 20 7946 0000"), "tel:+44 20 7946 0000")
        XCTAssertEqual(SelectionQRCode.payload("line one\nline two"), "line one\nline two")
        XCTAssertNil(SelectionQRCode.payload(""))
        XCTAssertNil(SelectionQRCode.payload(" \n\t "))
        XCTAssertNotNil(SelectionQRCode.payload(String(repeating: "a", count: SelectionQRCode.maximumBytes)))
        XCTAssertNil(SelectionQRCode.payload(String(repeating: "a", count: SelectionQRCode.maximumBytes+1)))
        // Bytes, not characters: each of these is three.
        XCTAssertNil(SelectionQRCode.payload(String(repeating: "東", count: SelectionQRCode.maximumBytes/3+1)))
    }

    func testCodesScanBackToWhatWasSelected() throws {
        for text in ["https://example.com/a?b=1&c=2", "café 東京 👨‍👩‍👧‍👦", "mailto:someone@example.com",
                     String(repeating: "x", count: 2_400)] {
            let image = try XCTUnwrap(SelectionQRCode.image(for: text), text)
            XCTAssertEqual(image.width, image.height)
            // Square modules, one pixel each, with no margin: the top-left finder's dark edge starts at 0.
            XCTAssertEqual((image.width-17) % 4, 0, "A QR code is 17 + 4 × version modules across")
            XCTAssertEqual(try decoded(image), text)
        }
        XCTAssertNil(SelectionQRCode.image(for: ""))
        XCTAssertNil(SelectionQRCode.image(for: String(repeating: "a", count: SelectionQRCode.maximumBytes+1)))
    }

    func testRoundedCodesScanWithTheRoomACardGivesThem() throws {
        for text in ["+44 20 7946 0000", "https://example.com/talks/2026/contracts", "café 東京 👨‍👩‍👧‍👦", String(repeating: "x", count: 900)] {
            let code = try XCTUnwrap(SelectionQRCode.image(for: text), text)
            // As the Mac's card at 2×: about 184 points of code, 12 of white round it, dark beyond.
            let module = max(1, (368/CGFloat(code.width)).rounded()), side = module*CGFloat(code.width), quiet: CGFloat = 24, dark: CGFloat = 60
            let size = Int(side+2*(quiet+dark))
            let context = try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.setFillColor(gray: 0.12, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            context.translateBy(x: 0, y: CGFloat(size)); context.scaleBy(x: 1, y: -1)
            context.setFillColor(gray: 1, alpha: 1); context.fill(CGRect(x: dark, y: dark, width: side+2*quiet, height: side+2*quiet))
            context.translateBy(x: dark+quiet, y: dark+quiet)
            context.addPath(SelectionQRCode.path(for: code, module: module, cornerRadius: 12))
            context.setFillColor(gray: 0, alpha: 1); context.fillPath(using: .evenOdd)
            XCTAssertEqual(read(try XCTUnwrap(context.makeImage())), text)
        }
    }

    /// Scales the code up with a quiet zone, as a screen shows it, and reads it as a camera would.
    private func decoded(_ code: CGImage) throws -> String? {
        let scale = 8, margin = 4*scale, side = code.width*scale+2*margin
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .none
        context.draw(code, in: CGRect(x: margin, y: margin, width: code.width*scale, height: code.height*scale))
        return read(try XCTUnwrap(context.makeImage()))
    }
    private func read(_ picture: CGImage) -> String? {
        let image = CIImage(cgImage: picture)
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return (detector?.features(in: image).first as? CIQRCodeFeature)?.messageString
    }
}
