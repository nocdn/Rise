import AppKit

/// Simple circular corners, shared by sidebar and address-panel favicons:
/// a 4-point radius at 16 points, scaled with the displayed icon.
/// Keep the cached image intact; transparent and circular logos retain theirs.
final class FaviconView: NSImageView {
    private let emptyPlaceholder = CALayer()
    /// A search or command glyph can share the slot without clipping its strokes.
    var roundsImage = true { didSet { if roundsImage != oldValue { needsLayout = true } } }
    override var image: NSImage? {
        didSet { emptyPlaceholder.isHidden = true }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        imageScaling = .scaleProportionallyUpOrDown
        wantsLayer = true; clipsToBounds = true
        layer?.masksToBounds = true; layer?.cornerCurve = .circular
        emptyPlaceholder.cornerCurve = .circular
        emptyPlaceholder.isHidden = true
        layer?.addSublayer(emptyPlaceholder)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// Dia's empty favicon: a 14-point square centered in the 16-point icon slot.
    func showEmptyPlaceholder(theme: RiseTheme) {
        image = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        emptyPlaceholder.backgroundColor = NSColor(hex: theme.isDark ? 0x666666 : 0xD5D5D5).cgColor
        emptyPlaceholder.isHidden = false
        CATransaction.commit()
        needsLayout = true
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.cornerRadius = roundsImage ? min(bounds.width, bounds.height) * (4.0 / 16.0) : 0
        let scale = min(bounds.width, bounds.height) / 16
        let size = 14 * scale
        emptyPlaceholder.frame = NSRect(x: bounds.midX-size/2, y: bounds.midY-size/2, width: size, height: size)
        emptyPlaceholder.cornerRadius = Corner.small(3) * scale
        CATransaction.commit()
    }
}

@MainActor extension FaviconView {
    /// A tab's favicon; Hacker News's drawn while it has none; nil for the empty one.
    static func image(for tab: BrowserTab, theme: RiseTheme) -> NSImage? {
        tab.favicon(for: theme) ?? (tab.url?.host == "news.ycombinator.com" ? hackerNews : nil)
    }
    static let hackerNews = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
        NSColor(hex: 0xFF6600).setFill(); NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
        ("Y" as NSString).draw(at: NSPoint(x: 4, y: 1), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white]); return true
    }
    /// An image from `image(for:theme:)`, or the empty favicon for nil.
    func show(_ favicon: NSImage?, theme: RiseTheme) {
        if let favicon { image = favicon } else { showEmptyPlaceholder(theme: theme) }
    }
}
