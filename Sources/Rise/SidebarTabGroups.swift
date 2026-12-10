import AppKit
import RiseCore

/// Where everything in the tab list goes: each row's frame, in `displayedRows`' order, and each
/// group's header and card, in the list's own coordinates.
struct SidebarListPlan {
    /// `folded`: its header is a row in the list. `showsCard`: its card shows at rest, as it does
    /// open, or folded round the current tab; folded with no tab in sight, only under the pointer.
    struct Group { var header: NSRect; var background: NSRect; var folded: Bool; var showsCard: Bool }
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
            if background.superview !== rowsHost { rowsHost.addSubview(background, positioned: .below, relativeTo: nil) }
            if header.superview !== rowsHost { rowsHost.addSubview(header) }
            header.apply(group: group, theme: theme)
            background.apply(color: group.color, theme: theme)
        }
        let wasFolded = foldedRows
        foldedRows = [:]; foldedOrder = [:]; foldedKept = [:]
        if !isSearchingTabs {
            let current = selectedTabID.flatMap(listID(for:))
            var keptRows: [NSView] = [], keptIDs: [UUID] = []
            for (row, id) in zip(displayedRows, orderedIDs) {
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
        }
        let animated = window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // As Scribe's folders do: folding, a group's rows fade and shrink a little where they are,
        // under the rows below sliding up over them; opening, they fade and grow back in place, one
        // after another down the list, as those slide back down off them. Each starts from what
        // shows, so clicks as quick as you like turn it round where it is.
        let now = CACurrentMediaTime()
        for (id, entry) in foldedRows {
            if wasFolded[id] == nil, animated, !entry.row.isHidden {
                foldRow(id, entry.row, open: false, at: now)
            } else if foldingRows[id] == nil {
                entry.row.isHidden = true; entry.row.alphaValue = 0
            }
        }
        var arriving = 0
        for (row, id) in zip(displayedRows, orderedIDs) where wasFolded[id] != nil {
            row.isHidden = false
            if animated, row.frame.width > 0 {
                openingRows.insert(id)
                foldRow(id, row, open: true, at: now+Double(min(arriving, TabGroupLayout.staggeredRows))*TabGroupLayout.revealStagger)
                arriving += 1
            } else {
                settleFoldedRow(id, row, shown: true)
            }
        }
        for (id, entry) in wasFolded where foldedRows[id] == nil && !orderedIDs.contains(id) { settleFoldedRow(id, entry.row, shown: true) }
        pruneShiftSelection()
    }
    static let foldOpacityKey = "Rise.FoldOpacity", foldScaleKey = "Rise.FoldScale"
    /// A row folding away into its group, or coming back out of it at `time`, from what shows.
    private func foldRow(_ id: UUID, _ row: NSView, open: Bool, at time: CFTimeInterval) {
        guard let layer = row.layer else { return }
        foldFades += 1
        let fade = foldFades
        foldingRows[id] = fade
        let inFlight = layer.animation(forKey: Self.foldOpacityKey) != nil, shown = layer.presentation()
        let shrunk = Self.scaled(layer, by: TabGroupLayout.foldedScale)
        let fromOpacity = inFlight ? shown?.opacity ?? layer.opacity : (open ? 0 : layer.opacity)
        let fromTransform = inFlight ? shown?.transform ?? CATransform3DIdentity : (open ? shrunk : CATransform3DIdentity)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.foldOpacityKey); layer.removeAnimation(forKey: Self.foldScaleKey)
        row.alphaValue = open ? 1 : 0
        layer.zPosition = -1
        CATransaction.commit()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak row] in
            MainActor.assumeIsolated {
                guard let self, let row, self.foldingRows[id] == fade else { return }
                self.settleFoldedRow(id, row, shown: self.foldedRows[id] == nil)
            }
        }
        let start = layer.convertTime(time, from: nil)
        for (key, path, from, to) in [(Self.foldOpacityKey, "opacity", fromOpacity as Any, (open ? 1 : 0) as Float as Any),
                                      (Self.foldScaleKey, "transform", fromTransform as Any, (open ? CATransform3DIdentity : shrunk) as Any)] {
            let animation = CABasicAnimation(keyPath: path)
            animation.fromValue = from; animation.toValue = to
            animation.duration = open ? TabGroupLayout.foldInDuration : TabGroupLayout.foldOutDuration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animation.beginTime = start
            // Waiting its turn, it holds where it starts; folding, it stays small until it's put away.
            animation.fillMode = .both; animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: key)
        }
        CATransaction.commit()
    }
    /// A row done folding or opening: shown at its full size, or put away.
    private func settleFoldedRow(_ id: UUID, _ row: NSView, shown: Bool) {
        foldingRows[id] = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        row.layer?.removeAnimation(forKey: Self.foldOpacityKey); row.layer?.removeAnimation(forKey: Self.foldScaleKey)
        row.layer?.zPosition = 0
        row.alphaValue = shown ? 1 : 0
        CATransaction.commit()
        row.isHidden = !shown
    }
    /// A layer's transform shrinking it about its middle, wherever its anchor is.
    static func scaled(_ layer: CALayer, by scale: CGFloat) -> CATransform3D {
        let b = layer.bounds, a = layer.anchorPoint
        let dx = b.width*(0.5-a.x), dy = b.height*(0.5-a.y)
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), scale, scale, 1), -dx, -dy, 0)
    }
    private func makeGroupHeader(_ group: TabGroup) -> TabGroupHeader {
        let id = group.id
        let header = TabGroupHeader(group: group)
        header.onToggle = { [weak self] in self?.onToggleGroup?(id) }
        header.onMenu = { [weak self] event in self?.onGroupMenu?(id, event) }
        header.onRename = { [weak self] title in self?.onRenameGroup?(id, title) }
        header.onHover = { [weak self] hovering in self?.groupHoverChanged(id); self?.onGroupHover?(id, hovering) }
        groupHeaders[id] = header
        return header
    }
    /// A folded group's card shows under the pointer, fading as a tab's hover does.
    func groupHoverChanged(_ id: UUID) {
        guard let header = groupHeaders[id], let card = groupBackgrounds[id], !header.isHidden,
              foldedOrder[id] != nil, foldedKept[id] == nil else { return }
        let alpha: CGFloat = header.isHovered ? 1 : 0
        guard card.alphaValue != alpha else { return }
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { card.alphaValue = alpha; return }
        Self.fade(card, to: alpha, duration: PlainTabBackground.fadeDuration, curve: CAMediaTimingFunction(controlPoints: 0.33, 1, 0.68, 1))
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
                                          folded: group.folded, showsCard: true)
            y = bottom+spacing+TabGroupLayout.margin; afterGroup = true; open = nil
        }
        // Folded, with none of its tabs after it, a group is its header alone; with the current tab
        // kept there, its card holds that tab as it would open.
        func begin(_ id: UUID, folded: Bool, holdsRows: Bool) {
            if y > 0, !afterGroup { y += TabGroupLayout.margin }
            let header = NSRect(x: inset, y: y, width: full, height: TabGroupLayout.headerHeight)
            if folded, !holdsRows {
                plan.groups[id] = .init(header: header, background: header, folded: true, showsCard: false)
                y = header.maxY+spacing+TabGroupLayout.margin; afterGroup = true
            } else {
                y = header.maxY+TabGroupLayout.topPadding; open = (id, header, folded); groupStart = true
            }
        }
        for (index, row) in displayedRows.enumerated() {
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

    /// Puts the open groups' headers and every card where the plan says, gliding as the rows do. A
    /// folded group's header is a row, placed with them; its card shows only under the pointer, or
    /// round the current tab. A new card grows out from round its tabs, from `shown`, where they
    /// were, as they draw in from its edges; and a new header fades in over them.
    func placeGroups(_ plan: SidebarListPlan, from shown: [UUID: NSRect] = [:], animated: Bool, reshaping: Bool = false) {
        let animated = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (id, header) in groupHeaders {
            guard let group = plan.groups[id], let background = groupBackgrounds[id] else {
                header.isHidden = true; groupBackgrounds[id]?.isHidden = true; continue
            }
            let fresh = background.frame.width == 0
            header.isHidden = false; background.isHidden = false
            if !group.folded { moveRow(header, to: group.header, animated: animated && header.frame.width > 0, reshaping: reshaping, shift: 0) }
            if !header.hasBeenPlaced {
                header.hasBeenPlaced = true
                if animated { header.alphaValue = 0; Self.glide(header, alpha: 1) }
            }
            header.refreshHover()
            let target = group.background, alpha: CGFloat = group.showsCard || header.isHovered ? 1 : 0
            background.round(to: TabGroupLayout.radius, animated: animated && !fresh)
            if animated, fresh {
                let members = rowGroups.filter { $0.value == id }.map(\.key)
                background.frame = Self.union(members.compactMap { shown[$0] }) ?? target
                background.alphaValue = 0
                Self.glide(background, to: target, alpha: alpha)
            } else if animated, background.frame != target {
                Self.glide(background, to: target, alpha: alpha)
            } else if animated, background.alphaValue != alpha {
                Self.fade(background, to: alpha, duration: TabListMotion.duration, curve: CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1))
            } else if !animated { background.frame = target; background.alphaValue = alpha }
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
