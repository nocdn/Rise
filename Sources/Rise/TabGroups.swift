import AppKit
import RiseCore

/// Tab groups: tabs gathered under a title in the sidebar, which folds them away under it or
/// shows them. A group's tabs sit together in the window's order, so the order extensions,
/// ⌘1–9 and sync see is the order the sidebar shows.
@MainActor extension BrowserController {
    /// Puts these tabs in a new group, together where the first of them is, and starts naming it.
    /// From the sidebar's selection, the selection's card becomes the group's.
    @discardableResult func groupTabs(_ ids: [UUID], title: String = "New Group", color: Int? = nil, collapsed: Bool = false,
                                      rename: Bool = true, fromSelection: Bool = false) -> UUID? {
        let members = tabs.filter { ids.contains($0.id) && !$0.pinned }.map(\.id)
        guard !members.isEmpty else { return nil }
        let color = color ?? TabGroupColor.next(after: tabGroups.filter { !$0.tabIDs.allSatisfy(members.contains) })
        for index in tabGroups.indices { tabGroups[index].tabIDs.removeAll { members.contains($0) } }
        tabGroups.removeAll { $0.tabIDs.isEmpty }
        let group = TabGroup(title: title, tabIDs: members, collapsed: collapsed, color: color)
        tabGroups.append(group)
        gather(group.id)
        if fromSelection { sidebar.handSelection(to: group.id) }
        update(); scheduleSave()
        if rename { sidebar.groupHeaders[group.id]?.beginRename() }
        return group.id
    }
    /// The tabs selected in the sidebar, into a new group with no title, its header ready to name it.
    func groupSelectedTabs() {
        let ids = sidebar.selectionTabIDs
        guard !ids.isEmpty else { return }
        groupTabs(ids, title: "", color: sidebar.selectionColor, fromSelection: true)
    }
    /// Into a group, at its end.
    func addTab(_ id: UUID, toGroup groupID: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }), !tab.pinned, let index = tabGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let others = tabGroups[index].tabIDs.filter { $0 != id }
        if let from = tabs.firstIndex(where: { $0.id == id }), let last = tabs.lastIndex(where: { others.contains($0.id) }) {
            let moving = tabs.remove(at: from)
            tabs.insert(moving, at: from < last ? last : last+1)
        }
        setGroup(of: [id], to: groupID)
    }
    /// Out of its group, to just after it; or, `inPlace`, where it is, at the group's edge.
    func removeTabFromGroup(_ id: UUID, inPlace: Bool = false) {
        guard let group = tabGroups.first(where: { $0.contains(id) }) else { return }
        if !inPlace, let from = tabs.firstIndex(where: { $0.id == id }), let last = tabs.lastIndex(where: { group.contains($0.id) }), last > from {
            let moving = tabs.remove(at: from); tabs.insert(moving, at: last)
        }
        setGroup(of: [id], to: nil)
    }
    /// A dragged tab's group, as its place in the list says: a split's two tabs go together.
    func dragChangedGroup(of id: UUID, to groupID: UUID?) {
        let pair = splitGroups.first { $0.contains(id) }
        setGroup(of: pair.map { [$0.leftID, $0.rightID] } ?? [id], to: groupID)
    }
    /// These tabs into the group, or out of any, where they are; its tabs kept in the window's order.
    func setGroup(of ids: [UUID], to groupID: UUID?) {
        for index in tabGroups.indices { tabGroups[index].tabIDs.removeAll { ids.contains($0) } }
        if let groupID, let index = tabGroups.firstIndex(where: { $0.id == groupID }) {
            let members = Set(tabGroups[index].tabIDs+ids)
            tabGroups[index].tabIDs = tabs.map(\.id).filter { members.contains($0) }
        }
        tabGroups.removeAll { $0.tabIDs.isEmpty }
        update(); scheduleSave()
    }
    /// A tab opened from a grouped tab's link joins the group, just above its opener as any other.
    func joinOpenersGroup(_ tab: BrowserTab, opener: UUID?) {
        guard let opener, !tab.pinned, let index = tabGroups.firstIndex(where: { $0.contains(opener) }) else { return }
        let members = Set(tabGroups[index].tabIDs+[tab.id])
        tabGroups[index].tabIDs = tabs.map(\.id).filter { members.contains($0) }
    }
    /// Moves a group's tabs together, where its first tab is.
    func gather(_ groupID: UUID) {
        guard let group = tabGroups.first(where: { $0.id == groupID }),
              let first = tabs.firstIndex(where: { group.contains($0.id) }) else { return }
        let members = tabs.filter { group.contains($0.id) }
        var rest = tabs.filter { !group.contains($0.id) }
        rest.insert(contentsOf: members, at: tabs[..<first].filter { !group.contains($0.id) }.count)
        if rest.map(\.id) != tabs.map(\.id) { tabs = rest }
        if let index = tabGroups.firstIndex(where: { $0.id == groupID }) { tabGroups[index].tabIDs = members.map(\.id) }
    }
    /// Before each update: groups keep only tabs still in the list, an empty one goes, each group
    /// lists its tabs in the window's order, as a drag within it leaves them, and each group's tabs
    /// sit together, as tabs closed, pinned or reordered from elsewhere (sync) can leave them.
    func tidyTabGroups() {
        guard !tabGroups.isEmpty else { return }
        let valid = TabGroup.valid(tabGroups, tabIDs: tabs.filter { !$0.pinned }.map(\.id))
        if valid != tabGroups { tabGroups = valid }
        for group in tabGroups {
            let places = tabs.indices.filter { group.contains(tabs[$0].id) }
            if let first = places.first, let last = places.last, last-first+1 != places.count { gather(group.id) }
        }
    }
    /// Moving the current tab over a group's edge takes it into the group, or out, where it is,
    /// rather than past the group's tab; past a folded group, it goes past the whole group.
    func moveCurrentTabOverGroupEdge(by direction: Int) -> Bool {
        guard let tab = selectedTab, !tab.pinned, activeSplitGroup == nil else { return false }
        let list = tabs.filter { !$0.pinned }
        guard let index = list.firstIndex(where: { $0 === tab }) else { return false }
        let next = list.indices.contains(index+direction) ? list[index+direction] : nil
        if let own = tabGroups.first(where: { $0.contains(tab.id) }) {
            guard next.map({ !own.contains($0.id) }) ?? true else { return false }
            removeTabFromGroup(tab.id, inPlace: true); return true
        }
        guard let next, let group = tabGroups.first(where: { $0.contains(next.id) }) else { return false }
        if group.collapsed {
            let before = tabs.map(\.id)
            var order = before.filter { $0 != tab.id }
            let edge = direction > 0 ? order.lastIndex { group.contains($0) }.map { $0+1 } : order.firstIndex { group.contains($0) }
            order.insert(tab.id, at: edge ?? 0)
            reorderTabs(order)
            registerTabOrderUndo(before, name: "Move Tab")
            return true
        }
        setGroup(of: [tab.id], to: group.id); return true
    }
    func toggleGroup(_ id: UUID) {
        guard let index = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        tabGroups[index].collapsed.toggle()
        update(); scheduleSave()
    }
    func renameGroup(_ id: UUID, _ title: String) {
        guard let index = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        tabGroups[index].title = title
        update(); scheduleSave()
    }
    func setGroupColor(_ id: UUID, _ color: Int) {
        guard let index = tabGroups.firstIndex(where: { $0.id == id }), tabGroups[index].color != color else { return }
        tabGroups[index].color = color
        update(); scheduleSave()
    }
    /// How long ⌘Z, and the bar's Undo, can put a group just let go back together.
    static let ungroupUndoDuration: TimeInterval = 10
    /// Lets the group go, its tabs staying where they are. The bar says so, with Undo, and ⌘Z
    /// puts it back together while it does.
    func ungroup(_ id: UUID) {
        guard let index = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        let group = tabGroups.remove(at: index)
        update(); scheduleSave()
        // The ungrouping is what ⌘Z takes back now, not a tab moved before it.
        tabOrderUndoPending = false
        ungroupUndo?.expiry.cancel()
        let count = group.tabIDs.count, words = "Ungrouped \(count) Tab\(count == 1 ? "" : "s")"
        let expiry = DispatchWorkItem { [weak self] in self?.ungroupUndo = nil }
        ungroupUndo = UngroupUndo(group: group, index: index, words: words, expiry: expiry)
        DispatchQueue.main.asyncAfter(deadline: .now()+Self.ungroupUndoDuration, execute: expiry)
        selectedBar.showNotice(words, image: BarNotice.ungroupImage, action: BarNotice.Link(text: "Undo") { [weak self] in
            self?.undoUngroup()
        }, hold: Self.ungroupUndoDuration)
    }
    /// The group just let go, back as it was, round those of its tabs still open and in no other group.
    @discardableResult func undoUngroup() -> Bool {
        guard let undo = ungroupUndo else { return false }
        discardUngroupUndo()
        let grouped = Set(tabGroups.flatMap(\.tabIDs))
        let members = tabs.filter { undo.group.contains($0.id) && !$0.pinned && !grouped.contains($0.id) }.map(\.id)
        guard !members.isEmpty, !tabGroups.contains(where: { $0.id == undo.group.id }) else { return false }
        var group = undo.group
        group.tabIDs = members
        tabGroups.insert(group, at: min(undo.index, tabGroups.count))
        gather(group.id)
        update(); scheduleSave()
        return true
    }
    /// No more offering to undo the ungrouping, in the bar or by ⌘Z.
    func discardUngroupUndo() {
        guard let undo = ungroupUndo else { return }
        ungroupUndo = nil; undo.expiry.cancel()
        if selectedBar.notice?.text == undo.words { selectedBar.hideNotice() }
    }
    /// ⌘Z while the bar offers to undo an ungrouping, unless a name or an address is being typed.
    func handleUngroupUndoKey(_ event: NSEvent) -> Bool {
        guard ungroupUndo != nil, event.type == .keyDown, keyboardShortcuts.matches("undo:", event), palette.isHidden,
              !(window?.firstResponder is NSText) else { return false }
        return undoUngroup()
    }
    /// Reloads each of the group's tabs. One still asleep, holding no page, has nothing to reload:
    /// it loads afresh when it's shown.
    func reloadGroup(_ id: UUID) {
        guard let group = tabGroups.first(where: { $0.id == id }) else { return }
        for tab in tabs where group.contains(tab.id) && !tab.isDormant {
            if tab.page.url == nil, let url = tab.requestedURL { tab.load(url) } else { tab.page.reload() }
        }
        if let selectedID, group.contains(selectedID) { selectedReloadButton?.armAnimation() }
        update()
    }
    /// Closes the group's tabs, the current one last, so the tab shown next is one outside it.
    /// ⌘⇧T brings them all back, in the group, where they were.
    func closeGroup(_ id: UUID) {
        guard let group = tabGroups.first(where: { $0.id == id }) else { return }
        let index = tabs.firstIndex { group.contains($0.id) } ?? 0
        tabGroups.removeAll { $0.id == id }
        let members = tabs.filter { group.contains($0.id) }.map(\.id)
        for tabID in members.filter({ $0 != selectedID })+members.filter({ $0 == selectedID }) { closeTab(tabID) }
        closedTabGroups.append(ClosedTabGroup(group: group, index: index))
        // One whose tabs have all fallen off the end of the closed tabs has nothing left to bring back.
        closedTabGroups.removeAll { closed in !closedTabs.contains { closed.group.contains($0.id) } }
        update(); scheduleSave()
    }
    /// A group closed whole, open again as it was, with its title, colour, icon and folding, where
    /// it was: there among the tabs, or after a group that's there now.
    func reopenClosedGroup(_ id: UUID, shows: Bool = true) {
        guard let place = closedTabGroups.lastIndex(where: { $0.group.id == id }) else { return }
        let closed = closedTabGroups.remove(at: place)
        let saved = closed.group.tabIDs.compactMap { tabID in closedTabs.firstIndex { $0.id == tabID }.map { closedTabs.remove(at: $0) } }
        guard !saved.isEmpty else { return }
        let back = saved.map(reopened)
        tabs.insert(contentsOf: back, at: reopenedGroupIndex(closed.index))
        var group = closed.group
        group.tabIDs = back.map(\.id)
        if tabGroups.contains(where: { $0.id == group.id }) { group.id = UUID() }
        tabGroups.append(group)
        if shows || selectedTab == nil { select(back[0].id) } else { update() }
        scheduleSave()
    }
    /// `index` among the window's tabs, past the pinned ones, and moved on past a group it would part.
    private func reopenedGroupIndex(_ index: Int) -> Int {
        let place = min(max(index, tabs.firstIndex { !$0.pinned } ?? tabs.count), tabs.count)
        guard place > 0, place < tabs.count, let around = tabGroups.first(where: { $0.contains(tabs[place-1].id) }),
              around.contains(tabs[place].id), let last = tabs.lastIndex(where: { around.contains($0.id) }) else { return place }
        return last+1
    }
    /// What was closed lately, newest first, for the Recently Closed menus: tabs, and each group
    /// closed whole as one item that brings it back.
    func recentlyClosedItems(limit: Int = 15) -> [NSMenuItem] {
        var items: [NSMenuItem] = [], listed = Set<UUID>()
        for saved in closedTabs.reversed() where items.count < limit {
            if let closed = closedTabGroups.last(where: { $0.group.contains(saved.id) }) {
                guard listed.insert(closed.group.id).inserted else { continue }
                let count = closed.group.tabIDs.filter { id in closedTabs.contains { $0.id == id } }.count
                let groupID = closed.group.id
                items.append(menuItem("\(closed.group.displayTitle) (\(count) Tab\(count == 1 ? "" : "s"))") { [weak self] in
                    self?.reopenClosedGroup(groupID)
                })
            } else {
                let item = menuItem(saved.title) { [weak self] in self?.reopenClosedTab(saved.id) }
                item.toolTip = saved.url
                items.append(item)
            }
        }
        return items
    }
    func groupMenu(_ id: UUID, event: NSEvent) {
        guard let menu = makeGroupMenu(id), let header = sidebar.groupHeaders[id] else { return }
        NSMenu.popUpContextMenu(menu.separatingIconSections(), with: event, for: header)
    }
    func makeGroupMenu(_ id: UUID) -> NSMenu? {
        guard let group = tabGroups.first(where: { $0.id == id }), let header = sidebar.groupHeaders[id] else { return nil }
        let menu = NSMenu()
        menu.addItem(menuItem("Rename Group") { [weak header] in header?.beginRename() })
        menu.addItem(menuItem(group.collapsed ? "Expand Group" : "Collapse Group") { [weak self] in self?.toggleGroup(id) })
        let colors = NSMenuItem(title: "Colour", action: nil, keyEquivalent: "")
        let colorMenu = NSMenu()
        for (index, swatch) in TabGroupColor.all.enumerated() {
            let item = menuItem(swatch.name, checked: group.color == index) { [weak self] in self?.setGroupColor(id, index) }
            item.image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
                swatch.base.setFill(); NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill(); return true
            }
            colorMenu.addItem(item)
        }
        colors.submenu = colorMenu
        menu.addItem(colors)
        menu.addItem(menuItem("Change Icon…") { [weak self] in self?.showGroupIconPicker(id) })
        menu.addItem(.separator())
        menu.addItem(menuItem("Reload Tabs") { [weak self] in self?.reloadGroup(id) })
        menu.addItem(menuItem("Ungroup Tabs") { [weak self] in self?.ungroup(id) })
        menu.addItem(menuItem("Close Group") { [weak self] in self?.closeGroup(id) })
        return menu
    }
    /// The tab menu's group items: into a new group or one there is, or out of its own.
    func addGroupItems(for tab: BrowserTab, to menu: NSMenu) {
        guard !tab.pinned else { return }
        let id = tab.id
        menu.addItem(.separator())
        if let group = tabGroups.first(where: { $0.contains(id) }) {
            menu.addItem(menuItem(group.title.isEmpty ? "Remove from Group" : "Remove from \u{201C}\(group.title)\u{201D}") { [weak self] in self?.removeTabFromGroup(id) })
            return
        }
        menu.addItem(menuItem("Add to New Group") { [weak self] in self?.groupTabs([id]) })
        guard !tabGroups.isEmpty else { return }
        let item = NSMenuItem(title: "Add to Group", action: nil, keyEquivalent: "")
        let groups = NSMenu()
        for group in tabGroups { groups.addItem(menuItem(group.displayTitle) { [weak self] in self?.addTab(id, toGroup: group.id) }) }
        item.submenu = groups
        menu.addItem(item)
    }
}

/// A group closed whole: as it was, its tabs among the closed tabs, and where its first tab was.
struct ClosedTabGroup {
    let group: TabGroup
    let index: Int
}

/// A group just let go, where it was in the list of groups, and what the bar said of it.
struct UngroupUndo {
    let group: TabGroup
    let index: Int
    let words: String
    let expiry: DispatchWorkItem
}
