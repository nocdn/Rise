import AppKit

/// Rise's small set of shapes: five corners, three shadows and two borders for everything it draws,
/// in place of the many its views came to have one at a time. A switch on `rise://components`, also
/// View ▸ Developer Tools ▸ Simplified Styles, draws Rise one way or the other. Each view names the
/// step it takes beside the value of its own, as in `Corner.control(6)`: 6 pt with the set off, a
/// control's 8 with it on.
enum StyleSet {
    static let key = "SimplifiedStyles"
    /// Read wherever something's drawn; only `turn` changes it, on the main thread.
    nonisolated(unsafe) private(set) static var isOn = UserDefaults.standard.bool(forKey: key)

    private struct Follower {
        weak var owner: AnyObject?
        let restyle: @MainActor () -> Void
    }
    @MainActor private static var followers: [Follower] = []
    @MainActor private static var sweepAt = 512
    /// Styles `owner` now, and again whenever the set is switched, for as long as it lives. What a
    /// view works out each time it's laid out needs none of this.
    @MainActor static func follow<Owner: AnyObject>(_ owner: Owner, _ restyle: @escaping @MainActor (Owner) -> Void) {
        restyle(owner)
        if followers.count >= sweepAt {
            followers.removeAll { $0.owner == nil }
            sweepAt = max(512, 2*followers.count)
        }
        followers.append(Follower(owner: owner) { [weak owner] in if let owner { restyle(owner) } })
    }

    /// Switches every window over where it stands.
    @MainActor static func turn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        UserDefaults.standard.set(on, forKey: key)
        followers.removeAll { $0.owner == nil }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        followers.forEach { $0.restyle() }
        for window in NSApp.windows {
            window.contentView.map(relayOut)
            (window.windowController as? BrowserController)?.restyle()
        }
        CATransaction.commit()
    }
    /// Corners and outlines worked out as a view is laid out or drawn.
    @MainActor private static func relayOut(_ view: NSView) {
        view.needsLayout = true
        if Bundle(for: type(of: view)) == .main { view.needsDisplay = true }
        view.subviews.forEach(relayOut)
    }
}

/// The set's corners, 4 pt apart, so a shape set in from another takes the step below and the two
/// curves run alongside. The fifth is a pill's or a circle's, rounded all the way.
struct Corner {
    let radius: CGFloat
    /// A badge, a key, a little picture.
    static let small = Corner(radius: 4)
    /// Anything pressed: a button, a row in a list, a menu's item.
    static let control = Corner(radius: 8)
    /// A tab, the page, and the cards over it.
    static let card = Corner(radius: 12)
    /// The largest panels: the address palette, the chat's composer, a floating video.
    static let panel = Corner(radius: 16)
    static let steps = [small, control, card, panel]
    /// Its radius in the set, or `own` with the set off.
    func callAsFunction(_ own: CGFloat) -> CGFloat { StyleSet.isOn ? radius : own }
    /// For a shape a few points inside another, following its corner. In the set it's the step
    /// that's within a point, if there is one; only the closest shapes fall between two.
    static func inside(_ outer: CGFloat, by gap: CGFloat) -> CGFloat {
        let exact = max(0, outer-gap)
        guard StyleSet.isOn else { return exact }
        return steps.map(\.radius).first { abs($0-exact) <= 1 } ?? exact
    }
}

/// A shadow as CSS writes one: black's opacity, the blur, and how far down it falls.
struct CastShadow: Equatable {
    var opacity: CGFloat, blur: CGFloat, y: CGFloat
    init(_ opacity: CGFloat, blur: CGFloat, y: CGFloat) { self.opacity = opacity; self.blur = blur; self.y = y }
}
/// The set's shadows, by how far off what's behind it something stands. The light is always above.
enum Lift {
    /// On it: the chosen tab, a button in a popover, the composer, the page.
    case resting
    /// Over it: the hover cards, Find, a permission request, the floating sidebar.
    case raised
    /// Well over it, holding everything else back: the address palette, the tab switcher, a Peek.
    case floating
    /// A dark page swallows a light shadow, so each weighs more in Dark.
    func shadow(dark: Bool) -> CastShadow {
        switch self {
        case .resting: CastShadow(dark ? 0.3 : 0.09, blur: 3, y: 1)
        case .raised: CastShadow(dark ? 0.45 : 0.13, blur: 20, y: 4)
        case .floating: CastShadow(dark ? 0.55 : 0.2, blur: 40, y: 12)
        }
    }
    func callAsFunction(dark: Bool, _ own: CastShadow) -> CastShadow { StyleSet.isOn ? shadow(dark: dark) : own }
}
extension NSView {
    /// Through AppKit's own property: a shadow set straight on a view's layer is dropped as the
    /// view's appearance changes, as it does between Light and Dark.
    func cast(_ shadow: CastShadow) {
        let drawn = NSShadow()
        drawn.shadowColor = NSColor.black.withAlphaComponent(shadow.opacity)
        // AppKit hands this to the layer as its radius, half the blur.
        drawn.shadowBlurRadius = shadow.blur/2
        drawn.shadowOffset = NSSize(width: 0, height: isFlipped ? shadow.y : -shadow.y)
        self.shadow = drawn
    }
}
extension CALayer {
    /// For a layer of its own, or a view's whose shadow's opacity is animated. `flipped` is whether
    /// its view is, as down is positive there.
    func cast(_ shadow: CastShadow, flipped: Bool = true) {
        shadowColor = NSColor.black.cgColor; shadowOpacity = Float(shadow.opacity)
        shadowRadius = shadow.blur/2; shadowOffset = CGSize(width: 0, height: flipped ? shadow.y : -shadow.y)
    }
}

/// The set's borders, both half a point: a quiet one round what rests on the window, and a stronger
/// one round what's over the page, which in Dark is lit from above (`KeroLitEdge`).
enum Hairline {
    case quiet, strong
    static func width(_ own: CGFloat) -> CGFloat { StyleSet.isOn ? 0.5 : own }
    func color(dark: Bool) -> NSColor {
        switch self {
        case .quiet: dark ? .white.withAlphaComponent(0.1) : .black.withAlphaComponent(0.08)
        case .strong: dark ? .white.withAlphaComponent(0.13) : .black.withAlphaComponent(0.16)
        }
    }
    func callAsFunction(dark: Bool, _ own: NSColor) -> NSColor { StyleSet.isOn ? color(dark: dark) : own }
}

/// What the cards over the page stand on: the hover cards, Find and the other panels in its corner.
@MainActor final class CardPanel: Surface {
    private let darkShadow: CGFloat, isLit: Bool
    private var theme = RiseTheme.neutral
    /// `darkShadow` is how heavy its own shadow is in Dark, and `isLit` whether its own edge there
    /// is the lit one; in the set every card's are the same.
    init(darkShadow: CGFloat = 0.45, isLit: Bool = true) {
        self.darkShadow = darkShadow; self.isLit = isLit
        super.init(radius: FindBar.radius)
        layer?.cornerCurve = .continuous; layer?.borderWidth = 0.5
        StyleSet.follow(self) { $0.restyle() }
    }
    required init?(coder: NSCoder) { fatalError() }
    /// Its edge and shadow; what it's filled with is each card's own.
    func applyTheme(_ theme: RiseTheme) { self.theme = theme; restyle() }
    private func restyle() {
        let dark = theme.isDark
        cast(Lift.raised(dark: dark, CastShadow(dark ? darkShadow : 0.12, blur: 20, y: -3)))
        // A corner radius turns clipping back on, which would cut the shadow off; what's inside
        // clips to the corners instead.
        clipsToBounds = false
        if isLit || StyleSet.isOn { KeroLitEdge.apply(to: self, theme: theme) } else { KeroLitEdge.remove(from: self); layer?.borderColor = theme.border.cgColor }
    }
}
