import AppKit
import RiseCore

@MainActor final class SidebarView: Surface {
    /// New Tab's top: as far under the traffic lights as Kero's first row is under its own
    /// (view.go), 46 pt centre to centre, its 28 pt header 2 pt under a 60 pt title bar centred on
    /// them. Rise's are centred 26 pt down, and New Tab is 34 pt tall.
    static let addresslessTop: CGFloat = 55
    /// How far the pinned tiles sit above `PinnedLayout`'s places, which left room for an address.
    static let pinnedLift: CGFloat = 98-addresslessTop
    /// Where the address palette opens beside the page, at the sidebar's top.
    var paletteAnchor: NSRect { NSRect(x: TabAppearance.inset, y: 50, width: bounds.width-2*TabAppearance.inset, height: 36) }
    let newTab = NewTabButton()
    let scroll = SidebarScrollView()
    let rowsHost = FlippedView()
    /// Masks the list's edges where more tabs lie past them (`SidebarScrollCues.swift`).
    let scrollFade = CAGradientLayer()
    var shownEdges = SidebarScrollCues.Edges(top: 0, bottom: 0)
    /// Points to the chosen tab when it's scrolled out of the list.
    let chosenPill = ChosenTabPill()
    /// While a click on the pill scrolls to its tab, the pill stays gone.
    var isRevealingChosenTab = false
    /// Holds closed tabs' rows while they fade, below the others.
    private let leavingRows = LeavingRowsView()
    private(set) var appliedTheme: RiseTheme?
    /// Searching tabs (`TabSearch.swift`): what's typed, or nil when not searching; the row lit
    /// with the arrow keys; and the list before it was filtered.
    let searchRow = TabSearchRow()
    var tabSearch: String?
    var modelSearchIDs: [UUID]?
    var onSearchQuestion: ((String) -> Void)?
    var onSearchChanged: (() -> Void)?
    var searchMetadata: ((BrowserTab) -> String)?
    var searchFocusID: UUID?
    /// Whether the pointer, rather than the arrow keys, last moved the search's focus.
    var searchFocusByPointer = false
    var unfilteredRows: [NSView] = []
    var unfilteredIDs: [UUID] = []
    var onTabSearchEnded: (() -> Void)?
    var selectedTabID: UUID?
    var scrollFocusID: UUID?
    var onScrollFocusChanged: (() -> Void)?
    let archiveButton: DownloadsButton
    /// What a tab you've left plays, over Downloads and Sort (`NowPlaying.swift`).
    let nowPlaying = NowPlayingCard()
    /// Sort tabs by domain, or Return to tabs while bookmarks show (`SidebarBookmarks.swift`).
    let cleanUpButton: SidebarSortButton
    /// Bookmarks, when they show in the sidebar: over the tabs, in their place, with their title
    /// between the traffic lights and New Tab's plus.
    let bookmarksPane = SidebarBookmarksPane()
    let bookmarksTitle = NSTextField(labelWithString: "Bookmarks")
    var showsBookmarks = false
    var bookmarksTitleLeading: CGFloat = 78, bookmarksTitleMidY: CGFloat = 26
    var bookmarksTitleTrailing: CGFloat? { didSet { if bookmarksTitleTrailing != oldValue { needsLayout = true } } }
    /// The minimal New Tab: a plus in the titlebar, level with the traffic lights and over the
    /// downloads button, in place of the New Tab row. The titlebar holds it, as it takes clicks
    /// there (`BrowserController.placeTitlebarNewTab`).
    let titlebarNewTab: HoverHintButton
    /// The middle of the downloads button, which the titlebar's plus is centred over.
    var downloadsCentreX: CGFloat { bounds.width-23 }
    /// The tabs, and the bookmarks in their place, scroll with no scroll bar.
    var hidesScrollbar = false {
        didSet { scroll.hidesScroller = hidesScrollbar; bookmarksPane.scroll.hidesScroller = hidesScrollbar }
    }
    var minimalNewTab = true {
        didSet {
            guard minimalNewTab != oldValue else { return }
            newTab.isHidden = minimalNewTab; titlebarNewTab.isHidden = !minimalNewTab
            needsLayout = true
        }
    }
    var rows: [UUID: TabRow] = [:]
    /// Tab groups (`SidebarTabGroups.swift`): the window's groups, and those with tabs in the list;
    /// each one's header and card; and the group each row in the list is in.
    var tabGroups: [TabGroup] = []
    var listGroups: [TabGroup] = []
    var groupHeaders: [UUID: TabGroupHeader] = [:]
    var groupBackgrounds: [UUID: TabGroupBackground] = [:]
    var rowGroups: [UUID: UUID] = [:]
    /// Rows of folded groups, out of the list, where they were; each folded group's rows in order,
    /// the current tab's included, as a dragged group's are; and the current tab's, kept in the list
    /// under its folded group's header.
    var foldedRows: [UUID: (row: NSView, group: UUID)] = [:]
    var foldedOrder: [UUID: [UUID]] = [:]
    var foldedKept: [UUID: UUID] = [:]
    /// Rows just folded out of the list, or brought back into it, for the next layout to cover or
    /// uncover where they are (`SidebarGroupReveal.swift`); and, for each group with any, the current
    /// tab's row, which stays in the list and passes over them.
    var turningRows = Set<UUID>()
    var passingRows: [UUID: UUID] = [:]
    /// A dragged tab joined a group, or left one: the tab, and its group now.
    var onTabGroupChanged: ((UUID, UUID?) -> Void)?
    /// Rows still being covered or uncovered, each with its motion's number, so an earlier one ending
    /// late, after quick clicks folded and opened the group again, leaves the row as it is.
    var foldingRows: [UUID: Int] = [:]
    var reveals = 0
    var onToggleGroup: ((UUID) -> Void)?
    var onGroupMenu: ((UUID, NSEvent) -> Void)?
    /// A click on a group's icon.
    var onGroupIcon: ((UUID) -> Void)?
    var onRenameGroup: ((UUID, String) -> Void)?
    /// The pointer onto a group's header or off it, for its card of tabs while it's folded.
    var onGroupHover: ((UUID, Bool) -> Void)?
    /// Tabs Command- or Shift-clicked to group together (`SidebarSelection.swift`): their rows' ids
    /// in the list, and the card behind each run of them.
    var selectionIDs = Set<UUID>()
    /// Where a Shift-click's run starts: the tab last Command- or Shift-clicked alone, or the current
    /// tab; and what was chosen apart from the run, which another Shift-click from there redraws.
    var selectionAnchor: UUID?
    var selectionBase = Set<UUID>()
    var selectionCards: [TabGroupBackground] = []
    /// Rows narrowing into a card or widening out of one, stepped each frame; and the list's width
    /// when it was last laid out, as only a steady width steps them.
    var rowReshapes: [ObjectIdentifier: RowReshape] = [:]
    var reshapeLink: CADisplayLink?
    var lastListWidth: CGFloat = 0
    /// Pinned tabs, as tiles between the address and New Tab (`PinnedTabs.swift`).
    let pinnedView = PinnedTabsView()
    var pinnedDrag: PinnedDrag?
    /// Holds a pinned tab's place in the list while one is dragged down to it.
    let listPlaceholder = FlippedView()
    var tabsByID: [UUID: BrowserTab] = [:]
    var onPin: ((UUID, Int) -> Void)?
    var onUnpin: ((UUID, Int) -> Void)?
    var onReorderPinned: (([UUID]) -> Void)?
    var splitRows: [UUID: SplitTabRow] = [:]
    /// A split made from a pinned tab stays its tile: each of the split's tabs, to the tile's.
    var tileSplitOwners: [UUID: UUID] = [:]
    var displayedRows: [NSView] = []
    var targetFrames: [UUID: NSRect] = [:]
    var drag: SidebarDrag?
    var returningDrag: SidebarDrag?
    /// A tab's drag began, moved, or ended without being let go somewhere else; and where it was let
    /// go, which takes it if it can (Split View's targets over the page, `SplitDrop.swift`).
    var onTabDragBegan: ((SidebarDrag) -> Void)?
    var onTabDragMoved: ((SidebarDrag) -> Void)?
    var onTabDragEnded: ((SidebarDrag) -> Void)?
    var onTabDrop: ((SidebarDrag, NSPoint) -> Bool)?
    var dragScrollTimer: Timer?
    var crossingClick: () -> Void = { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    var detachmentClick: () -> Void = { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
    var onNewTab: (() -> Void)?
    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onTabMenu: ((UUID, NSEvent) -> Void)?
    /// A split's own menu, from its row between or round its halves; the split's id.
    var onSplitMenu: ((UUID, NSEvent) -> Void)?
    var onReorder: (([UUID]) -> Void)?
    var onRename: ((UUID, String) -> Void)?
    var onTabHover: ((UUID, Bool) -> Void)?
    /// The pointer came over a row's Peek favicon, or left it.
    var onTabPeekHover: ((UUID, Bool) -> Void)?
    /// Whether a tab's video is paused, or nil when it shows none.
    var playbackState: ((UUID) -> Bool?)?
    var peekState: ((UUID) -> BrowserTab?)?
    /// A pull or merge request's state, for the icon by its tab's repository.
    var pullRequestState: ((PullRequest) -> PullRequestDetails.State?)?
    /// What its tabs in developer mode show, as chosen in rise://settings.
    var developerTabLook = DeveloperTabLook()
    var onTogglePlayback: ((UUID) -> Void)?
    var onToggleMute: ((UUID) -> Void)?
    var onTabPress: (() -> Void)?
    init(archive: @escaping () -> Void, cleanUp: @escaping () -> Void) {
        archiveButton = DownloadsButton(title: "Downloads", action: archive)
        cleanUpButton = SidebarSortButton(action: cleanUp)
        titlebarNewTab = HoverHintButton(image: TablerIcon.image(TablerIcon.plus, size: 20, strokeWidth: ReloadMorph.lineWidth, description: "New Tab"),
                                         text: "New Tab", shortcut: "⌘T", action: {})
        super.init()
        newTab.target = self; newTab.action = #selector(createTab); newTab.isHidden = minimalNewTab
        titlebarNewTab.actionBlock = { [weak self] in self?.createTab() }
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.verticalScroller = ThinScroller(); scroll.verticalScroller?.controlSize = .small; scroll.scrollerStyle = .overlay
        scroll.documentView = rowsHost
        scroll.wantsLayer = true
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(listScrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        chosenPill.target = self; chosenPill.action = #selector(revealChosenTab)
        [pinnedView, newTab, scroll, chosenPill, archiveButton, cleanUpButton, nowPlaying].forEach(addSubview)
        bookmarksTitle.font = .systemFont(ofSize: 13, weight: .medium); bookmarksTitle.lineBreakMode = .byTruncatingTail
        bookmarksTitle.wantsLayer = true; bookmarksTitle.isHidden = true
        addSubview(bookmarksPane); addSubview(bookmarksTitle)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func createTab() { onNewTab?() }
    @objc private func listScrolled() { updateScrollCues(); onScrollFocusChanged?() }
    func update(tabs: [BrowserTab], selected: BrowserTab?, theme: RiseTheme, splits: [SplitTabGroup] = []) {
        // This runs on every change to any tab; only what changed is set, as each set is redrawn.
        if appliedTheme != theme {
            appliedTheme = theme
            fill = theme.background
            newTab.theme = theme; searchRow.apply(theme); chosenPill.apply(theme); nowPlaying.apply(theme)
            bookmarksPane.apply(theme); bookmarksTitle.textColor = TabAppearance.text(theme, selected: true)
            // Its ink is the cards' secondary label colour, in the sidebar's light or dark.
            scroll.verticalScroller?.appearance = theme.appearance
            for button in [archiveButton, cleanUpButton, titlebarNewTab] as [ChromeButton] {
                button.hoverHint?.appearance = theme.appearance
            }
            [archiveButton, cleanUpButton].forEach { $0.contentTintColor = theme.sidebarIcon }
            // New Tab's plus keeps its own ink over the sidebar, whatever colour the page bar takes.
            titlebarNewTab.contentTintColor = theme.newTabPlus
            for button in [archiveButton, cleanUpButton, titlebarNewTab] as [ChromeButton] {
                button.hoverColor = theme.text.withAlphaComponent(0.07)
            }
        }
        selectedTabID = selected?.id
        let ids = Set(tabs.map(\.id))
        for id in Array(rows.keys) where !ids.contains(id) { if let row = rows.removeValue(forKey: id) { fadeOut(row) } }
        tabsByID = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A split with a pinned tab in it shows in that tab's tile, the other tab with it.
        let allSplits = splits
        let tileSplits = allSplits.filter { [$0.leftID, $0.rightID].contains { tabsByID[$0]?.pinned == true } }
        let splits = allSplits.filter { group in !tileSplits.contains { $0.id == group.id } }
        tileSplitOwners = [:]
        for group in tileSplits {
            let owner = tabsByID[group.leftID]?.pinned == true ? group.leftID : group.rightID
            tileSplitOwners[group.leftID] = owner; tileSplitOwners[group.rightID] = owner
        }
        let splitIDs = Set(splits.flatMap { [$0.leftID, $0.rightID] })
        let inTiles = Set(tileSplitOwners.keys).subtracting(tileSplitOwners.values)
        let pinned = Array(tabs.filter { $0.pinned && !splitIDs.contains($0.id) && !inTiles.contains($0.id) }.prefix(PinnedLayout.maximum).map(\.id))
        updatePinned(pinned, selected: selected, theme: theme, splits: tileSplits)
        for tab in tabs {
            let row: TabRow
            if let existing = rows[tab.id] { row = existing }
            else {
                let id = tab.id
                row = TabRow(tab: tab) { [weak self] in self?.onClose?(id) }
                row.onSelect = { [weak self] in self?.onSelect?(id) }
                row.onChoose = { [weak self] range in self?.choose(id, range: range) }
                row.onMenu = { [weak self] event in self?.onTabMenu?(id, event) }
                row.onRename = { [weak self] title in self?.onRename?(id, title) }
                row.onDragStart = { [weak self] event in self?.beginTabDrag(id, event: event) }
                row.onDragMove = { [weak self] event in self?.moveTabDrag(event) }
                row.onDragEnd = { [weak self] event in self?.endTabDrag(at: event.locationInWindow) }
                row.onHover = { [weak self] hovering in
                    self?.onTabHover?(id, hovering)
                    if !hovering { self?.pointerLeftSearchedTab(id) }
                }
                row.onPointerMove = { [weak self] in self?.pointerMovedOverSearchedTab(id) }
                row.onPeekHover = { [weak self] over in self?.onTabPeekHover?(id, over) }
                row.onPress = { [weak self] in self?.onTabPress?() }
                row.onTogglePlayback = { [weak self] in self?.onTogglePlayback?(id) }
                row.onToggleMute = { [weak self] in self?.onToggleMute?(id) }
                rows[id] = row
            }
            let group = splits.first { $0.contains(tab.id) }
            row.isSplitMember = group != nil
            row.hoverFocuses = isSearchingTabs
            let isSelected = group.map { group in selected.map { group.contains($0.id) } ?? false } ?? (tab.id == selected?.id)
            row.update(tab: tab, selected: isSelected, theme: theme,
                       configuration: .forTab(tab, theme: theme, peek: peekState?(tab.id), developerLook: developerTabLook,
                                              pullRequestState: pullRequestState ?? { _ in nil }))
            row.setPlayback(paused: playbackState?(tab.id))
            if pinned.contains(tab.id) || inTiles.contains(tab.id) { if row.superview === rowsHost { row.removeFromSuperview() } }
            else if group == nil && !isInPlace(row) { rowsHost.addSubview(row) }
        }
        for id in Array(splitRows.keys) where !splits.contains(where: { $0.id == id }) { splitRows.removeValue(forKey: id)?.removeFromSuperview() }
        for group in splits {
            guard let left = rows[group.leftID], let right = rows[group.rightID] else { continue }
            let row = splitRows[group.id] ?? SplitTabRow(group: group, left: left, right: right)
            splitRows[group.id] = row
            let groupID = group.id
            row.onMenu = { [weak self] event in self?.onSplitMenu?(groupID, event) }
            if !isInPlace(row) { rowsHost.addSubview(row) }
            row.update(selected: selected.map { group.contains($0.id) } ?? false, theme: theme)
        }
        displayedRows = []; orderedIDs = []
        var seen = Set<UUID>()
        let listTabs = tabs.filter { !pinned.contains($0.id) && !inTiles.contains($0.id) }
        let groups = TabGroup.valid(tabGroups, tabIDs: listTabs.map(\.id))
        listGroups = groups
        rowGroups = [:]
        func append(_ tab: BrowserTab, in groupID: UUID?) {
            guard !seen.contains(tab.id) else { return }
            if let group = splits.first(where: { $0.contains(tab.id) }), let row = splitRows[group.id] {
                displayedRows.append(row); orderedIDs.append(group.leftID); seen.formUnion([group.leftID, group.rightID])
                if let groupID { rowGroups[group.leftID] = groupID }
            } else if let row = rows[tab.id] {
                displayedRows.append(row); orderedIDs.append(tab.id); seen.insert(tab.id)
                if let groupID { rowGroups[tab.id] = groupID }
            }
        }
        // A group's tabs follow its first, whatever lies between them.
        for tab in listTabs {
            if let group = groups.first(where: { $0.contains(tab.id) }) {
                for member in listTabs where group.contains(member.id) { append(member, in: group.id) }
            } else { append(tab, in: nil) }
        }
        unfilteredRows = displayedRows; unfilteredIDs = orderedIDs
        filterForSearch()
        if let drag, drag.pinSlot == nil, !displayedRows.contains(where: { $0 === drag.view }) { endTabDrag() }
        applyDragToList()
        needsLayout = true
        if bounds.width > 0 { layoutSubtreeIfNeeded() }
    }
    var orderedIDs: [UUID] = []
    /// Rows glide to new places unless the change is meant to land at once.
    private var animatesRows = true
    func update(tabs: [BrowserTab], selected: BrowserTab?, theme: RiseTheme, splits: [SplitTabGroup] = [], animated: Bool) {
        animatesRows = animated; defer { animatesRows = true }
        update(tabs: tabs, selected: selected, theme: theme, splits: splits)
        layoutSubtreeIfNeeded()
    }
    /// Lays the list out again, its rows gliding to their places or landing there at once.
    func relayout(animated: Bool) {
        animatesRows = animated; defer { animatesRows = true }
        needsLayout = true; layoutSubtreeIfNeeded()
    }
    func tabID(at point: NSPoint) -> UUID? {
        if let tile = pinnedView.tiles.values.first(where: { $0.superview === pinnedView && $0.convert($0.bounds, to: self).contains(point) }) {
            return tile.tabID
        }
        guard scroll.frame.contains(point) else { return nil }
        for row in displayedRows where row.convert(row.bounds, to: self).contains(point) {
            if let tab = row as? TabRow { return tab.tabID }
            if let pair = row as? SplitTabRow {
                return pair.convert(point, from: self).x < pair.bounds.midX ? pair.left.tabID : pair.right.tabID
            }
        }
        return nil
    }
    /// While the sidebar widens or narrows for Control-Command, its tiles follow its width each
    /// frame, as its rows do, rather than springing after it.
    var followsWidth = false
    override func layout() {
        super.layout(); let w = bounds.width
        let pinnedHeight = PinnedLayout.height(count: pinnedView.count)
        let lift = Self.pinnedLift
        // The grid's room fits tiles at their tallest; shorter, they sit at its bottom.
        let shown = PinnedLayout.height(count: pinnedView.count, tileHeight: pinnedView.tileHeight)
        pinnedView.frame = NSRect(x: 0, y: PinnedLayout.top-lift+pinnedHeight-shown, width: w, height: max(0, shown-PinnedLayout.bottom))
        pinnedView.layoutTiles(animated: animatesRows && window != nil && !followsWidth)
        let start: CGFloat = (pinnedHeight > 0 ? PinnedLayout.top+pinnedHeight : 98)-lift
        let shift = start-newTab.frame.minY
        // Without its row, New Tab is a line where the list starts, which pinning measures from.
        newTab.frame = NSRect(x: TabAppearance.inset, y: start, width: w-2*TabAppearance.inset, height: minimalNewTab ? 0 : TabAppearance.height)
        var scrollY = minimalNewTab ? start : newTab.frame.maxY+TabAppearance.spacing
        // Searching tabs, the search row heads the list, a little apart from the first tab.
        if isSearchingTabs {
            searchRow.frame = NSRect(x: TabAppearance.inset, y: scrollY, width: w-2*TabAppearance.inset, height: TabAppearance.height+searchRow.statusHeight)
            scrollY = searchRow.frame.maxY+TabSearchRow.gap
        }
        // The card takes room from the list's end closed; open, it lies over the list.
        let nowPlayingRoom = nowPlaying.isShown ? NowPlayingCard.collapsedHeight+6 : 0
        scroll.frame = NSRect(x: 0, y: scrollY, width: w, height: max(0, bounds.height-scrollY-44-nowPlayingRoom))
        // The grid grows and shrinks as tabs are pinned; what's below it slides to make room.
        if shift != 0, animatesRows, window != nil, newTab.frame.width > 0 {
            [newTab, searchRow, scroll].forEach { PinnedLayout.slideVertically($0, from: -shift) }
        }
        // Scrolled past a shorter list's end, it scrolls back by what it lost: the rows above slide
        // down into the gap while those below stay where they are, rather than all jumping.
        let clip = scroll.contentView, oldHeight = rowsHost.frame.height, oldOffset = clip.bounds.minY
        // Where each row is now, which a card coming in grows out from.
        var shownFrames: [UUID: NSRect] = [:]
        for (row, id) in zip(displayedRows, orderedIDs) where row.frame.width > 0 { shownFrames[id] = row.frame }
        let steadyWidth = w == lastListWidth && !inLiveResize && !followsWidth
        lastListWidth = w
        if !steadyWidth { finishRowReshapes() }
        targetFrames = [:]
        let plan = planList(width: w)
        let newHeight = max(plan.height+8, scroll.bounds.height)
        let furthest = max(0, newHeight-clip.bounds.height)
        let offset = newHeight < oldHeight && oldOffset > furthest ? furthest : oldOffset
        let scrollShift = animatesRows && window != nil && drag == nil ? offset-oldOffset : 0
        let stands = groupStands(shift: scrollShift), animatesGroups = animatesRows && window != nil && steadyWidth
        // Everything that moves now starts in the same frame, at the same pace.
        CATransaction.begin()
        if !turningRows.isEmpty { TabListMotion.pace = .fold }
        for (index, row) in displayedRows.enumerated() {
            let target = plan.rows[index]
            targetFrames[orderedIDs[index]] = target
            if drag?.view !== row && returningDrag?.view !== row {
                let opening = turningRows.contains(orderedIDs[index])
                moveRow(row, to: target, animated: animatesRows && row.frame.width > 0 && !opening, reshaping: steadyWidth && window != nil,
                        shift: row.frame.width > 0 && !opening ? scrollShift : 0)
            }
        }
        dropRowReshapes(keeping: displayedRows)
        placeGroups(plan, from: shownFrames, stands: stands, animated: animatesGroups, reshaping: steadyWidth, shift: scrollShift)
        coverRows(plan, from: stands, animated: animatesGroups && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        placeSelections(plan, from: shownFrames, animated: animatesGroups, shift: scrollShift)
        TabListMotion.pace = .list
        CATransaction.commit()
        rowsHost.frame = NSRect(x: 0, y: 0, width: w, height: newHeight)
        leavingRows.frame = rowsHost.bounds
        if offset != oldOffset {
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: offset)); scroll.reflectScrolledClipView(clip)
            // A closing row fades where it was on screen.
            if scrollShift != 0 { for row in leavingRows.subviews { row.frame = row.frame.offsetBy(dx: 0, dy: scrollShift) } }
        }
        archiveButton.frame = NSRect(x: downloadsCentreX-14, y: bounds.height-39, width: 28, height: 28)
        cleanUpButton.frame = NSRect(x: 10, y: bounds.height-39, width: 28, height: 28)
        nowPlaying.dock(x: TabAppearance.inset, width: w-2*TabAppearance.inset, bottom: bounds.height-46)
        layoutBookmarks()
        updateScrollCues()
        onScrollFocusChanged?()
    }
    /// Whether the list is long enough to scroll and is scrolled to its end.
    var isScrolledToEnd: Bool {
        let clip = scroll.contentView.bounds
        return rowsHost.frame.height > clip.height+1 && clip.maxY >= rowsHost.frame.height-2
    }
    /// A closed tab's row fades out quickly where it was, under the rows sliding into its place,
    /// and takes no clicks or hover meanwhile.
    private func fadeOut(_ row: TabRow) {
        guard row.superview === rowsHost, animatesRows, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            row.removeFromSuperview(); return
        }
        if leavingRows.superview !== rowsHost { rowsHost.addSubview(leavingRows, positioned: .below, relativeTo: nil) }
        leavingRows.frame = rowsHost.bounds
        row.onHover = nil; row.onPeekHover = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        leavingRows.addSubview(row)
        CATransaction.commit()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = TabListMotion.fadeOutDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            row.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { row.removeFromSuperview() }
        }
    }
}

/// Rows fading out after their tabs closed: shown, but not there to click.
final class LeavingRowsView: FlippedView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
