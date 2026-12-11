import AppKit
import RiseCore

/// A group while it's dragged: its card, its header and the tabs that show in it, lifted out of the
/// list as one. Its card is laid on the sidebar's colour, hiding what it passes over.
@MainActor final class TabGroupBlock: FlippedView {
    let groupID: UUID
    /// Folded as it was picked up, it's its header, with the current tab under it when it's the group's.
    let folded: Bool
    let header: TabGroupHeader, card: TabGroupBackground
    private(set) var rows: [NSView] = []
    init(header: TabGroupHeader, card: TabGroupBackground, fill: NSColor) {
        groupID = header.groupID; folded = header.group.collapsed
        self.header = header; self.card = card
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = false
        layer?.cornerRadius = TabGroupLayout.radius; layer?.cornerCurve = .continuous
        layer?.backgroundColor = fill.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
    func clearFill() { layer?.backgroundColor = NSColor.clear.cgColor }
    /// Takes these rows in, its card and its header with them, and lets go of any it had that aren't
    /// among them, back to `list`.
    func hold(_ rows: [NSView], leaving list: NSView) {
        for row in self.rows where row.superview === self && !rows.contains(where: { $0 === row }) { Self.move(row, into: list) }
        self.rows = rows
        for view in [card, header]+rows where view.superview !== self { Self.move(view, into: self) }
        arrange()
    }
    /// Puts everything back in the list, where it is now.
    func letGo(into list: NSView) {
        for view in subviews { Self.move(view, into: list) }
        rows = []
    }
    /// Moves a view to another parent without moving it, or anything it was doing, on screen.
    private static func move(_ view: NSView, into parent: NSView) {
        let frame = view.superview.map { parent.convert(view.frame, from: $0) } ?? view.frame
        for key in [TabListMotion.movementKey, SidebarView.cardSizeKey] { view.layer?.removeAnimation(forKey: key) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        parent.addSubview(view); view.frame = frame
        CATransaction.commit()
    }
    private static func height(of row: NSView) -> CGFloat { (row as? SplitTabRow)?.rowHeight ?? (row as? TabRow)?.rowHeight ?? TabAppearance.height }
    /// As tall as `planList` makes the group's card.
    var height: CGFloat {
        guard !rows.isEmpty else { return TabGroupLayout.headerHeight }
        return TabGroupLayout.headerHeight+TabGroupLayout.topPadding
            + rows.reduce(0) { $0+Self.height(of: $1) } + CGFloat(rows.count-1)*TabAppearance.spacing+TabGroupLayout.bottomPadding
    }
    /// Its parts where the list has them in an open group.
    func arrange() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let width = bounds.width
        SidebarView.place(card, at: NSRect(x: 0, y: 0, width: width, height: height), alpha: 1)
        header.frame = NSRect(x: 0, y: 0, width: width, height: TabGroupLayout.headerHeight)
        var y = header.frame.maxY+TabGroupLayout.topPadding
        for row in rows {
            row.frame = NSRect(x: TabGroupLayout.indent, y: y, width: max(0, width-TabGroupLayout.indent-TabGroupLayout.trailing), height: Self.height(of: row))
            y = row.frame.maxY+TabAppearance.spacing
        }
        CATransaction.commit()
    }
    override func resizeSubviews(withOldSize oldSize: NSSize) { if bounds.width != oldSize.width { arrange() } }
}

/// Dragging a group by its header moves all of it, open or folded, past the tabs and the other
/// groups in the list, each of those whole. It's a tab's drag (`SidebarDragging.swift`), but for a
/// group there's nowhere else to let it go: it keeps to the list.
@MainActor extension SidebarView {
    /// The group being dragged, or on its way back down into its place.
    var heldGroup: TabGroupBlock? { (drag ?? returningDrag)?.view as? TabGroupBlock }
    /// Whether a row is where it belongs: in the list, or in what's being dragged.
    func isInPlace(_ row: NSView) -> Bool {
        row.superview === rowsHost || drag?.view === row || returningDrag?.view === row || heldGroup.map { row.superview === $0 } == true
    }
    func beginGroupDrag(_ id: UUID, event: NSEvent) {
        guard drag == nil, pinnedDrag == nil, !isSearchingTabs else { return }
        finishReturningTab()
        onTabPress?()
        guard let header = groupHeaders[id], let card = groupBackgrounds[id], header.superview === rowsHost else { return }
        shiftSelectedIDs = []
        // Picked up while it folds or opens, it's as it will be.
        finishFolding(); finishRowReshapes()
        let block = TabGroupBlock(header: header, card: card, fill: (appliedTheme ?? .neutral).background)
        // From where it shows, if it was still settling.
        let shown = TabListMotion.shownFrame(of: header)
        block.frame = NSRect(x: card.frame.minX, y: shown.minY, width: card.frame.width, height: card.frame.height)
        let point = rowsHost.convert(event.locationInWindow, from: nil)
        let drag = SidebarDrag(view: block, id: id, order: [], startPoint: point, event: event)
        rowsHost.addSubview(block)
        self.drag = drag
        // The list again, with the group as one row of it.
        filterForSearch()
        drag.originalOrder = orderedIDs
        block.frame.size.height = block.height
        relayout(animated: true)
        startDrag(drag)
    }
    /// The list as a dragged group moves through it: each tab, each split, and each other group whole.
    private var dragUnits: [Range<Int>] {
        var units: [Range<Int>] = [], index = 0
        while index < orderedIDs.count {
            let start = index, id = orderedIDs[index]
            index += 1
            if displayedRows[start] is TabGroupHeader {
                if index < orderedIDs.count, foldedKept[id] == orderedIDs[index] { index += 1 }
            } else if let group = rowGroups[id] {
                while index < orderedIDs.count, rowGroups[orderedIDs[index]] == group, !(displayedRows[index] is TabGroupHeader) { index += 1 }
            }
            units.append(start..<index)
        }
        return units
    }
    /// The list's order with the dragged group moved to `position` among the other units, and where
    /// its place would be there.
    private func placing(_ drag: SidebarDrag, at position: Int, of units: [Range<Int>]) -> (ids: [UUID], rows: [NSView], slot: NSRect)? {
        guard let from = units.firstIndex(where: { orderedIDs[$0.lowerBound] == drag.id }), units.indices.contains(position) else { return nil }
        var order = units
        order.insert(order.remove(at: from), at: position)
        let now = (orderedIDs, displayedRows)
        defer { (orderedIDs, displayedRows) = now }
        (orderedIDs, displayedRows) = (order.flatMap { now.0[$0] }, order.flatMap { now.1[$0] })
        guard let index = orderedIDs.firstIndex(of: drag.id) else { return nil }
        return (orderedIDs, displayedRows, planList(width: bounds.width).rows[index])
    }
    /// How far towards its next place, `way` from this one, a group is dragged before it takes it: all
    /// of the way past a tab, as a tab is, and just over half past anything taller.
    static func groupCrossing(_ way: CGFloat) -> CGFloat { min(way, max(TabAppearance.height+TabAppearance.spacing, way/2+6))-0.5 }

    func moveGroupDrag(_ drag: SidebarDrag, _ block: TabGroupBlock) {
        let point = rowsHost.convert(drag.event.locationInWindow, from: nil)
        guard let slot = targetFrames[drag.id], let last = placing(drag, at: dragUnits.count-1, of: dragUnits)?.slot else { return }
        let desired = point.y-drag.grabOffset.y, slotY = min(max(0, desired), last.minY), beyond = desired-slotY
        // Its header stays in sight, however tall the group; past either end of the list it resists.
        let clip = scroll.contentView.bounds, top = max(0, clip.minY)
        var frame = NSRect(x: slot.minX+TabDragMotion.resistedOffset(point.x-drag.startPoint.x),
                           y: min(max(top, slotY), max(top, min(last.minY, clip.maxY-TabGroupLayout.headerHeight))),
                           width: slot.width, height: block.height)
        let held = frame.minY
        frame.origin.y += (beyond < 0 ? -1 : 1)*TabDragMotion.resistedOffset(abs(beyond))
        placeDraggedTab(drag, frame: frame)
        var crossed = false
        while let here = targetFrames[drag.id] {
            let units = dragUnits
            guard held != here.minY, let index = units.firstIndex(where: { orderedIDs[$0.lowerBound] == drag.id }),
                  let next = placing(drag, at: index+(held > here.minY ? 1 : -1), of: units),
                  abs(held-here.minY) >= Self.groupCrossing(abs(next.slot.minY-here.minY)) else { break }
            orderedIDs = next.ids; displayedRows = next.rows
            layoutDragSlots(); crossingClick(); crossed = true
        }
        if crossed { onReorder?(tabOrder(orderedIDs)) }
    }
    /// The group lets go of its parts where it landed, and they're the list's again.
    func releaseGroup(_ block: TabGroupBlock) {
        block.letGo(into: rowsHost)
        block.removeFromSuperview()
        filterForSearch()
        relayout(animated: true)
        for row in rows.values where row.superview === rowsHost { row.refreshHover() }
        groupHeaders[block.groupID]?.refreshHover()
    }
}
