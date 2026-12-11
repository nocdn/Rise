import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Encode → QR Code, shared by macOS and iOS: whatever is selected, or a held link, as a QR code.
/// The code comes one pixel a module, black on white without a margin; `path` is its shape at the
/// size the screen shows it, which gives it the quiet zone it needs.
public enum SelectionQRCode {
    public static let title = "QR Code"
    /// The most a QR code holds, in bytes, at its lowest correction.
    public static let maximumBytes = 2_953
    /// The most it holds at medium correction, which it uses wherever the text leaves room.
    static let mediumCorrectionBytes = 2_331

    /// What the code holds: the selection without the spaces and line breaks around it, which a
    /// selection often picks up and which would stop a scanned address opening. Nil if that leaves
    /// nothing, or more than a code can hold.
    public static func payload(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maximumBytes else { return nil }
        return trimmed
    }

    /// The code's modules for `payload`, or nil if the payload is too long or CoreImage can't make one.
    public static func image(for payload: String) -> CGImage? {
        guard !payload.isEmpty, payload.utf8.count <= maximumBytes else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = payload.utf8.count <= mediumCorrectionBytes ? "M" : "L"
        guard let output = filter.outputImage else { return nil }
        // CoreImage puts a one-module margin round the code; the screen gives it a wider one.
        let modules = output.extent.insetBy(dx: 1, dy: 1)
        let space = CGColorSpaceCreateDeviceGray()
        return CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: space])
            .createCGImage(output, from: modules, format: .L8, colorSpace: space)
    }

    /// The dark modules of `code` as one shape to fill even-odd, from its top left down, each
    /// module `module` across. Its three finder squares are rounded by `cornerRadius`, for the code
    /// to sit concentric in a rounded card; a line through the middle of one, which is what a
    /// scanner looks for, crosses it as before.
    public static func path(for code: CGImage, module: CGFloat, cornerRadius: CGFloat) -> CGPath {
        let count = code.width, finder = 7, path = CGMutablePath()
        var pixels = [UInt8](repeating: 255, count: count*count)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: count, height: count, bitsPerComponent: 8, bytesPerRow: count,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.interpolationQuality = .none
            context?.draw(code, in: CGRect(x: 0, y: 0, width: count, height: count))
        }
        func inFinder(_ x: Int, _ y: Int) -> Bool { (x < finder && (y < finder || y >= count-finder)) || (x >= count-finder && y < finder) }
        for y in 0..<count {
            var start: Int?
            for x in 0...count {
                let dark = x < count && !inFinder(x, y) && pixels[y*count+x] < 128
                if dark { start = start ?? x } else if let from = start {
                    path.addRect(CGRect(x: CGFloat(from)*module, y: CGFloat(y)*module, width: CGFloat(x-from)*module, height: module))
                    start = nil
                }
            }
        }
        for (x, y) in [(0, 0), (count-finder, 0), (0, count-finder)] {
            let outer = CGRect(x: CGFloat(x)*module, y: CGFloat(y)*module, width: CGFloat(finder)*module, height: CGFloat(finder)*module)
            // The ring, its inside and the square in it, each following the corner outside it.
            for (inset, share) in [(0, 1), (1, 0.6), (2, 0.5)] as [(CGFloat, CGFloat)] {
                let rect = outer.insetBy(dx: inset*module, dy: inset*module), radius = min(cornerRadius*share, rect.width/2)
                path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
            }
        }
        return path
    }
}
