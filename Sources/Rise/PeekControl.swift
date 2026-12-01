import AppKit

/// One of the Peek's own buttons along its bar, after the copy button: close, expand to a tab, and
/// open in split view, in the bar's ink and at its icons' size. The cross and arrows are Picture in
/// Picture's: the drawn ✕, and the diagonal arrows that spread apart on hover, with a small plus at
/// their top right while ⌘ is held, as the Peek then opens in a new tab. The split's divider sways
/// left and right once on hover. The glyph shrinks slightly while pressed.
@MainActor final class PeekControl: ChromeButton {
    enum Glyph: CaseIterable {
        case cross, arrows, split

        var symbol: String {
            switch self {
            case .cross: "xmark"
            case .arrows: "arrow.up.left.and.arrow.down.right"
            case .split: "rectangle.split.2x1"
            }
        }

        var title: String {
            switch self {
            case .cross: "Close Peek"
            case .arrows: "Expand Peek to tab"
            case .split: "Open Peek in split view"
            }
        }
    }
    static let newTabTitle = "Open Peek in new tab"
    /// The bar's other icons are 14 pt SF Symbols.
    static let pointSize: CGFloat = 14
    static let pressedScale: CGFloat = 0.9
    static let plusScale: CGFloat = 0.7, plusDuration: TimeInterval = 0.12
    /// Picture in Picture's arrows spread 1.5 pt apart; the divider sways about as far.
    static let spread: CGFloat = 1.5, swayReach: CGFloat = 1.7

    let glyph: Glyph
    /// Unflipped and click-through, so the glyph's layers keep their drawn geometry.
    private let canvas = GlyphCanvas()
    /// Shrinks while pressed.
    private let face = CALayer()
    private let strokes: [CAShapeLayer]
    private var pieces: [(layer: CALayer, direction: CGVector)] = []
    private let plus = CALayer()
    private var rendered: (scale: CGFloat, tint: NSColor?) = (0, nil)
    private var commandMonitor: Any?
    private(set) var showsPlus = false { didSet { if showsPlus != oldValue { updatePlus() } } }
    private(set) var pressed = false {
        didSet { if pressed != oldValue { PressScale.set(face, to: pressed ? Self.pressedScale : 1) } }
    }
    override var hover: Bool { didSet { if hover != oldValue { updateGlyph(); watchCommand() } } }
    override var contentTintColor: NSColor? { didSet { if contentTintColor != oldValue { needsLayout = true } } }
    private var tint: NSColor { contentTintColor ?? .secondaryLabelColor }

    init(glyph: Glyph, title: String? = nil, action: @escaping () -> Void = {}) {
        self.glyph = glyph
        strokes = glyph == .arrows ? [] : [CAShapeLayer(), CAShapeLayer()]
        super.init(symbol: glyph.symbol, size: Self.pointSize, title: title ?? glyph.title, action: action)
        image = nil; self.title = ""
        // The glyph shrinks instead of the cell darkening.
        (cell as? NSButtonCell)?.highlightsBy = []
        canvas.wantsLayer = true
        addSubview(canvas); canvas.layer?.addSublayer(face)
        for stroke in strokes {
            stroke.fillColor = nil; stroke.lineCap = glyph == .cross ? .round : .butt
            face.addSublayer(stroke)
        }
        if glyph == .arrows {
            // Up-left keeps the triangle above the bottom-left to top-right diagonal; down-right the one below.
            pieces = [CGVector(dx: -1, dy: 1), CGVector(dx: 1, dy: -1)].map { (CALayer(), $0) }
            pieces.forEach { $0.layer.mask = CAShapeLayer(); face.addSublayer($0.layer) }
            plus.opacity = 0; plus.transform = CATransform3DMakeScale(Self.plusScale, Self.plusScale, 1)
            face.addSublayer(plus)
        }
        setHoverHint(title ?? glyph.title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        canvas.frame = bounds
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let size = bounds.size, center = CGPoint(x: size.width/2, y: size.height/2)
        // Bounds and position, not frame, so the press's scale can't shift where it rests.
        face.bounds = CGRect(origin: .zero, size: size); face.position = center
        for stroke in strokes { stroke.frame = face.bounds; stroke.strokeColor = tint.cgColor }
        switch glyph {
        case .cross:
            // As xmark at 14 pt regular: ink 10.1 wide and 10.9 tall, strokes 1.4 pt.
            for (index, stroke) in strokes.enumerated() {
                let dx = 4.36, dy = (index == 0 ? 1 : -1)*4.74
                let path = CGMutablePath()
                path.move(to: CGPoint(x: center.x-dx, y: center.y-dy)); path.addLine(to: CGPoint(x: center.x+dx, y: center.y+dy))
                stroke.lineWidth = 1.4; stroke.path = path
            }
        case .split:
            // As rectangle.split.2x1 at 14 pt regular: ink 16 by 13, strokes about 1.15 pt.
            let width: CGFloat = 16, height: CGFloat = 13, line: CGFloat = 1.15
            let outline = CGRect(x: center.x-width/2+line/2, y: center.y-height/2+line/2, width: width-line, height: height-line)
            strokes[0].lineWidth = line
            strokes[0].path = CGPath(roundedRect: outline, cornerWidth: 3.2, cornerHeight: 3.2, transform: nil)
            let divider = CGMutablePath()
            divider.move(to: CGPoint(x: center.x, y: outline.minY)); divider.addLine(to: CGPoint(x: center.x, y: outline.maxY))
            strokes[1].lineWidth = line; strokes[1].path = divider
        case .arrows:
            let scale = window?.backingScaleFactor ?? 2
            if rendered.scale != scale || rendered.tint != tint { renderArrows(scale: scale) }
            pieces.forEach { $0.layer.position = center }
            // In the empty corner between the arrows, at the glyph's top right.
            let arrows = pieces.first?.layer.bounds.size ?? .zero
            plus.position = CGPoint(x: center.x+arrows.width*0.36, y: center.y+arrows.height*0.36)
        }
        CATransaction.commit()
    }
    private func renderArrows(scale: CGFloat) {
        let palette = NSImage.SymbolConfiguration(paletteColors: [tint])
        guard let image = NSImage(systemSymbolName: glyph.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Self.pointSize, weight: .regular).applying(palette)) else { return }
        rendered = (scale, tint)
        let size = image.size
        for (piece, direction) in pieces {
            piece.contentsScale = scale; piece.contents = image.layerContents(forContentsScale: scale)
            piece.bounds = CGRect(origin: .zero, size: size)
            let half = CGMutablePath()
            half.addLines(between: direction.dx < 0 ? [.zero, CGPoint(x: size.width, y: size.height), CGPoint(x: 0, y: size.height)]
                                                     : [.zero, CGPoint(x: size.width, y: 0), CGPoint(x: size.width, y: size.height)])
            half.closeSubpath()
            (piece.mask as? CAShapeLayer)?.path = half
        }
        if let mark = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 7.5, weight: .semibold).applying(palette)) {
            plus.contentsScale = scale; plus.contents = mark.layerContents(forContentsScale: scale)
            plus.bounds = CGRect(origin: .zero, size: mark.size)
        }
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); rendered.scale = 0; needsLayout = true }

    // MARK: Press

    override func highlight(_ flag: Bool) { super.highlight(flag); pressed = flag }
    override func mouseDown(with event: NSEvent) {
        pressed = true
        // Tracks the press until it's let go, running the action if it's let go over the button.
        super.mouseDown(with: event)
        pressed = false
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { hover = false }
    }

    // MARK: ⌘ over the arrows

    /// While the pointer is over the arrows, ⌘ going down or up shows or hides the plus.
    private func watchCommand() {
        guard glyph == .arrows else { return }
        if hover, commandMonitor == nil {
            commandMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.commandChanged(event.modifierFlags.contains(.command)); return event
            }
        } else if !hover, let monitor = commandMonitor {
            NSEvent.removeMonitor(monitor); commandMonitor = nil
        }
        commandChanged(NSEvent.modifierFlags.contains(.command))
    }
    func commandChanged(_ held: Bool) {
        showsPlus = glyph == .arrows && hover && held
        if glyph == .arrows, let hint = hoverHint { hint.update(text: showsPlus ? Self.newTabTitle : glyph.title, shortcut: "") }
    }
    /// Fades and grows in from 0.7, and back out the same way.
    private func updatePlus() {
        let opacity: Float = showsPlus ? 1 : 0, scale: CGFloat = showsPlus ? 1 : Self.plusScale
        let shown = plus.presentation() ?? plus
        let fromOpacity = shown.opacity, fromScale = shown.transform.m11
        CATransaction.begin(); CATransaction.setDisableActions(true)
        plus.opacity = opacity; plus.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
        guard !Self.reduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = fromOpacity; fade.toValue = opacity
        let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = fromScale; grow.toValue = scale
        let group = CAAnimationGroup(); group.animations = [fade, grow]
        group.duration = Self.plusDuration; group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        plus.add(group, forKey: "plus")
    }

    // MARK: Hover

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private func updateGlyph() {
        switch glyph {
        case .cross: break
        case .arrows:
            // Picture in Picture's spread, springing apart and returning quickly.
            for (piece, direction) in pieces {
                let distance = hover && !Self.reduceMotion ? Self.spread : 0
                let target = CGSize(width: direction.dx*distance, height: direction.dy*distance)
                let current = (piece.presentation()?.value(forKeyPath: "transform.translation") as? NSValue)?.sizeValue ?? .zero
                CATransaction.begin(); CATransaction.setDisableActions(true)
                piece.removeAnimation(forKey: "hover")
                piece.transform = CATransform3DMakeTranslation(target.width, target.height, 0)
                CATransaction.commit()
                guard !Self.reduceMotion else { continue }
                let animation: CABasicAnimation
                if hover {
                    let spring = CASpringAnimation(keyPath: "transform.translation")
                    spring.mass = 1; spring.stiffness = 520; spring.damping = 2*0.6*sqrt(520)
                    spring.duration = spring.settlingDuration; animation = spring
                } else {
                    animation = CABasicAnimation(keyPath: "transform.translation")
                    animation.duration = 0.1; animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                }
                animation.fromValue = NSValue(size: current); animation.toValue = NSValue(size: target)
                piece.add(animation, forKey: "hover")
            }
        case .split:
            // The divider sways once: middle, left, right, and back to the middle.
            guard hover, !Self.reduceMotion, strokes[1].animation(forKey: "sway") == nil else { return }
            let sway = CAKeyframeAnimation(keyPath: "transform.translation.x")
            sway.values = [0, -Self.swayReach, Self.swayReach, 0]; sway.keyTimes = [0, 0.28, 0.72, 1]
            sway.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
            sway.duration = 0.5
            strokes[1].add(sway, forKey: "sway")
        }
    }

    /// For tests: how far the glyph is shrunk, whether the divider is swaying, how far apart the
    /// arrows are heading, the hint the button shows, and the ✕'s and split's ink.
    var strokeColors: [CGColor?] { strokes.map(\.strokeColor) }
    var pressScale: CGFloat { face.transform.m11 }
    var isSwaying: Bool { strokes.count > 1 && strokes[1].animation(forKey: "sway") != nil }
    var arrowSpread: CGFloat { pieces.first.map { abs($0.layer.transform.m41) } ?? 0 }
    var hintText: String? { hoverHint?.text }
}

/// The layers' view inside a Peek control: it leaves clicks to the button.
private final class GlyphCanvas: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
