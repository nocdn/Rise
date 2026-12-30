import AppKit
@testable import Rise

// Other pictures for three of the permission cards, six each, in the colours they already have:
// the clipboard, the devices on your network, and the apps on your Mac. PictureIdeasSheet.swift
// photographs them on real cards. The app has the clipboard's third, the network's fifth and the
// Mac's second, chosen 30 December 2026.

extension TablerIcon {
    static let television = "M3 9a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM16 3l-4 4l-4-4"
    static let printer = "M17 17h2a2 2 0 0 0 2-2v-4a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v4a2 2 0 0 0 2 2h2M17 9V5a2 2 0 0 0-2-2H9a2 2 0 0 0-2 2v4M7 15a2 2 0 0 1 2-2h6a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2H9a2 2 0 0 1-2-2z"
    static let bulb = "M3 12h1M12 3v1M20 12h1M5.6 5.6l.7.7M18.4 5.6l-.7.7M9 16a5 5 0 1 1 6 0a3.5 3.5 0 0 0-1 3a2 2 0 0 1-4 0a3.5 3.5 0 0 0-1-3M9.7 17h4.6"
    static let speaker = "M5 5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2zM9 14a3 3 0 1 0 6 0a3 3 0 0 0-6 0M12 7v.01"
    static let terminal = "M5 7l5 5l-5 5M12 19h7"
    static let music = "M3 17a3 3 0 1 0 6 0a3 3 0 0 0-6 0M13 17a3 3 0 1 0 6 0a3 3 0 0 0-6 0M9 17V4h10v13M9 8h10"
}

@MainActor struct PictureIdea {
    let name: String, draw: @MainActor (Sketch) -> Void
    static func all(_ capability: SiteCapability) -> [PictureIdea] {
        switch capability {
        case .clipboard: return clipboard
        case .localNetwork: return network
        default: return mac
        }
    }
}

/// A picture's paper and pens, 288 by 128 with y down, drawn with what the app's own pictures are.
@MainActor final class Sketch {
    let stage = CALayer(), theme: RiseTheme, accent: NSColor
    let size = PermissionPicture.size
    var dark: Bool { theme.isDark }
    var middle: CGPoint { CGPoint(x: size.width/2, y: size.height/2) }
    /// The accent, darkened: a keyboard's side, a window's title bar.
    func deep(_ fraction: CGFloat = 0.35) -> NSColor { accent.blended(withFraction: fraction, of: .black) ?? accent }
    func pale(_ fraction: CGFloat) -> NSColor { accent.blended(withFraction: fraction, of: .white) ?? accent }
    func tint(_ alpha: CGFloat) -> NSColor { accent.withAlphaComponent(alpha) }
    /// Lines of writing on paper.
    var line: NSColor { tint(dark ? 0.5 : 0.32) }
    /// Words on the accent, as Allow's own are.
    var onAccent: NSColor { dark ? NSColor(hex: 0x141414) : .white }
    var ink: NSColor { PermissionCard.ink(theme) }
    var muted: NSColor { PermissionCard.muted(theme) }
    init(_ capability: SiteCapability, theme: RiseTheme) {
        self.theme = theme; accent = capability.hue(theme)
        stage.frame = NSRect(origin: .zero, size: size)
    }
    @discardableResult func put<L: CALayer>(_ layer: L, in parent: CALayer? = nil) -> L { (parent ?? stage).addSublayer(layer); return layer }
    @discardableResult func block(_ frame: NSRect, _ color: NSColor, _ radius: CGFloat, in parent: CALayer? = nil) -> CALayer {
        let block = CALayer(); block.frame = frame; block.cornerRadius = radius; block.backgroundColor = color.cgColor
        if radius < min(frame.width, frame.height)/2 { block.cornerCurve = .continuous }
        return put(block, in: parent)
    }
    @discardableResult func solid(_ frame: NSRect, _ radius: CGFloat, from top: NSColor? = nil, to bottom: NSColor? = nil, in parent: CALayer? = nil) -> CAGradientLayer {
        let solid = CAGradientLayer(); solid.frame = frame; solid.cornerRadius = radius
        if radius < min(frame.width, frame.height)/2 { solid.cornerCurve = .continuous }
        solid.colors = [top ?? pale(0.25), bottom ?? deep(0.2)].map(\.cgColor)
        return put(solid, in: parent)
    }
    @discardableResult func paper(_ frame: NSRect, _ radius: CGFloat, front: Bool = true, in parent: CALayer? = nil) -> CALayer {
        let paper = block(frame, dark ? NSColor(hex: front ? 0x4A4A4C : 0x3E3E40) : .white.withAlphaComponent(front ? 1 : 0.6), radius, in: parent)
        if front { lift(paper) }
        return paper
    }
    func lift(_ layer: CALayer) { layer.cast(Lift.raised.shadow(dark: dark)) }
    @discardableResult func stroke(_ path: CGPath, _ color: NSColor, _ width: CGFloat, in parent: CALayer? = nil) -> CAShapeLayer {
        let stroke = CAShapeLayer(); stroke.frame = (parent ?? stage).bounds; stroke.path = path; stroke.contentsScale = 2
        stroke.fillColor = nil; stroke.strokeColor = color.cgColor; stroke.lineWidth = width; stroke.lineCap = .round; stroke.lineJoin = .round
        return put(stroke, in: parent)
    }
    @discardableResult func fill(_ path: CGPath, _ color: NSColor, in parent: CALayer? = nil) -> CAShapeLayer {
        let fill = CAShapeLayer(); fill.frame = (parent ?? stage).bounds; fill.path = path; fill.contentsScale = 2; fill.fillColor = color.cgColor
        return put(fill, in: parent)
    }
    /// One of Tabler's icons, or a tab group's by name.
    @discardableResult func glyph(_ icon: String, _ side: CGFloat, at middle: CGPoint, _ color: NSColor, weight: CGFloat = 2, in parent: CALayer? = nil) -> CAShapeLayer {
        let data = TabGroupIcons.all.first { $0.name == icon }?.outline ?? icon
        var place = CGAffineTransform(translationX: middle.x-side/2, y: middle.y-side/2).scaledBy(x: side/24, y: side/24)
        return stroke(TablerIcon.path(data).copy(using: &place)!, color, weight*side/24, in: parent)
    }
    @discardableResult func words(_ text: String, _ font: NSFont, _ color: NSColor, x: CGFloat, mid: CGFloat, align: CATextLayerAlignmentMode = .left, in parent: CALayer? = nil) -> CATextLayer {
        let words = CATextLayer(), string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        words.string = string; words.contentsScale = 2; let size = string.size(), width = ceil(size.width)+2, height = ceil(size.height)
        words.frame = NSRect(x: align == .left ? x : align == .right ? x-width : x-width/2, y: mid-height/2, width: width, height: height)
        return put(words, in: parent)
    }
    func lines(_ widths: [CGFloat], x: CGFloat, y: CGFloat, step: CGFloat = 9, thick: CGFloat = 4, _ color: NSColor, in parent: CALayer? = nil) {
        for (index, width) in widths.enumerated() { block(NSRect(x: x, y: y+CGFloat(index)*step, width: width, height: thick), color, thick/2, in: parent) }
    }
    func round(_ middle: CGPoint, _ side: CGFloat) -> NSRect { NSRect(x: middle.x-side/2, y: middle.y-side/2, width: side, height: side) }
    func tilt(_ layer: CALayer, _ degrees: CGFloat) { layer.setAffineTransform(CGAffineTransform(rotationAngle: degrees * .pi/180)); layer.allowsEdgeAntialiasing = true }
    /// A closed shape with rounded corners.
    func shape(_ points: [CGPoint], _ radius: CGFloat) -> CGPath {
        let path = CGMutablePath(), last = points[points.count-1]
        path.move(to: CGPoint(x: (last.x+points[0].x)/2, y: (last.y+points[0].y)/2))
        for (index, point) in points.enumerated() { path.addArc(tangent1End: point, tangent2End: points[(index+1)%points.count], radius: radius) }
        path.closeSubpath(); return path
    }
    func arcs(_ middle: CGPoint, _ radii: [CGFloat], toward angle: CGFloat, spread: CGFloat, _ colors: [NSColor], width: CGFloat) {
        for (radius, color) in zip(radii, colors) {
            let arc = CGMutablePath(), from = (angle-spread) * .pi/180, to = (angle+spread) * .pi/180
            arc.addArc(center: middle, radius: radius, startAngle: from, endAngle: to, clockwise: false); stroke(arc, color, width)
        }
    }
    /// A photo: the sun over hills.
    func photo(_ frame: NSRect, _ radius: CGFloat, in parent: CALayer? = nil) {
        let photo = solid(frame, radius, from: pale(dark ? 0.1 : 0.45), to: accent, in: parent); photo.masksToBounds = true
        let w = frame.width, h = frame.height
        block(NSRect(x: w*0.66, y: h*0.16, width: h*0.25, height: h*0.25), .white.withAlphaComponent(0.92), h*0.125, in: photo)
        fill(shape([CGPoint(x: w*0.72, y: h*0.42), CGPoint(x: w*1.35, y: h*1.2), CGPoint(x: w*0.1, y: h*1.2)], 6), .white.withAlphaComponent(0.4), in: photo)
        fill(shape([CGPoint(x: w*0.32, y: h*0.36), CGPoint(x: w*0.95, y: h*1.25), CGPoint(x: -w*0.32, y: h*1.25)], 7), .white.withAlphaComponent(0.88), in: photo)
    }
}

// MARK: The clipboard

@MainActor extension PictureIdea {
    static let clipboard: [PictureIdea] = [
        PictureIdea(name: "Paste menu") { s in
            // A page, with the menu open over it.
            for (index, width) in [CGFloat(214), 240, 188, 236, 204, 228, 160].enumerated() { s.block(NSRect(x: 24, y: 10+CGFloat(index)*18, width: width, height: 5), s.tint(s.dark ? 0.24 : 0.17), 2.5) }
            let menu = s.paper(NSRect(x: 70, y: 17, width: 148, height: 94), 11), font = NSFont.systemFont(ofSize: 13), bold = NSFont.systemFont(ofSize: 13, weight: .medium)
            for (index, row) in [("Cut", "⌘X"), ("Copy", "⌘C"), ("Paste", "⌘V")].enumerated() {
                let mid = 19+CGFloat(index)*28, chosen = index == 2
                if chosen { s.solid(NSRect(x: 6, y: mid-13, width: 136, height: 26), 6, in: menu) }
                s.words(row.0, chosen ? bold : font, chosen ? s.onAccent : s.ink, x: 17, mid: mid, in: menu)
                s.words(row.1, chosen ? bold : font, chosen ? s.onAccent.withAlphaComponent(0.8) : s.muted, x: 132, mid: mid, align: .right, in: menu)
            }
            // The pointer, on Paste.
            let arrow = CGMutablePath(); arrow.addLines(between: [(0, 0), (0, 16.4), (3.8, 12.9), (6.4, 18.8), (9.2, 17.6), (6.7, 11.8), (11.8, 11.4)].map { CGPoint(x: 146+$0.0*1.25, y: 92+$0.1*1.25) }); arrow.closeSubpath()
            let pointer = s.fill(arrow, NSColor(hex: 0x1C1C1E)); pointer.strokeColor = NSColor.white.cgColor; pointer.lineWidth = 1.6; pointer.lineJoin = .round
            pointer.shadowOpacity = 0.3; pointer.shadowRadius = 2; pointer.shadowOffset = CGSize(width: 0, height: 1)
        },
        PictureIdea(name: "⌘V") { s in
            for (index, legend) in ["⌘", "V"].enumerated() {
                let main = index == 1, x = s.middle.x+(main ? 6 : -84), frame = NSRect(x: x, y: 22, width: 78, height: 76)
                let side = s.block(frame.offsetBy(dx: 0, dy: 7), main ? s.deep(0.42) : s.dark ? NSColor(hex: 0x2C2C2E) : s.accent.blended(withFraction: 0.62, of: .white)!, 17); s.lift(side)
                if main { s.solid(frame, 17, from: s.pale(0.22), to: s.accent) } else { s.block(frame, s.dark ? NSColor(hex: 0x4A4A4C) : .white, 17) }
                let system = NSFont.systemFont(ofSize: main ? 36 : 34, weight: .medium), font = main ? NSFont(descriptor: system.fontDescriptor.withDesign(.rounded)!, size: 36)! : system
                s.words(legend, font, main ? s.onAccent : s.dark ? s.accent : s.deep(0.1), x: frame.midX, mid: frame.midY, align: .center)
            }
        },
        PictureIdea(name: "Selected word") { s in
            for (y, widths) in [(CGFloat(13), [CGFloat(70), 96, 48]), (110, [104, 56, 60])] {
                var x: CGFloat = 26; for width in widths { s.block(NSRect(x: x, y: y, width: width, height: 5), s.tint(s.dark ? 0.26 : 0.18), 2.5); x += width+11 }
            }
            let font = NSFont.systemFont(ofSize: 46, weight: .semibold), width = ceil(("Copied" as NSString).size(withAttributes: [.font: font]).width), left = s.middle.x-width/2-5, right = s.middle.x+width/2+5
            s.block(NSRect(x: left, y: 34, width: right-left, height: 60), s.tint(s.dark ? 0.38 : 0.26), 0)
            s.words("Copied", font, s.dark ? .white : s.deep(0.45), x: s.middle.x, mid: 64, align: .center)
            for (x, ball) in [(left, CGFloat(29)), (right, 99)] {
                s.block(NSRect(x: x-1.5, y: 34, width: 3, height: 60), s.accent, 0); s.block(s.round(CGPoint(x: x, y: ball), 13), s.accent, 6.5)
            }
        },
        PictureIdea(name: "Copy") { s in
            let side: CGFloat = 72, back = NSRect(x: s.middle.x-side/2-15, y: s.middle.y-side/2-13, width: side, height: side)
            s.block(back, s.tint(s.dark ? 0.4 : 0.34), 18)
            let front = s.solid(back.offsetBy(dx: 30, dy: 26), 18); s.lift(front)
            s.lines([38, 28, 34], x: 17, y: 21, step: 13, thick: 5, .white.withAlphaComponent(0.92), in: front)
        },
        PictureIdea(name: "A photo and a note") { s in
            let note = s.paper(NSRect(x: 150, y: 20, width: 76, height: 84), 9)
            s.lines([50, 42, 50, 34, 46, 24], x: 13, y: 15, step: 10.5, thick: 4, s.line, in: note); s.tilt(note, 9)
            let print = s.paper(NSRect(x: 60, y: 22, width: 112, height: 86), 9)
            s.photo(NSRect(x: 6, y: 6, width: 100, height: 74), 5, in: print); s.tilt(print, -6)
        },
        PictureIdea(name: "Things you’ve copied") { s in
            @MainActor func tile(_ x: CGFloat, _ side: CGFloat, front: Bool = false) -> CALayer { s.paper(NSRect(x: x-side/2, y: s.middle.y-side/2, width: side, height: side), front ? 18 : 15, front: front) }
            let mid = s.middle.x
            for x in [mid-170, mid+170] { let far = tile(x, 72); s.lines([40, 30, 40], x: 16, y: 20, step: 12, s.tint(0.25), in: far) }
            let photo = tile(mid-91, 72); s.photo(NSRect(x: 7, y: 7, width: 58, height: 58), 9, in: photo); photo.sublayers?.last?.opacity = 0.75
            let link = tile(mid+91, 72); s.glyph(TablerIcon.link, 32, at: CGPoint(x: 36, y: 36), s.tint(0.8), in: link)
            let text = tile(mid, 92, front: true); let system = NSFont.systemFont(ofSize: 40, weight: .semibold)
            s.words("Aa", system, s.accent, x: 46, mid: 45, align: .center, in: text)
        },
    ]
}

// MARK: The devices on your network

@MainActor extension PictureIdea {
    static let network: [PictureIdea] = [
        PictureIdea(name: "Nearby") { s in
            let you = CGPoint(x: s.middle.x, y: 112)
            for radius in [CGFloat(174), 134, 96, 58] {
                let ring = s.block(s.round(you, radius*2), s.tint(s.dark ? 0.09 : 0.075), radius); ring.borderWidth = 1; ring.borderColor = s.tint(0.16).cgColor
            }
            for (icon, place, side) in [(TablerIcon.television, CGPoint(x: 53, y: 82), CGFloat(38)), (TablerIcon.printer, CGPoint(x: 90, y: 32.5), 34), (TablerIcon.bulb, CGPoint(x: 186, y: 26), 34), (TablerIcon.speaker, CGPoint(x: 255, y: 37), 38)] {
                s.paper(s.round(place, side), side/2); s.glyph(icon, side*0.53, at: place, s.accent)
            }
            let hub = s.solid(s.round(you, 72), 36); s.lift(hub); s.glyph(TablerIcon.laptop, 34, at: CGPoint(x: you.x, y: 104), .white)
        },
        PictureIdea(name: "Signal") { s in
            let radii = (0..<6).map { 50+CGFloat($0)*17 }, colors = (0..<6).map { s.tint(0.66*(1-CGFloat($0)/6)+0.05) }
            for angle in [CGFloat(0), 180] { s.arcs(s.middle, radii, toward: angle, spread: 34, colors, width: 4.5) }
            s.solid(s.round(s.middle, 68), 34); s.glyph(TablerIcon.wifi, 34, at: CGPoint(x: s.middle.x, y: s.middle.y-1), .white)
        },
        PictureIdea(name: "List of devices") { s in
            let list = s.paper(NSRect(x: 36, y: 18, width: 216, height: 160), 12)
            for (index, row) in [(TablerIcon.television, "Living Room TV"), (TablerIcon.speaker, "Kitchen Speaker"), (TablerIcon.printer, "Printer")].enumerated() {
                let mid = 24+CGFloat(index)*38
                let tile = s.solid(NSRect(x: 11, y: mid-13, width: 26, height: 26), 7, in: list); s.glyph(row.0, 16, at: CGPoint(x: 13, y: 13), .white, in: tile)
                s.words(row.1, .systemFont(ofSize: 13, weight: .medium), s.ink, x: 47, mid: mid, in: list)
                s.glyph(TablerIcon.wifi, 16, at: CGPoint(x: 195, y: mid-1), s.tint(0.8), in: list)
                if index < 2 { s.block(NSRect(x: 47, y: mid+18.5, width: 157, height: 1), s.tint(0.16), 0, in: list) }
            }
        },
        PictureIdea(name: "Home") { s in
            let ground: CGFloat = 112
            @MainActor func house(_ x: CGFloat, _ wide: CGFloat, _ wall: CGFloat, _ roof: CGFloat) -> CGPath {
                s.shape([CGPoint(x: x, y: ground-wall-roof), CGPoint(x: x+wide/2, y: ground-wall), CGPoint(x: x+wide/2, y: ground), CGPoint(x: x-wide/2, y: ground), CGPoint(x: x-wide/2, y: ground-wall)], 7)
            }
            for (x, wide, wall, roof) in [(CGFloat(46), CGFloat(56), CGFloat(34), CGFloat(24)), (242, 56, 34, 24)] {
                s.fill(house(x, wide, wall, roof), s.tint(s.dark ? 0.3 : 0.22)); for dx in [CGFloat(-11), 3] { s.block(NSRect(x: x+dx, y: ground-28, width: 8, height: 10), s.dark ? .black.withAlphaComponent(0.25) : .white.withAlphaComponent(0.7), 2) }
            }
            s.block(NSRect(x: 0, y: ground, width: 288, height: 16), s.tint(s.dark ? 0.16 : 0.13), 0)
            s.block(NSRect(x: 172, y: 24, width: 13, height: 34), s.deep(0.12), 3)
            let home = s.solid(NSRect(x: 0, y: 8, width: 288, height: 104), 0), mask = CAShapeLayer(), wall = house(s.middle.x, 116, 58, 44)
            var up = CGAffineTransform(translationX: 0, y: -8); mask.path = wall.copy(using: &up); home.mask = mask
            s.glyph(TablerIcon.wifi, 46, at: CGPoint(x: s.middle.x, y: 71), .white)
        },
        PictureIdea(name: "Living room") { s in
            let shelf: CGFloat = 104
            // The lamp's light, on the wall behind it.
            let glow = CAGradientLayer(); glow.type = .radial; glow.frame = s.round(CGPoint(x: 229, y: 48), 120); glow.startPoint = CGPoint(x: 0.5, y: 0.5); glow.endPoint = CGPoint(x: 1, y: 1)
            glow.colors = [NSColor.white.withAlphaComponent(s.dark ? 0.2 : 0.95).cgColor, NSColor.white.withAlphaComponent(0).cgColor]; s.put(glow)
            s.block(NSRect(x: 0, y: shelf, width: 288, height: 24), s.tint(s.dark ? 0.2 : 0.2), 0)
            let set = s.solid(NSRect(x: 84, y: 20, width: 116, height: 72), 9), screen = s.block(NSRect(x: 5, y: 5, width: 106, height: 62), .black.withAlphaComponent(s.dark ? 0.32 : 0.26), 5, in: set); screen.masksToBounds = true
            s.fill(s.shape([CGPoint(x: 52, y: -8), CGPoint(x: 92, y: -8), CGPoint(x: 46, y: 80), CGPoint(x: 6, y: 80)], 0.1), .white.withAlphaComponent(0.09), in: screen)
            s.block(NSRect(x: 137, y: 92, width: 10, height: 9), s.deep(0.25), 0); s.block(NSRect(x: 116, y: 100, width: 52, height: 4), s.deep(0.25), 2)
            let box = s.solid(NSRect(x: 34, y: 48, width: 36, height: 56), 7, from: s.pale(0.1), to: s.deep(0.32))
            s.block(NSRect(x: 12, y: 8, width: 12, height: 12), .white.withAlphaComponent(0.55), 6, in: box); s.block(NSRect(x: 7, y: 26, width: 22, height: 22), .white.withAlphaComponent(0.9), 11, in: box); s.block(NSRect(x: 13, y: 32, width: 10, height: 10), s.deep(0.1), 5, in: box)
            s.block(NSRect(x: 227.5, y: 60, width: 3, height: 40), s.deep(0.15), 0); s.block(NSRect(x: 216, y: 100, width: 26, height: 4), s.deep(0.15), 2)
            s.fill(s.shape([CGPoint(x: 219, y: 34), CGPoint(x: 239, y: 34), CGPoint(x: 250, y: 64), CGPoint(x: 208, y: 64)], 3), s.dark ? s.pale(0.35) : s.pale(0.42))
        },
        PictureIdea(name: "Router") { s in
            for (x, lean) in [(CGFloat(92), CGFloat(-9)), (196, 9)] {
                let antenna = CGMutablePath(); antenna.move(to: CGPoint(x: x, y: 84)); antenna.addLine(to: CGPoint(x: x+lean, y: 38)); s.stroke(antenna, s.deep(0.28), 8)
            }
            for (x, w) in [(CGFloat(88), CGFloat(18)), (182, 18)] { s.block(NSRect(x: x, y: 108, width: w, height: 7), s.deep(0.4), 3) }
            let box = s.solid(NSRect(x: 68, y: 76, width: 152, height: 36), 11); s.lift(box)
            for index in 0..<4 { s.block(NSRect(x: 18+CGFloat(index)*13, y: 15, width: 6, height: 6), .white.withAlphaComponent(index < 3 ? 0.95 : 0.4), 3, in: box) }
            s.block(NSRect(x: 98, y: 16.5, width: 36, height: 3), .white.withAlphaComponent(0.3), 1.5, in: box)
            let from = CGPoint(x: s.middle.x, y: 64); s.block(s.round(from, 9), s.accent, 4.5)
            s.arcs(from, [17, 31, 45], toward: -90, spread: 42, [s.tint(0.85), s.tint(0.55), s.tint(0.3)], width: 6)
        },
    ]
}

// MARK: The apps on your Mac

@MainActor extension PictureIdea {
    /// An app's icon: 0 light, 1 the accent, 2 darker.
    private static func app(_ s: Sketch, _ frame: NSRect, _ kind: Int, _ icon: String, share: CGFloat = 0.56, in parent: CALayer? = nil) {
        let radius = frame.width*0.24, white = s.dark ? NSColor(hex: 0xE9ECF1) : .white
        let tile = kind == 0 ? s.solid(frame, radius, from: white, to: white.blended(withFraction: 0.12, of: s.accent), in: parent) : s.solid(frame, radius, from: kind == 1 ? s.pale(0.28) : s.deep(0.12), to: kind == 1 ? s.deep(0.12) : s.deep(0.5), in: parent)
        s.glyph(icon, frame.width*share, at: CGPoint(x: frame.width/2, y: frame.height/2), kind == 0 ? NSColor(hex: 0x5A6B85) : .white, in: tile)
    }
    /// Four rounded squares: apps, as Launchpad has them.
    private static func grid(_ s: Sketch, _ side: CGFloat, at middle: CGPoint, _ color: NSColor, in parent: CALayer? = nil) {
        let each = side*0.43
        for (x, y) in [(CGFloat(0), CGFloat(0)), (1, 0), (0, 1), (1, 1)] { s.block(NSRect(x: middle.x-side/2+x*(side-each), y: middle.y-side/2+y*(side-each), width: each, height: each), color.withAlphaComponent(x == 1 && y == 0 ? 0.55 : 1), each*0.3, in: parent) }
    }
    static let mac: [PictureIdea] = [
        PictureIdea(name: "Dock") { s in
            let sides: [CGFloat] = [34, 42, 60, 42, 34], icons = ["message-circle", TablerIcon.music, TablerIcon.terminal, "calendar", "photo"], kinds = [0, 2, 1, 0, 2], gap: CGFloat = 8
            let wide = sides.reduce(0, +)+gap*4, bar = s.block(NSRect(x: s.middle.x-wide/2-10, y: 48, width: wide+20, height: 54), s.dark ? .white.withAlphaComponent(0.13) : .white.withAlphaComponent(0.72), 17); s.lift(bar)
            bar.borderWidth = 0.5; bar.borderColor = NSColor.white.withAlphaComponent(s.dark ? 0.2 : 0.9).cgColor
            var x = s.middle.x-wide/2
            for (index, side) in sides.enumerated() {
                app(s, NSRect(x: x, y: 93-side, width: side, height: side), kinds[index], icons[index])
                if index == 2 || index == 3 { s.block(s.round(CGPoint(x: x+side/2, y: 97.5), 3.5), s.dark ? .white.withAlphaComponent(0.8) : s.deep(0.2), 1.75) }
                x += side+gap
            }
        },
        PictureIdea(name: "Terminal") { s in
            let behind = s.paper(NSRect(x: 78, y: 16, width: 178, height: 130), 11, front: false); _ = behind
            let window = s.solid(NSRect(x: 34, y: 28, width: 190, height: 124), 11, from: s.dark ? NSColor(hex: 0x4B5769) : s.deep(0.18), to: s.dark ? NSColor(hex: 0x2B323D) : s.deep(0.55)); s.lift(window)
            for index in 0..<3 { s.block(NSRect(x: 12+CGFloat(index)*13, y: 11, width: 8, height: 8), .white.withAlphaComponent(0.42), 4, in: window) }
            let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
            s.words("$", mono, .white.withAlphaComponent(0.5), x: 13, mid: 44, in: window); s.words("npm start", mono, .white, x: 29, mid: 44, in: window)
            s.words("localhost:3000", mono, .white.withAlphaComponent(0.72), x: 29, mid: 64, in: window)
            s.words("$", mono, .white.withAlphaComponent(0.5), x: 13, mid: 84, in: window); s.block(NSRect(x: 30, y: 76, width: 8, height: 16), .white.withAlphaComponent(0.9), 1, in: window)
        },
        PictureIdea(name: "App icons") { s in
            for (offset, side, icon, alpha) in [(CGFloat(-123), CGFloat(36), "calendar", CGFloat(0.4)), (123, 36, "photo", 0.4), (-76, 52, TablerIcon.terminal, 0.8), (76, 52, TablerIcon.music, 0.8)] {
                let tile = s.block(s.round(CGPoint(x: s.middle.x+offset, y: s.middle.y), side), s.dark ? .white.withAlphaComponent(0.2*alpha) : .white.withAlphaComponent(alpha), side*0.25)
                s.glyph(icon, side*0.52, at: CGPoint(x: side/2, y: side/2), s.tint(alpha), in: tile)
            }
            let hero = s.solid(s.round(s.middle, 78), 20); s.lift(hero); grid(s, 38, at: CGPoint(x: 39, y: 39), .white, in: hero)
        },
        PictureIdea(name: "All your apps") { s in
            let field = CALayer(); field.frame = s.stage.bounds; s.put(field)
            let icons = ["calendar", "photo", "message-circle", TablerIcon.music, "folder", TablerIcon.bolt, "camera", "world", "palette", "book", "cloud", "mail"], step: CGFloat = 56, side: CGFloat = 44
            for row in -2...2 { for column in -4...4 {
                if row == 0 && column == 0 { continue }
                let far = hypot(CGFloat(row), CGFloat(column)*0.8), alpha = max(0.16, 0.92-far*0.2)
                let tile = s.block(s.round(CGPoint(x: s.middle.x+CGFloat(column)*step, y: s.middle.y+CGFloat(row)*step), side), s.dark ? .white.withAlphaComponent(0.2*alpha) : .white.withAlphaComponent(alpha), 11, in: field)
                s.glyph(icons[((row+2)*5+column+4)%icons.count], 23, at: CGPoint(x: side/2, y: side/2), s.tint(0.72*alpha), in: tile)
            } }
            let hero = s.solid(s.round(s.middle, 56), 14, in: field); s.lift(hero); s.glyph(TablerIcon.terminal, 32, at: CGPoint(x: 28, y: 28), .white, in: hero)
            s.tilt(field, -11)
        },
        PictureIdea(name: "Your Mac, close up") { s in
            let lid = s.block(NSRect(x: 26, y: 18, width: 236, height: 160), s.dark ? NSColor(hex: 0x17191D) : s.deep(0.62), 15); s.lift(lid)
            let screen = s.solid(NSRect(x: 6, y: 6, width: 224, height: 150), 10, from: s.pale(s.dark ? 0 : 0.5), to: s.accent, in: lid); screen.masksToBounds = true
            s.block(s.round(CGPoint(x: 188, y: 96), 150), .white.withAlphaComponent(0.14), 75, in: screen); s.block(s.round(CGPoint(x: 26, y: 118), 130), .white.withAlphaComponent(0.12), 65, in: screen)
            s.lines([14], x: 26, y: 5, .white.withAlphaComponent(0.8), in: screen); s.lines([10], x: 45, y: 5, .white.withAlphaComponent(0.5), in: screen); s.lines([12], x: 60, y: 5, .white.withAlphaComponent(0.5), in: screen); s.block(NSRect(x: 12, y: 4, width: 6, height: 6), .white.withAlphaComponent(0.8), 3, in: screen); s.lines([18], x: 196, y: 5, .white.withAlphaComponent(0.8), in: screen)
            let notch = s.block(NSRect(x: 92, y: -4, width: 40, height: 15), s.dark ? NSColor(hex: 0x17191D) : s.deep(0.62), 4, in: screen); notch.zPosition = 1
            for (index, place) in [CGFloat(38), 90, 142].enumerated() { app(s, NSRect(x: place, y: 36, width: 44, height: 44), [0, 2, 0][index], [TablerIcon.music, TablerIcon.terminal, "message-circle"][index], in: screen) }
        },
        PictureIdea(name: "The site and an app") { s in
            let left = CGPoint(x: s.middle.x-64, y: s.middle.y), right = CGPoint(x: s.middle.x+64, y: s.middle.y), side: CGFloat = 72
            s.block(NSRect(x: left.x+36, y: s.middle.y-2, width: 56, height: 4), s.tint(s.dark ? 0.5 : 0.4), 0)
            let site = s.paper(s.round(left, side), 18); s.glyph("world", 38, at: CGPoint(x: 36, y: 36), s.accent, in: site)
            let hero = s.solid(s.round(right, side), 18); s.lift(hero); grid(s, 34, at: CGPoint(x: 36, y: 36), .white, in: hero)
            s.paper(s.round(s.middle, 30), 15); s.glyph(TablerIcon.link, 17, at: s.middle, s.accent)
        },
    ]
}
