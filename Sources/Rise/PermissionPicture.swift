import AppKit

/// What saying yes gives a site, as a small picture at the top of its permission's card: you in a
/// call, or in a viewfinder; your voice; you on a map; a notification of the site's own; files
/// coming down; a word you've copied; the devices in your living room; or an app on this Mac.
@MainActor final class PermissionPicture: FlippedView {
    /// What it's drawn for. A narrower card shows the middle of it.
    static let size = NSSize(width: 288, height: 128)
    private let wash = CAGradientLayer(), stage = FlippedView()
    private var capabilities: [SiteCapability] = [], host = "", favicon: NSImage?, theme = RiseTheme.neutral
    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true; layer?.masksToBounds = true; layer?.cornerCurve = .continuous
        stage.wantsLayer = true; layer?.addSublayer(wash); addSubview(stage)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        wash.frame = bounds
        stage.frame = NSRect(origin: NSPoint(x: ((bounds.width-Self.size.width)/2).rounded(), y: 0), size: Self.size)
        CATransaction.commit()
    }
    /// `favicon` is the site's, for its notification.
    func show(_ capabilities: [SiteCapability], host: String, favicon: NSImage?, theme: RiseTheme) {
        guard capabilities != self.capabilities || host != self.host || favicon !== self.favicon || theme != self.theme else { return }
        (self.capabilities, self.host, self.favicon, self.theme) = (capabilities, host, favicon, theme)
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        stage.subviews.forEach { $0.removeFromSuperview() }; stage.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        wash.colors = [accent.withAlphaComponent(dark ? 0.26 : 0.2).cgColor, accent.withAlphaComponent(dark ? 0.1 : 0.07).cgColor]
        switch capabilities.first ?? .camera {
        case .camera: person(speaking: capabilities.contains(.microphone))
        case .microphone: voice()
        case .location: map()
        case .notifications: notification()
        case .downloads: files()
        case .clipboard: clipboard()
        case .localNetwork: network()
        case .thisMac: apps()
        }
    }

    // MARK: The pictures

    private var dark: Bool { theme.isDark }
    private var accent: NSColor { (capabilities.first ?? .camera).hue(theme) }
    private func deep(_ fraction: CGFloat) -> NSColor { accent.blended(withFraction: fraction, of: .black) ?? accent }
    /// Lit from above, in the colour of what's asked for unless given others.
    private func solid(_ frame: NSRect, radius: CGFloat, from top: NSColor? = nil, to bottom: NSColor? = nil) -> CAGradientLayer {
        let solid = CAGradientLayer(); solid.frame = frame; solid.cornerRadius = radius; solid.cornerCurve = .continuous
        solid.colors = [top ?? accent.blended(withFraction: 0.25, of: .white) ?? accent, bottom ?? deep(0.2)].map(\.cgColor)
        return solid
    }
    private func block(_ frame: NSRect, _ color: NSColor, radius: CGFloat) -> CALayer {
        let block = CALayer(); block.frame = frame; block.cornerRadius = radius; block.backgroundColor = color.cgColor; return block
    }
    private func stroke(_ path: CGPath, _ color: NSColor, width: CGFloat) -> CAShapeLayer {
        let stroke = CAShapeLayer(); stroke.frame = stage.bounds; stroke.path = path; stroke.contentsScale = 2
        stroke.fillColor = nil; stroke.strokeColor = color.cgColor; stroke.lineWidth = width; stroke.lineCap = .round; stroke.lineJoin = .round
        return stroke
    }
    /// A closed shape between `points`, its corners rounded.
    private func fill(_ points: [CGPoint], corner: CGFloat = 0, _ color: NSColor) -> CAShapeLayer {
        let path = CGMutablePath(), last = points[points.count-1]
        path.move(to: CGPoint(x: (last.x+points[0].x)/2, y: (last.y+points[0].y)/2))
        for (index, point) in points.enumerated() { path.addArc(tangent1End: point, tangent2End: points[(index+1)%points.count], radius: corner) }
        path.closeSubpath()
        let fill = CAShapeLayer(); fill.path = path; fill.contentsScale = 2; fill.fillColor = color.cgColor; return fill
    }
    /// Words that are part of the picture, `mid` down to their middle.
    private func words(_ text: String, _ font: NSFont, _ color: NSColor, x: CGFloat, mid: CGFloat) -> CATextLayer {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]), size = string.size(), height = ceil(size.height)
        let words = CATextLayer(); words.string = string; words.contentsScale = 2
        words.frame = NSRect(x: x, y: mid-height/2, width: ceil(size.width)+2, height: height); return words
    }
    private func glyph(_ icon: String, _ size: CGFloat, at middle: CGPoint, _ color: NSColor) {
        let glyph = NSImageView(image: TablerIcon.image(icon, size: size)); glyph.contentTintColor = color; glyph.imageScaling = .scaleNone
        glyph.setAccessibilityElement(false); glyph.frame = NSRect(x: middle.x-size/2, y: middle.y-size/2, width: size, height: size); stage.addSubview(glyph)
    }
    /// What stands on the picture: a file, a device. One further back is fainter.
    private func paper(_ frame: NSRect, radius: CGFloat, front: Bool = true) -> CALayer {
        let paper = block(frame, dark ? NSColor(hex: front ? 0x4A4A4C : 0x3E3E40) : .white.withAlphaComponent(front ? 1 : 0.6), radius: radius)
        paper.cornerCurve = .continuous; if front { paper.cast(Lift.raised.shadow(dark: dark)) }
        return paper
    }
    /// Lines of text, as wide as given, 9 pt apart.
    private func text(_ widths: [CGFloat], in paper: CALayer, x: CGFloat, y: CGFloat, _ color: NSColor) {
        for (index, width) in widths.enumerated() { paper.addSublayer(block(NSRect(x: x, y: y+CGFloat(index)*9, width: width, height: 4), color, radius: 2)) }
    }
    /// The tile a call shows you in, with your voice's level in its corner, or, for the camera
    /// alone, you in its viewfinder.
    private func person(speaking: Bool) {
        let tile = solid(NSRect(x: 64, y: 16, width: 160, height: 96), radius: 12), white = NSColor.white
        tile.masksToBounds = true
        for frame in [NSRect(x: 62, y: 20, width: 36, height: 36), NSRect(x: 42, y: 62, width: 76, height: 76)] {
            tile.addSublayer(block(frame, white.withAlphaComponent(0.92), radius: frame.width/2))
        }
        if speaking {
            let level = block(NSRect(x: 8, y: 68, width: 34, height: 20), .black.withAlphaComponent(0.45), radius: 10)
            for (index, height) in [CGFloat(5), 11, 7, 12, 5].enumerated() { level.addSublayer(block(NSRect(x: 7+CGFloat(index)*4.5, y: (20-height)/2, width: 2.5, height: height), white, radius: 1)) }
            tile.addSublayer(level)
        } else {
            let corners = CGMutablePath(), box = CGRect(x: 10, y: 10, width: 140, height: 76), arm: CGFloat = 12, bend: CGFloat = 5
            for (x, y, right, down) in [(box.minX, box.minY, CGFloat(1), CGFloat(1)), (box.maxX, box.minY, -1, 1), (box.maxX, box.maxY, -1, -1), (box.minX, box.maxY, 1, -1)] {
                corners.move(to: CGPoint(x: x, y: y+down*arm))
                corners.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x+right*arm, y: y), radius: bend)
                corners.addLine(to: CGPoint(x: x+right*arm, y: y))
            }
            tile.addSublayer(stroke(corners, white.withAlphaComponent(0.85), width: 2))
        }
        stage.layer?.addSublayer(tile)
    }
    /// Your voice, either side of the microphone that hears it.
    private func voice() {
        let middle = CGPoint(x: Self.size.width/2, y: Self.size.height/2)
        // Louder by the microphone, though no voice is the same either side.
        let sides: [(CGFloat, [CGFloat])] = [(-1, [26, 46, 32, 58, 38, 22, 34, 16, 24, 10, 14]), (1, [34, 58, 28, 44, 22, 36, 16, 26, 18, 12, 8])]
        for (side, heights) in sides {
            for (index, height) in heights.enumerated() {
                let fade = 0.62*(1-CGFloat(index)/CGFloat(heights.count))+0.08
                stage.layer?.addSublayer(block(NSRect(x: middle.x+side*(48+CGFloat(index)*9)-2, y: middle.y-height/2, width: 4, height: height), accent.withAlphaComponent(fade), radius: 2))
            }
        }
        stage.layer?.addSublayer(solid(NSRect(x: middle.x-34, y: middle.y-34, width: 68, height: 68), radius: 34))
        glyph(TablerIcon.microphone, 32, at: middle, .white)
    }
    /// You, on a map.
    private func map() {
        let you = CGPoint(x: Self.size.width/2, y: 66)
        // A park fills the block between three roads, up to their edges.
        let green = CGMutablePath(); green.addLines(between: [CGPoint(x: 176.6, y: -10), CGPoint(x: 256, y: -10), CGPoint(x: 266, y: 37.5), CGPoint(x: 191, y: 53.3)]); green.closeSubpath()
        let park = CAShapeLayer(); park.path = green; park.contentsScale = 2; park.fillColor = SiteCapability.camera.hue(theme).withAlphaComponent(dark ? 0.22 : 0.2).cgColor
        let river = CGMutablePath(); river.move(to: CGPoint(x: -20, y: 70)); river.addCurve(to: CGPoint(x: 96, y: 150), control1: CGPoint(x: 34, y: 62), control2: CGPoint(x: 40, y: 128))
        let main = CGMutablePath(); main.addLines(between: [CGPoint(x: -10, y: 100), CGPoint(x: 300, y: 35)]); main.move(to: CGPoint(x: 172, y: -10)); main.addLine(to: CGPoint(x: 206, y: 140))
        let small = CGMutablePath()
        for (from, to) in [(CGPoint(x: -10, y: 44), CGPoint(x: 175, y: 5)), (CGPoint(x: 62, y: -10), CGPoint(x: 94, y: 140)), (CGPoint(x: 118, y: -10), CGPoint(x: 150, y: 140)),
                           (CGPoint(x: 90.5, y: 124), CGPoint(x: 300, y: 80)), (CGPoint(x: 258, y: -10), CGPoint(x: 290, y: 140)), (CGPoint(x: 16, y: -10), CGPoint(x: 34, y: 91))] {
            small.move(to: from); small.addLine(to: to)
        }
        // Faded together, so that where they cross is no brighter.
        let roads = CALayer(); roads.frame = stage.bounds; roads.opacity = dark ? 0.14 : 1
        roads.addSublayer(stroke(small, .white, width: 4)); roads.addSublayer(stroke(main, .white, width: 9))
        for layer in [park, stroke(river, accent.withAlphaComponent(dark ? 0.3 : 0.26), width: 24), roads] { stage.layer?.addSublayer(layer) }
        func round(_ side: CGFloat) -> NSRect { NSRect(x: you.x-side/2, y: you.y-side/2, width: side, height: side) }
        stage.layer?.addSublayer(block(round(76), accent.withAlphaComponent(dark ? 0.26 : 0.18), radius: 38))
        let rim = block(round(30), .white, radius: 15); rim.cast(Lift.raised.shadow(dark: false)); stage.layer?.addSublayer(rim)
        stage.layer?.addSublayer(solid(round(22), radius: 11))
    }
    /// The site's notification, over another.
    private func notification() {
        let ink = PermissionCard.ink(theme), muted = PermissionCard.muted(theme)
        for front in [false, true] {
            let note = Surface(color: dark ? NSColor(hex: front ? 0x4A4A4C : 0x3E3E40) : .white.withAlphaComponent(front ? 1 : 0.6), radius: 12)
            note.layer?.cornerCurve = .continuous; note.frame = front ? NSRect(x: 28, y: 30, width: 232, height: 56) : NSRect(x: 46, y: 50, width: 196, height: 54)
            stage.addSubview(note)
            guard front else { continue }
            note.cast(Lift.raised.shadow(dark: dark)); note.clipsToBounds = false
            let icon = NSImageView(image: favicon ?? TablerIcon.image(TablerIcon.bellWithClapper, size: 24)); icon.contentTintColor = accent
            // Most sites' icons are 32 pixels, made for 16 points, and blur much larger than this.
            let side: CGFloat = favicon.map { FaviconImage.pixels($0) >= 56 } == false ? 20 : 28
            icon.imageScaling = .scaleProportionallyUpOrDown; icon.frame = NSRect(x: 26-side/2, y: 28-side/2, width: side, height: side); note.addSubview(icon)
            let now = label("now", size: 11, color: muted), site = label(host, size: 12, weight: .medium, color: ink)
            site.lineBreakMode = .byTruncatingHead; site.cell?.usesSingleLineMode = true
            let nowWidth = ceil(now.fittingSize.width)+1
            for (field, x, width) in [(now, 232-12-nowWidth, nowWidth), (site, 50, 232-12-nowWidth-8-50)] {
                let height = ceil(field.fittingSize.height); field.setAccessibilityElement(false)
                field.frame = NSRect(x: x, y: (20-height/2).rounded(), width: width, height: height); note.addSubview(field)
            }
            icon.setAccessibilityElement(false)
            let words = Surface(color: PermissionCard.quiet(theme), radius: 4); words.frame = NSRect(x: 52, y: 33, width: 150, height: 8); note.addSubview(words)
        }
    }
    /// Several files, on their way down.
    private func files() {
        let line = accent.withAlphaComponent(dark ? 0.5 : 0.32), middle = Self.size.width/2
        for (side, tilt) in [(CGFloat(-1), CGFloat(-0.2)), (1, 0.2)] {
            let file = paper(NSRect(x: middle+side*46-28, y: 22, width: 56, height: 72), radius: 8, front: false)
            if side < 0 { file.addSublayer(block(NSRect(x: 8, y: 9, width: 40, height: 28), line, radius: 4)); text([40, 26], in: file, x: 8, y: 44, line) }
            else { text([40, 32, 40, 22], in: file, x: 8, y: 11, line) }
            file.setAffineTransform(CGAffineTransform(rotationAngle: tilt)); stage.layer?.addSublayer(file)
        }
        let file = paper(NSRect(x: middle-31, y: 13, width: 62, height: 80), radius: 8); text([44, 36, 44, 28], in: file, x: 9, y: 13, line); stage.layer?.addSublayer(file)
        let arrow = CGPoint(x: middle, y: 92), rim = block(NSRect(x: arrow.x-22, y: arrow.y-22, width: 44, height: 44), .white, radius: 22); rim.cast(Lift.raised.shadow(dark: false))
        stage.layer?.addSublayer(rim); stage.layer?.addSublayer(solid(NSRect(x: arrow.x-19, y: arrow.y-19, width: 38, height: 38), radius: 19))
        glyph(TablerIcon.arrowDown, 22, at: arrow, .white)
    }
    /// A word you've copied, still selected, among others.
    private func clipboard() {
        for (y, widths) in [(CGFloat(13), [CGFloat(70), 96, 48]), (110, [104, 56, 60])] {
            var x: CGFloat = 26
            for width in widths { stage.layer?.addSublayer(block(NSRect(x: x, y: y, width: width, height: 5), accent.withAlphaComponent(dark ? 0.26 : 0.18), radius: 2.5)); x += width+11 }
        }
        let middle = Self.size.width/2, word = words("Copied", .systemFont(ofSize: 46, weight: .semibold), dark ? .white : deep(0.45), x: 0, mid: 64)
        word.frame.origin.x = middle-word.frame.width/2
        let selected = NSRect(x: word.frame.minX-4, y: 34, width: word.frame.width+8, height: 60)
        stage.layer?.addSublayer(block(selected, accent.withAlphaComponent(dark ? 0.38 : 0.26), radius: 0)); stage.layer?.addSublayer(word)
        for (x, ball) in [(selected.minX, selected.minY-5), (selected.maxX, selected.maxY+5)] {
            stage.layer?.addSublayer(block(NSRect(x: x-1.5, y: selected.minY, width: 3, height: selected.height), accent, radius: 0))
            stage.layer?.addSublayer(block(NSRect(x: x-6.5, y: ball-6.5, width: 13, height: 13), accent, radius: 6.5))
        }
    }
    /// The devices in a living room: a speaker, a television, and a lamp lighting the wall.
    private func network() {
        let shelf: CGFloat = 104, metal = deep(0.25), stem = deep(0.15), white = NSColor.white
        let glow = CAGradientLayer(); glow.type = .radial; glow.frame = NSRect(x: 169, y: -12, width: 120, height: 120); glow.startPoint = CGPoint(x: 0.5, y: 0.5); glow.endPoint = CGPoint(x: 1, y: 1)
        glow.colors = [white.withAlphaComponent(dark ? 0.2 : 0.95).cgColor, white.withAlphaComponent(0).cgColor]
        stage.layer?.addSublayer(glow); stage.layer?.addSublayer(block(NSRect(x: 0, y: shelf, width: Self.size.width, height: Self.size.height-shelf), accent.withAlphaComponent(0.2), radius: 0))
        let speaker = solid(NSRect(x: 34, y: 48, width: 36, height: 56), radius: 8, from: accent.blended(withFraction: 0.1, of: .white), to: deep(0.32))
        for (frame, color) in [(NSRect(x: 12, y: 8, width: 12, height: 12), white.withAlphaComponent(0.55)), (NSRect(x: 7, y: 26, width: 22, height: 22), white.withAlphaComponent(0.9)), (NSRect(x: 13, y: 32, width: 10, height: 10), deep(0.1))] {
            speaker.addSublayer(block(frame, color, radius: frame.width/2))
        }
        let television = solid(NSRect(x: 84, y: 20, width: 116, height: 72), radius: 8)
        let screen = block(NSRect(x: 5, y: 5, width: 106, height: 62), .black.withAlphaComponent(dark ? 0.32 : 0.26), radius: 4); screen.cornerCurve = .continuous; screen.masksToBounds = true
        screen.addSublayer(fill([CGPoint(x: 52, y: -8), CGPoint(x: 92, y: -8), CGPoint(x: 46, y: 80), CGPoint(x: 6, y: 80)], white.withAlphaComponent(0.09))); television.addSublayer(screen)
        let parts = [speaker, television, block(NSRect(x: 137, y: 92, width: 10, height: 9), metal, radius: 0), block(NSRect(x: 116, y: 100, width: 52, height: 4), metal, radius: 2),
                     block(NSRect(x: 227.5, y: 60, width: 3, height: 40), stem, radius: 0), block(NSRect(x: 216, y: 100, width: 26, height: 4), stem, radius: 2),
                     fill([CGPoint(x: 219, y: 34), CGPoint(x: 239, y: 34), CGPoint(x: 250, y: 64), CGPoint(x: 208, y: 64)], corner: 3, accent.blended(withFraction: dark ? 0.35 : 0.42, of: .white) ?? accent)]
        for part in parts { stage.layer?.addSublayer(part) }
    }
    /// An app on this Mac: Terminal, running what a page talks to.
    private func apps() {
        let behind = paper(NSRect(x: 78, y: 16, width: 178, height: 130), radius: 12, front: false), white = NSColor.white
        let window = solid(NSRect(x: 34, y: 28, width: 190, height: 124), radius: 12, from: dark ? NSColor(hex: 0x4B5769) : deep(0.18), to: dark ? NSColor(hex: 0x2B323D) : deep(0.55)); window.cast(Lift.raised.shadow(dark: dark))
        for index in 0..<3 { window.addSublayer(block(NSRect(x: 12+CGFloat(index)*13, y: 11, width: 8, height: 8), white.withAlphaComponent(0.42), radius: 4)) }
        let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium), prompt = white.withAlphaComponent(0.5)
        for (text, color, x, mid) in [("$", prompt, CGFloat(13), CGFloat(44)), ("npm start", white, 29, 44), ("localhost:3000", white.withAlphaComponent(0.72), 29, 64), ("$", prompt, 13, 84)] {
            window.addSublayer(words(text, mono, color, x: x, mid: mid))
        }
        window.addSublayer(block(NSRect(x: 30, y: 76, width: 8, height: 16), white.withAlphaComponent(0.9), radius: 0))
        stage.layer?.addSublayer(behind); stage.layer?.addSublayer(window)
    }
}
