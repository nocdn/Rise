import AppKit

/// The icons a tab group can take: CodeX's folder, which every group starts with, then Tabler's
/// that a folder of tabs most often wants (`TabGroupIconData.swift`). Each is drawn duotone: its
/// outline in the group's ink over its filled form in the same ink, faintly.
@MainActor enum TabGroupIcons {
    struct Glyph {
        let name: String
        /// What VoiceOver calls it.
        let label: String
        /// Its outline's path data, on a 24-point grid.
        let outline: String
        /// Its filled form's shapes, on the same grid, each filled on its own.
        let fill: [String]
    }
    /// CodeX Icons' folder (github.com/davidabou/icons), filled with its own outline.
    static let folder = Glyph(name: "folder", label: "Folder", outline: TabGroupIcon.data, fill: [TabGroupIcon.data])
    static let all: [Glyph] = [folder]+tabler
    private static let byName = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    /// The one called `name`; the folder for nil, or a name no icon has any more.
    static func glyph(_ name: String?) -> Glyph { name.flatMap { byName[$0] } ?? folder }
    /// The folder fills less of its grid than Tabler's icons fill of theirs (14 points of 24 to
    /// their 18), so it's drawn on the whole of its box and they on this much of it, the two
    /// looking the same size.
    static let tablerShare: CGFloat = 0.8
    private static var cache: [String: (outline: CGPath, fill: CGPath)] = [:]
    /// Its outline and its filled form, drawn in a box `side` points square, the grid's way up.
    static func paths(_ glyph: Glyph, side: CGFloat) -> (outline: CGPath, fill: CGPath) {
        let key = "\(glyph.name)@\(side)"
        if let cached = cache[key] { return cached }
        let drawn = glyph.name == folder.name ? side : side*tablerShare
        var transform = CGAffineTransform(translationX: (side-drawn)/2, y: (side-drawn)/2).scaledBy(x: drawn/24, y: drawn/24)
        // Each shape filled as it is on its own, then together, as the SVG paints them one over another.
        let shapes = glyph.fill.map(TablerIcon.path)
        let fill = shapes.dropFirst().reduce(shapes.first ?? CGMutablePath()) { $0.union($1) }
        let paths = (TablerIcon.path(glyph.outline).copy(using: &transform) ?? CGMutablePath(), fill.copy(using: &transform) ?? CGMutablePath())
        cache[key] = paths
        return paths
    }
}

/// A tab group's icon: its outline in the group's ink and, duotone, its filled form in the same
/// ink, faintly. The folder unless the group's been given another.
@MainActor final class TabGroupIcon: CALayer {
    static let data = "M5 15.5v-7a3 3 0 0 1 3-3h1.6c.6 0 1.1.3 1.4.8l.6.9c.3.5.8.8 1.4.8h3a3 3 0 0 1 3 3v4.5a3 3 0 0 1-3 3H8a3 3 0 0 1-3-3"
    /// In a group's header, the folder drawn on 20 points of its 24-point grid, about as wide as
    /// a favicon shows.
    nonisolated static let side: CGFloat = 20
    static let recolourKey = "Rise.GroupIconRecolour"
    let inside = CAShapeLayer(), outline = CAShapeLayer()
    let side: CGFloat
    /// The icon it shows, nil for the folder.
    private(set) var iconName: String?
    private var dark = false
    init(side: CGFloat = TabGroupIcon.side, lineWidth: CGFloat = 1.5) {
        self.side = side
        super.init()
        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        for shape in [inside, outline] { shape.frame = bounds; addSublayer(shape) }
        outline.fillColor = nil; outline.lineWidth = lineWidth; outline.lineCap = .round; outline.lineJoin = .round
        inside.strokeColor = nil
        show(nil)
    }
    override init(layer: Any) {
        side = (layer as? TabGroupIcon)?.side ?? Self.side
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError() }
    var glyph: TabGroupIcons.Glyph { TabGroupIcons.glyph(iconName) }
    /// The icon called `name`, or the folder.
    func show(_ name: String?) {
        iconName = TabGroupIcons.glyph(name).name == TabGroupIcons.folder.name ? nil : name
        let paths = TabGroupIcons.paths(glyph, side: side)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        outline.path = paths.outline; inside.path = paths.fill
        CATransaction.commit()
    }
    /// How faintly it's filled: a little more on Dark, where a faint ink shows less.
    static func insideColor(_ ink: NSColor, dark: Bool) -> CGColor { ink.withAlphaComponent(dark ? 0.3 : 0.22).cgColor }
    func ink(_ ink: NSColor, dark: Bool) {
        self.dark = dark
        CATransaction.begin(); CATransaction.setDisableActions(true)
        outline.removeAnimation(forKey: Self.recolourKey); inside.removeAnimation(forKey: Self.recolourKey)
        outline.strokeColor = ink.cgColor
        inside.fillColor = Self.insideColor(ink, dark: dark)
        CATransaction.commit()
    }
    /// Turns to `ink` from what it shows, after `delay`.
    func ink(_ ink: NSColor, dark: Bool, after delay: TimeInterval, duration: TimeInterval = Recolour.duration) {
        self.dark = dark
        Recolour.fade(outline, "strokeColor", to: ink.cgColor, after: delay, duration: duration)
        Recolour.fade(inside, "fillColor", to: Self.insideColor(ink, dark: dark), after: delay, duration: duration)
    }
}

/// A colour that turns to another, as Scribe's icons do when a folder's colour is picked: eased
/// out over a quarter of a second, from what shows, after a wait in which it keeps what it was.
@MainActor enum Recolour {
    nonisolated static let duration: TimeInterval = 0.24
    static func fade(_ layer: CALayer, _ key: String, to color: CGColor?, after delay: TimeInterval = 0, duration: TimeInterval = duration) {
        let shown = (layer.presentation() ?? layer).value(forKey: key)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.setValue(color, forKey: key)
        CATransaction.commit()
        let current = shown.map { $0 as! CGColor }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, current != color else {
            layer.removeAnimation(forKey: TabGroupIcon.recolourKey+key); return
        }
        let fade = CABasicAnimation(keyPath: key)
        fade.fromValue = current ?? CGColor.clear; fade.toValue = color ?? CGColor.clear
        fade.duration = duration; fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)+delay; fade.fillMode = .backwards
        layer.add(fade, forKey: TabGroupIcon.recolourKey+key)
    }
}
