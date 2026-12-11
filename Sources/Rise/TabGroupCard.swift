import AppKit
import RiseCore

/// A folded group's card: its tabs, in the list card Gmail's and Chat's tabs show theirs in,
/// beside the group's header, as Dia's folders show theirs. A click on one goes to it.
typealias TabGroupCard = ListCard<GroupTabRow>

/// A tab in its group's card.
struct GroupTabItem: CardListItem {
    let id: String
    let title: String
    /// Its favicon, or nil for the empty one.
    let icon: NSImage?
    let current: Bool
    var tabID: UUID? { UUID(uuidString: id) }
}

/// A tab in its group's card, as it is in the sidebar: its favicon and title, a tab's height, a
/// tab's shade under the pointer with its close button, and the current tab chosen. They sit in
/// from the card's edges, rounded to follow it, as a group's tabs do in its card.
final class GroupTabRow: NSButton, CardListRow {
    static var cardWidth: CGFloat { 260 }
    static var cardMaximumHeight: CGFloat { 400 }
    static let inset: CGFloat = 4
    static var listPadding: CGFloat { inset-TabAppearance.spacing/2 }
    static var minimumListHeight: CGFloat { 0 }
    static var loadingText: String { "" }
    static var loadingMoreText: String { "" }
    static var emptyText: String { "No tabs" }
    let item: GroupTabItem
    let background = PlainTabBackground()
    let icon = FaviconView(frame: .zero)
    let name = NSTextField(labelWithString: "")
    let close: ChromeButton
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    var isHovered = false { didSet { if isHovered != oldValue { style(animated: true) } } }
    private var theme = RiseTheme.neutral
    override var isFlipped: Bool { true }
    init(_ item: GroupTabItem) {
        self.item = item
        close = ChromeButton(symbol: "xmark", size: 13, title: "Close \(item.title)", action: {})
        super.init(frame: .zero)
        title = ""; isBordered = false; target = self; action = #selector(openTab)
        wantsLayer = true; clipsToBounds = false
        // Concentric with the card's corners.
        background.radius = Corner.inside(FindBar.radius, by: Self.inset)
        name.stringValue = item.title; name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingTail; name.maximumNumberOfLines = 1
        close.actionBlock = { [weak self] in self?.onClose?() }
        close.isHidden = true
        [background, icon, name, close].forEach(addSubview)
        setAccessibilityLabel(item.title + (item.current ? ", current tab" : ""))
    }
    required init?(coder: NSCoder) { fatalError() }
    func applyTheme(_ theme: RiseTheme, last: Bool) {
        self.theme = theme
        background.dark = theme.isDark
        icon.show(item.icon, theme: theme)
        icon.contentTintColor = theme.sidebarIcon
        name.textColor = TabAppearance.text(theme, selected: item.current)
        close.contentTintColor = theme.isDark ? NSColor.white.withAlphaComponent(0.8) : theme.sidebarIcon
        close.hoverColor = theme.isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.05)
        style(animated: false)
    }
    /// The shade under the pointer fades as a tab's does; its close button shows at once.
    private func style(animated: Bool) {
        background.show(chosen: item.current, hovered: isHovered && !item.current, animated: animated && window != nil)
        close.isHidden = !isHovered
        if !close.isHidden { close.refreshHoverState() }
        needsLayout = true
    }
    func fittingHeight(width: CGFloat) -> CGFloat { TabAppearance.height+TabAppearance.spacing }
    /// The tab itself: the row less the room between tabs and the card's edges.
    var tabFrame: NSRect { bounds.insetBy(dx: Self.inset, dy: TabAppearance.spacing/2) }
    override func layout() {
        super.layout()
        let tab = tabFrame
        background.frame = tab
        icon.frame = NSRect(x: tab.minX+8, y: tab.minY+(tab.height-16)/2, width: 16, height: 16)
        let height = ceil(name.intrinsicContentSize.height), x = tab.minX+30
        name.frame = NSRect(x: x, y: tab.minY+(tab.height-height)/2, width: max(0, tab.maxX-x-(close.isHidden ? 8 : 32)), height: height)
        close.frame = NSRect(x: tab.maxX-28.5, y: tab.minY+(tab.height-24)/2-0.5, width: 24, height: 24)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if !close.isHidden, close.frame.contains(local) { return close }
        return self
    }
    @objc private func openTab() { onOpen?() }
}

@MainActor extension BrowserController {
    /// A group's tabs for its card, in the list's order.
    func groupCardItems(_ id: UUID) -> [GroupTabItem]? {
        guard let group = tabGroups.first(where: { $0.id == id }) else { return nil }
        return tabs.filter { group.contains($0.id) }.map {
            GroupTabItem(id: $0.id.uuidString, title: $0.title, icon: FaviconView.image(for: $0, theme: theme), current: $0.id == selectedID)
        }
    }
}
