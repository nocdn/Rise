// Tab groups in a real Rise window: three groups, one folded. Folding closes a group's card over its
// rows where they are and opening uncovers them, dragging a header moves its whole group, the chevron springs round as the iPhone's history chevron does, and
// clicks on a header as quick as you like each fold or open it, everything turning round smoothly.
// Reload Tabs reloads a group's pages alone, and Close Group's tabs come back together with ⌘⇧T.
// Where RISE_GROUP_SHOTS names a folder, the sidebar is photographed, Light and Dark, plain and
// with the headers hovered, folding and opening moment by moment, and a group held in a drag; and, on
// the real screen (RISE_ONSCREEN=1), the quick clicks are recorded (quick-clicks.mov).
// Needs the network, for the sites' titles and icons. Run:
// RISE_GROUP_SHOTS=<folder> python3 scripts/test-chromium-live.py Tests/Live/ChromiumTabGroupChecks.swift
import AppKit
@testable import Rise
import RiseChromium
import RiseCore

@main @MainActor struct TabGroupMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+300) { print("FAIL tab group checks timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!
        guard RCEngine.start(withCachePath: folder+"/chromium", keychain: false) else { exit(1) }
        let run = TabGroupRun(folder: URL(fileURLWithPath: folder))
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class TabGroupRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0
    let shots = ProcessInfo.processInfo.environment["RISE_GROUP_SHOTS"].map { URL(fileURLWithPath: $0) }
    init(folder: URL) { self.folder = folder }
    /// Records the sidebar's part of the screen, only while the window is in front: anything else's
    /// window over it would be recorded instead.
    func record(_ browser: BrowserController, to path: URL, seconds: Int, wider: CGFloat = 0) -> Process? {
        // Hidden, the screen there shows whatever's in front, which isn't the check's to record.
        guard ProcessInfo.processInfo.environment["RISE_ONSCREEN"] == "1" else { return nil }
        guard NSApp.isActive, browser.window?.isKeyWindow == true else { print("NOT RECORDED \(path.lastPathComponent): the window isn't in front"); return nil }
        try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: path)
        let sidebar = browser.sidebar!, window = browser.window!
        let rect = window.convertToScreen(sidebar.convert(NSRect(x: 0, y: 0, width: sidebar.bounds.width+wider, height: 640), to: nil))
        let top = NSScreen.screens[0].frame.maxY-rect.maxY
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-V", "\(seconds)", "-R\(Int(rect.minX)),\(Int(top)),\(Int(rect.width)),\(Int(rect.height))", path.path]
        try? capture.run()
        return capture
    }
    /// The sidebar alone, or with `wider` points beside it, cut from a picture of the window.
    func photograph(_ browser: BrowserController, _ window: NSWindow, as name: String, in shots: URL, wider: CGFloat = 0) {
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
        let sidebar = browser.sidebar.convert(browser.sidebar.bounds, to: nil)
        let crop = CGRect(x: sidebar.minX*scale, y: (window.frame.height-sidebar.maxY)*scale, width: (sidebar.width+wider)*scale, height: sidebar.height*scale)
        if let cut = image.cropping(to: crop.integral), let data = NSBitmapImageRep(cgImage: cut).representation(using: .png, properties: [:]) {
            try? data.write(to: shots.appendingPathComponent(name+".png"))
            try? FileManager.default.removeItem(at: path)
            print("SHOT \(name)")
        } else { check(false, "Cut the sidebar from \(name)") }
    }
    /// A layer's clock running at `speed` from now on, from where it is.
    func retime(_ layer: CALayer, speed: Float) {
        let now = CACurrentMediaTime()
        let local = layer.convertTime(now, from: nil), parent = layer.superlayer?.convertTime(now, from: nil) ?? now
        layer.beginTime = parent; layer.timeOffset = local; layer.speed = speed
    }
    func check(_ value: Bool, _ name: String) { print(value ? "PASS" : "FAIL", name); if !value { failures += 1 } }
    func waitUntil(_ seconds: Double, _ ready: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !ready(), Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
        return ready()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await run()
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }
    func run() async {
        let defaults = UserDefaults(suiteName: "Rise.TabGroups.\(UUID())")!
        let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        browser.window?.setFrame(NSRect(x: 80, y: 80, width: 1180, height: 760), display: true)
        let sites = [
            "https://github.com/trending", "https://www.youtube.com/",
            "https://www.figma.com/", "https://linear.app/", "https://www.notion.com/",
            "https://en.wikipedia.org/wiki/Lisbon", "https://www.airbnb.com/", "https://www.timeout.com/lisbon",
            "https://news.ycombinator.com/", "https://www.theverge.com/", "https://arstechnica.com/", "https://www.nytimes.com/",
            "https://www.apple.com/",
        ]
        let first = browser.tabs.first
        var opened: [BrowserTab] = []
        for site in sites {
            let tab = browser.addTab(url: URL(string: site)!)
            opened.append(tab)
            _ = await waitUntil(10) { tab.favicon(for: browser.theme) != nil && !tab.title.isEmpty && tab.title != site && !tab.page.isLoading }
        }
        if let first, !opened.contains(where: { $0 === first }) { browser.closeTab(first.id) }
        // The order they were opened in, top to bottom.
        browser.reorderTabs(opened.map(\.id), animated: false)
        print("Tabs: \(opened.map { "\($0.title.prefix(30)) [\($0.favicon(for: browser.theme) != nil ? "icon" : "no icon")]" })")
        let work = browser.groupTabs(opened[2...4].map(\.id), title: "Work", color: 0, rename: false)
        let trip = browser.groupTabs(opened[5...7].map(\.id), title: "Trip to Lisbon", color: 1, rename: false)
        let reading = browser.groupTabs(opened[8...11].map(\.id), title: "Reading", color: 2, rename: false)
        browser.select(opened[3].id)
        check([work, trip, reading].allSatisfy { $0 != nil } && browser.tabGroups.count == 3, "Three groups are made")
        check(browser.sidebar.groupHeaders.count == 3, "Each group has its header in the sidebar")

        // Folding hides a group's rows, and opening brings them back.
        if let reading {
            let rows = opened[8...11].compactMap { browser.sidebar.rows[$0.id] }
            browser.toggleGroup(reading)
            _ = await waitUntil(2) { rows.allSatisfy(\.isHidden) }
            check(rows.allSatisfy(\.isHidden), "Folding a group hides its tabs' rows")
            check(!browser.sidebar.orderedIDs.contains(opened[8].id), "A folded group's tabs leave the list")
            browser.toggleGroup(reading)
            _ = await waitUntil(2) { rows.allSatisfy { !$0.isHidden && $0.alphaValue == 1 } }
            check(rows.allSatisfy { !$0.isHidden }, "Opening it shows them again")
            browser.toggleGroup(reading)
        }
        // The chevron turns a quarter on Dia's quick spring, all but settled in a tenth of a second.
        if let trip, let header = browser.sidebar.groupHeaders[trip] {
            browser.toggleGroup(trip)
            var angles: [CGFloat] = []
            let start = Date()
            while Date().timeIntervalSince(start) < 0.7 {
                angles.append(header.shownChevronAngle)
                try? await Task.sleep(for: .milliseconds(16))
            }
            let lowest = angles.min() ?? 0
            print("Chevron angles (degrees): \(angles.map { Int(($0*180/CGFloat.pi).rounded()) })")
            check(lowest > -CGFloat.pi/2-0.02, "The chevron turns a quarter turn, hardly past it")
            check(angles.count > 10 && abs(angles[10]+CGFloat.pi/2) < 0.03, "Settled within a few frames")
            check(abs((angles.last ?? 0)+CGFloat.pi/2) < 0.01, "And points along the title")
            browser.toggleGroup(trip)
            try? await Task.sleep(for: .milliseconds(700))
            check(abs(header.shownChevronAngle) < 0.01, "Opened, it turns back to point down")
        }
        // Clicked as quickly as you like, a header folds and opens its group each time, and every
        // part of it turns round where it is: the chevron, the card's height and its corners.
        if let trip, let header = browser.sidebar.groupHeaders[trip], let card = browser.sidebar.groupBackgrounds[trip], let window = browser.window {
            let recording = shots.flatMap { record(browser, to: $0.appendingPathComponent("quick-clicks.mov"), seconds: 4) }
            try? await Task.sleep(for: .milliseconds(700))
            header.setHovered(true)
            var samples: [(angle: CGFloat, height: CGFloat, radius: CGFloat)] = []
            let start = Date()
            var clicks = 0
            // All seven, however long the window takes to get to them, and then a while to settle.
            while clicks < 7 || Date().timeIntervalSince(start) < 1.6 {
                if clicks < 7, Date().timeIntervalSince(start) > Double(clicks)*0.09 {
                    clicks += 1
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        window.sendEvent(NSEvent.mouseEvent(with: type, location: header.convert(NSPoint(x: header.bounds.width-40, y: 15), to: nil), modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: clicks,
                            clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)!)
                    }
                }
                let shown = card.layer?.presentation()
                samples.append((header.shownChevronAngle, shown?.bounds.height ?? card.frame.height, shown?.cornerRadius ?? card.radius))
                try? await Task.sleep(for: .milliseconds(8))
            }
            func steps(_ values: [CGFloat]) -> CGFloat { zip(values, values.dropFirst()).map { abs($1-$0) }.max() ?? 0 }
            print("Quick clicks, card heights: \(samples.map { Int($0.height.rounded()) })")
            print("Quick clicks, chevron degrees: \(samples.map { Int(($0.angle*180/CGFloat.pi).rounded()) })")
            print("Quick clicks, card corners: \(samples.map { String(format: "%.1f", $0.radius) })")
            let folded = browser.tabGroups.first { $0.id == trip }?.collapsed == true
            check(folded, "Seven quick clicks away from its title, double-clicks among them, fold it seven times")
            check(!header.isRenaming, "None of them renames it")
            check(steps(samples.map(\.height)) < 30, "Its card never jumps, turning round mid-way (largest step \(Int(steps(samples.map(\.height)))) pt)")
            check(steps(samples.map(\.angle)) < 0.5, "Nor its chevron")
            check(abs((samples.last?.radius ?? 0)-TabAppearance.radius) < 0.01 && abs(card.radius-TabAppearance.radius) < 0.01, "Folded, its card is rounded as a tab is")
            let rows = opened[5...7].compactMap { browser.sidebar.rows[$0.id] }
            check(rows.allSatisfy(\.isHidden), "Its tabs are put away")
            if let recording { recording.waitUntilExit(); print("RECORDED quick-clicks.mov") }
            header.setHovered(false)
            try? await Task.sleep(for: .milliseconds(300))
            check(card.alphaValue == 1 && (card.layer?.presentation()?.opacity ?? 1) > 0.99, "Folded, its card still shows, the pointer away from it")
            browser.toggleGroup(trip)
            try? await Task.sleep(for: .milliseconds(600))
            check(abs(card.radius-TabAppearance.radius) < 0.01 && card.alphaValue == 1 && rows.allSatisfy { !$0.isHidden && $0.alphaValue == 1 },
                  "Opened, its tabs show in its card, rounded the same")
            // Folding, its card's edge comes up over its tabs where they are, and opening, it
            // uncovers them, at every moment just where the card's is and as far over the row below.
            try? await Task.sleep(for: .milliseconds(700))
            let nextHeader = reading.flatMap { browser.sidebar.groupHeaders[$0] }!
            func sample(for seconds: Double) async -> [(card: CGFloat, covers: [CGFloat], below: CGFloat, still: Bool)] {
                var frames: [(CGFloat, [CGFloat], CGFloat, Bool)] = []
                let places = rows.map(\.frame), begin = Date()
                while Date().timeIntervalSince(begin) < seconds {
                    let shown = TabListMotion.shownFrame(of: card)
                    let covers = rows.compactMap { row -> CGFloat? in
                        // Nil until it's first on screen.
                        guard let cover = row.layer?.mask?.presentation() else { return nil }
                        return row.frame.minY+cover.position.y
                    }
                    let still = zip(rows, places).allSatisfy { row, place in
                        let layer = row.layer?.presentation() ?? row.layer
                        return row.frame == place && layer?.opacity == 1 && CATransform3DIsIdentity(layer?.transform ?? CATransform3DIdentity)
                    }
                    frames.append((shown.maxY, covers, TabListMotion.shownFrame(of: nextHeader).minY, still))
                    try? await Task.sleep(for: .milliseconds(8))
                }
                return frames
            }
            for name in ["Folding", "Opening"] {
                browser.toggleGroup(trip)
                let frames = await sample(for: 0.4)
                try? await Task.sleep(for: .milliseconds(300))
                print("\(name), the card's edge: \(frames.map { Int($0.card.rounded()) })")
                let moving = frames.filter { !$0.covers.isEmpty }
                check(moving.count > 8, "\(name), the edge is seen passing over its tabs (\(moving.count) samples)")
                check(moving.allSatisfy { frame in frame.covers.allSatisfy { abs($0-frame.card) < 0.6 } }, "\(name), its tabs show just down to its card's edge")
                let gaps = moving.map { $0.below-$0.card }
                check((gaps.max() ?? 0)-(gaps.min() ?? 0) < 0.6, "The row below keeps its distance from it (\(gaps.min() ?? 0) to \(gaps.max() ?? 0))")
                check(frames.allSatisfy(\.still), "\(name), its tabs stay where they are, as they are")
            }
            check(rows.allSatisfy { !$0.isHidden && $0.layer?.mask == nil }, "And all show in the end")
            // Recorded, at full speed and at a quarter, folding and opening, the window brought to the
            // front for it so nothing else is recorded.
            if let shots, let window = browser.window, let host = browser.sidebar.rowsHost.layer {
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(500))
                for (name, speed, seconds) in [("reveal", Float(1), 3), ("reveal-slow", Float(0.25), 7)] {
                    retime(host, speed: speed)
                    let recording = record(browser, to: shots.appendingPathComponent(name+".mov"), seconds: seconds)
                    try? await Task.sleep(for: .milliseconds(500))
                    browser.toggleGroup(trip)
                    try? await Task.sleep(for: .milliseconds(Int(1000*Double(seconds-1)/2)))
                    browser.toggleGroup(trip)
                    if let recording { recording.waitUntilExit(); print("RECORDED \(name).mov") }
                    retime(host, speed: 1)
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            // Frame by frame: the list's motion held still at each moment, and the window photographed.
            if let shots, let window = browser.window, let host = browser.sidebar.rowsHost.layer {
                let folding = [0, 30, 60, 90, 130, 180, 240]
                for (step, moments) in [("fold", folding), ("open", folding), ("current-fold", folding), ("current-open", folding)] {
                    // With the current tab the group's middle one, it passes over those above it.
                    if step == "current-fold" { browser.select(opened[6].id); try? await Task.sleep(for: .milliseconds(500)) }
                    let start = host.convertTime(CACurrentMediaTime(), from: nil)
                    host.speed = 0; host.timeOffset = start
                    browser.toggleGroup(trip)
                    for ms in moments {
                        host.timeOffset = start+Double(ms)/1000; CATransaction.flush()
                        try? await Task.sleep(for: .milliseconds(120))
                        photograph(browser, window, as: "\(step)-\(ms)", in: shots)
                    }
                    let held = host.timeOffset
                    host.speed = 1; host.timeOffset = 0; host.beginTime = 0
                    host.beginTime = host.convertTime(CACurrentMediaTime(), from: nil)-held
                    try? await Task.sleep(for: .milliseconds(600))
                }
                browser.select(opened[3].id)
                try? await Task.sleep(for: .milliseconds(400))
            }
            // Dragged by its header, the whole group moves: down past the folded group under it and the
            // last tab, and back, each a photograph of it held.
            let sidebar: SidebarView = browser.sidebar, host = sidebar.rowsHost
            func send(_ type: NSEvent.EventType, _ point: NSPoint) {
                window.sendEvent(NSEvent.mouseEvent(with: type, location: host.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!)
            }
            let grab = NSPoint(x: 120, y: header.frame.minY+14), before = browser.tabs.map(\.id)
            func pull(to y: CGFloat, from start: CGFloat) async {
                for step in 1...20 { send(.leftMouseDragged, NSPoint(x: grab.x+4, y: start+(y-start)*CGFloat(step)/20)); try? await Task.sleep(for: .milliseconds(12)) }
            }
            send(.leftMouseDown, grab)
            await pull(to: grab.y+24, from: grab.y)
            check(sidebar.heldGroup?.groupID == trip && rows.allSatisfy { $0.superview === sidebar.heldGroup }, "Dragging its header lifts the whole group")
            if let shots { photograph(browser, window, as: "drag-lifted", in: shots) }
            await pull(to: grab.y+140, from: grab.y+24)
            try? await Task.sleep(for: .milliseconds(300))
            if let shots { photograph(browser, window, as: "drag-down", in: shots) }
            check(browser.tabs.map(\.id) == Array(before[..<5])+Array(before[8...])+Array(before[5...7]), "It goes past the folded group whole, and the last tab")
            send(.leftMouseUp, NSPoint(x: grab.x+4, y: grab.y+140))
            try? await Task.sleep(for: .milliseconds(600))
            check(sidebar.heldGroup == nil && rows.allSatisfy { $0.superview === host && !$0.isHidden }, "Let go, it settles into its place")
            if let shots { photograph(browser, window, as: "drag-dropped", in: shots) }
            let down = NSPoint(x: 120, y: header.frame.minY+14)
            send(.leftMouseDown, down)
            await pull(to: 10, from: down.y)
            if let shots { photograph(browser, window, as: "drag-up", in: shots) }
            send(.leftMouseUp, NSPoint(x: 124, y: 10))
            try? await Task.sleep(for: .milliseconds(600))
            check(browser.tabs.map(\.id) == Array(before[5...7])+Array(before[..<5])+Array(before[8...]), "And up to the top of the list, past the other group")
            browser.reorderTabs(before, animated: false)
            try? await Task.sleep(for: .milliseconds(300))
        }
        // A group's rows sit in from its background's edges.
        if let work, let background = browser.sidebar.groupBackgrounds[work], let row = browser.sidebar.rows[opened[2].id] {
            browser.sidebar.layoutSubtreeIfNeeded()
            check(row.frame.minX > background.frame.minX && row.frame.maxX < background.frame.maxX, "Its tabs are set in from the group's background")
        }

        // Hovering a folded group's header shows its tabs in a card beside it, as a Gmail tab's
        // shows its inbox.
        if let reading, let window = browser.window, let header = browser.sidebar.groupHeaders[reading] {
            let card = browser.tabHoverCards.groupCard
            browser.groupHeaderHoverChanged(reading, hovering: true)
            try? await Task.sleep(for: .milliseconds(Int(CardMotion.hoverDelay*1000)+600))
            let top = header.convert(header.bounds, to: browser.root).minY
            check(card.key != nil && card.rows.map(\.item.title) == opened[8...11].map(\.title), "Hovering a folded group shows its tabs in a card")
            check(card.frame.minX == browser.sidebar.frame.maxX+TabHoverCards.gap && abs(card.frame.minY-top) < 1, "Beside its header")
            check((card.layer?.presentation()?.opacity ?? 0) > 0.99, "Come all the way in")
            browser.tabPressed()
            try? await Task.sleep(for: .milliseconds(400))
            check(card.isHidden, "And goes")
            if let shots, let root = browser.root.layer {
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(500))
                for (name, speed, seconds) in [("group-card", Float(1), 3), ("group-card-slow", Float(0.25), 5)] {
                    retime(root, speed: speed)
                    let recording = record(browser, to: shots.appendingPathComponent(name+".mov"), seconds: seconds, wider: 300)
                    try? await Task.sleep(for: .milliseconds(500))
                    browser.groupHeaderHoverChanged(reading, hovering: true)
                    try? await Task.sleep(for: .milliseconds(Int(1000*Double(seconds-1)*0.6)))
                    browser.tabPressed()
                    if let recording { recording.waitUntilExit(); print("RECORDED \(name).mov") }
                    retime(root, speed: 1)
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        }

        // Reload Tabs, from a group's menu, reloads each of its pages, and no other.
        if let work, let menu = browser.makeGroupMenu(work), let index = menu.items.firstIndex(where: { $0.title == "Reload Tabs" }) {
            let members = Array(opened[2...4]), other = opened[0]
            func marked(_ tab: BrowserTab) async -> Bool {
                (try? await tab.page.evaluate("return window.riseReloadMarker === 1", arguments: [:], in: nil, world: .page)) as? Bool == true
            }
            for tab in members+[other] { _ = try? await tab.page.evaluate("window.riseReloadMarker = 1; return 1", arguments: [:], in: nil, world: .page) }
            var wereMarked = true
            for tab in members+[other] where await !marked(tab) { wereMarked = false }
            check(wereMarked, "Each page is marked before")
            menu.performActionForItem(at: index)
            var reloaded = false
            let deadline = Date().addingTimeInterval(30)
            while !reloaded, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(300))
                reloaded = members.allSatisfy { !$0.page.isLoading && $0.page.url != nil }
                for tab in members where await marked(tab) { reloaded = false }
            }
            check(reloaded, "Reload Tabs reloads each of the group's pages")
            check(await marked(other), "And no other")
        } else { check(false, "A group's menu has Reload Tabs") }
        // Close Group closes its tabs, and ⌘⇧T brings them all back, in the group, where they were.
        if let trip, let group = browser.tabGroups.first(where: { $0.id == trip }) {
            let order = browser.tabs.map(\.id), titles = opened[5...7].map(\.title)
            browser.closeGroup(trip)
            check(!browser.tabs.contains { group.contains($0.id) } && !browser.tabGroups.contains { $0.id == trip }, "Close Group closes its tabs")
            browser.reopenTab()
            let back = browser.tabs.filter { group.contains($0.id) }
            check(browser.tabs.map(\.id) == order && browser.tabGroups.first { $0.id == trip } == group, "⌘⇧T brings the whole group back where it was")
            check(back.map(\.title) == titles, "Its tabs as they were (\(back.map { $0.title.prefix(24) }))")
            try? await Task.sleep(for: .milliseconds(500))
        }

        guard let shots, let window = browser.window else { return }
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        // Work keeps its folder; the others have icons of their own.
        if let trip { browser.setGroupIcon(trip, "plane") }
        if let reading { browser.setGroupIcon(reading, "book") }
        for theme in [RiseTheme.neutral, .dark] {
            browser.chooseTheme(theme)
            do {
                browser.update(); browser.sidebar.relayout(animated: false)
                try? await Task.sleep(for: .milliseconds(700))
                let name = "groups-\(theme == .neutral ? "light" : "dark")"
                let path = shots.appendingPathComponent(name+"-window.png")
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", path.path]
                try? capture.run(); capture.waitUntilExit()
                // The sidebar alone, cut from the window's picture.
                guard let source = CGImageSourceCreateWithURL(path as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    check(false, "Photographed \(name)"); continue
                }
                let scale = CGFloat(image.width)/window.frame.width
                let sidebar = browser.sidebar.convert(browser.sidebar.bounds, to: nil)
                let crop = CGRect(x: sidebar.minX*scale, y: (window.frame.height-sidebar.maxY)*scale, width: sidebar.width*scale, height: sidebar.height*scale)
                if let cut = image.cropping(to: crop.integral), let data = NSBitmapImageRep(cgImage: cut).representation(using: .png, properties: [:]) {
                    try? data.write(to: shots.appendingPathComponent(name+".png"))
                    try? FileManager.default.removeItem(at: path)
                    print("SHOT \(name)")
                } else { check(false, "Cut the sidebar from \(name)") }
                // Hovered, open and folded.
                for id in [work, reading].compactMap({ $0 }) { browser.sidebar.groupHeaders[id]?.setHovered(true) }
                try? await Task.sleep(for: .milliseconds(400))
                photograph(browser, window, as: name+"-hover", in: shots)
                for id in [work, reading].compactMap({ $0 }) { browser.sidebar.groupHeaders[id]?.setHovered(false) }
                browser.tabPressed()
                if let reading {
                    browser.groupHeaderHoverChanged(reading, hovering: true)
                    try? await Task.sleep(for: .milliseconds(Int(CardMotion.hoverDelay*1000)+600))
                    browser.tabHoverCards.groupCard.rows.dropFirst().first?.isHovered = true
                    try? await Task.sleep(for: .milliseconds(300))
                    photograph(browser, window, as: name+"-card", in: shots, wider: 300)
                    browser.tabPressed()
                }
                // Its icons and colours, opened from its icon: one under the pointer, then a colour
                // picked, caught mid-wave and once it's done.
                if let work {
                    browser.showGroupIconPicker(work)
                    try? await Task.sleep(for: .milliseconds(600))
                    if let picker = browser.groupIconPicker {
                        picker.cells.first { $0.glyph.name == "star" }?.isHovered = true
                        try? await Task.sleep(for: .milliseconds(100))
                        photograph(browser, window, as: name+"-icons", in: shots, wider: 300)
                        picker.cells.forEach { $0.isHovered = false }
                        picker.pickColour(4)
                        try? await Task.sleep(for: .milliseconds(120))
                        if let layer = picker.layer { retime(layer, speed: 0) }
                        photograph(browser, window, as: name+"-icons-wave", in: shots, wider: 300)
                        if let layer = picker.layer { retime(layer, speed: 1) }
                        try? await Task.sleep(for: .milliseconds(800))
                        photograph(browser, window, as: name+"-icons-picked", in: shots, wider: 300)
                        picker.pickColour(0)
                        try? await Task.sleep(for: .milliseconds(800))
                        browser.closeGroupIconPicker(animated: false)
                    } else { check(false, "Its icon opens its icons and colours") }
                }
            }
        }
    }
}
