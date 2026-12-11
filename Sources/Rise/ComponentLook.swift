import AppKit

/// What a component is drawn with, read from its layers as it stands on the page rather than from
/// the code: its corners, edges, shadows and fills, so two that should match and don't show it.
struct ComponentLook {
    /// A shape's corners: rounded by so much, or all the way, as a pill or a circle is.
    enum Corner: Hashable, Comparable {
        case radius(CGFloat), full
        var text: String {
            switch self { case .radius(let value): return ComponentLook.number(value); case .full: return "Full" }
        }
        static func < (a: Corner, b: Corner) -> Bool {
            switch (a, b) {
            case (.radius(let x), .radius(let y)): return x < y
            case (.radius, .full): return true
            default: return false
            }
        }
    }
    struct Ink: Hashable {
        let red, green, blue: Int, alpha: Int
        init?(_ color: CGColor?) {
            guard let color, let c = NSColor(cgColor: color)?.usingColorSpace(.sRGB), c.alphaComponent > 0.004 else { return nil }
            red = Int((c.redComponent*255).rounded()); green = Int((c.greenComponent*255).rounded()); blue = Int((c.blueComponent*255).rounded())
            alpha = max(1, Int((c.alphaComponent*100).rounded()))
        }
        func faded(_ amount: Double) -> Ink? { Ink(color.withAlphaComponent(CGFloat(Double(alpha)/100*amount)).cgColor) }
        var color: NSColor { NSColor(srgbRed: CGFloat(red)/255, green: CGFloat(green)/255, blue: CGFloat(blue)/255, alpha: CGFloat(alpha)/100) }
        /// "Black 16%", "White", "#F8F8F8", "#4C8DF6 7%".
        var text: String {
            let name = (red, green, blue) == (0, 0, 0) ? "Black" : (red, green, blue) == (255, 255, 255) ? "White"
                : String(format: "#%02X%02X%02X", red, green, blue)
            return alpha == 100 ? name : "\(name) \(alpha)%"
        }
        var brightness: Double { 0.2126*Double(red)+0.7152*Double(green)+0.0722*Double(blue) }
        /// Black, white or a grey, however faintly tinted, rather than a colour that says something.
        var isNeutral: Bool { max(red, green, blue)-min(red, green, blue) < 26 }
    }
    struct Edge: Hashable {
        let width: CGFloat, ink: Ink
        var text: String { "\(ComponentLook.number(width)) pt \(ink.text.lowercasedFirst)" }
    }
    /// As CSS writes one: how far down (and across), the blur, and its colour.
    struct Shadow: Hashable {
        let x, y, blur: CGFloat, ink: Ink
        var text: String {
            let place = x == 0 ? "y \(ComponentLook.number(y))" : "x \(ComponentLook.number(x)), y \(ComponentLook.number(y))"
            return "\(ink.text), blur \(ComponentLook.number(blur)), \(place)"
        }
    }

    var corner: Corner?
    var edges: [Edge] = []
    var shadows: [Shadow] = []
    var fill: Ink?
    /// Corners of the shapes within it: a card's rows, a panel's buttons.
    var inner: [Corner] = []
    /// The size of the shape the above is read from, where that's only a part of the component: a
    /// row's icon, say, for a row with nothing of its own to see.
    var part: CGSize?
    /// Dark's lit edge, in place of a border.
    var hasLitEdge = false
    /// Some of it is macOS's own controls, whose corners and borders aren't Rise's to choose.
    var hasSystemControls = false
    /// The sizes and weights of its text: "13", "13 medium".
    var type: [String] = []

    static func number(_ value: CGFloat) -> String {
        let rounded = (value*100).rounded()/100
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%g", Double(rounded))
    }

    private struct Shape {
        let frame: CGRect, corner: Corner?, fill: Ink?, edge: Edge?, shadow: Shadow?
        var isSeen: Bool { fill != nil || edge != nil || shadow != nil }
        /// A border just outside another shape is that shape's edge, its corners no more than that's.
        func isRing(round other: Shape) -> Bool { fill == nil && edge != nil && corner != nil && other.fill != nil && other.corner != nil && covers(other.frame) }
        func covers(_ other: CGRect) -> Bool {
            abs(frame.minX-other.minX) < 1.6 && abs(frame.minY-other.minY) < 1.6 && abs(frame.maxX-other.maxX) < 1.6 && abs(frame.maxY-other.maxY) < 1.6
        }
    }

    /// Whether a layer, or any within it, is a shape to see, where a label's text or an icon isn't.
    private static func isShape(_ layer: CALayer) -> Bool {
        guard !layer.isHidden, layer.opacity > 0.01 else { return false }
        return layer.cornerRadius > 0 && Ink(layer.backgroundColor) != nil || layer.borderWidth > 0 && Ink(layer.borderColor) != nil
            || layer.shadowOpacity > 0.001 || layer.sublayers?.contains(where: isShape) == true
    }
    @MainActor private static func type(of font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let weight = (traits?[.weight] as? NSNumber)?.doubleValue ?? 0
        let name = weight > 0.35 ? " bold" : weight > 0.26 ? " semibold" : weight > 0.15 ? " medium" : ""
        return number(font.pointSize)+name
    }
    @MainActor init(of view: NSView) {
        var types = Set<String>()
        func read(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0.01 else { return }
            if let field = view as? NSTextField, !field.stringValue.isEmpty || field.isEditable, let font = field.font { types.insert(Self.type(of: font)) }
            else if let text = view as? NSTextView, let font = text.font { types.insert(Self.type(of: font)) }
            else if let button = view as? NSButton, button.imagePosition != .imageOnly, button.attributedTitle.length > 0,
                    let font = button.attributedTitle.attribute(.font, at: 0, effectiveRange: nil) as? NSFont { types.insert(Self.type(of: font)) }
            view.subviews.forEach(read)
        }
        read(view)
        type = types.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        guard let root = view.layer else { return }
        var shapes: [Shape] = []
        func corner(_ radius: CGFloat, in size: CGSize) -> Corner? {
            guard radius > 0.01 else { return nil }
            return radius >= min(size.width, size.height)/2-0.3 ? .full : .radius((radius*100).rounded()/100)
        }
        func visit(_ layer: CALayer, opacity: Double) {
            guard !layer.isHidden, layer.opacity > 0.01 else { return }
            let opacity = opacity*Double(layer.opacity)
            if let view = layer.delegate as? NSView {
                if view is KeroLitEdgeView { hasLitEdge = true; return }
                if NSStringFromClass(Swift.type(of: view)).contains("_NS") { if Self.isShape(layer) { hasSystemControls = true }; return }
            }
            let frame = layer.convert(layer.bounds, to: root)
            if frame.width > 1, frame.height > 1 {
                let edge = layer.borderWidth > 0 ? Ink(layer.borderColor)?.faded(opacity).map { Edge(width: (layer.borderWidth*100).rounded()/100, ink: $0) } : nil
                var shadow: Shadow?
                if layer.shadowOpacity > 0.001, layer.shadowRadius > 0 || layer.shadowOffset != .zero, let ink = Ink(layer.shadowColor)?.faded(Double(layer.shadowOpacity)*opacity) {
                    // A layer whose contents are flipped casts its shadow down the screen for a positive height.
                    let down = layer.contentsAreFlipped() ? layer.shadowOffset.height : -layer.shadowOffset.height
                    shadow = Shadow(x: layer.shadowOffset.width, y: down, blur: layer.shadowRadius*2, ink: ink)
                }
                shapes.append(Shape(frame: frame, corner: corner(layer.cornerRadius, in: layer.bounds.size),
                                    fill: Ink(layer.backgroundColor)?.faded(opacity), edge: edge, shadow: shadow))
            }
            layer.sublayers?.forEach { visit($0, opacity: opacity) }
        }
        visit(root, opacity: 1)
        // The component's own shape is the largest seen; a button at rest has only its corners.
        guard let main = shapes.filter(\.isSeen).max(by: { $0.frame.width*$0.frame.height < $1.frame.width*$1.frame.height }) else {
            self.corner = shapes.first?.corner
            return
        }
        let own = shapes.filter { $0.covers(main.frame) }
        if main.frame.width*main.frame.height < 0.5*root.bounds.width*root.bounds.height { part = main.frame.size }
        fill = own.last { $0.fill != nil }?.fill
        self.corner = own.last { $0.fill != nil && $0.corner != nil }?.corner ?? own.compactMap(\.corner).min()
        for shape in own {
            if let edge = shape.edge, !edges.contains(edge) { edges.append(edge) }
            if let shadow = shape.shadow, !shadows.contains(shadow) { shadows.append(shadow) }
        }
        inner = Set(shapes.filter { shape in shape.isSeen && !shape.covers(main.frame) && !shapes.contains { shape.isRing(round: $0) } }.compactMap(\.corner)).subtracting([self.corner].compactMap { $0 }).sorted()
    }

    /// How much of a look it has, to tell which of a component's states says most about it.
    var detail: Int { (corner == nil ? 0 : 1)+(fill == nil ? 0 : 1)+edges.count+shadows.count+(hasLitEdge ? 1 : 0) }
    var corners: Set<Corner> { Set(inner+[corner].compactMap { $0 }) }
}

private extension String {
    var lowercasedFirst: String { hasPrefix("#") ? self : prefix(1).lowercased()+dropFirst() }
}
