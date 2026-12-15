import AppKit
import RiseCore

/// A group's header and card as the list is about to move them: where they rest, where they show,
/// and where the current tab's row shows, when it's the one staying under the folded header.
struct GroupStand {
    var header: NSRect, shownHeader: NSRect
    var card: NSRect, shownCard: NSRect
    var kept: (id: UUID, shown: NSRect)?
}

/// What shows of a tab's row while its group's card closes over it, or uncovers it: what's inside the
/// card, down to its bottom edge, and not under the current tab's row as that passes over it. The
/// row itself stays as it is.
final class GroupCover: CALayer {
    /// A distance down from the row's top, as the motion starts and as it ends.
    struct Edge { var from: CGFloat; var to: CGFloat }
    static let moveKey = "Rise.GroupCover"
    private(set) var edge = Edge(from: 0, to: 0)
    private let above = CALayer(), below = CALayer()
    private var flipped = true

    /// `x` and `width` are the card's, from the row's leading edge. `passing` is the current tab's
    /// row's top and bottom.
    @MainActor func cover(_ row: CALayer, x: CGFloat, width: CGFloat, radius: CGFloat, edge: Edge, passing: (top: Edge, bottom: Edge)?) {
        self.edge = edge
        flipped = row.contentsAreFlipped()
        // Tall enough to reach over the row's top wherever its bottom edge is, and for what shows
        // under the current tab's row to reach down to it from wherever that is, far above or not.
        let highest = passing.map { min(0, $0.top.from, $0.top.to, $0.bottom.from, $0.bottom.to) } ?? 0
        let tall = max(edge.from, edge.to, row.bounds.height)-highest+40
        cornerRadius = radius; cornerCurve = .continuous; masksToBounds = true
        let ink = CGColor(gray: 0, alpha: 1)
        backgroundColor = passing == nil ? ink : nil
        bounds = CGRect(x: 0, y: 0, width: width, height: tall)
        hang(self, in: row.bounds.height, x: x, y: edge, fromTop: false)
        guard let passing else { return }
        for part in [above, below] {
            part.backgroundColor = ink; part.bounds = bounds
            if part.superlayer == nil { addSublayer(part) }
        }
        // Their places in this layer, whose top is `tall` over its own edge.
        func inside(_ y: Edge) -> Edge { Edge(from: y.from-edge.from+tall, to: y.to-edge.to+tall) }
        hang(above, in: tall, x: 0, y: inside(passing.top), fromTop: false)
        hang(below, in: tall, x: 0, y: inside(passing.bottom), fromTop: true)
    }
    /// Puts a layer's top or bottom edge `y` down its parent, `height` tall, moving there with the list.
    @MainActor private func hang(_ layer: CALayer, in height: CGFloat, x: CGFloat, y: Edge, fromTop: Bool) {
        layer.anchorPoint = CGPoint(x: 0, y: fromTop == flipped ? 0 : 1)
        func point(_ y: CGFloat) -> CGPoint { CGPoint(x: x, y: flipped ? y : height-y) }
        layer.position = point(y.to)
        if y.from != y.to { layer.add(TabListMotion.animation("position", from: point(y.from), to: point(y.to)), forKey: Self.moveKey) }
    }
}

/// Folding a group and opening it: its tabs stay just where they are, and its card's bottom edge
/// passes over them, closing over them as it comes up to the header and uncovering them as it goes
/// down, the rows below it keeping their distance.
@MainActor extension SidebarView {
    /// Every row in the list or folded out of it, by its id there.
    private var rowsByID: [UUID: NSView] {
        Dictionary(zip(orderedIDs, displayedRows).map { ($0, $1) }+foldedRows.map { ($0.key, $0.value.row) }, uniquingKeysWith: { first, _ in first })
    }
    /// The groups as they stand before the list moves. `shift` is how far it scrolls under them at once.
    func groupStands(shift: CGFloat) -> [UUID: GroupStand] {
        guard !groupHeaders.isEmpty else { return [:] }
        let rows = passingRows.isEmpty ? [:] : rowsByID
        func shown(_ view: NSView) -> NSRect { TabListMotion.shownFrame(of: view).offsetBy(dx: 0, dy: shift) }
        return groupHeaders.reduce(into: [:]) { stands, entry in
            guard let card = groupBackgrounds[entry.key] else { return }
            stands[entry.key] = GroupStand(header: entry.value.frame, shownHeader: shown(entry.value), card: card.frame, shownCard: shown(card),
                                           kept: passingRows[entry.key].flatMap { id in rows[id].map { (id, shown($0)) } })
        }
    }
    /// Covers the rows folding away and uncovers those coming back, each from what shows, so clicks
    /// as quick as you like turn the edge round where it is.
    func coverRows(_ plan: SidebarListPlan, from stands: [UUID: GroupStand], animated: Bool) {
        let starting = turningRows
        turningRows = []
        guard !starting.isEmpty || !foldingRows.isEmpty else { return }
        let rows = rowsByID
        for (groupID, ids) in Dictionary(grouping: starting.union(foldingRows.keys), by: { rowGroups[$0] }) {
            guard animated, let groupID, let group = plan.groups[groupID], let stand = stands[groupID], stand.card.width > 0 else {
                // No card to come out of, as when a folded group's tabs are ungrouped: they fade in.
                for id in ids {
                    guard let row = rows[id] else { foldingRows[id] = nil; continue }
                    settleFoldedRow(id, row)
                    if animated, starting.contains(id), foldedRows[id] == nil {
                        row.alphaValue = 0
                        Self.fade(row, to: 1, duration: TabListMotion.pace.duration, curve: TabListMotion.pace.curve)
                    }
                }
                continue
            }
            // Still on its way to the same place.
            if starting.isDisjoint(with: ids), stand.card == group.background { continue }
            // As tall as it was, when another of a folded group's tabs is chosen: they change places at once.
            if abs(stand.shownCard.height-group.background.height) < 0.5 {
                for id in ids { if let row = rows[id] { settleFoldedRow(id, row) } else { foldingRows[id] = nil } }
                continue
            }
            reveals += 1
            let reveal = reveals, from = stand.shownCard, to = group.background
            CATransaction.begin(); CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let rows = self.rowsByID
                    for id in ids where self.foldingRows[id] == reveal {
                        if let row = rows[id] { self.settleFoldedRow(id, row) } else { self.foldingRows[id] = nil }
                    }
                    if self.foldingRows.isEmpty, self.turningRows.isEmpty { self.passingRows = [:] }
                }
            }
            for id in ids {
                guard let row = rows[id], let layer = row.layer else { foldingRows[id] = nil; continue }
                // Its place under its header is the same throughout, wherever the header's going.
                let opening = foldedRows[id] == nil
                let under = row.frame.minY-(opening ? group.header : stand.header).minY
                var start = row.frame, end = row.frame
                start.origin.y = stand.shownHeader.minY+under; end.origin.y = group.header.minY+under
                TabListMotion.glide(row, from: start, to: end)
                var passing: (top: GroupCover.Edge, bottom: GroupCover.Edge)?
                if let kept = stand.kept, kept.id != id, let place = targetFrames[kept.id] {
                    passing = (.init(from: kept.shown.minY-start.minY, to: place.minY-end.minY), .init(from: kept.shown.maxY-start.minY, to: place.maxY-end.minY))
                }
                // The current tab's, coming back, has its shadow round it, over the card's edges.
                let room: CGFloat = opening && foldedKept[groupID] == id ? 12 : 0
                let cover = GroupCover()
                cover.cover(layer, x: to.minX-end.minX-room, width: to.width+2*room, radius: room > 0 ? 0 : TabGroupLayout.radius,
                            edge: .init(from: from.maxY-start.minY, to: to.maxY-end.minY+room), passing: passing)
                layer.mask = cover
                layer.zPosition = -1
                foldingRows[id] = reveal
            }
            CATransaction.commit()
        }
    }
    /// A row done folding or opening: shown whole, or put away. Put away, it keeps its cover, all
    /// of it under the header, until it's next shown: AppKit hides a view's layer only as it next
    /// draws, which can be a frame after the cover would be gone, and the row would flash up.
    func settleFoldedRow(_ id: UUID, _ row: NSView) {
        foldingRows[id] = nil
        if foldedRows[id] != nil { row.isHidden = true; return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        row.layer?.mask = nil; row.layer?.zPosition = 0
        CATransaction.commit()
    }
    /// Every row folding or opening lands at once, as for a group picked up in the middle of it.
    func finishFolding() {
        let rows = rowsByID
        for id in Array(foldingRows.keys) { if let row = rows[id] { settleFoldedRow(id, row) } else { foldingRows[id] = nil } }
    }
}
