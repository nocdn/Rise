import AppKit
import RiseCore

/// One sidebar entry for two pages; each half keeps the existing tab actions.
@MainActor final class SplitTabRow: Surface {
    let group: SplitTabGroup
    let left: TabRow
    let right: TabRow
    let divider = Surface()
    private var selected = false
    private var theme = RiseTheme.neutral
    var dragFill: NSColor? { didSet { update(selected: selected, theme: theme) } }
    /// A right click (or Control-click) on the pair rather than either half: the gap between the
    /// halves and the edges round them, which each half's own menu doesn't reach.
    var onMenu: ((NSEvent) -> Void)?
    /// Its corners, as a tab's in the list; its halves' follow.
    var listRadius = TabAppearance.radius {
        didSet {
            guard listRadius != oldValue else { return }
            cornerRadius = listRadius; left.listRadius = listRadius; right.listRadius = listRadius
        }
    }
    var rowHeight: CGFloat {
        left.showsSubtitle || right.showsSubtitle ? TabAppearance.subtitleRowHeight + 8 : TabAppearance.height
    }
    init(group: SplitTabGroup, left: TabRow, right: TabRow) {
        self.group = group; self.left = left; self.right = right
        super.init(radius: TabAppearance.radius)
        layer?.cornerCurve = .continuous
        addSubview(left); addSubview(right); addSubview(divider)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(selected: Bool, theme: RiseTheme) {
        self.selected = selected; self.theme = theme
        let background = selected ? TabAppearance.selectedFill(theme) : dragFill ?? .clear
        if layer?.backgroundColor != background.cgColor { layer?.removeAnimation(forKey: TabDragMotion.backgroundKey) }
        fill = background
        layer?.borderWidth = selected ? 0.5 : 0
        layer?.borderColor = Hairline.quiet(dark: theme.isDark, .white.withAlphaComponent(theme.isDark ? 0.08 : 0.7)).cgColor
        // In the style set it's lifted as the chosen tab is; in Dark its fill would show the shadow through it.
        if StyleSet.isOn, selected, !theme.isDark { cast(Lift.resting.shadow(dark: false)); clipsToBounds = false } else if shadow != nil { shadow = nil }
        divider.fill = theme.text.withAlphaComponent(0.15)
        divider.isHidden = selected
        setAccessibilityLabel("Split tabs: \(left.titleField.stringValue) and \(right.titleField.stringValue)" + (selected ? ", selected" : ""))
        needsLayout = true; needsDisplay = true
    }
    /// The divider is only drawn; the gap it sits in is the pair's.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === divider ? self : hit
    }
    override func rightMouseDown(with event: NSEvent) {
        if let onMenu { onMenu(event) } else { super.rightMouseDown(with: event) }
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let onMenu { onMenu(event); return }
        super.mouseDown(with: event)
    }
    override func layout() {
        super.layout()
        let width = (bounds.width-12)/2
        left.frame = NSRect(x: 4, y: 4, width: width, height: bounds.height-8)
        right.frame = NSRect(x: left.frame.maxX+4, y: 4, width: width, height: bounds.height-8)
        divider.frame = NSRect(x: bounds.midX-0.25, y: (bounds.height-16)/2, width: 0.5, height: 16)
    }
}
