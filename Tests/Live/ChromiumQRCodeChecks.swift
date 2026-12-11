// Encode → QR Code on a Chromium page: the selection opens, where it is, into a small card holding
// its code, kept within the page near its edges, the page stepping back to 0.994 under a light
// dimming; Escape, or a click outside the card, shrinks it back into the selection, and a click on
// the card keeps it open. One in a frame opens where the menu did.
// With RISE_QR_SHOTS naming a folder, the window alone is photographed there, Light and Dark, the
// card settled and, its motion slowed tenfold, as it grows.
// RISE_QR_SHOTS=<folder> python3 scripts/test-chromium-live.py Tests/Live/ChromiumQRCodeChecks.swift
import AppKit
@testable import Rise
import RiseChromium
import RiseCore

@main @MainActor struct QRCodeMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+120) { print("FAIL timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.appendingPathComponent("chromium").path, keychain: false) else { exit(1) }
        let run = QRCodeRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class QRCodeRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var browser: BrowserController!
    var failures = 0
    let shots = ProcessInfo.processInfo.environment["RISE_QR_SHOTS"].map { URL(fileURLWithPath: $0) }
    init(folder: URL) { self.folder = folder }
    func check(_ valid: Bool, _ text: String) { print(valid ? "PASS" : "FAIL", text); if !valid { failures += 1 } }
    func waitUntil(_ seconds: Double, _ condition: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if await condition() { return true }; try? await Task.sleep(for: .milliseconds(30)) }
        return await condition()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do { try await run() } catch { check(false, error.localizedDescription) }
            browser?.tabs.forEach { $0.cancelLoad() }; browser?.window?.orderOut(nil)
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
        }
    }

    /// The window by itself, whatever is in front of it.
    func photograph(_ name: String) {
        guard let shots, let window = browser.window else { return }
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let path = shots.appendingPathComponent(name+".png")
        try? FileManager.default.removeItem(at: path)
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", path.path]
        try? capture.run(); capture.waitUntilExit()
        print("SHOT", path.path)
    }

    /// A layer's clock running at `speed` from now on, from where it is, so animations already
    /// timed against it, such as a fade's delayed start, keep their places.
    func retime(_ layer: CALayer, speed: Float) {
        let now = CACurrentMediaTime()
        let local = layer.convertTime(now, from: nil), parent = layer.superlayer?.convertTime(now, from: nil) ?? now
        layer.beginTime = parent; layer.timeOffset = local; layer.speed = speed
    }
    /// Back on the window's own clock: one left behind it would hold back every fade timed against it.
    func resume(_ layer: CALayer) { layer.speed = 1; layer.beginTime = 0; layer.timeOffset = 0 }
    var pageScale: CGFloat { browser.pageShadow.layer.map { CATransform3DGetAffineTransform($0.transform).a } ?? 1 }
    /// Selects `id`'s text, as a person would before choosing Encode → QR Code.
    func select(_ id: String, in tab: BrowserTab) async throws -> String {
        try await tab.page.evaluate("const range = document.createRange(); range.selectNodeContents(document.getElementById(id)); getSelection().removeAllRanges(); getSelection().addRange(range); return getSelection().toString()",
                                    arguments: ["id": id], world: nil) as? String ?? ""
    }
    /// Where `id`'s text is, in the window, whatever is selected: not its box, which wrapped lines don't fill.
    func place(_ id: String, in tab: BrowserTab) async throws -> NSRect {
        let box = try await tab.page.evaluate("const range = document.createRange(); range.selectNodeContents(document.getElementById(id)); const r = range.getBoundingClientRect(); return [r.left, r.top, r.width, r.height]",
                                              arguments: ["id": id], world: nil) as? [NSNumber] ?? []
        guard box.count == 4 else { return .zero }
        let view = tab.page.view
        var rect = NSRect(x: box[0].doubleValue, y: box[1].doubleValue, width: box[2].doubleValue, height: box[3].doubleValue)
        if !view.isFlipped { rect.origin.y = view.bounds.height-rect.maxY }
        return browser.root.convert(rect, from: view)
    }
    func settled(_ card: QRCodeCard) async -> Bool {
        await waitUntil(3) { card.opened && card.ghost.layer?.animation(forKey: "peek.position") == nil }
    }
    func open(_ id: String, in tab: BrowserTab, at point: NSPoint? = nil) async throws -> QRCodeCard? {
        let selected = try await select(id, in: tab)
        let menu = browser.base64EncodeItem(for: selected, in: tab.page, at: point)
        let item = menu?.submenu?.items.first { $0.title == SelectionQRCode.title }
        (item?.target as? MenuAction)?.invoke()
        return browser.qrCodeCard
    }
    func escape() {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: browser.window!.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                     isARepeat: false, keyCode: 53)!
        NSApp.sendEvent(event)
        let up = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: browser.window!.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                  isARepeat: false, keyCode: 53)!
        NSApp.sendEvent(up)
    }
    func click(at point: NSPoint, in overlay: NSView) {
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: overlay.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: browser.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        browser.window?.sendEvent(event)
    }

    func run() async throws {
        let suite = "Rise.QRCode.\(UUID())", preferences = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: preferences)
        browser.window?.setFrameAutosaveName(""); browser.window?.setContentSize(NSSize(width: 1100, height: 720)); browser.window?.center()
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        let port = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",")[0]
        try """
        <!doctype html><meta charset=utf-8><title>Sharing a link</title>
        <style>body{font:17px/1.8 -apple-system,system-ui;background:#f3f4f6;color:#1f2430;margin:0;padding:60px 120px}
        .card{background:#fff;border:1px solid #e3e5ea;border-radius:14px;padding:22px 30px;max-width:620px}</style>
        <div class=card><p>The talk's slides are at <span id=link>https://example.com/talks/2026/contracts</span>, and the
        recording follows next week. Questions go to <span id=phone>+44 20 7946 0000</span> during office hours.</p></div>
        <div class=card style="margin-top:150px"><p id=long>Doors open at six and the first talk starts at half past. Bring a laptop
        if you'd like to follow along, and something warm, as the hall is an old one and the heating is older still. There's
        coffee throughout.</p></div>
        <p><a id=anchor href="https://example.com/linked?a=1">Its own page</a></p>
        <span id=corner style="position:fixed;right:6px;bottom:4px">a1b2c3</span>
        """.write(to: folder.appendingPathComponent("share.html"), atomically: true, encoding: .utf8)
        let url = URL(string: "http://localhost:\(port)/share.html")!
        let tab = browser.addTab(url: url)
        _ = await waitUntil(15) { tab.page.url?.path == url.path && !tab.page.isLoading }
        try? await Task.sleep(for: .milliseconds(600))

        // Chosen in the menu, the selection grows into the card.
        guard let card = try await open("link", in: tab) else { return check(false, "Encode → QR Code opens a card") }
        check(true, "Encode → QR Code opens a card")
        // Its first frames are where the selection is.
        _ = await waitUntil(1) { card.ghost.superview != nil }
        try? await Task.sleep(for: .milliseconds(16))
        if let start = card.origin.flatMap({ self.browser.peekFrame(of: $0) }), let shown = card.ghost.layer?.presentation() {
            let frame = shown.frame
            // Growing already, but from the selection's corner, not from anywhere else.
            check(abs(frame.minX-start.minX) < 30 && abs(frame.minY-start.minY) < 30,
                  "It grows out of the selection: first shown at \(frame), the selection at \(start)")
        } else { check(false, "It found the selection to grow out of") }
        check(card.ghost.pageImage?.accessibilityDescription == "https://example.com/talks/2026/contracts", "Holding the selected address")
        check(await settled(card), "It grows and settles")
        check(card.origin != nil, "Out of the selection, which it found on the page")
        let pageFrame = browser.root.convert(tab.page.view.bounds, from: tab.page.view), link = try await place("link", in: tab)
        check(abs(card.ghost.frame.midX-link.midX) <= 1, "Over the middle of the selection across: \(card.ghost.frame), the selection at \(link)")
        // This one is near the top: the card moves down just far enough to stay in the page.
        check(abs(card.ghost.frame.minY-max(pageFrame.minY+QRCodeCard.margin, (link.midY-card.ghost.frame.height/2).rounded())) <= 1,
              "And down it, but for staying within the page at \(pageFrame)")
        check(card.ghost.frame.width == card.ghost.frame.height && card.ghost.frame.width < 240, "Far smaller than a Peek: \(card.ghost.frame.size)")
        _ = await waitUntil(2) { self.browser.pageShadow.layer?.animation(forKey: "peek.recede") == nil }
        check(abs(pageScale-QRCodeCard.pageScale) < 0.0005, "The page steps back to \(QRCodeCard.pageScale), less than behind a Peek (\(BrowserController.peekPageScale)): \(pageScale)")
        check((card.dim?.alphaValue ?? 0) == 1, "Under a light dimming")
        // The code is all the card holds, the same distance from its edge all round, and in Light
        // straight on the card, whose colour runs right up to it.
        if let image = card.ghost.pageImage, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let data = cg.dataProvider?.data as Data?, cg.bitsPerPixel == 32 {
            let stride = cg.bytesPerRow, expected = Int(QRCodeCard.padding*CGFloat(cg.width)/image.size.width)
            func dark(_ x: Int, _ y: Int) -> Bool { data[y*stride+x*4] < 80 }
            let columns = (0..<cg.width).filter { x in (0..<cg.height).contains { dark(x, $0) } }
            let rows = (0..<cg.height).filter { y in (0..<cg.width).contains { dark($0, y) } }
            let edges = [columns.first ?? 0, rows.first ?? 0, cg.width-1-(columns.last ?? 0), cg.height-1-(rows.last ?? 0)]
            check(edges.allSatisfy { abs($0-expected) <= 1 }, "The code is \(expected) px from the card's edge all round: \(edges), of \(cg.width)")
            let corner = 2*stride+(cg.width/2)*4, beside = (cg.height/2)*stride+(expected-3)*4
            check((0..<3).allSatisfy { data[corner+$0] == data[beside+$0] }, "Straight on the card, with no white of its own")
        } else { check(false, "The card's picture is readable") }
        photograph("qr-light")

        // A click on the card keeps it; Escape closes it back into the selection.
        click(at: NSPoint(x: card.ghost.frame.midX, y: card.ghost.frame.midY), in: card.overlay)
        try? await Task.sleep(for: .milliseconds(200))
        check(browser.qrCodeCard === card, "A click on the card keeps it open")
        escape()
        check(browser.qrCodeCard == nil, "Escape closes it")
        let shrunk = await waitUntil(2) { card.overlay.superview == nil }
        check(shrunk, "Shrinking back and going")
        _ = await waitUntil(2) { self.browser.pageShadow.layer?.animation(forKey: "peek.recede") == nil }
        check(abs(pageScale-1) < 0.0005, "The page comes back to full size: \(pageScale)")
        let still = try await tab.page.evaluate("return getSelection().toString()", arguments: [:], world: nil) as? String
        check(still == "https://example.com/talks/2026/contracts", "The selection is still there: \(still ?? "none")")

        // A click anywhere outside the card closes it too, the sidebar's side as well as the page's.
        guard let again = try await open("phone", in: tab) else { return check(false, "A phone number opens one too") }
        _ = await settled(again)
        check(again.ghost.pageImage?.accessibilityDescription == "+44 20 7946 0000", "A phone number makes one too")
        let phone = try await place("phone", in: tab)
        check(abs(again.ghost.frame.midX-phone.midX) <= 1 && abs(again.ghost.frame.midY-phone.midY) <= 1, "Over the middle of it: \(again.ghost.frame), the number at \(phone)")
        // macOS spends the first click on a window that isn't in front on bringing it there.
        NSApp.activate(ignoringOtherApps: true); browser.window?.makeKeyAndOrderFront(nil)
        let inFront = await waitUntil(2) { NSApp.isActive && self.browser.window?.isKeyWindow == true }
        click(at: NSPoint(x: 20, y: again.overlay.bounds.midY), in: again.overlay)
        check(browser.qrCodeCard == nil, "A click outside the card closes it\(inFront ? "" : " (Rise's window wasn't in front)")")
        _ = await waitUntil(2) { again.overlay.superview == nil }

        // Several lines: over the middle of them all.
        guard let paragraph = try await open("long", in: tab) else { return check(false, "Several lines open one") }
        _ = await settled(paragraph)
        let lines = try await place("long", in: tab)
        check(abs(paragraph.ghost.frame.midX-lines.midX) <= 1 && abs(paragraph.ghost.frame.midY-lines.midY) <= 1, "Over the middle of several lines: \(paragraph.ghost.frame), the lines at \(lines)")
        photograph("qr-lines")
        escape(); _ = await waitUntil(2) { paragraph.overlay.superview == nil }
        // Hard in the page's corner it keeps clear of the edges.
        guard let corner = try await open("corner", in: tab) else { return check(false, "One in the corner opens one") }
        _ = await settled(corner)
        check(abs(corner.ghost.frame.maxX-(pageFrame.maxX-QRCodeCard.margin)) <= 1 && abs(corner.ghost.frame.maxY-(pageFrame.maxY-QRCodeCard.margin)) <= 1,
              "Within the page for a selection in its corner: \(corner.ghost.frame) in \(pageFrame)")
        photograph("qr-corner")
        escape(); _ = await waitUntil(2) { corner.overlay.superview == nil }
        // Where the page itself has no selection, as with one in a frame, it opens where the menu did.
        _ = try await tab.page.evaluate("getSelection().removeAllRanges()", arguments: [:], world: nil)
        let point = NSPoint(x: 430, y: 330), view = tab.page.view, shown = browser.root.convert(point, from: view)
        let framed = browser.base64EncodeItem(for: "in a frame", in: tab.page, at: point)?.submenu?.items.last
        (framed?.target as? MenuAction)?.invoke()
        guard let pointed = browser.qrCodeCard else { return check(false, "A frame's selection opens one") }
        _ = await settled(pointed)
        check(pointed.origin == nil && abs(pointed.ghost.frame.midX-shown.x) <= 1 && abs(pointed.ghost.frame.midY-shown.y) <= 1, "Over where the menu opened, with no selection to find: \(pointed.ghost.frame), the menu at \(shown)")
        escape(); _ = await waitUntil(2) { pointed.overlay.superview == nil }

        // A link's, from the link under its menu, whatever text is selected and wherever the pointer has gone.
        _ = try await select("phone", in: tab)
        let anchor = try await place("anchor", in: tab), middle = view.convert(NSPoint(x: anchor.midX, y: anchor.midY), from: browser.root)
        let linked = browser.base64EncodeItem(for: "https://example.com/linked?a=1", in: tab.page, at: middle, ofLink: true)?.submenu?.items.last
        (linked?.target as? MenuAction)?.invoke()
        guard let ofLink = browser.qrCodeCard else { return check(false, "A link's opens one") }
        _ = await settled(ofLink)
        let grewFrom = browser.peekFrame(of: ofLink.origin) ?? .zero
        check(ofLink.ghost.pageImage?.accessibilityDescription == "https://example.com/linked?a=1" && abs(grewFrom.midX-anchor.midX) <= 4 && abs(grewFrom.midY-anchor.midY) <= 4
              && abs(ofLink.ghost.frame.midX-anchor.midX) <= 4, "A link's grows out of the link: \(grewFrom), the link at \(anchor), the card at \(ofLink.ghost.frame)")
        escape(); _ = await waitUntil(2) { ofLink.overlay.superview == nil }

        // Switching tabs takes it away at once.
        guard let third = try await open("link", in: tab) else { return check(false, "It opens again") }
        _ = await waitUntil(3) { third.opened }
        let other = browser.addTab(url: url)
        check(browser.qrCodeCard == nil && third.overlay.superview == nil, "A new tab takes it away at once")
        browser.closeTab(other.id); browser.select(tab.id)
        _ = await waitUntil(2) { self.browser.pageShadow.layer?.animation(forKey: "peek.recede") == nil }
        check(abs(pageScale-1) < 0.0005, "Leaving the page at full size: \(pageScale)")

        guard shots != nil else { return }
        // Dark, settled, and its growth slowed tenfold.
        browser.chooseTheme(.dark); browser.update()
        try? await Task.sleep(for: .milliseconds(700))
        guard let dark = try await open("link", in: tab) else { return }
        _ = await settled(dark)
        try? await Task.sleep(for: .milliseconds(300))
        photograph("qr-dark")
        escape(); _ = await waitUntil(2) { dark.overlay.superview == nil }
        browser.chooseTheme(.neutral); browser.update()
        try? await Task.sleep(for: .milliseconds(700))
        if let layer = browser.root.layer { retime(layer, speed: 0.1) }
        guard let slow = try await open("phone", in: tab) else { return }
        for frame in 0..<6 {
            try? await Task.sleep(for: .milliseconds(frame == 0 ? 200 : 380))
            photograph("qr-growing-\(frame)")
        }
        if let layer = browser.root.layer { resume(layer) }
        escape(); _ = await waitUntil(3) { slow.overlay.superview == nil }
        // Closing is cleared away on the clock, slowed or not, so it's stopped part-way instead.
        for (frame, moment) in [40, 80, 130, 190].enumerated() {
            guard let closing = try await open("phone", in: tab), let layer = browser.root.layer else { return }
            _ = await settled(closing); escape()
            try? await Task.sleep(for: .milliseconds(moment)); retime(layer, speed: 0)
            photograph("qr-closing-\(frame)")
            resume(layer); _ = await waitUntil(3) { closing.overlay.superview == nil }
        }
    }
}
