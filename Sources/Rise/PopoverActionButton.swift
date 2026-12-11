import AppKit

/// An Arc-style bezel, as the capture popover's JPEG and PDF have.
class PopoverActionButton: ChromeButton {
    init(symbol: String, size: CGFloat = 18, scale: CGFloat = 1, title: String, theme: RiseTheme, action: @escaping () -> Void) {
        super.init(symbol: symbol, size: size*scale, title: title, action: action)
        contentTintColor = theme.text
        baseColor = theme.isDark ? NSColor(hex: 0x3D3D3D) : .white.withAlphaComponent(0.75)
        layer?.backgroundColor = baseColor.cgColor
        layer?.cornerCurve = .continuous; round(Corner.control(8*scale))
        StyleSet.follow(self) { button in
            let dark = theme.isDark
            button.layer?.borderWidth = Hairline.width(0.65*scale)
            button.layer?.borderColor = Hairline.quiet(dark: dark, (dark ? NSColor.white : .black).withAlphaComponent(dark ? 0.17 : 0.2)).cgColor
            button.cast(Lift.resting(dark: dark, CastShadow(0.14, blur: 3*scale, y: -0.5*scale)))
            button.clipsToBounds = false; button.layer?.masksToBounds = false
        }
        // A shade off the resting bezel, rather than the tab list's much darker hover.
        hoverColor = theme.isDark ? NSColor(hex: 0x464646) : NSColor(hex: 0xF1F0EF)
    }
    /// The same button with a word on it in place of a symbol, such as the capture popover's.
    convenience init(label text: String, scale: CGFloat = 1, title: String, theme: RiseTheme, action: @escaping () -> Void) {
        self.init(symbol: "", scale: scale, title: title, theme: theme, action: action)
        image = nil; imagePosition = .noImage
        attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13*scale, weight: .semibold), .foregroundColor: theme.text,
            .paragraphStyle: { let style = NSMutableParagraphStyle(); style.alignment = .center; return style }()])
        setAccessibilityLabel(text)
    }
    required init?(coder: NSCoder) { fatalError() }
}
