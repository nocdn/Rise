import Accelerate
import UIKit

/// Pictures of what's on screen, in the screen's own colours at eight bits a channel. On a
/// wide-colour iPhone, `UIGraphicsImageRenderer` draws into 16-bit floating point instead: twice
/// the memory, and most of the time a picture of a page took was iOS converting to it and back.
@MainActor enum ScreenBitmap {
    /// `blur` is a Gaussian's standard deviation, in pixels, its edges carried on outwards.
    static func draw(_ size: CGSize, scale: CGFloat? = nil, isOpaque: Bool = true, like view: UIView, blur: CGFloat = 0, _ actions: () -> Void) -> UIImage {
        let scale = scale ?? max(1, view.traitCollection.displayScale)
        let width = max(1, Int((size.width*scale).rounded())), height = max(1, Int((size.height*scale).rounded()))
        let space = CGColorSpace(name: view.traitCollection.displayGamut == .SRGB ? CGColorSpace.sRGB : CGColorSpace.displayP3)!
        let alpha: CGImageAlphaInfo = isOpaque ? .noneSkipFirst : .premultipliedFirst
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return UIGraphicsImageRenderer(size: size).image { _ in actions() }
        }
        // UIKit draws from the top down.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(context)
        actions()
        UIGraphicsPopContext()
        if blur > 0 { soften(context, by: blur) }
        guard let image = context.makeImage() else { return UIImage() }
        return UIImage(cgImage: image, scale: scale, orientation: .up)
    }

    /// Across and then down, each a pass of the same curve: a small picture's quicker blurred here
    /// than sent to the GPU and waited for.
    private static func soften(_ context: CGContext, by sigma: CGFloat) {
        guard let data = context.data else { return }
        let reach = Int((sigma*3).rounded(.up)), total: Int32 = 1 << 14
        let curve = (-reach...reach).map { exp(-Double($0*$0)/(2*Double(sigma*sigma))) }, sum = curve.reduce(0, +)
        var weights = curve.map { Int16((Double(total)*$0/sum).rounded()) }
        // Rounding mustn't lighten or darken it.
        weights[reach] += Int16(total-weights.reduce(Int32(0)) { $0+Int32($1) })
        var picture = vImage_Buffer(data: data, height: vImagePixelCount(context.height), width: vImagePixelCount(context.width), rowBytes: context.bytesPerRow)
        var across = vImage_Buffer()
        guard vImageBuffer_Init(&across, picture.height, picture.width, 32, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return }
        defer { free(across.data) }
        let count = UInt32(weights.count)
        vImageConvolve_ARGB8888(&picture, &across, nil, 0, 0, weights, 1, count, total, nil, vImage_Flags(kvImageEdgeExtend))
        vImageConvolve_ARGB8888(&across, &picture, nil, 0, 0, weights, count, 1, total, nil, vImage_Flags(kvImageEdgeExtend))
    }
}
