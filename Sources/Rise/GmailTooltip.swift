import AppKit

/// The native overlay scroller still handles fading and hit testing; its ink is a 3 pt line
/// pinned to the edge, so it stays put as the scroller widens under the pointer. It's light,
/// and darkens while the pointer is over it.
final class GmailScroller: NSScroller {
    /// A card keeps it out of sight from opening until the reader scrolls.
    var isRevealed = true { didSet { if isRevealed != oldValue { needsDisplay = true } } }
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private var hoverArea: NSTrackingArea?
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
    override func drawKnob() {
        guard isRevealed else { return }
        Self.draw(Self.bar(knob: rect(for: .knob), in: bounds), hovered: isHovered)
    }
    /// The bar's look, which the sidebar's scroller shares: thin, fully rounded, no track.
    static let thickness: CGFloat = 3, edge: CGFloat = 4
    static func bar(knob: NSRect, in bounds: NSRect) -> NSRect {
        knob.isEmpty ? .zero : NSRect(x: bounds.maxX-edge-thickness, y: knob.minY, width: thickness, height: knob.height)
    }
    static func color(hovered: Bool) -> NSColor { NSColor.secondaryLabelColor.withAlphaComponent(hovered ? 0.6 : 0.28) }
    static func draw(_ bar: NSRect, hovered: Bool) {
        guard !bar.isEmpty else { return }
        color(hovered: hovered).setFill()
        NSBezierPath(roundedRect: bar, xRadius: thickness/2, yRadius: thickness/2).fill()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); hoverArea = area
        isHovered = window.map { visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); isHovered = true }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); isHovered = false }
    override func viewDidHide() { super.viewDidHide(); isHovered = false }
}

/// A card's list: its scroller appears once the reader scrolls, not as the card opens.
final class CardScrollView: PopoverScrollView {
    /// Optional card-specific horizontal gestures, before native vertical scrolling.
    var interceptScroll: ((NSEvent) -> Bool)?
    func hideScrollerUntilScrolled() { (verticalScroller as? GmailScroller)?.isRevealed = false }
    override func scrollWheel(with event: NSEvent) {
        if interceptScroll?(event) == true { return }
        (verticalScroller as? GmailScroller)?.isRevealed = true
        super.scrollWheel(with: event)
    }
}

/// A row of a list card, for one item, which a click opens. Its type sets the card's size and
/// what its footer says.
@MainActor protocol CardListRow: NSButton {
    associatedtype Item: CardListItem
    static var cardWidth: CGFloat { get }
    static var cardMaximumHeight: CGFloat { get }
    /// Room over the first row and under the last, and the least the list is tall.
    static var listPadding: CGFloat { get }
    static var minimumListHeight: CGFloat { get }
    static var loadingText: String { get }
    static var loadingMoreText: String { get }
    static var emptyText: String { get }
    var item: Item { get }
    var onOpen: (() -> Void)? { get set }
    /// The card sets this from the pointer, since scrolling moves rows without telling them.
    var isHovered: Bool { get set }
    init(_ item: Item)
    func applyTheme(_ theme: RiseTheme, last: Bool)
    func fittingHeight(width: CGFloat) -> CGFloat
}

final class GmailEmailRow: NSButton, CardListRow {
    static let inset: CGFloat = 14
    private static let codeIcon: NSImage? = {
        let image = Bundle.module.url(forResource: "VerificationTicket", withExtension: "svg")
            .flatMap(NSImage.init(contentsOf:))
        image?.size = NSSize(width: 16, height: 16)
        image?.isTemplate = true
        return image
    }()
    private static let codeTrailingInset = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay)+4
    static let unreadSenderFont = NSFont.systemFont(ofSize: 14, weight: .medium)
    static let subjectFontSize: CGFloat = 13
    static let previewFont = NSFont.systemFont(ofSize: 12, weight: .regular)
    static func previewColor(_ theme: RiseTheme) -> NSColor { theme.text.withAlphaComponent(0.65) }
    static func hoverColor(_ theme: RiseTheme) -> NSColor { theme.text.withAlphaComponent(0.04) }
    static var cardWidth: CGFloat { PullRequestTooltip.width }
    static var cardMaximumHeight: CGFloat { 400 }
    static var loadingText: String { "Loading emails" }
    static var loadingMoreText: String { "Loading more emails" }
    static var emptyText: String { "No emails in this category" }
    let email: GmailEmail
    var item: GmailEmail { email }
    let sender = NSTextField(labelWithString: "")
    let subject = NSTextField(labelWithString: "")
    let preview = NSTextField(wrappingLabelWithString: "")
    let codeIndicator: NSButton?
    private let divider = Surface()
    var onOpen: (() -> Void)?
    /// The card sets this from the pointer, since scrolling moves rows without telling them.
    var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private var theme = RiseTheme.neutral
    override var isFlipped: Bool { true }
    init(_ email: GmailEmail) {
        self.email = email
        codeIndicator = email.verificationCode.flatMap { _ in
            Self.codeIcon.map { NSButton(image: $0, target: nil, action: nil) }
        }
        super.init(frame: .zero)
        title = ""; isBordered = false; target = self; action = #selector(openEmail)
        // Read emails step down a weight, so unread ones stand out as they do in the inbox.
        let weight: NSFont.Weight = email.unread ? .medium : .regular
        sender.stringValue = email.sender; sender.font = email.unread ? Self.unreadSenderFont : .systemFont(ofSize: 14)
        sender.lineBreakMode = .byTruncatingTail
        subject.stringValue = email.subject; subject.font = .systemFont(ofSize: Self.subjectFontSize, weight: weight)
        subject.lineBreakMode = .byTruncatingTail; subject.maximumNumberOfLines = 1
        preview.stringValue = email.preview; preview.font = Self.previewFont
        preview.maximumNumberOfLines = 3; preview.cell?.truncatesLastVisibleLine = true
        [sender, subject, preview, divider].forEach(addSubview)
        if let codeIndicator {
            codeIndicator.title = ""; codeIndicator.imagePosition = .imageOnly; codeIndicator.isBordered = false
            codeIndicator.target = self; codeIndicator.action = #selector(copyCodeToClipboard)
            codeIndicator.setAccessibilityLabel("Copy verification code")
            setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Copy code") { [weak self] in
                self?.copyCodeToClipboard(); return self != nil
            }])
            addSubview(codeIndicator)
        }
        setAccessibilityLabel((email.unread ? "Unread, " : "")+email.sender+", "+email.subject)
        setAccessibilityValue(email.preview)
    }
    required init?(coder: NSCoder) { fatalError() }
    func applyTheme(_ theme: RiseTheme, last: Bool) {
        self.theme = theme
        // Read emails are a little dimmer too, though brighter than the preview.
        let text = email.unread ? theme.text : theme.text.withAlphaComponent(0.82)
        sender.textColor = text; subject.textColor = text
        preview.textColor = Self.previewColor(theme)
        codeIndicator?.contentTintColor = theme.text.withAlphaComponent(0.8)
        divider.fill = theme.text.withAlphaComponent(0.12); divider.isHidden = last
        needsDisplay = true
    }
    private func height(_ field: NSTextField, width: CGFloat, lines: Int) -> CGFloat {
        let line = ceil(NSLayoutManager().defaultLineHeight(for: field.font!))
        return min(line*CGFloat(lines), ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)).height ?? line))
    }
    static let top: CGFloat = 10, bottom: CGFloat = 10, gap: CGFloat = 2, previewGap: CGFloat = 4
    private func lineHeight(_ field: NSTextField) -> CGFloat { ceil(NSLayoutManager().defaultLineHeight(for: field.font!)) }
    func fittingHeight(width: CGFloat) -> CGFloat {
        let textWidth = width-2*(Self.inset-2)
        let previewHeight = email.preview.isEmpty ? 0 : Self.previewGap+height(preview, width: textWidth, lines: 3)
        return Self.top+lineHeight(sender)+Self.gap+lineHeight(subject)+previewHeight+Self.bottom
    }
    override func layout() {
        super.layout()
        let x = Self.inset-2, width = bounds.width-2*x
        sender.frame = NSRect(x: x, y: Self.top, width: width, height: lineHeight(sender))
        let subjectY = sender.frame.maxY+Self.gap, subjectHeight = lineHeight(subject)
        var subjectWidth = width
        if let codeIndicator, let size = codeIndicator.image?.size {
            let gap: CGFloat = 4
            let naturalWidth = ceil((email.subject as NSString).size(withAttributes: [.font: subject.font!]).width)+4
            let availableWidth = bounds.maxX-Self.codeTrailingInset-size.width-gap-x
            subjectWidth = min(naturalWidth, max(0, availableWidth))
            codeIndicator.frame = NSRect(x: x+subjectWidth+gap, y: subjectY+(subjectHeight-size.height)/2,
                                         width: size.width, height: size.height)
        }
        subject.frame = NSRect(x: x, y: subjectY, width: subjectWidth, height: subjectHeight)
        preview.isHidden = email.preview.isEmpty
        preview.frame = NSRect(x: x, y: subject.frame.maxY+Self.previewGap, width: width, height: height(preview, width: width, lines: 3))
        divider.frame = NSRect(x: 0, y: bounds.height-0.5, width: bounds.width, height: 0.5)
    }
    override func draw(_ dirtyRect: NSRect) {
        if isHovered { Self.hoverColor(theme).setFill(); bounds.fill() }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if let codeIndicator, codeIndicator.frame.contains(local) { return codeIndicator }
        return self
    }
    @discardableResult func copyCode(to pasteboard: NSPasteboard) -> Bool {
        guard let code = email.verificationCode else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(code, forType: .string)
    }
    @objc func copyCodeToClipboard() { copyCode(to: .general) }
    @objc private func openEmail() { onOpen?() }
}

extension CardListRow {
    static var listPadding: CGFloat { 0 }
    static var minimumListHeight: CGFloat { 65 }
}

/// The same surface and positioning springs as the PR card, with a bounded, native list.
@MainActor class ListCard<Row: CardListRow>: FlippedView {
    static var width: CGFloat { Row.cardWidth }
    static var maximumHeight: CGFloat { Row.cardMaximumHeight }
    let scroll = CardScrollView()
    private let panel = Surface(radius: FindBar.radius)
    private let clip = FlippedView(), stack = FlippedView()
    private(set) var rows: [Row] = []
    let footer = NSTextField(labelWithString: "")
    let shimmer = InputShimmer()
    private let retry = NSButton(title: "Try Again", target: nil, action: nil)
    private var height = MotionSpring(0), top = MotionSpring(0)
    private var link: CADisplayLink?, lastTick: CFTimeInterval?
    private var anchorTop: CGFloat = 0, maxBottom: CGFloat = 0, contentHeight: CGFloat = 72
    private var loading = false, hasMore = false, error: String?
    private var layingOut = false
    private(set) var theme = RiseTheme.neutral
    private(set) var key: String?
    var onPointer: ((Bool) -> Void)?
    var onLoadMore: (() -> Void)?
    var onOpen: ((Row.Item) -> Void)?
    /// Each new row, for what its own controls do.
    var onMakeRow: ((Row) -> Void)?

    init() {
        super.init(frame: .zero)
        isHidden = true; wantsLayer = true; clipsToBounds = false; layer?.masksToBounds = false
        panel.layer?.cornerCurve = .continuous; panel.layer?.borderWidth = 0.5
        panel.layer?.shadowColor = NSColor.black.cgColor; panel.layer?.shadowOpacity = 0.12
        panel.layer?.shadowRadius = 10; panel.layer?.shadowOffset = NSSize(width: 0, height: -3)
        panel.clipsToBounds = false
        clip.wantsLayer = true; clip.layer?.cornerRadius = FindBar.radius
        clip.layer?.cornerCurve = .continuous; clip.layer?.masksToBounds = true
        scroll.useCardScroller()
        scroll.documentView = stack; scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        footer.font = .systemFont(ofSize: 12)
        shimmer.configureForSmartRename(field: footer)
        retry.isBordered = false; retry.font = .systemFont(ofSize: 12, weight: .medium)
        retry.target = self; retry.action = #selector(retryLoading)
        stack.addSubview(footer); stack.addSubview(retry)
        clip.addSubview(scroll); panel.addSubview(clip); addSubview(panel)
        height.configure(response: FindMotion.swapResponse, bounce: 0)
        top.configure(response: FindMotion.swapResponse, bounce: 0)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }
    override func hitTest(_ point: NSPoint) -> NSView? { isHidden || key == nil ? nil : super.hitTest(point) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); removeOwnTrackingAreas()
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onPointer?(true); updateHover() }
    override func mouseExited(with event: NSEvent) { onPointer?(false); updateHover() }
    override func mouseMoved(with event: NSEvent) { updateHover() }
    /// Only the row under the pointer is highlighted, including after the list scrolls under it.
    func updateHover() { updateHover(at: window?.mouseLocationOutsideOfEventStream) }
    func updateHover(at point: NSPoint?) { highlight(rowUnderPointer(at: point)) }
    func highlight(_ hovered: Row?) {
        for row in rows { row.isHovered = row === hovered }
    }
    func containsPointer(at point: NSPoint?) -> Bool {
        key != nil && !isHidden && point.map { bounds.intersection(visibleRect).contains(convert($0, from: nil)) } == true
    }
    func rowUnderPointer(at point: NSPoint?) -> Row? {
        guard let point, containsPointer(at: point),
              scroll.contentView.bounds.contains(scroll.contentView.convert(point, from: nil)) else { return nil }
        let local = stack.convert(point, from: nil)
        return rows.first { $0.frame.contains(local) }
    }

    /// Comes and goes with the hover cards' motion, out of its tab or out of `growsFrom` when given.
    func present<Reader>(key: String, inbox: MailInbox<Reader>, left: CGFloat, anchorTop: CGFloat, maxBottom: CGFloat, theme: RiseTheme,
                 glides: Bool = false, growsFrom: NSPoint? = nil) where Reader.Item == Row.Item {
        present(key: key, left: left, anchorTop: anchorTop, maxBottom: maxBottom, theme: theme, glides: glides, growsFrom: growsFrom) { self.update(inbox) }
    }
    /// A list that's all there is, nothing to load: a group's tabs.
    func present(key: String, items: [Row.Item], left: CGFloat, anchorTop: CGFloat, maxBottom: CGFloat, theme: RiseTheme,
                 glides: Bool = false, growsFrom: NSPoint? = nil) {
        present(key: key, left: left, anchorTop: anchorTop, maxBottom: maxBottom, theme: theme, glides: glides, growsFrom: growsFrom) { self.update(items: items) }
    }
    private func present(key: String, left: CGFloat, anchorTop: CGFloat, maxBottom: CGFloat, theme: RiseTheme,
                         glides: Bool, growsFrom: NSPoint?, fill: () -> Void) {
        let appearing = self.key == nil, switching = self.key != key
        if appearing { CardMotionAnimator.cancelOut(self) }
        self.key = key; self.theme = theme; isHidden = false
        frame.origin.x = left; self.anchorTop = anchorTop; self.maxBottom = maxBottom; tabPoint = growsFrom
        appearance = theme.appearance
        panel.fill = theme.isDark ? theme.popup : TabAppearance.selectedFill(theme)
        KeroLitEdge.apply(to: panel, theme: theme)
        if switching { rows.forEach { $0.removeFromSuperview() }; rows = []; scroll.contentView.scroll(to: .zero); scroll.hideScrollerUntilScrolled() }
        fill()
        if appearing { height.settle(); if !glides { top.settle() }; render(); updateHover() }
        if appearing && !glides { CardMotionAnimator.animateIn(self, CardMotion.selected, tab: tabOrigin) }
        animate()
    }
    private var tabPoint: NSPoint?
    /// Where the card comes out of its tab, in its own coordinates.
    private var tabOrigin: CGPoint {
        let point = tabPoint ?? NSPoint(x: frame.minX, y: anchorTop+TabAppearance.height/2)
        return CGPoint(x: point.x-frame.minX, y: point.y-frame.minY)
    }
    func update<Reader>(_ inbox: MailInbox<Reader>) where Reader.Item == Row.Item {
        update(items: inbox.emails, loading: inbox.showsLoading, hasMore: inbox.hasMore, error: inbox.error)
    }
    func update(items: [Row.Item], loading: Bool = false, hasMore: Bool = false, error: String? = nil) {
        guard key != nil else { return }
        self.loading = loading; self.hasMore = hasMore; self.error = error
        if rows.map(\.item) != items {
            let existing = Dictionary(uniqueKeysWithValues: rows.map { ($0.item.id, $0) })
            let next = items.map { item -> Row in
                if let row = existing[item.id], row.item == item { return row }
                let row = Row(item)
                row.onOpen = { [weak self] in self?.onOpen?(item) }
                onMakeRow?(row); return row
            }
            rows.filter { !next.contains($0) }.forEach { $0.removeFromSuperview() }
            next.filter { $0.superview == nil }.forEach(stack.addSubview)
            rows = next
        }
        layoutList(); updateHover(); animate()
        DispatchQueue.main.async { [weak self] in self?.loadIfNearEnd() }
    }
    /// Plays the way in again, for the motion tester.
    func replayMotion() {
        guard key != nil, !isHidden else { return }
        CardMotionAnimator.animateIn(self, CardMotion.selected, tab: tabOrigin)
    }
    /// Goes with the hover cards' motion, or at once with `animated: false`.
    func dismiss(animated: Bool = true) {
        let wasShown = key != nil
        key = nil; link?.invalidate(); link = nil; shimmer.cancel()
        height.settle(); top.settle()
        guard animated, wasShown else { isHidden = true; return }
        CardMotionAnimator.animateOut(self, CardMotion.selected, tab: tabOrigin) { [weak self] in
            if self?.key == nil { self?.isHidden = true }
        }
    }
    private func layoutList() {
        layingOut = true
        defer { layingOut = false }
        let origin = scroll.contentView.bounds.origin
        var y: CGFloat = rows.isEmpty ? 0 : Row.listPadding
        for (index, row) in rows.enumerated() {
            row.applyTheme(theme, last: index == rows.count-1 && !loading && error == nil)
            row.frame = NSRect(x: 0, y: y, width: Self.width, height: row.fittingHeight(width: Self.width)); y += row.frame.height
        }
        let showsFooter = loading || error != nil || rows.isEmpty
        footer.isHidden = !showsFooter; retry.isHidden = error == nil
        if showsFooter {
            let text = error ?? (loading ? (rows.isEmpty ? Row.loadingText : Row.loadingMoreText) : Row.emptyText)
            if footer.stringValue != text { shimmer.cancel(); footer.stringValue = text }
            footer.textColor = theme.muted; shimmer.baseColor = theme.muted; shimmer.bandColor = theme.text
            let textWidth = ceil(footer.attributedStringValue.size().width)+4
            footer.frame = NSRect(x: (Self.width-textWidth)/2, y: y+24, width: textWidth, height: 17)
            shimmer.frame = footer.bounds
            if loading, !shimmer.isRunning, window != nil { shimmer.start() }
            if !loading { shimmer.cancel() }
            if error != nil { retry.frame = NSRect(x: (Self.width-100)/2, y: y+47, width: 100, height: 22) }
            y += error == nil ? 65 : 83
        } else { shimmer.cancel(); if !rows.isEmpty { y += Row.listPadding } }
        contentHeight = max(Row.minimumListHeight, y)
        stack.setFrameSize(NSSize(width: Self.width, height: contentHeight))
        height.target = min(contentHeight, Self.maximumHeight, max(65, maxBottom-8))
        top.target = max(8, min(anchorTop, maxBottom-height.target))
        render(scrollOrigin: origin)
    }
    private func render(scrollOrigin: NSPoint? = nil) {
        let wasLayingOut = layingOut; layingOut = true
        defer { layingOut = wasLayingOut }
        let origin = scrollOrigin ?? scroll.contentView.bounds.origin
        frame = NSRect(x: frame.minX, y: top.value, width: Self.width, height: max(0, height.value))
        panel.frame = bounds; clip.frame = bounds; scroll.frame = clip.bounds
        // AppKit otherwise keeps the bottom edge when an initially short document
        // grows. Preserve the reader's position as rows arrive and the card resizes.
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, min(origin.y, contentHeight-scroll.contentView.bounds.height))))
        panel.layer?.shadowPath = PageOutline.path(in: panel.bounds, radius: FindBar.radius, continuous: true)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    @objc private func scrolled() {
        guard !layingOut else { return }
        updateHover(); loadIfNearEnd()
    }
    private func loadIfNearEnd() {
        guard !layingOut, key != nil, !isHidden, !loading, error == nil, hasMore, !rows.isEmpty,
              scroll.contentView.bounds.height > 0,
              scroll.contentView.bounds.maxY >= contentHeight-160 else { return }
        onLoadMore?()
    }
    @objc private func retryLoading() { onLoadMore?() }
    private func animate() {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { height.settle(); top.settle(); render(); updateHover(); return }
        guard link == nil else { return }
        lastTick = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common); self.link = link
    }
    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), dt = min(0.05, now-(lastTick ?? now)); lastTick = now
        height.step(dt); top.step(dt)
        if height.isResting(within: 0.05), top.isResting(within: 0.05) {
            link.invalidate(); self.link = nil; height.settle(); top.settle()
        }
        render()
        updateHover()
    }
}
