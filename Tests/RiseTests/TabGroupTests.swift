import XCTest
import AppKit
@testable import Rise
import RiseCore

final class TabGroupTests: XCTestCase {
    /// A window with `count` tabs in its list, top to bottom.
    @MainActor private func browser(tabs count: Int) -> (BrowserController, [BrowserTab]) {
        _ = NSApplication.shared
        let browser = BrowserController(sessionURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("session.json"), restore: false)
        browser.showWindow(nil)
        browser.sidebar.crossingClick = {}; browser.sidebar.detachmentClick = {}
        for _ in 0..<count { _ = browser.addTab() }
        browser.root.layoutSubtreeIfNeeded()
        return (browser, browser.tabs.filter { !$0.pinned })
    }
    @MainActor private func clean(_ browser: BrowserController) {
        browser.sidebar.cancelTabInteractions(); browser.saveWork?.cancel()
        browser.tabs.forEach { $0.cancelLoad() }; browser.window?.orderOut(nil)
        try? FileManager.default.removeItem(at: browser.sessionURL.deletingLastPathComponent())
    }
    @MainActor private func send(_ type: NSEvent.EventType, _ point: NSPoint, in view: NSView, browser: BrowserController, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: browser.window!.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        browser.window!.sendEvent(event)
    }
    /// A click on a tab's row, with Shift or Command held or neither.
    @MainActor private func click(_ tab: BrowserTab, _ browser: BrowserController, shift: Bool = false, command: Bool = false) {
        guard let row = browser.sidebar.rows[tab.id] else { return XCTFail("No row") }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            send(type, NSPoint(x: 60, y: row.bounds.midY), in: row, browser: browser,
                 flags: NSEvent.ModifierFlags().union(shift ? .shift : []).union(command ? .command : []))
        }
    }
    /// Lands every row narrowing or widening, as the end of its steps would.
    @MainActor private func settle(_ browser: BrowserController) {
        browser.sidebar.stepRowReshapes(at: CACurrentMediaTime()+1)
    }
    /// Where a view rests, rows narrowing or widening landed.
    @MainActor private func frame(_ view: NSView?, _ browser: BrowserController) -> NSRect {
        browser.sidebar.layoutSubtreeIfNeeded(); settle(browser)
        return view.map { $0.convert($0.bounds, to: browser.sidebar.rowsHost) } ?? .zero
    }

    @MainActor func testGroupingGathersItsTabsUnderATitleInACardAndSavesThem() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[3].id], title: "Work", rename: false))
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[0], tabs[1], tabs[3], tabs[2], tabs[4]].map(\.id), "Its tabs come together where its first was")
        let card = frame(browser.sidebar.groupBackgrounds[id], browser), header = frame(browser.sidebar.groupHeaders[id], browser)
        for member in [tabs[1], tabs[3]] {
            let row = frame(browser.sidebar.rows[member.id], browser)
            XCTAssertGreaterThan(row.minX, card.minX); XCTAssertLessThan(row.maxX, card.maxX, "Its tabs sit in from the card's edges")
            XCTAssertGreaterThan(row.minY, header.maxY); XCTAssertLessThan(row.maxY, card.maxY)
        }
        XCTAssertEqual(card.minX, frame(browser.sidebar.rows[tabs[0].id], browser).minX, "The card is as wide as a tab")
        XCTAssertGreaterThan(frame(browser.sidebar.rows[tabs[2].id], browser).minY, card.maxY)
        XCTAssertEqual(browser.sidebar.groupHeaders[id]?.title.stringValue, "Work")
        browser.saveNow(); SessionStorage.writer.sync {}
        let saved = try XCTUnwrap(SessionStorage.read(from: browser.sessionURL))
        XCTAssertEqual(saved.tabGroups.map(\.title), ["Work"]); XCTAssertEqual(saved.tabGroups.first?.tabIDs, [tabs[1].id, tabs[3].id])
    }
    @MainActor func testRemovingATabPutsItJustAfterItsGroupAndALinkFromOneJoinsIt() throws {
        let (browser, tabs) = browser(tabs: 4); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs(tabs[0...2].map(\.id), rename: false))
        browser.removeTabFromGroup(tabs[0].id)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[1], tabs[2], tabs[0], tabs[3]].map(\.id))
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, [tabs[1].id, tabs[2].id])
        let opened = browser.addTab(background: true, opener: tabs[2].id)
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, [tabs[1].id, opened.id, tabs[2].id], "Just above its opener, in its group")
        XCTAssertEqual(browser.sidebar.groupHeaders.count, 1)
        _ = id
    }
    @MainActor func testFoldingPutsTheHeaderInItsTabsPlaceTurningTheChevronAndTheyMoveAsOne() throws {
        let (browser, tabs) = browser(tabs: 4); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        let header = try XCTUnwrap(browser.sidebar.groupHeaders[id])
        browser.toggleGroup(id)
        XCTAssertTrue(header.isChevronTurning, "The chevron springs round")
        XCTAssertEqual(browser.sidebar.orderedIDs, [tabs[0].id, id, tabs[3].id], "The header stands in the list for its tabs")
        XCTAssertTrue(browser.sidebar.displayedRows.contains { $0 === header })
        XCTAssertEqual(frame(header, browser), frame(browser.sidebar.groupBackgrounds[id], browser), "Folded, the card is its header")
        XCTAssertEqual(frame(header, browser).height, TabAppearance.height, "As tall as a tab")
        XCTAssertEqual(frame(header, browser).minX, frame(browser.sidebar.rows[tabs[0].id], browser).minX, "Where a tab is")
        // Moved past, as by a drag: its tabs stay together where the header is.
        browser.reorderTabs(browser.sidebar.tabOrder([id, tabs[0].id, tabs[3].id]))
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[1], tabs[2], tabs[0], tabs[3]].map(\.id))
        let start = header.shownChevronAngle
        browser.toggleGroup(id)
        XCTAssertTrue(header.isChevronTurning)
        XCTAssertEqual(frame(header, browser).height, TabAppearance.height, "Open, it's as tall")
        XCTAssertEqual(browser.sidebar.orderedIDs, [tabs[1], tabs[2], tabs[0], tabs[3]].map(\.id))
        XCTAssertFalse(browser.sidebar.rows[tabs[1].id]!.isHidden)
        _ = start
    }
    @MainActor func testDraggingATabBetweenAGroupsTabsJoinsItAndOutPastItsHeaderLeavesIt() throws {
        let (browser, tabs) = browser(tabs: 4); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        let row = try XCTUnwrap(browser.sidebar.rows[tabs[3].id])
        let host = browser.sidebar.rowsHost
        send(.leftMouseDown, NSPoint(x: 50, y: 17), in: row, browser: browser)
        let x = frame(row, browser).minX+50
        send(.leftMouseDragged, NSPoint(x: x, y: frame(row, browser).midY-4), in: host, browser: browser)
        send(.leftMouseDragged, NSPoint(x: x, y: frame(browser.sidebar.rows[tabs[2].id], browser).midY), in: host, browser: browser)
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, [tabs[1].id, tabs[3].id, tabs[2].id], "Between its tabs, it's in the group")
        XCTAssertEqual(try XCTUnwrap(browser.sidebar.targetFrames[tabs[3].id]).minX, frame(browser.sidebar.rows[tabs[1].id], browser).minX, "Its place is set in as theirs are")
        send(.leftMouseDragged, NSPoint(x: x, y: frame(browser.sidebar.rows[tabs[0].id], browser).midY), in: host, browser: browser)
        send(.leftMouseUp, NSPoint(x: x, y: frame(browser.sidebar.rows[tabs[0].id], browser).midY), in: host, browser: browser)
        browser.sidebar.finishReturningTab()
        XCTAssertEqual(browser.tabs.map(\.id).first, tabs[3].id)
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, [tabs[1].id, tabs[2].id], "Past the header, it's out of the group")
        XCTAssertEqual(browser.tabGroups.first?.id, id)
    }
    @MainActor func testMovingTheCurrentTabOverAGroupsEdgeTakesItInOrOutAndPastAFoldedOne() throws {
        let (browser, tabs) = browser(tabs: 4); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        browser.select(tabs[0].id)
        browser.moveCurrentTab(by: 1)
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, [tabs[0].id, tabs[1].id, tabs[2].id], "Down into the group, at its top")
        XCTAssertEqual(browser.tabs.map(\.id), tabs.map(\.id))
        browser.moveCurrentTab(by: -1)
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, [tabs[1].id, tabs[2].id], "Up out of it again")
        browser.toggleGroup(id)
        browser.select(tabs[3].id)
        browser.moveCurrentTab(by: -1)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[0], tabs[3], tabs[1], tabs[2]].map(\.id), "Past a folded group whole")
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, [tabs[1].id, tabs[2].id])
    }
    @MainActor func testPinningOrClosingAGroupsTabsTakesThemOutAndAnEmptyGroupGoes() throws {
        let (browser, tabs) = browser(tabs: 3); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[0].id, tabs[1].id], rename: false))
        tabs[0].pinned = true; browser.update()
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, [tabs[1].id])
        browser.closeTab(tabs[1].id)
        XCTAssertTrue(browser.tabGroups.isEmpty)
        XCTAssertNil(browser.sidebar.groupHeaders[id]); XCTAssertNil(browser.sidebar.groupBackgrounds[id])
    }
    @MainActor func testSearchingShowsAFoldedGroupsTabsWithoutHeadersAndEndingFoldsThemAgain() throws {
        let (browser, tabs) = browser(tabs: 3); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        browser.toggleGroup(id)
        browser.sidebar.tabSearch = ""; browser.sidebar.filterForSearch(); browser.sidebar.relayout(animated: false)
        XCTAssertEqual(browser.sidebar.orderedIDs, tabs.map(\.id))
        XCTAssertTrue(browser.sidebar.groupHeaders.isEmpty)
        browser.sidebar.tabSearch = nil; browser.sidebar.filterForSearch(); browser.sidebar.relayout(animated: false)
        XCTAssertEqual(browser.sidebar.orderedIDs, [tabs[0].id, id])
        XCTAssertNotNil(browser.sidebar.foldedRows[tabs[1].id], "Its tabs fold away under it again")
    }

    @MainActor func testCommandClickingTabsSelectsThemWithoutSwitchingEachRunInACardOfItsGroupsColour() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[1].id)
        let sidebar: SidebarView = browser.sidebar
        let plain = frame(sidebar.rows[tabs[0].id], browser)
        click(tabs[3], browser, command: true)
        XCTAssertTrue(browser.selectedTab === tabs[1], "Command-clicking doesn't switch tabs")
        XCTAssertEqual(sidebar.selectionIDs, [tabs[3].id], "It's selected alone, not with the current tab")
        XCTAssertFalse(sidebar.rowReshapes.isEmpty, "Its row narrows into its card frame by frame")
        click(tabs[1], browser, command: true)
        XCTAssertEqual(sidebar.selectionIDs, [tabs[1].id, tabs[3].id], "The current tab can be Command-clicked in too")
        settle(browser)
        XCTAssertTrue(sidebar.rowReshapes.isEmpty); XCTAssertNil(sidebar.reshapeLink)
        XCTAssertEqual(sidebar.selectionCards.count, 2, "Apart, each has a card")
        let theme = try XCTUnwrap(sidebar.appliedTheme)
        for card in sidebar.selectionCards {
            XCTAssertEqual(card.layer?.backgroundColor, TabGroupColor.fill(sidebar.selectionColor, theme).cgColor, "In the colour their group will take")
            let row = frame(sidebar.rows[card.rowIDs.contains(tabs[1].id) ? tabs[1].id : tabs[3].id], browser)
            XCTAssertEqual(card.frame.minX, plain.minX); XCTAssertEqual(card.frame.width, plain.width, "As wide as a tab")
            XCTAssertEqual(row.minX, plain.minX+TabSelectionLayout.indent); XCTAssertEqual(row.width, plain.width-2*TabSelectionLayout.indent, "Its tab is set in from its edges")
            XCTAssertEqual(row.minY, card.frame.minY+TabSelectionLayout.padding); XCTAssertEqual(card.frame.maxY, row.maxY+TabSelectionLayout.padding)
        }
        XCTAssertTrue(sidebar.groupHeaders.isEmpty, "No header yet")
        XCTAssertGreaterThan(frame(sidebar.rows[tabs[1].id], browser).minY-frame(sidebar.rows[tabs[0].id], browser).maxY,
                             TabAppearance.spacing+TabSelectionLayout.padding, "The tabs move down to make room for the card")
        // Joined by the tab between them, one card holds all three.
        click(tabs[2], browser, command: true); settle(browser)
        XCTAssertEqual(sidebar.selectionCards.count, 1)
        XCTAssertEqual(sidebar.selectionCards.first?.rowIDs, Set([tabs[1], tabs[2], tabs[3]].map(\.id)))
        // Command-clicked again, a tab leaves it.
        click(tabs[3], browser, command: true); settle(browser)
        XCTAssertEqual(sidebar.selectionIDs, [tabs[1].id, tabs[2].id])
        XCTAssertEqual(frame(sidebar.rows[tabs[3].id], browser).width, plain.width)
        // Escape lets them all go, leaving the current tab as it was.
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: browser.window!.windowNumber, context: nil, characters: "\u{1b}",
                                                    charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        browser.window!.sendEvent(escape)
        XCTAssertTrue(sidebar.selectionIDs.isEmpty); XCTAssertTrue(browser.selectedTab === tabs[1])
        settle(browser)
        XCTAssertEqual(frame(sidebar.rows[tabs[1].id], browser).width, plain.width)
        // A plain click lets them go too, and switches.
        click(tabs[4], browser, command: true)
        click(tabs[3], browser)
        XCTAssertTrue(sidebar.selectionIDs.isEmpty); XCTAssertTrue(browser.selectedTab === tabs[3])
    }
    @MainActor func testShiftClickingSelectsTheRunFromTheLastCommandClickedOrTheCurrentTabAsInFinder() throws {
        let (browser, tabs) = browser(tabs: 7); defer { clean(browser) }
        browser.select(tabs[1].id)
        let sidebar: SidebarView = browser.sidebar
        func selected(_ indices: [Int]) -> Set<UUID> { Set(indices.map { tabs[$0].id }) }
        click(tabs[4], browser, shift: true)
        XCTAssertTrue(browser.selectedTab === tabs[1], "Shift-clicking doesn't switch tabs")
        XCTAssertEqual(sidebar.selectionIDs, selected([1, 2, 3, 4]), "From the current tab to it, both included")
        settle(browser)
        XCTAssertEqual(sidebar.selectionCards.count, 1, "Next to each other, they share a card")
        click(tabs[2], browser, shift: true)
        XCTAssertEqual(sidebar.selectionIDs, selected([1, 2]), "Another Shift-click redraws the run from the same tab")
        click(tabs[0], browser, shift: true)
        XCTAssertEqual(sidebar.selectionIDs, selected([0, 1]), "Upwards too")
        sidebar.clearSelection()
        // Command-clicks, then a Shift-click: the run from the last one Command-clicked, with the others.
        click(tabs[0], browser, command: true); click(tabs[3], browser, command: true)
        click(tabs[5], browser, shift: true)
        XCTAssertEqual(sidebar.selectionIDs, selected([0, 3, 4, 5]))
        click(tabs[6], browser, shift: true)
        XCTAssertEqual(sidebar.selectionIDs, selected([0, 3, 4, 5, 6]))
        click(tabs[4], browser, shift: true)
        XCTAssertEqual(sidebar.selectionIDs, selected([0, 3, 4]), "Drawn back, the run lets go of the rest of it, keeping the first")
        click(tabs[6], browser, command: true); click(tabs[5], browser, shift: true)
        XCTAssertEqual(sidebar.selectionIDs, selected([0, 3, 4, 5, 6]), "A Command-click starts the next run")
        XCTAssertTrue(browser.selectedTab === tabs[1])
        settle(browser)
        XCTAssertEqual(sidebar.selectionCards.count, 2)
        // A run over a folded group passes its hidden tabs by.
        sidebar.clearSelection()
        let group = try XCTUnwrap(browser.groupTabs([tabs[2].id, tabs[3].id], title: "Folded", collapsed: true, rename: false))
        browser.select(tabs[0].id)
        click(tabs[5], browser, shift: true)
        XCTAssertEqual(sidebar.selectionIDs, selected([0, 1, 4, 5]))
        XCTAssertNotNil(browser.tabGroups.first { $0.id == group })
        // Shift or Command, a quick second click doesn't start renaming the tab.
        let row = try XCTUnwrap(sidebar.rows[tabs[5].id])
        for flags in [NSEvent.ModifierFlags.shift, .command] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: row.convert(NSPoint(x: 60, y: row.bounds.midY), to: nil),
                modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: browser.window!.windowNumber,
                context: nil, eventNumber: 1, clickCount: 2, pressure: 1))
            browser.window!.sendEvent(event)
            send(.leftMouseUp, NSPoint(x: 60, y: row.bounds.midY), in: row, browser: browser, flags: flags)
            XCTAssertFalse(row.isRenaming)
        }
    }
    @MainActor func testAddSelectedToGroupLeadsTheirMenuAndGroupsThemUnderAnEmptyHeaderToName() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[0].id)
        let sidebar: SidebarView = browser.sidebar
        click(tabs[2], browser, command: true); click(tabs[4], browser, command: true); click(tabs[0], browser, command: true); settle(browser)
        let color = sidebar.selectionColor
        let firstCard = try XCTUnwrap(sidebar.selectionCards.first { $0.rowIDs.contains(tabs[0].id) })
        XCTAssertEqual(browser.makeTabMenu(tabs[1].id)?.items.first?.title, "Copy Link", "Not selected, its menu is as it was")
        let menu = try XCTUnwrap(browser.makeTabMenu(tabs[2].id))
        XCTAssertEqual(menu.items.first?.title, "Add Selected to Group")
        XCTAssertEqual(menu.items[1].isSeparatorItem, true, "In a section of its own")
        menu.performActionForItem(at: 0)
        let group = try XCTUnwrap(browser.tabGroups.first)
        XCTAssertEqual(group.tabIDs, [tabs[0], tabs[2], tabs[4]].map(\.id)); XCTAssertEqual(group.title, ""); XCTAssertEqual(group.color, color)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[0], tabs[2], tabs[4], tabs[1], tabs[3]].map(\.id), "They come together where the first was")
        XCTAssertTrue(browser.selectedTab === tabs[0])
        XCTAssertTrue(sidebar.selectionIDs.isEmpty); XCTAssertTrue(sidebar.selectionCards.isEmpty)
        XCTAssertTrue(sidebar.groupBackgrounds[group.id] === firstCard, "The selection's card becomes the group's")
        let header = try XCTUnwrap(sidebar.groupHeaders[group.id])
        XCTAssertTrue(header.isRenaming, "Its header is ready to type its name")
        XCTAssertEqual(header.title.stringValue, "")
        settle(browser)
        XCTAssertGreaterThan(frame(sidebar.rows[tabs[0].id], browser).minY, frame(header, browser).maxY, "Its tabs move down under the header")
        header.title.stringValue = "Lisbon"; browser.window?.makeFirstResponder(nil)
        XCTAssertEqual(browser.tabGroups.first?.title, "Lisbon")
    }
    @MainActor func testSelectedTabsInAGroupSitInACardInsideItsCard() throws {
        let (browser, tabs) = browser(tabs: 4); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id, tabs[3].id], rename: false))
        browser.select(tabs[0].id)
        click(tabs[2], browser, command: true); settle(browser)
        let sidebar: SidebarView = browser.sidebar
        let group = frame(sidebar.groupBackgrounds[id], browser)
        let nested = try XCTUnwrap(sidebar.selectionCards.first { $0.rowIDs == [tabs[2].id] }).frame
        XCTAssertEqual(nested.minX, group.minX+TabGroupLayout.indent); XCTAssertEqual(nested.maxX, group.maxX-TabGroupLayout.trailing)
        XCTAssertGreaterThan(nested.minY, frame(sidebar.rows[tabs[1].id], browser).maxY)
        XCTAssertLessThan(nested.maxY, frame(sidebar.rows[tabs[3].id], browser).minY)
        XCTAssertEqual(frame(sidebar.rows[tabs[2].id], browser).minX, nested.minX+TabSelectionLayout.indent)
        // Each card in a card, and each tab in one, is rounded to follow the one round it.
        let card = try XCTUnwrap(sidebar.selectionCards.first { $0.rowIDs == [tabs[2].id] })
        XCTAssertEqual(sidebar.groupBackgrounds[id]?.radius, TabAppearance.radius)
        XCTAssertEqual(card.radius, TabAppearance.radius-TabGroupLayout.indent)
        XCTAssertEqual(sidebar.rows[tabs[1].id]?.layer?.cornerRadius, TabAppearance.radius-TabGroupLayout.indent)
        XCTAssertEqual(sidebar.rows[tabs[2].id]?.layer?.cornerRadius, TabAppearance.radius-TabGroupLayout.indent-TabSelectionLayout.indent)
    }

    @MainActor func testCardsAreRoundedAsTabsAndKeepTheirColourOpenOrFolded() throws {
        let (browser, tabs) = browser(tabs: 3); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        let card = try XCTUnwrap(browser.sidebar.groupBackgrounds[id]), header = try XCTUnwrap(browser.sidebar.groupHeaders[id])
        let tab = try XCTUnwrap(browser.sidebar.rows[tabs[0].id])
        XCTAssertEqual(card.radius, TabAppearance.radius, "Open, it's rounded as a tab is")
        XCTAssertEqual(card.layer?.cornerCurve, tab.layer?.cornerCurve, "Smoothed as a tab's are")
        XCTAssertEqual(card.layer?.borderWidth, 0.5, "With a fine edge")
        XCTAssertNil(header.layer?.backgroundColor, "The header has no fill of its own")
        let theme = try XCTUnwrap(browser.sidebar.appliedTheme), color = try XCTUnwrap(browser.tabGroups.first).color
        XCTAssertEqual(card.layer?.backgroundColor, TabGroupColor.fill(color, theme).cgColor, "In its colour")
        XCTAssertEqual(header.title.textColor, TabGroupColor.ink(color, theme))
        // Its tabs' corners follow the card's, set in as they are; a tab outside keeps a tab's.
        settle(browser)
        for member in [tabs[1], tabs[2]] {
            let row = try XCTUnwrap(browser.sidebar.rows[member.id])
            XCTAssertEqual(row.layer?.cornerRadius, TabAppearance.radius-TabGroupLayout.indent, "Concentric with the card")
            XCTAssertEqual(row.plainBackground.radius, row.layer?.cornerRadius)
        }
        XCTAssertEqual(tab.layer?.cornerRadius, TabAppearance.radius)
        // Its folder is where its tabs' favicons are, its title in line with theirs, and the chevron where
        // their close buttons are.
        let member = try XCTUnwrap(browser.sidebar.rows[tabs[1].id])
        member.layoutSubtreeIfNeeded(); header.layoutSubtreeIfNeeded()
        let favicon = member.icon.convert(member.icon.bounds, to: header), close = member.close.convert(member.close.bounds, to: header)
        let title = member.titleField.convert(member.titleField.bounds, to: header)
        XCTAssertEqual(header.icon.position.x, favicon.midX, "Its folder is centred on their favicons")
        XCTAssertEqual(header.icon.position.y, header.bounds.midY)
        XCTAssertEqual(header.title.frame.minX, title.minX, "Its title starts where theirs do")
        XCTAssertEqual(header.icon.outline.strokeColor, TabGroupColor.ink(color, theme).cgColor, "Drawn in its ink")
        XCTAssertEqual(header.icon.inside.fillColor?.alpha ?? 0, 0.22, accuracy: 0.001, "And filled with it faintly")
        XCTAssertEqual(header.chevronCentre.x, close.midX, accuracy: 0.5, "Its chevron is where their close buttons are")
        header.setHovered(true)
        XCTAssertNil(header.layer?.backgroundColor, "Open, the pointer doesn't light it")
        header.setHovered(false)
        browser.toggleGroup(id); browser.sidebar.relayout(animated: false)
        XCTAssertEqual(card.radius, TabAppearance.radius, "Folded, it's rounded the same")
        XCTAssertEqual(card.alphaValue, 1, "Its card still shows, round its header"); XCTAssertEqual(card.frame, header.frame)
        XCTAssertEqual(card.layer?.backgroundColor, TabGroupColor.fill(color, theme).cgColor, "In the same colour")
        XCTAssertEqual(card.layer?.borderColor, TabGroupColor.edge(color, theme).cgColor)
        for hovered in [true, false] { header.setHovered(hovered); XCTAssertEqual(card.alphaValue, 1, "Under the pointer or not") }
        click(tabs[0], browser, command: true); settle(browser)
        XCTAssertEqual(browser.sidebar.selectionCards.first?.radius, TabAppearance.radius)
        XCTAssertEqual(browser.sidebar.rows[tabs[0].id]?.layer?.cornerRadius, TabAppearance.radius-TabSelectionLayout.indent,
                       "A selection's tabs follow its card too")
    }
    @MainActor func testTheCurrentTabStaysUnderItsFoldedGroupsHeaderInItsCard() throws {
        let (browser, tabs) = browser(tabs: 4); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        browser.select(tabs[2].id)
        browser.toggleGroup(id)
        let sidebar: SidebarView = browser.sidebar
        XCTAssertEqual(sidebar.orderedIDs, [tabs[0].id, id, tabs[2].id, tabs[3].id], "The current tab stays in sight under the header")
        let card = try XCTUnwrap(sidebar.groupBackgrounds[id]), header = frame(sidebar.groupHeaders[id], browser)
        let kept = frame(sidebar.rows[tabs[2].id], browser)
        XCTAssertEqual(kept.minY, header.maxY+TabGroupLayout.topPadding)
        XCTAssertEqual(kept.minX, frame(card, browser).minX+TabGroupLayout.indent, "In the card, as open")
        XCTAssertEqual(frame(card, browser).maxY, kept.maxY+TabGroupLayout.bottomPadding)
        XCTAssertEqual(card.alphaValue, 1, "Its card shows round it")
        // Moved past, as by a drag: the current tab keeps its place among the group's.
        browser.reorderTabs(sidebar.tabOrder([id, tabs[2].id, tabs[0].id, tabs[3].id]))
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[1], tabs[2], tabs[0], tabs[3]].map(\.id))
        browser.select(tabs[3].id); browser.sidebar.relayout(animated: false)
        XCTAssertEqual(sidebar.orderedIDs, [id, tabs[0].id, tabs[3].id], "Another tab chosen, it folds away")
        XCTAssertEqual(frame(card, browser), frame(sidebar.groupHeaders[id], browser))
        XCTAssertEqual(card.alphaValue, 1)
    }
    @MainActor func testFoldingClosesTheCardOverItsTabsWhereTheyAreAndOpeningUncoversThem() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id, tabs[3].id], rename: false))
        let sidebar: SidebarView = browser.sidebar
        let rows = try [tabs[1], tabs[2], tabs[3]].map { try XCTUnwrap(sidebar.rows[$0.id]) }
        let places = rows.map { frame($0, browser) }, card = try XCTUnwrap(sidebar.groupBackgrounds[id])
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let open = card.frame
        /// Each tab is all there, in its place, with only the cover over it moving.
        func checkStill(_ when: String) {
            for (row, place) in zip(rows, places) {
                XCTAssertEqual(row.frame, place, "\(when), it stays where it is"); XCTAssertFalse(row.isHidden)
                XCTAssertEqual(row.alphaValue, 1, "\(when), it doesn't fade")
                XCTAssertEqual(row.layer?.animationKeys() ?? [], [], "\(when), nothing of its own moves, shrinks or fades")
            }
        }
        browser.toggleGroup(id)
        let folded = card.frame
        XCTAssertEqual(folded.height, TabGroupLayout.headerHeight)
        checkStill("Folding")
        let covers = try rows.map { try XCTUnwrap($0.layer?.mask as? GroupCover) }
        let cardMove = try XCTUnwrap(card.layer?.animation(forKey: SidebarView.cardSizeKey) as? CABasicAnimation)
        let below = try XCTUnwrap(sidebar.rows[tabs[4].id]?.layer?.animation(forKey: TabListMotion.movementKey) as? CABasicAnimation)
        for (cover, place) in zip(covers, places) {
            XCTAssertEqual(cover.edge.from, open.maxY-place.minY, "It shows down to the card's bottom edge")
            XCTAssertEqual(cover.edge.to, folded.maxY-place.minY, "Which comes up over it to the header"); XCTAssertLessThan(cover.edge.to, 0)
            let move = try XCTUnwrap(cover.animation(forKey: GroupCover.moveKey) as? CABasicAnimation)
            for other in [cardMove, below] {
                XCTAssertEqual(move.duration, other.duration); XCTAssertEqual(move.beginTime, other.beginTime, "In step with the card and the rows below")
                XCTAssertEqual(move.timingFunction?.description, other.timingFunction?.description)
            }
        }
        // Opened again in the middle of it, the edge turns round where it is.
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        browser.toggleGroup(id)
        checkStill("Opening")
        let cover = try XCTUnwrap(rows[0].layer?.mask as? GroupCover)
        XCTAssertEqual(cover.edge.to, open.maxY-places[0].minY)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(rows.allSatisfy { !$0.isHidden && $0.layer?.mask == nil && $0.layer?.zPosition == 0 }, "Open, they're whole")
        XCTAssertTrue(sidebar.foldingRows.isEmpty)
        browser.toggleGroup(id)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(rows.allSatisfy { $0.isHidden }, "Folded, they're put away")
        XCTAssertTrue(rows.allSatisfy { ($0.layer?.mask as? GroupCover).map { $0.edge.to < 0 } == true },
                      "Still covered, so nothing shows of them before AppKit hides them")
        browser.toggleGroup(id)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(rows.allSatisfy { !$0.isHidden && $0.layer?.mask == nil }, "Opened, they're whole again")
        XCTAssertTrue(sidebar.foldingRows.isEmpty); XCTAssertTrue(sidebar.passingRows.isEmpty)
    }
    @MainActor func testTheCurrentTabPassesOverTheTabsItsGroupFoldsAway() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[2].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id, tabs[3].id], rename: false))
        let sidebar: SidebarView = browser.sidebar
        _ = frame(sidebar.rows[tabs[1].id], browser)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        browser.toggleGroup(id)
        XCTAssertEqual(sidebar.passingRows[id], tabs[2].id)
        let current = try XCTUnwrap(sidebar.rows[tabs[2].id]), other = try XCTUnwrap(sidebar.rows[tabs[1].id])
        XCTAssertNil(current.layer?.mask, "It slides up under the header whole")
        XCTAssertNotNil(current.layer?.animation(forKey: TabListMotion.movementKey))
        XCTAssertEqual(other.layer?.mask?.sublayers?.count, 2, "The tab it passes over shows over it and under it")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(other.isHidden); XCTAssertFalse(current.isHidden)
        // Another of its tabs chosen while it's folded takes that place at once: the card doesn't move.
        browser.select(tabs[3].id)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(current.isHidden); XCTAssertFalse(sidebar.rows[tabs[3].id]!.isHidden); XCTAssertNil(sidebar.rows[tabs[3].id]!.layer?.mask)
    }
    @MainActor func testOpeningUncoversTheTabsUnderTheCurrentOneAsTheEdgeReachesThem() throws {
        let (browser, tabs) = browser(tabs: 6); defer { clean(browser) }
        browser.select(tabs[1].id)
        let id = try XCTUnwrap(browser.groupTabs(tabs[1...5].map(\.id), rename: false))
        let sidebar: SidebarView = browser.sidebar
        let rows = try tabs[2...5].map { try XCTUnwrap(sidebar.rows[$0.id]) }
        _ = frame(rows[0], browser)
        browser.toggleGroup(id); RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        browser.toggleGroup(id)
        XCTAssertEqual(sidebar.passingRows[id], tabs[1].id, "The current tab, under the header, stays where it is")
        for row in rows {
            // Where the card's edge ends up, below the row, all of the row shows.
            let cover = try XCTUnwrap(row.layer?.mask as? GroupCover)
            let shown = (cover.sublayers ?? []).map { cover.convert($0.frame, to: row.layer) }
            XCTAssertTrue(shown.contains { $0.minY <= 0 && $0.maxY >= row.bounds.height }, "\(row.titleField.stringValue) shows as the edge passes it")
        }
    }
    @MainActor func testUngroupingAFoldedGroupShowsItsTabsAgain() throws {
        let (browser, tabs) = browser(tabs: 4); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        _ = frame(sidebarRow(tabs[1], browser), browser)
        browser.toggleGroup(id)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        browser.ungroup(id)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue([tabs[1], tabs[2]].allSatisfy { sidebarRow($0, browser).map { !$0.isHidden && $0.alphaValue == 1 && $0.layer?.mask == nil } == true })
    }
    @MainActor private func sidebarRow(_ tab: BrowserTab, _ browser: BrowserController) -> TabRow? { browser.sidebar.rows[tab.id] }

    // MARK: Dragging a group

    /// Presses a group's header and drags it so its top is at `y` in the list, in steps.
    @MainActor private func drag(_ id: UUID, to y: CGFloat, _ browser: BrowserController, drop: Bool = true) throws {
        let header = try XCTUnwrap(browser.sidebar.groupHeaders[id]), host = browser.sidebar.rowsHost
        if browser.sidebar.drag == nil { send(.leftMouseDown, NSPoint(x: 120, y: 12), in: header, browser: browser) }
        let start = (browser.sidebar.heldGroup.map { host.convert($0.frame, from: $0.superview) } ?? header.frame).minY
        for step in 1...8 { send(.leftMouseDragged, NSPoint(x: 126, y: start+(y-start)*CGFloat(step)/8+12), in: host, browser: browser) }
        if drop { send(.leftMouseUp, NSPoint(x: 126, y: y+12), in: host, browser: browser); browser.sidebar.finishReturningTab(); settle(browser) }
    }
    /// Every view of the group's is the list's, where the plan has it.
    @MainActor private func checkLanded(_ browser: BrowserController, line: UInt = #line) {
        let sidebar: SidebarView = browser.sidebar
        XCTAssertNil(sidebar.heldGroup, line: line)
        let plan = sidebar.planList(width: sidebar.bounds.width)
        for (row, place) in zip(sidebar.displayedRows, plan.rows) {
            XCTAssertTrue(row.superview === sidebar.rowsHost, line: line); XCTAssertEqual(row.frame, place, line: line); XCTAssertFalse(row.isHidden, line: line)
        }
        for (id, group) in plan.groups {
            XCTAssertTrue(sidebar.groupHeaders[id]?.superview === sidebar.rowsHost, line: line)
            XCTAssertEqual(sidebar.groupHeaders[id]?.frame, group.header, line: line)
            XCTAssertEqual(sidebar.groupBackgrounds[id]?.frame, group.background, line: line)
        }
        XCTAssertFalse(sidebar.rowsHost.subviews.contains { $0 is TabGroupBlock }, line: line)
    }
    @MainActor func testDraggingAnOpenGroupByItsHeaderMovesAllOfItPastTabs() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], title: "Work", rename: false))
        let sidebar: SidebarView = browser.sidebar
        let card = frame(sidebar.groupBackgrounds[id], browser)
        try drag(id, to: frame(sidebar.rows[tabs[3].id], browser).minY, browser, drop: false)
        let block = try XCTUnwrap(sidebar.heldGroup)
        XCTAssertEqual(block.frame.size, card.size, "It's lifted as it is, card and all")
        XCTAssertTrue([tabs[1], tabs[2]].allSatisfy { sidebar.rows[$0.id]?.superview === block }, "With its tabs in it")
        XCTAssertEqual(sidebar.displayedRows.filter { $0 === block }.count, 1)
        try drag(id, to: 1000, browser)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[0], tabs[3], tabs[4], tabs[1], tabs[2]].map(\.id), "Dragged to the end, it's last")
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, [tabs[1].id, tabs[2].id]); XCTAssertEqual(browser.tabGroups.first?.collapsed, false, "Dropping it doesn't fold it")
        checkLanded(browser)
        try drag(id, to: -200, browser)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[1], tabs[2], tabs[0], tabs[3], tabs[4]].map(\.id), "And back to the top")
        checkLanded(browser)
        // It still folds and opens on a click.
        let header = try XCTUnwrap(sidebar.groupHeaders[id])
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { send(type, NSPoint(x: header.bounds.width-40, y: 15), in: header, browser: browser) }
        XCTAssertEqual(browser.tabGroups.first?.collapsed, true)
    }
    @MainActor func testAFoldedGroupDragsWithTheCurrentTabUnderItAndPastOtherGroupsWhole() throws {
        let (browser, tabs) = browser(tabs: 7); defer { clean(browser) }
        browser.select(tabs[1].id)
        let first = try XCTUnwrap(browser.groupTabs([tabs[0].id, tabs[1].id, tabs[2].id], title: "One", rename: false))
        let second = try XCTUnwrap(browser.groupTabs([tabs[3].id, tabs[4].id, tabs[5].id], title: "Two", rename: false))
        let sidebar: SidebarView = browser.sidebar
        browser.toggleGroup(first); RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let height = frame(sidebar.groupBackgrounds[first], browser).height
        // A little over half way past the open group, it takes its place, never between its tabs.
        let step = frame(sidebar.groupBackgrounds[second], browser).height
        try drag(first, to: step/2-12, browser, drop: false)
        XCTAssertEqual(browser.tabs.first?.id, tabs[0].id, "Not half way past, it keeps its place")
        XCTAssertEqual(sidebar.heldGroup?.frame.height, height, "Folded, it's its header and the current tab")
        try drag(first, to: step/2+20, browser)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[3], tabs[4], tabs[5], tabs[0], tabs[1], tabs[2], tabs[6]].map(\.id), "Past the other group whole")
        XCTAssertEqual(browser.tabGroups.first { $0.id == first }?.tabIDs, [tabs[0], tabs[1], tabs[2]].map(\.id))
        XCTAssertEqual(browser.tabGroups.first { $0.id == second }?.tabIDs, [tabs[3], tabs[4], tabs[5]].map(\.id))
        XCTAssertEqual(sidebar.orderedIDs, [tabs[3].id, tabs[4].id, tabs[5].id, first, tabs[1].id, tabs[6].id])
        XCTAssertTrue(sidebar.rows[tabs[0].id]!.isHidden, "Its other tabs stay folded away")
        checkLanded(browser)
    }
    @MainActor func testFoldingAGroupAtTheEndOfALongListScrollsBackWithoutAnythingJumping() throws {
        let (browser, tabs) = browser(tabs: 45); defer { clean(browser) }
        let sidebar: SidebarView = browser.sidebar
        browser.select(tabs[44].id)
        let id = try XCTUnwrap(browser.groupTabs(tabs[34...41].map(\.id), title: "Work", rename: false))
        sidebar.relayout(animated: false); settle(browser)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let clip = sidebar.scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: sidebar.rowsHost.frame.height-clip.bounds.height)); sidebar.scroll.reflectScrolledClipView(clip)
        let offset = clip.bounds.minY
        let views: [NSView] = [sidebar.rows[tabs[33].id]!, sidebar.groupHeaders[id]!, sidebar.groupBackgrounds[id]!, sidebar.rows[tabs[36].id]!]
        let before = views.map { $0.frame.minY-offset }, last = sidebar.rows[tabs[44].id]!, lastBefore = last.frame.maxY-offset
        browser.toggleGroup(id)
        let now = clip.bounds.minY
        XCTAssertLessThan(now, offset, "It's scrolled back by what the list lost")
        for (view, place) in zip(views, before) {
            let move = try XCTUnwrap(view.layer?.animation(forKey: TabListMotion.movementKey) as? CABasicAnimation)
            let start = try XCTUnwrap((move.fromValue as? NSValue)?.pointValue), end = try XCTUnwrap(view.layer).position
            XCTAssertEqual(view.frame.minY+start.y-end.y-now, place, accuracy: 0.01, "It starts from where it was on screen")
        }
        XCTAssertEqual(last.frame.maxY-now, lastBefore, accuracy: 0.01, "The last tab stays where it is")
    }
    @MainActor func testAGroupTallerThanTheListDragsWithItsHeaderInSight() throws {
        let (browser, tabs) = browser(tabs: 45); defer { clean(browser) }
        let sidebar: SidebarView = browser.sidebar
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs(tabs[1...35].map(\.id), title: "Work", rename: false))
        sidebar.relayout(animated: false); settle(browser)
        let clip = sidebar.scroll.contentView
        clip.scroll(to: .zero)
        XCTAssertGreaterThan(sidebar.groupBackgrounds[id]!.frame.height, clip.bounds.height)
        let top = sidebar.groupHeaders[id]!.frame.minY
        try drag(id, to: top+80, browser, drop: false)
        let held = try XCTUnwrap(sidebar.heldGroup)
        XCTAssertEqual(sidebar.rowsHost.convert(held.frame, from: held.superview).minY, top+80, accuracy: 1, "It follows the pointer")
        XCTAssertEqual(Array(browser.tabs.map(\.id)[1...2]), [tabs[36].id, tabs[37].id], "Two tabs' height down, it's past two tabs")
        try drag(id, to: top, browser)
        XCTAssertEqual(browser.tabs.map(\.id), tabs.map(\.id)); checkLanded(browser)
    }
    @MainActor func testEscapePutsADraggedGroupBackAndItsTabsCanCloseWhileItsHeld() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        let before = browser.tabs.map(\.id), sidebar: SidebarView = browser.sidebar
        try drag(id, to: 1000, browser, drop: false)
        XCTAssertNotEqual(browser.tabs.map(\.id), before)
        sidebar.cancelTabInteractions()
        XCTAssertEqual(browser.tabs.map(\.id), before, "Let go of with Escape, it's back where it was")
        settle(browser); checkLanded(browser)
        // A tab closing in it leaves it shorter; the last one closing lets it go.
        try drag(id, to: 1000, browser, drop: false)
        browser.closeTab(tabs[1].id)
        XCTAssertEqual(sidebar.heldGroup?.height, TabGroupLayout.headerHeight+TabGroupLayout.topPadding+TabAppearance.height+TabGroupLayout.bottomPadding)
        browser.closeTab(tabs[2].id)
        XCTAssertTrue(browser.tabGroups.isEmpty); XCTAssertNil(sidebar.drag)
        settle(browser); checkLanded(browser)
    }
    @MainActor func testHoveringAFoldedGroupsHeaderShowsItsTabsInACardBesideItAndAClickOnOneGoesToIt() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id, tabs[3].id], title: "Work", rename: false))
        let card = browser.tabHoverCards.groupCard
        // Open, its tabs are there to see: no card.
        browser.groupHeaderHoverChanged(id, hovering: true)
        RunLoop.current.run(until: Date().addingTimeInterval(CardMotion.hoverDelay+0.15))
        XCTAssertNil(card.key, "An open group has no card")
        browser.tabPressed()
        browser.toggleGroup(id); browser.sidebar.layoutSubtreeIfNeeded()
        browser.groupHeaderHoverChanged(id, hovering: true)
        XCTAssertNil(card.key, "It waits as a preview's card does")
        RunLoop.current.run(until: Date().addingTimeInterval(CardMotion.hoverDelay+0.15))
        XCTAssertNotNil(card.key, "Then shows its tabs")
        XCTAssertFalse(card.isHidden)
        XCTAssertEqual(card.rows.map(\.item.title), [tabs[1], tabs[2], tabs[3]].map(\.title), "In the list's order")
        XCTAssertTrue(card.rows.allSatisfy { $0.tabFrame.height == TabAppearance.height }, "Each a tab's height")
        let header = try XCTUnwrap(browser.sidebar.groupHeaders[id])
        XCTAssertEqual(card.frame.minX, browser.sidebar.frame.maxX+TabHoverCards.gap, "Beside the sidebar")
        XCTAssertEqual(card.superview, browser.root)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(card.frame.minY, header.convert(header.bounds, to: browser.root).minY, accuracy: 0.5, "Level with its header")
        // Each is a tab: a tab's shade under the pointer, with its close button, rounded to follow the card.
        let row = card.rows[0]
        XCTAssertTrue(row.close.isHidden)
        row.isHovered = true
        XCTAssertTrue(row.background.isHovered); XCTAssertFalse(row.close.isHidden, "Under the pointer, its close button shows")
        XCTAssertEqual(row.background.radius, FindBar.radius-GroupTabRow.inset)
        XCTAssertEqual(row.tabFrame.height, TabAppearance.height)
        row.isHovered = false
        XCTAssertFalse(row.background.isHovered); XCTAssertTrue(row.close.isHidden)
        // Its close button closes the tab, the card staying with the rest.
        row.isHovered = true; row.close.performClick(nil)
        XCTAssertFalse(browser.tabs.contains { $0.id == tabs[1].id }, "Its tab is closed")
        XCTAssertEqual(card.rows.map(\.item.title), [tabs[2], tabs[3]].map(\.title))
        XCTAssertNotNil(card.key, "The card stays")
        XCTAssertEqual(browser.tabGroups.first?.collapsed, true, "Its group stays folded")
        // A click on one goes to it, the group staying folded with it under its header, and the card goes.
        card.rows[0].performClick(nil)
        XCTAssertEqual(browser.tabGroups.first?.collapsed, true)
        XCTAssertEqual(browser.sidebar.foldedKept[id], tabs[2].id, "Shown under its folded header")
        XCTAssertTrue(browser.selectedTab === tabs[2])
        XCTAssertNil(card.key)
        // Opened, its card goes.
        browser.groupHeaderHoverChanged(id, hovering: true)
        RunLoop.current.run(until: Date().addingTimeInterval(CardMotion.hoverDelay+0.15))
        XCTAssertNotNil(card.key)
        XCTAssertEqual(card.rows.first { $0.item.current }?.item.title, tabs[2].title, "The current tab is marked")
        browser.toggleGroup(id)
        XCTAssertNil(card.key, "Opened, the card goes")
    }
    @MainActor func testDoubleClickingAGroupsTitleRenamesItAndAClickOnItFoldsItAfterADoubleClicksTime() throws {
        let (browser, tabs) = browser(tabs: 3); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], title: "Work", rename: false))
        let header = try XCTUnwrap(browser.sidebar.groupHeaders[id])
        header.layoutSubtreeIfNeeded()
        let onTitle = NSPoint(x: header.title.frame.midX, y: header.bounds.midY)
        func press(_ count: Int, at point: NSPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: header.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: browser.window!.windowNumber,
                    context: nil, eventNumber: 1, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1)!
                browser.window!.sendEvent(event)
            }
        }
        press(1, at: onTitle); press(2, at: onTitle)
        XCTAssertTrue(header.isRenaming, "A double-click on its title renames it")
        RunLoop.current.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval+0.1))
        XCTAssertEqual(browser.tabGroups.first?.collapsed, false, "Without folding it")
        browser.window?.makeFirstResponder(nil)
        XCTAssertFalse(header.isRenaming)
        press(1, at: onTitle)
        XCTAssertEqual(browser.tabGroups.first?.collapsed, false, "One click on the title waits to see if it's a double-click's first")
        RunLoop.current.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval+0.1))
        XCTAssertEqual(browser.tabGroups.first?.collapsed, true, "Then folds it")
        press(1, at: NSPoint(x: header.bounds.width-40, y: header.bounds.midY))
        XCTAssertEqual(browser.tabGroups.first?.collapsed, false, "Away from the title, a click opens it at once")
    }
    @MainActor func testEveryClickOnAHeaderFoldsOrOpensItHoweverQuicklyAndItEndsAsTheLastSays() throws {
        let (browser, tabs) = browser(tabs: 3); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        let header = try XCTUnwrap(browser.sidebar.groupHeaders[id])
        func press(_ count: Int) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: header.convert(NSPoint(x: header.bounds.width-40, y: 15), to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: browser.window!.windowNumber,
                    context: nil, eventNumber: 1, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1)!
                browser.window!.sendEvent(event)
            }
        }
        for count in 1...5 { press(count) }
        XCTAssertEqual(browser.tabGroups.first?.collapsed, true, "Five quick clicks, a double-click's second among them, fold it five times")
        XCTAssertFalse(header.isRenaming, "A double-click doesn't rename it")
        press(6)
        XCTAssertEqual(browser.tabGroups.first?.collapsed, false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let rows = [tabs[1], tabs[2]].compactMap { browser.sidebar.rows[$0.id] }
        XCTAssertTrue(rows.allSatisfy { !$0.isHidden && $0.alphaValue == 1 }, "Fades from earlier clicks ending late leave its open rows showing")
        press(1)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(rows.allSatisfy(\.isHidden), "Folded at last, they're put away")
    }
    @MainActor func testEveryGroupIconIsDrawnInsideItsBoxTheFolderFirst() {
        let all = TabGroupIcons.all
        XCTAssertEqual(all.first?.name, "folder", "Every group starts with the folder")
        XCTAssertEqual(Set(all.map(\.name)).count, all.count, "Each has a name of its own")
        XCTAssertEqual(all.count%TabGroupIconPicker.columns, 0, "They fill their rows")
        XCTAssertEqual(TabGroupIcons.glyph(nil).name, "folder")
        XCTAssertEqual(TabGroupIcons.glyph("no-such-icon").name, "folder", "A name no icon has any more is the folder")
        let side = GroupIconCell.side
        for glyph in all {
            let paths = TabGroupIcons.paths(glyph, side: side)
            for (part, path) in [("outline", paths.outline), ("fill", paths.fill)] {
                let box = path.boundingBoxOfPath
                XCTAssertFalse(box.isEmpty, "\(glyph.name)'s \(part) is drawn")
                XCTAssertTrue(CGRect(x: -0.5, y: -0.5, width: side+1, height: side+1).contains(box), "\(glyph.name)'s \(part) stays in its box: \(box)")
            }
            XCTAssertFalse(glyph.label.isEmpty)
        }
        // Tabler's fill more of their grid than the folder does: drawn smaller, they look its size.
        let folder = TabGroupIcons.paths(TabGroupIcons.folder, side: 20).outline.boundingBoxOfPath
        let star = TabGroupIcons.paths(TabGroupIcons.glyph("star"), side: 20).outline.boundingBoxOfPath
        let starGrid = TablerIcon.path(TabGroupIcons.glyph("star").outline).boundingBoxOfPath
        XCTAssertEqual(folder.width, 20*14/24, accuracy: 0.1)
        XCTAssertEqual(star.width, starGrid.width*20*TabGroupIcons.tablerShare/24, accuracy: 0.01)
        XCTAssertEqual(star.midX, 10, accuracy: 0.5, "In the middle of its box")
    }
    func testAGroupKeepsItsIconAndOneSavedBeforeIconsHasTheFolder() throws {
        let group = TabGroup(title: "Work", tabIDs: [UUID()], color: 2, icon: "briefcase")
        let decoded = try JSONDecoder().decode(TabGroup.self, from: JSONEncoder().encode(group))
        XCTAssertEqual(decoded, group)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(group)) as? [String: Any])
        old["icon"] = nil
        XCTAssertNil(try JSONDecoder().decode(TabGroup.self, from: JSONSerialization.data(withJSONObject: old)).icon)
    }
    @MainActor func testClickingAGroupsIconOpensItsIconsAndColoursBesideItAndPickingThemSetsThem() throws {
        let (browser, tabs) = browser(tabs: 3); defer { browser.closeGroupIconPicker(animated: false); clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], title: "Work", color: 0, rename: false))
        let header = try XCTUnwrap(browser.sidebar.groupHeaders[id])
        header.layoutSubtreeIfNeeded()
        let iconFrame = header.iconFrame
        XCTAssertEqual(iconFrame.midX, header.icon.position.x); XCTAssertEqual(iconFrame.width, 24, "As big as a tab's close button")
        // The pointer over it lights it as a tab's close button is.
        XCTAssertNil(header.iconShade.backgroundColor)
        header.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: header.convert(NSPoint(x: iconFrame.midX, y: iconFrame.midY), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: browser.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        XCTAssertTrue(header.isIconHovered)
        XCTAssertEqual(header.iconShade.backgroundColor, NSColor.black.withAlphaComponent(0.05).cgColor)
        header.mouseExited(with: NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: browser.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        XCTAssertNil(header.iconShade.backgroundColor)
        // A click on it opens them, without folding the group.
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { send(type, NSPoint(x: iconFrame.midX, y: iconFrame.midY), in: header, browser: browser) }
        RunLoop.current.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval+0.1))
        XCTAssertEqual(browser.tabGroups.first?.collapsed, false, "It doesn't fold the group")
        let picker = try XCTUnwrap(browser.groupIconPicker, "It opens its icons and colours")
        XCTAssertTrue(header.holdsIconHover, "Its icon stays lit while they show")
        XCTAssertNotNil(header.iconShade.backgroundColor)
        XCTAssertEqual(picker.frame.minX, browser.sidebar.frame.maxX+TabHoverCards.gap, "Beside the sidebar, as a folded group's card")
        XCTAssertEqual(picker.frame.minY, header.convert(header.bounds, to: browser.root).minY, accuracy: 0.5, "Level with its header")
        XCTAssertEqual(picker.dots.count, TabGroupColor.all.count)
        XCTAssertEqual(picker.dots.filter(\.isSelected).map(\.index), [0], "Its colour is ringed")
        XCTAssertEqual(picker.dots[0].ring.opacity, 1); XCTAssertEqual(picker.dots[1].ring.opacity, 0)
        XCTAssertEqual(picker.cells.filter(\.isSelected).map(\.glyph.name), ["folder"], "Its folder is chosen")
        XCTAssertEqual(picker.cells[1].icon.outline.strokeColor, TabGroupColor.ink(0, browser.theme).cgColor, "Every icon is in its ink")
        // A colour turns the group to it and the icons in a wave from its column, the card staying.
        picker.layoutSubtreeIfNeeded()
        let dot = picker.dots[3]
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { send(type, NSPoint(x: dot.bounds.midX, y: dot.bounds.midY), in: dot, browser: browser) }
        XCTAssertEqual(browser.tabGroups.first?.color, 3, "The group takes it")
        XCTAssertTrue(browser.groupIconPicker === picker, "The card stays")
        XCTAssertEqual(picker.dots.filter(\.isSelected).map(\.index), [3])
        XCTAssertEqual(header.icon.outline.strokeColor, TabGroupColor.ink(3, browser.theme).cgColor, "Its header turns too")
        XCTAssertEqual(picker.cells[20].icon.outline.strokeColor, TabGroupColor.ink(3, browser.theme).cgColor)
        XCTAssertEqual(TabGroupIconPicker.waveDelay(index: 3, from: 3), 0, "The top row's icon under the colour first")
        XCTAssertEqual(TabGroupIconPicker.waveDelay(index: 2, from: 3), TabGroupIconPicker.waveStep, "Then a step for each column")
        XCTAssertEqual(TabGroupIconPicker.waveDelay(index: 8+3, from: 3), TabGroupIconPicker.waveStep, "And each row")
        func start(_ cell: GroupIconCell) -> CFTimeInterval? { cell.icon.outline.animation(forKey: TabGroupIcon.recolourKey+"strokeColor")?.beginTime }
        let first = try XCTUnwrap(start(picker.cells[3])), next = try XCTUnwrap(start(picker.cells[11])), far = try XCTUnwrap(start(picker.cells[72]))
        XCTAssertEqual(next-first, TabGroupIconPicker.waveStep, accuracy: 0.005)
        XCTAssertEqual(far-first, 12*TabGroupIconPicker.waveStep, accuracy: 0.005, "Nine rows down and three columns across")
        // An icon is the group's, and the card goes.
        let briefcase = try XCTUnwrap(picker.cells.first { $0.glyph.name == "briefcase" })
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            send(type, NSPoint(x: briefcase.bounds.midX, y: briefcase.bounds.midY), in: briefcase, browser: browser)
        }
        XCTAssertEqual(browser.tabGroups.first?.icon, "briefcase")
        XCTAssertNil(browser.groupIconPicker, "Picking an icon closes them")
        XCTAssertFalse(header.holdsIconHover)
        XCTAssertEqual(header.icon.iconName, "briefcase", "Its header shows it")
        XCTAssertEqual(header.icon.outline.path, TabGroupIcons.paths(TabGroupIcons.glyph("briefcase"), side: TabGroupIcon.side).outline)
        browser.saveNow(); SessionStorage.writer.sync {}
        XCTAssertEqual(try XCTUnwrap(SessionStorage.read(from: browser.sessionURL)).tabGroups.first?.icon, "briefcase", "Saved")
        // Escape closes them, as a click away does; a second click on the icon too.
        browser.toggleGroupIconPicker(id)
        let window = try XCTUnwrap(browser.window as? BrowserWindow)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        XCTAssertEqual(window.escapeEvent?(escape), true)
        XCTAssertNil(browser.groupIconPicker)
        browser.toggleGroupIconPicker(id)
        let overlay = try XCTUnwrap(browser.groupIconPicker?.superview)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { send(type, NSPoint(x: overlay.bounds.maxX-20, y: overlay.bounds.maxY-20), in: overlay, browser: browser) }
        XCTAssertNil(browser.groupIconPicker, "A click away closes them")
        XCTAssertEqual(browser.tabGroups.first?.collapsed, false)
        browser.toggleGroupIconPicker(id); browser.toggleGroupIconPicker(id)
        XCTAssertNil(browser.groupIconPicker)
        // The folder again is no icon of its own.
        browser.setGroupIcon(id, "folder")
        XCTAssertNil(browser.tabGroups.first?.icon)
        XCTAssertNil(header.icon.iconName)
    }
    @MainActor func testAFoldedGroupsCardGivesWayAtOnceToItsIconsAndNoneComesWhileTheyShow() throws {
        let (browser, tabs) = browser(tabs: 4); defer { browser.closeGroupIconPicker(animated: false); clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], title: "Work", collapsed: true, rename: false))
        let card = browser.tabHoverCards.groupCard
        browser.groupHeaderHoverChanged(id, hovering: true)
        RunLoop.current.run(until: Date().addingTimeInterval(CardMotion.hoverDelay+0.15))
        XCTAssertNotNil(card.key)
        browser.toggleGroupIconPicker(id)
        XCTAssertNil(card.key); XCTAssertTrue(card.isHidden, "Its tabs' card goes at once where the icons come")
        XCTAssertNotNil(browser.groupIconPicker)
        browser.groupHeaderHoverChanged(id, hovering: true)
        browser.tabHoverChanged(tabs[3].id, hovering: true)
        RunLoop.current.run(until: Date().addingTimeInterval(max(CardMotion.hoverDelay, TabHoverCards.delay)+0.15))
        XCTAssertNil(card.key, "No card comes while they show")
        XCTAssertNil(browser.tabHoverCards.shownID)
        // Its group gone, they go.
        browser.ungroup(id)
        XCTAssertNil(browser.groupIconPicker)
    }

    @MainActor func testAGroupsMenuEndsWithReloadTabsAboveUngroupAndClose() throws {
        let (browser, tabs) = browser(tabs: 3); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[0].id, tabs[1].id], title: "Work", rename: false))
        let menu = try XCTUnwrap(browser.makeGroupMenu(id))
        XCTAssertEqual(menu.items.suffix(4).map { $0.isSeparatorItem ? "-" : $0.title }, ["-", "Reload Tabs", "Ungroup Tabs", "Close Group"])
    }
    @MainActor func testReopeningAfterClosingAGroupBringsTheWholeGroupBackAsItWasWhereItWas() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id, tabs[3].id], title: "Trip", color: 3, rename: false))
        browser.setGroupIcon(id, "plane"); browser.toggleGroup(id)
        browser.select(tabs[2].id)
        let order = browser.tabs.map(\.id), group = try XCTUnwrap(browser.tabGroups.first)
        browser.closeGroup(id)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[0].id, tabs[4].id])
        XCTAssertTrue(browser.tabGroups.isEmpty)
        XCTAssertFalse(group.contains(try XCTUnwrap(browser.selectedID)), "The tab shown next is one outside it")
        XCTAssertEqual(browser.recentlyClosedItems().map(\.title), ["Trip (3 Tabs)"], "Recently Closed lists it as one")
        browser.reopenTab()
        XCTAssertEqual(browser.tabs.map(\.id), order, "Its tabs come back where they were")
        XCTAssertEqual(browser.tabGroups, [group], "In the group, with its title, colour, icon and folding")
        XCTAssertTrue(browser.closedTabs.isEmpty); XCTAssertTrue(browser.closedTabGroups.isEmpty)
        // A tab closed since comes back first, then the group.
        browser.closeGroup(id); browser.closeTab(tabs[0].id)
        XCTAssertEqual(browser.recentlyClosedItems().count, 2)
        browser.reopenTab()
        XCTAssertEqual(Set(browser.tabs.map(\.id)), [tabs[0].id, tabs[4].id]); XCTAssertTrue(browser.tabGroups.isEmpty)
        browser.reopenTab()
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, group.tabIDs)
        // Picked from Recently Closed, it comes back whole, and is shown.
        browser.closeGroup(id)
        let menu = NSMenu(); browser.recentlyClosedItems().forEach(menu.addItem)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(browser.tabGroups.first?.tabIDs, group.tabIDs)
        XCTAssertEqual(browser.selectedID, tabs[1].id)
    }
    @MainActor func testUngroupingSaysSoInTheBarAndCommandZOrUndoPutsTheGroupBackForAWhile() throws {
        let (browser, tabs) = browser(tabs: 4); defer { clean(browser) }
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], title: "Work", color: 2, rename: false))
        browser.setGroupIcon(id, "briefcase")
        let group = try XCTUnwrap(browser.tabGroups.first)
        browser.window?.makeFirstResponder(nil)
        let undoKey = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: browser.window!.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6))
        browser.ungroup(id)
        XCTAssertTrue(browser.tabGroups.isEmpty)
        XCTAssertEqual(browser.tabs.map(\.id), tabs.map(\.id), "Its tabs stay where they are")
        XCTAssertEqual(browser.selectedBar.notice?.text, "Ungrouped 2 Tabs")
        XCTAssertEqual(browser.selectedBar.notice?.actionLabel?.stringValue, "Undo")
        XCTAssertTrue(browser.window!.performKeyEquivalent(with: undoKey))
        XCTAssertEqual(browser.tabGroups, [group], "⌘Z puts it back as it was")
        XCTAssertNil(browser.selectedBar.notice, "And the bar stops offering to")
        // The bar's Undo does the same.
        browser.ungroup(id)
        XCTAssertEqual(browser.selectedBar.notice?.actionLabel?.accessibilityPerformPress(), true)
        XCTAssertEqual(browser.tabGroups, [group])
        // Once its time is up, ⌘Z has nothing of it to undo.
        browser.ungroup(id)
        browser.ungroupUndo?.expiry.perform()
        XCTAssertFalse(browser.handleUngroupUndoKey(undoKey))
        XCTAssertTrue(browser.tabGroups.isEmpty)
        // A tab moved since is what ⌘Z takes back.
        let groupID = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        browser.ungroup(groupID)
        browser.select(tabs[3].id); browser.moveCurrentTabToTop()
        XCTAssertNil(browser.ungroupUndo)
        // One tab: "Tab".
        let single = try XCTUnwrap(browser.groupTabs([tabs[0].id], rename: false))
        browser.ungroup(single)
        XCTAssertEqual(browser.selectedBar.notice?.text, "Ungrouped 1 Tab")
    }
}
