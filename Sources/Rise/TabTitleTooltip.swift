import AppKit

/// A tab's full title and rename hint, in a card like the tabs' previews (pull requests, Gmail,
/// Calendar): just right of the sidebar, centred on the tab, coming and going with the same
/// motion out of the middle of its left edge. Beside a pinned tile it starts level with the
/// tile's bottom and comes out of its bottom-right corner, as the previews do. The mail code
/// card uses this surface and provides a click action.
@MainActor final class TabTitleTooltip: FlippedView {
    static let inset = NSSize(width: 10, height: 8)
    static let maximumWidth: CGFloat = 520
    private static let highlightInset: CGFloat = 4
    let titleLabel = NSTextField(wrappingLabelWithString: "")
    let hint = label("Double-click to rename", size: 12)
    let actionHighlight = Surface(radius: FindBar.radius-TabTitleTooltip.highlightInset)
    let actionCaption = TorphLabel()
    var reservedHint: String?
    private let panel = Surface(radius: FindBar.radius)
    private let button = TooltipActionButton()
    /// The tab's frame in the superview, and the card's left edge.
    private var anchor = NSRect.zero, left: CGFloat = 0, pinned = false
    private(set) var isShown = false
    /// Pinned tiles can't be renamed in place, so theirs leaves the hint out.
    var showsHint = true
    var onClick: (() -> Void)? {
        didSet {
            button.isHidden = onClick == nil
            if onClick != nil { addSubview(actionCaption); addSubview(button) }
            else { actionCaption.removeFromSuperview(); button.removeFromSuperview() }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true; wantsLayer = true; clipsToBounds = false; layer?.masksToBounds = false
        panel.layer?.cornerCurve = .continuous; panel.layer?.borderWidth = 0.5
        panel.layer?.shadowColor = NSColor.black.cgColor; panel.layer?.shadowOpacity = 0.12
        panel.layer?.shadowRadius = 10; panel.layer?.shadowOffset = NSSize(width: 0, height: -3)
        panel.clipsToBounds = false
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.maximumNumberOfLines = 0
        titleLabel.cell?.truncatesLastVisibleLine = true
        addSubview(panel)
        actionHighlight.layer?.cornerCurve = .continuous
        actionHighlight.isHidden = true
        panel.addSubview(actionHighlight)
        [titleLabel, hint].forEach { $0.isSelectable = false; $0.setAccessibilityElement(false); addSubview($0) }
        actionCaption.setAccessibilityElement(false)
        button.title = ""; button.isBordered = false; button.target = self; button.action = #selector(clicked)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isShown, onClick != nil else { return nil }
        return super.hitTest(point)
    }
    @objc private func clicked() { onClick?() }
    func setActionHint(_ value: String, animated: Bool) {
        hint.stringValue = value
        button.setAccessibilityLabel(value)
        if isShown { renderActionHint(animated: animated) }
    }
    private func renderActionHint(animated: Bool) {
        guard let font = hint.font, let color = hint.textColor else { return }
        actionCaption.setText(hint.stringValue, font: font, color: color, animated: animated)
    }
    func updateActionHover(at point: NSPoint?, color: NSColor) {
        let hovered = isShown && onClick != nil && point.map { bounds.contains(convert($0, from: nil)) } == true
        if hovered {
            actionHighlight.fill = color
            if window?.isKeyWindow == true { NSCursor.arrow.set() }
        }
        actionHighlight.isHidden = !hovered
    }

    /// Beside `tab` (its frame in the superview), with its left edge at `left`.
    func present(title: String, beside tab: NSRect, left: CGFloat, pinned: Bool, theme: RiseTheme, hintColor: NSColor? = nil) {
        let appearing = !isShown
        if appearing { CardMotionAnimator.cancelOut(self) }
        anchor = tab; self.left = left; self.pinned = pinned; isShown = true
        update(title: title, theme: theme, hintColor: hintColor)
        isHidden = false
        if appearing { CardMotionAnimator.animateIn(self, CardMotion.selected, tab: tabOrigin) }
    }
    /// Where it comes out of: the middle of its left edge, level with the tab's middle, or a pinned tile's corner.
    private var tabOrigin: CGPoint {
        let point = pinned ? NSPoint(x: anchor.maxX, y: anchor.maxY) : NSPoint(x: frame.minX, y: anchor.midY)
        return CGPoint(x: point.x-frame.minX, y: point.y-frame.minY)
    }
    private func naturalTextWidth(_ title: String) -> CGFloat {
        let hintWidth = reservedHint.map { ($0 as NSString).size(withAttributes: [.font: hint.font!]).width }
            ?? hint.intrinsicContentSize.width
        return max((title as NSString).size(withAttributes: [.font: titleLabel.font!]).width, showsHint ? hintWidth : 0)+4
    }
    func widthToFit(title: String) -> CGFloat { ceil(naturalTextWidth(title))+2*Self.inset.width }
    func update(title: String, theme: RiseTheme, hintColor: NSColor? = nil) {
        guard let host = superview else { return }
        let available = host.bounds.insetBy(dx: 8, dy: 8)
        let font = titleLabel.font!
        let textWidth = max(1, min(Self.maximumWidth, available.maxX-left)-2*Self.inset.width)
        // NSTextField's cell leaves two points on either side of its glyphs.
        let width = ceil(min(textWidth, naturalTextWidth(title)))
        let textHeight = ceil((title as NSString).boundingRect(with: NSSize(width: max(1, width-4), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height)
        let hintHeight = showsHint ? 1+ceil(hint.intrinsicContentSize.height) : 0
        let titleHeight = max(1, min(textHeight, available.height-2*Self.inset.height-hintHeight))
        let size = NSSize(width: width+2*Self.inset.width, height: titleHeight+hintHeight+2*Self.inset.height)
        let top = pinned ? anchor.maxY : round(anchor.midY-size.height/2)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        frame = NSRect(x: left, y: max(available.minY, min(top, available.maxY-size.height)), width: size.width, height: size.height)
        titleLabel.stringValue = title; titleLabel.textColor = theme.text; hint.textColor = hintColor ?? theme.muted
        titleLabel.frame = NSRect(origin: NSPoint(x: Self.inset.width, y: Self.inset.height), size: NSSize(width: width, height: titleHeight))
        hint.frame = NSRect(x: Self.inset.width, y: titleLabel.frame.maxY+1, width: width, height: max(0, hintHeight-1))
        hint.isHidden = !showsHint || onClick != nil
        if onClick != nil {
            button.frame = bounds
            actionHighlight.frame = bounds.insetBy(dx: Self.highlightInset, dy: Self.highlightInset)
            actionCaption.frame = hint.frame.insetBy(dx: 2, dy: 0)
            actionCaption.isHidden = !showsHint
            renderActionHint(animated: false)
            button.setAccessibilityLabel(hint.stringValue)
            button.setAccessibilityValue(title)
        }
        panel.frame = bounds
        panel.fill = theme == .dark ? theme.popup : TabAppearance.selectedFill(theme)
        KeroLitEdge.apply(to: panel, theme: theme)
        // A dark page swallows a light shadow; it needs more weight to read at all.
        panel.layer?.shadowOpacity = theme == .dark ? 0.45 : 0.12
        panel.layer?.shadowPath = PageOutline.path(in: panel.bounds, radius: FindBar.radius, continuous: true)
        CATransaction.commit()
    }
    /// Goes with the previews' motion, or at once with `animated: false`.
    func dismiss(animated: Bool = true) {
        actionHighlight.isHidden = true
        actionCaption.settle()
        guard isShown else { isHidden = true; return }
        isShown = false
        guard animated else { isHidden = true; return }
        CardMotionAnimator.animateOut(self, CardMotion.selected, tab: tabOrigin) { [weak self] in
            if self?.isShown == false { self?.isHidden = true }
        }
    }
}

private final class TooltipActionButton: NSButton {
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }
}
