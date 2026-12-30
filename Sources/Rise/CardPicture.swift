import AppKit

/// The picture at the top of a card under the page bar: a wash of what's asked for's colour, and a
/// drawing on it, made of a few plain shapes lit from above. `redraw` starts it over.
@MainActor class CardPicture: FlippedView {
    /// What it's drawn for. A narrower card shows the middle of it.
    static let size = NSSize(width: 288, height: 128)
    let wash = CAGradientLayer()
    let stage = FlippedView()
    private(set) var theme = RiseTheme.neutral, accent = NSColor.gray
    var dark: Bool { theme.isDark }
    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true; layer?.masksToBounds = true; layer?.cornerCurve = .continuous
        wash.anchorPoint = .zero; stage.wantsLayer = true; layer?.addSublayer(wash); addSubview(stage)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        wash.frame = bounds
        stage.frame = NSRect(origin: NSPoint(x: ((bounds.width-Self.size.width)/2).rounded(), y: 0), size: NSSize(width: Self.size.width, height: bounds.height))
        CATransaction.commit()
    }
    func redraw(_ accent: NSColor, _ theme: RiseTheme, _ draw: () -> Void) {
        (self.accent, self.theme) = (accent, theme)
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        stage.subviews.forEach { $0.removeFromSuperview() }; stage.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        wash.colors = [accent.withAlphaComponent(dark ? 0.26 : 0.2).cgColor, accent.withAlphaComponent(dark ? 0.1 : 0.07).cgColor]
        draw()
    }
    /// On the colour of what's asked for, which in Dark is too light for white.
    var onHue: NSColor { dark ? NSColor(hex: 0x14162B) : .white }

    // MARK: Shapes

    func deep(_ fraction: CGFloat) -> NSColor { accent.blended(withFraction: fraction, of: .black) ?? accent }
    /// Lit from above, in the colour of what's asked for unless given others.
    func solid(_ frame: NSRect, radius: CGFloat, from top: NSColor? = nil, to bottom: NSColor? = nil) -> CAGradientLayer {
        let solid = CAGradientLayer(); solid.frame = frame; solid.cornerRadius = radius; solid.cornerCurve = .continuous
        solid.colors = [top ?? accent.blended(withFraction: 0.25, of: .white) ?? accent, bottom ?? deep(0.2)].map(\.cgColor)
        return solid
    }
    func block(_ frame: NSRect, _ color: NSColor, radius: CGFloat) -> CALayer {
        let block = CALayer(); block.frame = frame; block.cornerRadius = radius; block.backgroundColor = color.cgColor; return block
    }
    func stroke(_ path: CGPath, _ color: NSColor, width: CGFloat) -> CAShapeLayer {
        let stroke = CAShapeLayer(); stroke.frame = stage.bounds; stroke.path = path; stroke.contentsScale = 2
        stroke.fillColor = nil; stroke.strokeColor = color.cgColor; stroke.lineWidth = width; stroke.lineCap = .round; stroke.lineJoin = .round
        return stroke
    }
    /// A closed shape between `points`, its corners rounded.
    func fill(_ points: [CGPoint], corner: CGFloat = 0, _ color: NSColor) -> CAShapeLayer {
        let path = CGMutablePath(), last = points[points.count-1]
        path.move(to: CGPoint(x: (last.x+points[0].x)/2, y: (last.y+points[0].y)/2))
        for (index, point) in points.enumerated() { path.addArc(tangent1End: point, tangent2End: points[(index+1)%points.count], radius: corner) }
        path.closeSubpath()
        let fill = CAShapeLayer(); fill.path = path; fill.contentsScale = 2; fill.fillColor = color.cgColor; return fill
    }
    /// Words that are part of the picture, `mid` down to their middle.
    func words(_ text: String, _ font: NSFont, _ color: NSColor, x: CGFloat, mid: CGFloat) -> CATextLayer {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]), size = string.size(), height = ceil(size.height)
        let words = CATextLayer(); words.string = string; words.contentsScale = 2
        words.frame = NSRect(x: x, y: mid-height/2, width: ceil(size.width)+2, height: height); return words
    }
    func glyph(_ icon: String, _ size: CGFloat, at middle: CGPoint, _ color: NSColor) {
        let glyph = NSImageView(image: TablerIcon.image(icon, size: size)); glyph.contentTintColor = color; glyph.imageScaling = .scaleNone
        glyph.setAccessibilityElement(false); glyph.frame = NSRect(x: middle.x-size/2, y: middle.y-size/2, width: size, height: size); stage.addSubview(glyph)
    }
    /// What stands on the picture: a file, a device. One further back is fainter.
    func paper(_ frame: NSRect, radius: CGFloat, front: Bool = true) -> CALayer {
        let paper = block(frame, dark ? NSColor(hex: front ? 0x4A4A4C : 0x3E3E40) : .white.withAlphaComponent(front ? 1 : 0.6), radius: radius)
        paper.cornerCurve = .continuous; if front { paper.cast(Lift.raised.shadow(dark: dark)) }
        return paper
    }
    /// Lines of text, as wide as given, 9 pt apart.
    func text(_ widths: [CGFloat], in paper: CALayer, x: CGFloat, y: CGFloat, _ color: NSColor) {
        for (index, width) in widths.enumerated() { paper.addSublayer(block(NSRect(x: x, y: y+CGFloat(index)*9, width: width, height: 4), color, radius: 2)) }
    }
}
