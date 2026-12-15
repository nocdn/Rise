import AppKit
import RiseCore

/// Where everything in the tab list goes: each row's frame, in `displayedRows`' order, and each
/// group's header and card, in the list's own coordinates.
struct SidebarListPlan {
    /// `folded`: its header is a row in the list.
    struct Group { var header: NSRect; var background: NSRect; var folded: Bool }
    /// A run of Shift-selected rows together in the list, and its card.
    struct Selection { var ids: [UUID]; var frame: NSRect }
    var rows: [NSRect] = []
    var groups: [UUID: Group] = [:]
    var selections: [Selection] = []
    var height: CGFloat = 0
}

@MainActor extension SidebarView {
    /// The groups' headers and cards, made or let go to match `listGroups`; and each folded
    /// group's rows taken out of the list, its header taking their place there as a row of its own,
    /// which a dragged tab moves past as it would a tab. The current tab stays in the list, under its
    /// folded group's header, as in Dia. Searching tabs, the list is flat: no headers, and a folded
    /// group's tabs show when they match.
    func foldGroups() {
        let shown = isSearchingTabs ? [] : listGroups
        let shownIDs = Set(shown.map(\.id))
        for id in Array(groupHeaders.keys) where !shownIDs.contains(id) {
            groupHeaders.removeValue(forKey: id)?.removeFromSuperview()
            groupBackgrounds.removeValue(forKey: id)?.removeFromSuperview()
        }
        let theme = appliedTheme ?? .neutral
        for group in shown {
            let header = groupHeaders[group.id] ?? makeGroupHeader(group)
            let background = groupBackgrounds[group.id] ?? TabGroupBackground(groupID: group.id)
            groupBackgrounds[group.id] = background
            if heldGroup?.groupID != group.id {
                if background.superview !== rowsHost { rowsHost.addSubview(background, positioned: .below, relativeTo: nil) }
                if header.superview !== rowsHost { rowsHost.addSubview(header) }
            }
            header.apply(group: group, theme: theme)
            background.apply(color: group.color, theme: theme)
        }
        let wasFolded = foldedRows, wasKept = foldedKept
        foldedRows = [:]; foldedOrder = [:]; foldedKept = [:]
        if !isSearchingTabs {
            let current = selectedTabID.flatMap(listID(for:))
            var keptRows: [NSView] = [], keptIDs: [UUID] = [], held: [NSView] = []
            for (row, id) in zip(displayedRows, orderedIDs) {
                // A group being dragged is one row, its tabs inside it.
                if let block = heldGroup, rowGroups[id] == block.groupID {
                    if foldedOrder[block.groupID] == nil { keptRows.append(block); keptIDs.append(block.groupID) }
                    foldedOrder[block.groupID, default: []].append(id)
                    if block.folded, id != current { foldedRows[id] = (row, block.groupID) } else { held.append(row) }
                    continue
                }
                if let groupID = rowGroups[id], shown.first(where: { $0.id == groupID })?.collapsed == true {
                    if foldedOrder[groupID] == nil, let header = groupHeaders[groupID] { keptRows.append(header); keptIDs.append(groupID) }
                    foldedOrder[groupID, default: []].append(id)
                    if id == current { foldedKept[groupID] = id; keptRows.append(row); keptIDs.append(id) }
                    else { foldedRows[id] = (row, groupID) }
                    continue
                }
                keptRows.append(row); keptIDs.append(id)
            }
            displayedRows = keptRows; orderedIDs = keptIDs
            heldGroup?.hold(held, leaving: rowsHost)
        }
        let animated = window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Rows folding away, or coming back, turn as the list is next laid out (`coverRows`); those
        // already away stay hidden.
        for (id, entry) in foldedRows {
            if wasFolded[id] == nil, animated, entry.row.frame.width > 0, entry.row.superview === rowsHost { turningRows.insert(id) }
            else if foldingRows[id] == nil { entry.row.isHidden = true }
        }
        for (id, entry) in wasFolded where foldedRows[id] == nil {
            if animated, entry.row.frame.width > 0, orderedIDs.contains(id) { turningRows.insert(id) } else { settleFoldedRow(id, entry.row) }
        }
        for id in turningRows { if let group = rowGroups[id] { passingRows[group] = foldedKept[group] ?? wasKept[group] } }
        pruneShiftSelection()
    }
    private func makeGroupHeader(_ group: TabGroup) -> TabGroupHeader {
        let id = group.id
        let header = TabGroupHeader(group: group)
        header.onToggle = { [weak self] in self?.finishReturningTab(); self?.onToggleGroup?(id) }
        header.onMenu = { [weak self] event in self?.onGroupMenu?(id, event) }
        header.onRename = { [weak self] title in self?.onRenameGroup?(id, title) }
        header.onHover = { [weak self] hovering in self?.onGroupHover?(id, hovering) }
        header.onIconClick = { [weak self] in self?.onGroupIcon?(id) }
        header.onDragStart = { [weak self] event in self?.beginGroupDrag(id, event: event) }
        header.onDragMove = { [weak self] event in self?.moveTabDrag(event) }
        header.onDragEnd = { [weak self] event in self?.endTabDrag(at: event.locationInWindow) }
        groupHeaders[id] = header
        return header
    }
    /// The list's order as tabs, for reordering them: each folded group's tabs where its header is,
    /// the current tab among them in its place while it's still just under the header.
    func tabOrder(_ ids: [UUID]) -> [UUID] {
        var order: [UUID] = [], index = 0
        while index < ids.count {
            let id = ids[index]; index += 1
            guard let members = foldedOrder[id] else { order.append(id); continue }
            if let kept = foldedKept[id], index < ids.count, ids[index] == kept { order += members; index += 1 }
            else { order += members.filter { $0 != foldedKept[id] } }
        }
        return order
    }

    /// Each row's frame, and each group's: its header, then its rows set in from the card's edges,
    /// with room round the card apart from the tabs beside it. Shift-selected rows sit in a card of
    /// their own the same way, with no header, inside their group's when they're in one.
    func planList(width w: CGFloat) -> SidebarListPlan {
        let inset = TabAppearance.inset, spacing = TabAppearance.spacing
        var plan = SidebarListPlan()
        var y: CGFloat = 0, afterGroup = false
        var open: (id: UUID, header: NSRect, folded: Bool)?
        // The selected rows being laid out together: where their card starts, and their group.
        var run: (top: CGFloat, group: UUID?, ids: [UUID])?
        // Whether the open group's next row is its first, or comes after a run's card in it.
        var groupStart = false, afterRun = false
        let full = w-2*inset
        func closeRun() {
            guard let current = run else { return }
            let bottom = y-spacing+TabSelectionLayout.padding
            let nested = current.group != nil
            let x = nested ? inset+TabGroupLayout.indent : inset
            let width = nested ? full-TabGroupLayout.indent-TabGroupLayout.trailing : full
            plan.selections.append(.init(ids: current.ids, frame: NSRect(x: x, y: current.top, width: width, height: bottom-current.top)))
            y = bottom+spacing
            if nested { afterRun = true } else { y += TabGroupLayout.margin; afterGroup = true }
            run = nil
        }
        func close() {
            closeRun(); afterRun = false
            guard let group = open else { return }
            let bottom = y-spacing+TabGroupLayout.bottomPadding
            plan.groups[group.id] = .init(header: group.header, background: NSRect(x: inset, y: group.header.minY, width: full, height: bottom-group.header.minY),
                                          folded: group.folded)
            y = bottom+spacing+TabGroupLayout.margin; afterGroup = true; open = nil
        }
        // Folded, with none of its tabs after it, a group is its header alone; with the current tab
        // kept there, its card holds that tab as it would open.
        func begin(_ id: UUID, folded: Bool, holdsRows: Bool) {
            if y > 0, !afterGroup { y += TabGroupLayout.margin }
            let header = NSRect(x: inset, y: y, width: full, height: TabGroupLayout.headerHeight)
            if folded, !holdsRows {
                plan.groups[id] = .init(header: header, background: header, folded: true)
                y = header.maxY+spacing+TabGroupLayout.margin; afterGroup = true
            } else {
                y = header.maxY+TabGroupLayout.topPadding; open = (id, header, folded); groupStart = true
            }
        }
        for (index, row) in displayedRows.enumerated() {
            if let block = row as? TabGroupBlock {
                close()
                if y > 0, !afterGroup { y += TabGroupLayout.margin }
                plan.rows.append(NSRect(x: inset, y: y, width: full, height: block.height))
                y += block.height+spacing+TabGroupLayout.margin; afterGroup = true
                continue
            }
            if let header = row as? TabGroupHeader {
                let next = index+1 < orderedIDs.count ? orderedIDs[index+1] : nil
                close(); begin(header.groupID, folded: true, holdsRows: !isSearchingTabs && next.map { rowGroups[$0] == header.groupID } == true)
                plan.rows.append(open?.id == header.groupID ? open?.header ?? .zero : plan.groups[header.groupID]?.header ?? .zero)
                continue
            }
            let id = orderedIDs[index]
            let groupID = isSearchingTabs ? nil : rowGroups[id]
            let chosen = !isSearchingTabs && shiftSelectedIDs.contains(id)
            if groupID != open?.id {
                close()
                if let groupID { begin(groupID, folded: false, holdsRows: true) }
            } else if !chosen { closeRun() }
            if chosen, run == nil {
                if groupID == nil { if y > 0, !afterGroup { y += TabGroupLayout.margin } }
                else if !groupStart { y += TabSelectionLayout.nestedMargin }
                run = (y, groupID, [])
                y += TabSelectionLayout.padding
            } else if !chosen, afterRun { y += TabSelectionLayout.nestedMargin }
            groupStart = false; afterRun = false
            run?.ids.append(id)
            let h: CGFloat = (row as? SplitTabRow)?.rowHeight ?? (row as? TabRow)?.rowHeight ?? TabAppearance.height
            var indent = groupID != nil ? TabGroupLayout.indent : 0, trailing = groupID != nil ? TabGroupLayout.trailing : 0
            if chosen { indent += TabSelectionLayout.indent; trailing += TabSelectionLayout.indent }
            plan.rows.append(NSRect(x: inset+indent, y: y, width: full-indent-trailing, height: h))
            y += h+spacing
            if groupID == nil, !chosen { afterGroup = false }
        }
        close()
        plan.height = y
        return plan
    }

    /// Puts the open groups' headers and every card where the plan says, gliding as the rows do from
    /// where they stood. A folded group's header is a row, placed with them, its card round it alone,
    /// or round the current tab too. A new card grows out from round its tabs, from `shown`, where they
    /// were, as they draw in from its edges; and a new header fades in over them.
    func placeGroups(_ plan: SidebarListPlan, from shown: [UUID: NSRect] = [:], stands: [UUID: GroupStand] = [:], animated: Bool, reshaping: Bool = false,
                     shift: CGFloat = 0) {
        let animated = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (id, header) in groupHeaders where heldGroup?.groupID != id {
            guard let group = plan.groups[id], let background = groupBackgrounds[id] else {
                header.isHidden = true; groupBackgrounds[id]?.isHidden = true; continue
            }
            let fresh = background.frame.width == 0
            header.isHidden = false; background.isHidden = false
            if !group.folded {
                let placed = header.frame.width > 0
                moveRow(header, to: group.header, animated: animated && placed, reshaping: reshaping, shift: placed ? shift : 0)
            }
            if !header.hasBeenPlaced {
                header.hasBeenPlaced = true
                if animated { header.alphaValue = 0; Self.glide(header, alpha: 1) }
            }
            header.refreshHover()
            let target = group.background
            background.round(to: TabGroupLayout.radius, animated: animated && !fresh)
            if !animated {
                Self.place(background, at: target, alpha: 1)
            } else if fresh {
                let members = rowGroups.filter { $0.value == id }.map(\.key)
                background.alphaValue = 0
                Self.glide(background, from: Self.union(members.compactMap { shown[$0] }) ?? target, to: target, alpha: 1)
            } else if background.frame != target || background.alphaValue != 1 || shift != 0 {
                Self.glide(background, from: stands[id]?.shownCard, to: target, alpha: 1)
            }
        }
    }

    /// The group a dragged row's place puts it in. Between a group's tabs it's in the group; at a
    /// group's edge, it's in whichever lays its place nearer where it's held: inside the card, or
    /// just outside it.
    func dragGroup(for drag: SidebarDrag, heldAt frame: NSRect) -> UUID? {
        guard let index = orderedIDs.firstIndex(of: drag.id), bounds.width > 0 else { return rowGroups[drag.id] }
        let above = index > 0 ? rowGroups[orderedIDs[index-1]] : nil
        let below = index+1 < orderedIDs.count ? rowGroups[orderedIDs[index+1]] : nil
        if above == below { return above }
        let current = rowGroups[drag.id]
        defer { rowGroups[drag.id] = current }
        var best: (group: UUID?, distance: CGFloat)?
        // Where it is now wins a tie, so it doesn't flicker in and out at the halfway point.
        for candidate in ([current, above, below, nil] as [UUID?]).reduce(into: [UUID?]()) { if !$0.contains($1) { $0.append($1) } } {
            rowGroups[drag.id] = candidate
            let slot = planList(width: bounds.width).rows[index]
            let distance = abs(slot.midY-frame.midY)
            if best == nil || distance < best!.distance-0.5 { best = (candidate, distance) }
        }
        return best?.group ?? nil
    }
}
