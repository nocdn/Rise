import AppKit
import RiseCore

/// Selected tabs' card: room round them as a group's card has, with no header yet.
@MainActor enum TabSelectionLayout {
    /// Room in the card over its first tab and under its last, as under a group's last.
    static let padding = TabGroupLayout.bottomPadding
    /// How far in from the card's edges its tabs sit, as a group's do.
    static let indent = TabGroupLayout.indent
    /// Room over and under a selection's card inside a group's, apart from the group's other tabs.
    static let nestedMargin: CGFloat = 3
}

/// A row narrowing or widening on its way from where it was to its place, a frame at a time.
struct RowReshape {
    let view: NSView
    let from: NSRect, to: NSRect
    let start: CFTimeInterval
    let pace: TabListMotion.Pace
}

/// Command- and Shift-clicking tabs selects them, without switching to them, to group them at once:
/// each run of them in the list sits in a card as a group's does, set in from its edges as a group's
/// tabs are. "Add Selected to Group", in their menu, groups them under a header to name.
@MainActor extension SidebarView {
    /// A tab's row's id in the list: a split's, for either of its tabs.
    func listID(for tabID: UUID) -> UUID? {
        if orderedIDs.contains(tabID) { return tabID }
        guard let pair = splitRows.values.first(where: { $0.left.tabID == tabID || $0.right.tabID == tabID }),
              orderedIDs.contains(pair.left.tabID) else { return nil }
        return pair.left.tabID
    }
    /// Command-clicking a tab selects it alone, or, selected, lets it go. Shift-clicking one selects
    /// every tab from the one last Command-clicked, or else the current tab, to it, as in Finder:
    /// another Shift-click redraws that run from the same tab, keeping those selected apart from it.
    /// Neither switches to the tab. Searching tabs, either is a click.
    func choose(_ tabID: UUID, range: Bool) {
        guard !isSearchingTabs, drag == nil, let id = listID(for: tabID) else { onSelect?(tabID); return }
        if selectionIDs.isEmpty { selectionAnchor = nil; selectionBase = [] }
        // Tabs' rows, as shown: not a folded group's header.
        let list = orderedIDs.filter { rows[$0] != nil }
        let start = selectionAnchor ?? (selectionIDs.isEmpty ? selectedTabID.flatMap(listID(for:)) : nil)
        if range, let start, let from = list.firstIndex(of: start), let to = list.firstIndex(of: id) {
            selectionAnchor = start
            selectionIDs = selectionBase.union(list[min(from, to)...max(from, to)])
        } else {
            if !range, selectionIDs.contains(id) { selectionIDs.remove(id) } else { selectionIDs.insert(id) }
            selectionAnchor = id; selectionBase = selectionIDs
        }
        relayout(animated: true)
    }
    var hasSelection: Bool { !selectionIDs.isEmpty }
    func isInSelection(_ tabID: UUID) -> Bool { listID(for: tabID).map(selectionIDs.contains) ?? false }
    /// The selected tabs in the list's order, a split's two together.
    var selectionTabIDs: [UUID] {
        orderedIDs.filter(selectionIDs.contains).flatMap { id in
            splitRows.values.first { $0.left.tabID == id }.map { [$0.left.tabID, $0.right.tabID] } ?? [id]
        }
    }
    /// The colour the selected tabs' group will take.
    var selectionColor: Int { TabGroupColor.next(after: tabGroups) }
    func clearSelection() {
        guard !selectionIDs.isEmpty else { return }
        selectionIDs = []
        relayout(animated: true)
    }
    /// Only rows in the list stay selected; searching, none do.
    func pruneSelection() {
        if isSearchingTabs { selectionIDs = [] } else if !selectionIDs.isEmpty { selectionIDs.formIntersection(orderedIDs) }
        selectionBase.formIntersection(selectionIDs)
    }
    /// The selected tabs became a group: the card round the first of them becomes the group's,
    /// growing to take its header as they come together in it; any other fades as its tabs leave it.
    func handSelection(to groupID: UUID) {
        if groupBackgrounds[groupID] == nil, let first = orderedIDs.first(where: selectionIDs.contains),
           let card = selectionCards.first(where: { $0.rowIDs.contains(first) }) {
            selectionCards.removeAll { $0 === card }
            card.groupID = groupID; card.rowIDs = []
            groupBackgrounds[groupID] = card
        }
        selectionIDs = []
    }

    /// A card round each run of selected rows, as a group's. A card stays
    /// with its run as it grows or shrinks; a new one grows out from round its rows, from `shown`,
    /// where they were, as they draw in from its edges; one let go draws back into its rows as they
    /// widen again, fading.
    func placeSelections(_ plan: SidebarListPlan, from shown: [UUID: NSRect], animated: Bool, shift: CGFloat = 0) {
        let animated = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let theme = appliedTheme ?? .neutral
        var free = selectionCards, kept: [TabGroupBackground] = []
        for run in plan.selections {
            let ids = Set(run.ids)
            let card: TabGroupBackground
            if let reused = free.filter({ !$0.rowIDs.isDisjoint(with: ids) })
                .max(by: { $0.rowIDs.intersection(ids).count < $1.rowIDs.intersection(ids).count }) {
                card = reused; free.removeAll { $0 === reused }
            } else {
                card = TabGroupBackground(groupID: UUID())
                rowsHost.addSubview(card, positioned: .below, relativeTo: nil)
                card.frame = animated ? Self.union(run.ids.compactMap { shown[$0] }) ?? run.frame : run.frame
                card.alphaValue = animated ? 0 : 1
            }
            card.rowIDs = ids
            card.apply(color: selectionColor, theme: theme)
            card.round(to: TabGroupLayout.radius(inset: run.frame.minX-TabAppearance.inset), animated: animated && card.frame.width > 0)
            kept.append(card)
            if !animated { Self.place(card, at: run.frame, alpha: 1) }
            else if card.frame != run.frame || card.alphaValue != 1 || shift != 0 {
                Self.glide(card, from: TabListMotion.shownFrame(of: card).offsetBy(dx: 0, dy: shift), to: run.frame, alpha: 1)
            }
        }
        selectionCards = kept
        for card in free {
            let end = Self.union(card.rowIDs.compactMap { targetFrames[$0] }) ?? card.frame
            card.rowIDs = []
            guard animated else { card.removeFromSuperview(); continue }
            Self.glide(card, to: end, alpha: 0) { [weak self, weak card] in
                guard let self, let card, !self.selectionCards.contains(where: { $0 === card }),
                      self.groupBackgrounds[card.groupID] !== card else { return }
                card.removeFromSuperview()
            }
        }
    }
    static let cardSizeKey = "Rise.CardSize"
    /// A card or header glides to its place at the rows' pace, as they do, fading to `alpha`, from
    /// where it shows, so one sent back the other way mid-glide turns round there; or from `start`.
    /// Core Animation moves it, as it does the rows, so its edge keeps its place among them.
    static func glide(_ view: NSView, from start: NSRect? = nil, to frame: NSRect? = nil, alpha: CGFloat, completion: (@MainActor () -> Void)? = nil) {
        guard let layer = view.layer else { if let frame { view.frame = frame }; view.alphaValue = alpha; completion?(); return }
        let inFlight = layer.animationKeys()?.isEmpty == false
        let shownAlpha = inFlight ? layer.presentation()?.opacity ?? layer.opacity : layer.opacity
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let completion { CATransaction.setCompletionBlock { MainActor.assumeIsolated { completion() } } }
        if let frame {
            let shown = start ?? TabListMotion.shownFrame(of: view)
            view.frame = shown
            let size = layer.bounds
            TabListMotion.glide(view, from: shown, to: frame)
            layer.removeAnimation(forKey: cardSizeKey)
            if size != layer.bounds { layer.add(TabListMotion.animation("bounds", from: size, to: layer.bounds), forKey: cardSizeKey) }
        }
        view.alphaValue = alpha
        layer.add(TabListMotion.animation("opacity", from: shownAlpha, to: Float(alpha)), forKey: "opacity")
        CATransaction.commit()
    }
    /// Puts a card in its place at once, wherever it was gliding to.
    static func place(_ view: NSView, at frame: NSRect, alpha: CGFloat) {
        guard view.frame != frame || view.alphaValue != alpha else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for key in [TabListMotion.movementKey, cardSizeKey, "opacity"] { view.layer?.removeAnimation(forKey: key) }
        view.frame = frame; view.alphaValue = alpha
        CATransaction.commit()
    }
    /// A row fades to `alpha` from what shows, mid-fade included.
    static func fade(_ view: NSView, to alpha: CGFloat, duration: TimeInterval, curve: CAMediaTimingFunction? = nil,
                     completion: (@MainActor () -> Void)? = nil) {
        if view.layer?.animationKeys()?.isEmpty == false, let shown = view.layer?.presentation()?.opacity {
            CATransaction.begin(); CATransaction.setDisableActions(true); view.alphaValue = CGFloat(shown); CATransaction.commit()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            if let curve { context.timingFunction = curve }
            view.animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }
    static func union(_ frames: [NSRect]) -> NSRect? { frames.dropFirst().reduce(frames.first) { $0?.union($1) } }

    /// Moves a row to its place in the list. One narrowing into a card or widening out of one, while
    /// the list keeps its width, steps there a frame at a time on the rows' curve, so its background
    /// and what's in it follow its edges, as does a group's header growing to a tab's height as it
    /// folds or back as it opens; any other glides, as `TabListMotion.move` has it.
    func moveRow(_ row: NSView, to target: NSRect, animated: Bool, reshaping: Bool, shift: CGFloat) {
        let key = ObjectIdentifier(row)
        let inFlight = rowReshapes[key]
        let steps = animated && reshaping && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && (inFlight != nil || row.frame.minX != target.minX || row.frame.width != target.width
                || row is TabGroupHeader && row.frame.height != target.height)
        guard steps else {
            rowReshapes[key] = nil; roundRow(row, at: target.minX)
            TabListMotion.move(row, to: target, animated: animated, shift: shift); return
        }
        if let inFlight, inFlight.to == target, shift == 0 { return }
        // From where it shows, mid-glide included.
        var from = row.frame
        if inFlight == nil, let layer = row.layer, layer.animation(forKey: TabListMotion.movementKey) != nil,
           let shown = layer.presentation()?.position {
            from.origin.y += shown.y-layer.position.y
        }
        row.layer?.removeAnimation(forKey: TabListMotion.movementKey)
        from.origin.y += shift
        rowReshapes[key] = RowReshape(view: row, from: from, to: target, start: CACurrentMediaTime(), pace: TabListMotion.pace)
        if row.frame != from { CATransaction.begin(); CATransaction.setDisableActions(true); row.frame = from; CATransaction.commit() }
        guard reshapeLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(stepRowReshapes(_:)))
        link.add(to: .main, forMode: .common); reshapeLink = link
    }
    @objc func stepRowReshapes(_ link: CADisplayLink) { stepRowReshapes(at: CACurrentMediaTime()) }
    func stepRowReshapes(at now: CFTimeInterval) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (key, reshape) in rowReshapes {
            let progress = (now-reshape.start)/reshape.pace.duration
            let p = CGFloat(reshape.pace.ease(progress)), a = reshape.from, b = reshape.to
            reshape.view.frame = progress >= 1 ? b : NSRect(x: a.minX+(b.minX-a.minX)*p, y: a.minY+(b.minY-a.minY)*p,
                                                            width: a.width+(b.width-a.width)*p, height: a.height+(b.height-a.height)*p)
            roundRow(reshape.view, at: reshape.view.frame.minX)
            if progress >= 1 { rowReshapes[key] = nil }
        }
        CATransaction.commit()
        if rowReshapes.isEmpty { reshapeLink?.invalidate(); reshapeLink = nil }
    }
    /// Every stepping row lands where it's going at once.
    func finishRowReshapes() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for reshape in rowReshapes.values { reshape.view.frame = reshape.to; roundRow(reshape.view, at: reshape.to.minX) }
        CATransaction.commit()
        rowReshapes = [:]; reshapeLink?.invalidate(); reshapeLink = nil
    }
    /// A row's corners for where it sits: a tab's at the list's edge; set into a card, the card's
    /// less the room between them, so they follow it in as it narrows into one, a frame at a time.
    func roundRow(_ row: NSView, at x: CGFloat) {
        let radius = TabGroupLayout.radius(inset: x-TabAppearance.inset)
        if let tab = row as? TabRow { tab.listRadius = radius } else if let pair = row as? SplitTabRow { pair.listRadius = radius }
    }
    /// Rows no longer in the list, folded away or dragged, stop stepping where they are.
    func dropRowReshapes(keeping rows: [NSView]) {
        guard !rowReshapes.isEmpty else { return }
        let kept = Set(rows.filter { $0 !== drag?.view && $0 !== returningDrag?.view }.map(ObjectIdentifier.init))
        for key in rowReshapes.keys where !kept.contains(key) { rowReshapes[key] = nil }
        if rowReshapes.isEmpty { reshapeLink?.invalidate(); reshapeLink = nil }
    }
}
