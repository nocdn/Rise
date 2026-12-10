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
    /// A click on a tab's row, with Shift held or not.
    @MainActor private func click(_ tab: BrowserTab, _ browser: BrowserController, shift: Bool = false) {
        guard let row = browser.sidebar.rows[tab.id] else { return XCTFail("No row") }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            send(type, NSPoint(x: 60, y: row.bounds.midY), in: row, browser: browser, flags: shift ? .shift : [])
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

    @MainActor func testShiftClickingTabsSelectsThemWithoutSwitchingEachRunInACardOfItsGroupsColour() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[1].id)
        let sidebar: SidebarView = browser.sidebar
        let plain = frame(sidebar.rows[tabs[0].id], browser)
        click(tabs[3], browser, shift: true)
        XCTAssertTrue(browser.selectedTab === tabs[1], "Shift-clicking doesn't switch tabs")
        XCTAssertEqual(sidebar.shiftSelectedIDs, [tabs[1].id, tabs[3].id], "The current tab is selected with it")
        XCTAssertFalse(sidebar.rowReshapes.isEmpty, "Its rows narrow into their cards frame by frame")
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
        click(tabs[2], browser, shift: true); settle(browser)
        XCTAssertEqual(sidebar.selectionCards.count, 1)
        XCTAssertEqual(sidebar.selectionCards.first?.rowIDs, Set([tabs[1], tabs[2], tabs[3]].map(\.id)))
        // Shift-clicked again, a tab leaves it.
        click(tabs[3], browser, shift: true); settle(browser)
        XCTAssertEqual(sidebar.shiftSelectedIDs, [tabs[1].id, tabs[2].id])
        XCTAssertEqual(frame(sidebar.rows[tabs[3].id], browser).width, plain.width)
        // Escape lets them all go, leaving the current tab as it was.
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: browser.window!.windowNumber, context: nil, characters: "\u{1b}",
                                                    charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        browser.window!.sendEvent(escape)
        XCTAssertTrue(sidebar.shiftSelectedIDs.isEmpty); XCTAssertTrue(browser.selectedTab === tabs[1])
        settle(browser)
        XCTAssertEqual(frame(sidebar.rows[tabs[1].id], browser).width, plain.width)
        // A plain click lets them go too, and switches.
        click(tabs[4], browser, shift: true)
        click(tabs[3], browser)
        XCTAssertTrue(sidebar.shiftSelectedIDs.isEmpty); XCTAssertTrue(browser.selectedTab === tabs[3])
    }
    @MainActor func testAddSelectedToGroupLeadsTheirMenuAndGroupsThemUnderAnEmptyHeaderToName() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[0].id)
        let sidebar: SidebarView = browser.sidebar
        click(tabs[2], browser, shift: true); click(tabs[4], browser, shift: true); settle(browser)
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
        XCTAssertTrue(sidebar.shiftSelectedIDs.isEmpty); XCTAssertTrue(sidebar.selectionCards.isEmpty)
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
        click(tabs[2], browser, shift: true); settle(browser)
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

    @MainActor func testCardsAreRoundedAsTabsOpenOrFoldedAndFoldedShowOnlyUnderThePointer() throws {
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
        // The title starts in line with its tabs' favicons; the chevron sits where their close buttons are.
        let member = try XCTUnwrap(browser.sidebar.rows[tabs[1].id])
        member.layoutSubtreeIfNeeded(); header.layoutSubtreeIfNeeded()
        let favicon = member.icon.convert(member.icon.bounds, to: header), close = member.close.convert(member.close.bounds, to: header)
        XCTAssertEqual(header.title.frame.minX+2, favicon.minX, "Its text starts where their favicons do")
        XCTAssertEqual(header.chevronCentre.x, close.midX, accuracy: 0.5, "Its chevron is where their close buttons are")
        header.setHovered(true)
        XCTAssertNil(header.layer?.backgroundColor, "Open, the pointer doesn't light it")
        header.setHovered(false)
        browser.toggleGroup(id); browser.sidebar.relayout(animated: false)
        XCTAssertEqual(card.radius, TabAppearance.radius, "Folded, it's rounded the same")
        XCTAssertEqual(card.alphaValue, 0, "Folded, its card shows only under the pointer")
        header.setHovered(true)
        XCTAssertEqual(card.alphaValue, 1)
        header.setHovered(false)
        XCTAssertEqual(card.alphaValue, 0)
        click(tabs[0], browser, shift: true); settle(browser)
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
        XCTAssertEqual(card.alphaValue, 0)
    }
    @MainActor func testFoldingFadesAGroupsTabsWhereTheyAreUnderTheRowsBelowAndOpeningBringsThemBackInPlace() throws {
        let (browser, tabs) = browser(tabs: 4); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id], rename: false))
        let sidebar: SidebarView = browser.sidebar
        let row = try XCTUnwrap(sidebar.rows[tabs[2].id])
        let place = frame(row, browser)
        browser.toggleGroup(id)
        XCTAssertEqual(row.frame, place, "It fades where it is")
        XCTAssertEqual(row.layer?.zPosition, -1, "Under the rows sliding up over it")
        XCTAssertNotNil(sidebar.foldingRows[tabs[2].id])
        browser.toggleGroup(id)
        XCTAssertEqual(row.frame, place, "Opening, it's back in its place at once")
        XCTAssertFalse(row.isHidden)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(row.alphaValue, 1); XCTAssertEqual(row.layer?.zPosition, 0)
        XCTAssertNil(sidebar.foldingRows[tabs[2].id])
        XCTAssertNil(row.layer?.animation(forKey: SidebarView.foldScaleKey), "At its full size")
    }
    @MainActor func testFoldingShrinksItsTabsTogetherAndOpeningGrowsThemBackOneAfterAnother() throws {
        let (browser, tabs) = browser(tabs: 5); defer { clean(browser) }
        browser.select(tabs[0].id)
        let id = try XCTUnwrap(browser.groupTabs([tabs[1].id, tabs[2].id, tabs[3].id], rename: false))
        let rows = try [tabs[1], tabs[2], tabs[3]].map { try XCTUnwrap(browser.sidebar.rows[$0.id]) }
        _ = frame(rows[0], browser)
        func animation(_ row: TabRow, _ key: String) -> CABasicAnimation? { row.layer?.animation(forKey: key) as? CABasicAnimation }
        browser.toggleGroup(id)
        let folding = rows.compactMap { animation($0, SidebarView.foldScaleKey) }
        XCTAssertEqual(folding.count, 3)
        XCTAssertEqual(Set(folding.map(\.beginTime)).count, 1, "Folding, they go together")
        XCTAssertEqual(folding.first?.duration, TabGroupLayout.foldOutDuration)
        let small = try XCTUnwrap(folding.first?.toValue as? CATransform3D)
        XCTAssertEqual(small.m11, TabGroupLayout.foldedScale, accuracy: 0.001, "Shrinking a little as they fade")
        XCTAssertEqual((animation(rows[0], SidebarView.foldOpacityKey)?.toValue as? Float), 0)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(rows.allSatisfy(\.isHidden))
        browser.toggleGroup(id)
        let opening = rows.compactMap { animation($0, SidebarView.foldScaleKey) }
        XCTAssertEqual(opening.count, 3)
        for (earlier, later) in zip(opening, opening.dropFirst()) {
            XCTAssertEqual(later.beginTime-earlier.beginTime, TabGroupLayout.revealStagger, accuracy: 0.001, "Opening, each comes a moment after the one above")
        }
        XCTAssertEqual(opening.first?.duration, TabGroupLayout.foldInDuration)
        XCTAssertEqual((opening.first?.fromValue as? CATransform3D)?.m11 ?? 0, TabGroupLayout.foldedScale, accuracy: 0.001, "Growing back")
        XCTAssertEqual(animation(rows[2], SidebarView.foldOpacityKey)?.fromValue as? Float, 0)
        XCTAssertEqual(animation(rows[2], SidebarView.foldOpacityKey)?.fillMode, .both, "Waiting its turn, it doesn't show")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(rows.allSatisfy { !$0.isHidden && $0.alphaValue == 1 && $0.layer?.animation(forKey: SidebarView.foldScaleKey) == nil })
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
}
