// Selecting tabs in a real Rise window, with real clicks: Command-clicking a tab selects it alone,
// and Shift-clicking selects the run from it, without switching to them, each run of them in a card
// that grows out round them as they narrow into it, and Add Selected to Group, leading their menu,
// gathers them into a group whose header waits, empty, for its name. The rows' steps and the card's fade are measured frame by frame.
// Where RISE_GROUP_SHOTS names a folder, each step is photographed, Light and Dark, and the
// sidebar is recorded through it all (selection.mov).
// Needs the network, for the sites' titles and icons. Run:
// RISE_GROUP_SHOTS=<folder> python3 scripts/test-chromium-live.py Tests/Live/ChromiumTabSelectionChecks.swift
import AppKit
@testable import Rise
import RiseChromium
import RiseCore

@main @MainActor struct TabSelectionMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+300) { print("FAIL tab selection checks timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!
        guard RCEngine.start(withCachePath: folder+"/chromium", keychain: false) else { exit(1) }
        let run = TabSelectionRun(folder: URL(fileURLWithPath: folder))
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class TabSelectionRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0
    let shots = ProcessInfo.processInfo.environment["RISE_GROUP_SHOTS"].map { URL(fileURLWithPath: $0) }
    init(folder: URL) { self.folder = folder }
    func check(_ value: Bool, _ name: String) { print(value ? "PASS" : "FAIL", name); if !value { failures += 1 } }
    func waitUntil(_ seconds: Double, _ ready: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !ready(), Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
        return ready()
    }
    func pause(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds*1000))) }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await run()
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }
    /// A real click on a tab's row, through the window, with these keys held.
    func click(_ tab: BrowserTab, in browser: BrowserController, holding keys: NSEvent.ModifierFlags) {
        guard let window = browser.window, let row = browser.sidebar.rows[tab.id] else { return check(false, "\(tab.title)'s row is there to click") }
        let point = row.convert(NSPoint(x: 70, y: row.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: keys, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            window.sendEvent(event)
        }
    }

    func run() async {
        let defaults = UserDefaults(suiteName: "Rise.TabSelection.\(UUID())")!
        let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        browser.window?.setFrame(NSRect(x: 80, y: 80, width: 1180, height: 760), display: true)
        let sites = [
            "https://github.com/trending", "https://www.youtube.com/",
            "https://www.figma.com/", "https://linear.app/", "https://www.notion.com/",
            "https://en.wikipedia.org/wiki/Lisbon", "https://www.airbnb.com/", "https://www.timeout.com/lisbon",
            "https://news.ycombinator.com/", "https://www.theverge.com/",
        ]
        let first = browser.tabs.first
        var opened: [BrowserTab] = []
        for site in sites {
            let tab = browser.addTab(url: URL(string: site)!)
            opened.append(tab)
            _ = await waitUntil(10) { tab.favicon(for: browser.theme) != nil && !tab.title.isEmpty && tab.title != site && !tab.page.isLoading }
        }
        if let first, !opened.contains(where: { $0 === first }) { browser.closeTab(first.id) }
        browser.reorderTabs(opened.map(\.id), animated: false)
        browser.groupTabs(opened[2...4].map(\.id), title: "Work", color: 0, rename: false)
        browser.select(opened[5].id)
        browser.chooseTheme(.neutral)
        await pause(0.8)
        let sidebar: SidebarView = browser.sidebar
        let recording = shots.flatMap { record(browser, to: $0.appendingPathComponent("selection.mov"), seconds: 7) }
        await pause(0.8)

        // Command-clicking a tab apart from the current one: it doesn't switch, and gets a card.
        guard let row = sidebar.rows[opened[7].id] else { return check(false, "Time Out's row") }
        let fullWidth = row.frame.width
        click(opened[7], in: browser, holding: .command)
        let start = CACurrentMediaTime()
        var samples: [(t: Double, width: CGFloat, opacity: Float)] = []
        while CACurrentMediaTime()-start < 0.4 {
            let card = sidebar.selectionCards.first { $0.rowIDs.contains(opened[7].id) }
            samples.append((CACurrentMediaTime()-start, row.frame.width, card?.layer?.presentation()?.opacity ?? -1))
            try? await Task.sleep(for: .milliseconds(8))
        }
        print("Command-click, ms / row width / card opacity: \(samples.map { "\(Int($0.t*1000))/\(String(format: "%.1f", $0.width))/\(String(format: "%.2f", $0.opacity))" })")
        let narrowed = fullWidth-2*TabSelectionLayout.indent
        check(browser.selectedTab === opened[5], "Command-clicking a tab doesn't switch to it")
        check(sidebar.selectionIDs == [opened[7].id], "It's selected alone, not with the current tab")
        check(sidebar.selectionCards.count == 1, "It has a card")
        check(samples.filter { $0.width < fullWidth-0.5 && $0.width > narrowed+0.5 }.count >= 3, "The row narrows into its card over several frames")
        check(samples.contains { $0.opacity > 0.05 && $0.opacity < 0.95 }, "The card fades in")
        let landed = samples.first { abs($0.width-narrowed) < 0.01 }?.t ?? .infinity
        check(landed < 0.3, "And it's all in place quickly (\(Int(landed*1000)) ms)")
        await pause(0.7)
        click(opened[5], in: browser, holding: .shift)
        await pause(0.9)
        check(browser.selectedTab === opened[5], "Shift-clicking doesn't switch either")
        check(sidebar.selectionIDs == Set(opened[5...7].map(\.id)) && sidebar.selectionCards.count == 1,
              "Shift-clicking the current tab selects the run from the one Command-clicked to it, in one card")

        // Their menu leads with grouping them, which gathers them under an empty header to name.
        let menu = browser.makeTabMenu(opened[6].id)
        check(menu?.items.first?.title == "Add Selected to Group" && menu?.items[1].isSeparatorItem == true, "Their menu leads with Add Selected to Group, on its own")
        menu?.performActionForItem(at: 0)
        guard let group = browser.tabGroups.first(where: { $0.title.isEmpty }), let header = sidebar.groupHeaders[group.id] else {
            return check(false, "Add Selected to Group makes a group with no title")
        }
        var headerFade: [Float] = []
        let grouped = CACurrentMediaTime()
        while CACurrentMediaTime()-grouped < 0.3 {
            headerFade.append(header.layer?.presentation()?.opacity ?? -1)
            try? await Task.sleep(for: .milliseconds(8))
        }
        print("Header opacity: \(headerFade.map { String(format: "%.2f", $0) })")
        check(group.tabIDs == opened[5...7].map(\.id), "The selected tabs are its tabs")
        check(header.isRenaming && header.title.stringValue.isEmpty, "Its header is empty, ready to type")
        check(browser.window?.firstResponder === header.title.currentEditor(), "Typing goes to it")
        check(headerFade.contains { $0 > 0.05 && $0 < 0.95 }, "The header fades in")
        await pause(0.9)
        for character in "Trip to Lisbon" {
            header.title.currentEditor()?.insertText(String(character))
            try? await Task.sleep(for: .milliseconds(55))
        }
        await pause(0.4)
        (header.title.currentEditor() as? NSTextView)?.insertNewline(nil)
        check(browser.tabGroups.first { $0.id == group.id }?.title == "Trip to Lisbon", "Return names it")
        if let recording { await pause(1.2); recording.waitUntilExit(); print("RECORDED selection.mov") }

        guard let shots, let window = browser.window else { return }
        for theme in [RiseTheme.neutral, .dark] {
            browser.chooseTheme(theme)
            browser.ungroup(group.id)
            browser.select(opened[5].id)
            await pause(0.8)
            let name = theme == .neutral ? "light" : "dark"
            click(opened[7], in: browser, holding: .command); await pause(0.7)
            photograph(browser, window, as: "selection-\(name)-1-apart", in: shots)
            click(opened[5], in: browser, holding: .shift); await pause(0.7)
            photograph(browser, window, as: "selection-\(name)-2-together", in: shots)
            browser.makeTabMenu(opened[6].id)?.performActionForItem(at: 0); await pause(0.7)
            photograph(browser, window, as: "selection-\(name)-3-naming", in: shots)
            guard let renamed = browser.tabGroups.first(where: { $0.title.isEmpty }), let header = sidebar.groupHeaders[renamed.id] else { continue }
            header.title.currentEditor()?.insertText("Trip to Lisbon")
            (header.title.currentEditor() as? NSTextView)?.insertNewline(nil); await pause(0.7)
            photograph(browser, window, as: "selection-\(name)-4-named", in: shots)
            browser.ungroup(renamed.id)
        }
    }

    /// Records the sidebar's part of the screen, which the window is in front of with RISE_ONSCREEN=1;
    /// hidden, the screen there shows whatever's in front, which isn't the check's to record.
    func record(_ browser: BrowserController, to path: URL, seconds: Int) -> Process? {
        guard ProcessInfo.processInfo.environment["RISE_ONSCREEN"] == "1" else { return nil }
        try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sidebar = browser.sidebar!, window = browser.window!
        let rect = window.convertToScreen(sidebar.convert(NSRect(x: 0, y: 0, width: sidebar.bounds.width, height: 560), to: nil))
        let top = NSScreen.screens[0].frame.maxY-rect.maxY
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-V", "\(seconds)", "-R\(Int(rect.minX)),\(Int(top)),\(Int(rect.width)),\(Int(rect.height))", path.path]
        try? capture.run()
        return capture
    }
    /// The sidebar's tabs alone, cut from a picture of the window.
    func photograph(_ browser: BrowserController, _ window: NSWindow, as name: String, in shots: URL) {
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let path = shots.appendingPathComponent(name+"-window.png")
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", path.path]
        try? capture.run(); capture.waitUntilExit()
        guard let source = CGImageSourceCreateWithURL(path as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return check(false, "Photographed \(name)")
        }
        let scale = CGFloat(image.width)/window.frame.width
        let sidebar = browser.sidebar.convert(NSRect(x: 0, y: 0, width: browser.sidebar.bounds.width, height: 560), to: nil)
        let crop = CGRect(x: sidebar.minX*scale, y: (window.frame.height-sidebar.maxY)*scale, width: sidebar.width*scale, height: sidebar.height*scale)
        if let cut = image.cropping(to: crop.integral), let data = NSBitmapImageRep(cgImage: cut).representation(using: .png, properties: [:]) {
            try? data.write(to: shots.appendingPathComponent(name+".png"))
            try? FileManager.default.removeItem(at: path)
            print("SHOT \(name)")
        } else { check(false, "Cut the sidebar from \(name)") }
    }
}
