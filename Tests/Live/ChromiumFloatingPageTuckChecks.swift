// Run: python3 scripts/test-chromium-live.py Tests/Live/ChromiumFloatingPageTuckChecks.swift
import AppKit
import RiseChromium
import RiseCore
@testable import Rise

@main @MainActor struct ChromiumFloatingPageTuckMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+120) { print("FAIL floating page tuck checks timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.path+"/chromium", keychain: false) else { exit(1) }
        let run = FloatingPageTuckRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

/// A page's own floating window (Document Picture-in-Picture, as Meet's call uses), flicked off the
/// screen's side by two fingers on its title bar, tucks away under Rise's blurred veil, which shows
/// a chevron under the pointer and brings it back out.
@MainActor final class FloatingPageTuckRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0
    init(folder: URL) { self.folder = folder }
    func check(_ value: Bool, _ name: String) {
        print(value ? "PASS" : "FAIL", name)
        if !value { failures += 1 }
    }
    func waitUntil(_ seconds: Double, poll: Int = 50, _ ready: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !(await ready()), Date() < deadline { try? await Task.sleep(for: .milliseconds(poll)) }
        return await ready()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        FloatingPageGestures.shared.install()
        Task { await run() }
    }
    func run() async {
        let defaults = UserDefaults(suiteName: "Rise.FloatingPageTuck.\(UUID())")!
        let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        let port = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",")[0]
        try? "<!doctype html><title>Call</title><h1>Call</h1>".write(to: folder.appendingPathComponent("call.html"), atomically: true, encoding: .utf8)
        let tab = browser.addTab(url: URL(string: "http://localhost:\(port)/call.html")!)
        _ = await waitUntil(10) { (try? await tab.page.evaluate("return location.pathname + ' ' + document.readyState", arguments: [:], in: nil, world: .page)) as? String == "/call.html complete" }
        let opened: Any?
        do { opened = try await tab.page.evaluate("""
            const w = await documentPictureInPicture.requestWindow({width: 420, height: 260});
            w.document.body.style.cssText = 'margin:0;background:linear-gradient(90deg,#e33,#33e)';
            w.document.body.innerHTML = '<h1 style="color:white;font:bold 40px system-ui">In the call</h1>';
            return true
            """, arguments: [:], in: nil, world: .page) } catch { opened = "\(error)" }
        check(opened as? Bool == true, "The page opens its floating window (\(opened ?? "nil"))")
        var found: NSWindow?
        check(await waitUntil(8) {
            found = NSApp.windows.first { $0.isVisible && FloatingPageGestures.isFloatingPage($0) }
            return found != nil
        }, "It's Chrome's floating page window")
        guard let window = found, let screen = window.screen else { finish(); return }
        try? await Task.sleep(for: .milliseconds(800))
        await checkPinchKeepsPicture(window, opener: tab, in: browser)
        await checkResize(window, page: tab.page)
        let area = FloatingVideoMotion.placementArea(visibleFrame: screen.visibleFrame, browserFrame: browser.window?.frame)
        let bar = NSPoint(x: window.frame.width/2, y: window.frame.height-10)
        let gestures = FloatingPageGestures.shared
        func move(by delta: CGVector, steps: Int, at time: Double, in target: NSWindow = window, at point: NSPoint? = nil) {
            let point = point ?? bar
            _ = gestures.route(.init(phase: .began, timestamp: time), in: target, at: point)
            for step in 1...steps {
                _ = gestures.route(.init(phase: .changed, translation: delta, timestamp: time+Double(step)/120), in: target, at: point)
            }
            _ = gestures.route(.init(phase: .ended, timestamp: time+Double(steps)/120), in: target, at: point)
        }
        let tuck = FloatingPageTuck.shared

        // Flicked off the right side.
        let distance = area.maxX-window.frame.maxX
        move(by: CGVector(dx: distance/4+20, dy: 0), steps: 4, at: 10)
        var midway = false
        let tucked = await waitUntil(3, poll: 8) {
            let progress = FloatingVideoMotion.tuckProgress(content: window.frame, visibleFrame: area)
            if progress > 0.1, progress < 0.9, tuck.veil(of: window)?.pageIsBlurred == true { midway = true }
            return tuck.edge(of: window) == .right && progress > 0.999
        }
        check(tucked, "A quick flick off the right side tucks it")
        check(midway, "It blurs on its way")
        let showing = window.frame.intersection(area).width
        check(abs(showing-FloatingVideoMotion.tuckedShowing) < 1.5, "A strip of it stays on the screen (\(showing) of \(window.frame.width))")
        guard let veil = tuck.veil(of: window) else { check(false, "It has its veil"); finish(); return }
        check(veil.frame == window.frame && !veil.ignoresMouseEvents, "The veil covers it and takes its clicks")
        check(veil.pageIsBlurred, "Its page is blurred")
        await pause("tucked", window.frame)
        veil.handle.setHovered(true)
        check(veil.handle.isHovered, "Under the pointer it grows")
        let part = window.frame.intersection(screen.frame).offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        let center = veil.handle.showingCenter
        check(abs(center.x-part.midX) <= 0.5 && abs(center.y-part.midY) <= 0.5,
              "Its click target is the middle of the part showing (\(center) in \(part))")
        await pause("hovered", window.frame)

        // Two fingers anywhere on the veil move it, and a nudge leaves it tucked.
        move(by: CGVector(dx: -2, dy: 0), steps: 6, at: 20, in: veil, at: NSPoint(x: 20, y: 40))
        _ = await waitUntil(2) { tuck.edge(of: window) == .right && FloatingVideoMotion.tuckProgress(content: window.frame, visibleFrame: area) > 0.999 }
        check(tuck.edge(of: window) == .right, "A nudge on the veil leaves it tucked")

        _ = veil.handle.accessibilityPerformPress()
        check(!veil.handle.isHovered, "A press brings it out")
        var unveiling = false
        let back = await waitUntil(3, poll: 8) {
            let progress = FloatingVideoMotion.tuckProgress(content: window.frame, visibleFrame: area)
            if progress > 0.1, progress < 0.9 { unveiling = true }
            return progress == 0 && tuck.veil(of: window) == nil
        }
        check(back && unveiling && area.contains(window.frame) && window.contentView?.layer?.filters?.isEmpty != false,
              "It comes back onto the screen, unblurring as it does")

        // Stopped on its way out, it turns round.
        move(by: CGVector(dx: (area.maxX-window.frame.maxX)/4+20, dy: 0), steps: 4, at: 30)
        try? await Task.sleep(for: .milliseconds(60))
        let partway = FloatingVideoMotion.tuckProgress(content: window.frame, visibleFrame: area)
        gestures.untuck(window)
        check(await waitUntil(3) { tuck.veil(of: window) == nil && area.contains(window.frame) } && partway < 0.95,
              "Brought back on its way out, it turns round (at \(partway))")
        try? await Task.sleep(for: .milliseconds(400))
        await checkClose(window)
        finish()
    }

    /// The X hands Rise the window's picture from the engine, page and all, as the window server's
    /// picture lacks the page without screen recording, and Rise closes it on that.
    func checkClose(_ window: NSWindow) async {
        var picture: CGImage?, announced = false
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name("RisePictureInPictureWillClose"), object: window, queue: nil) { note in
            announced = true
            picture = note.userInfo?["picture"].flatMap { CFGetTypeID($0 as CFTypeRef) == CGImage.typeID ? ($0 as! CGImage) : nil }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let frame = window.frame, scale = window.backingScaleFactor
        let cross = NSPoint(x: frame.width-12, y: frame.height-15)
        for (type, pressure) in [(NSEvent.EventType.mouseMoved, 0.0), (.leftMouseDown, 1), (.leftMouseUp, 0)] {
            if let event = NSEvent.mouseEvent(with: type, location: cross, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: Float(pressure)) {
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(type == .mouseMoved ? 300 : 30))
        }
        check(await waitUntil(2, poll: 5) { announced }, "Its X says it's closing")
        check(picture.map { abs(CGFloat($0.width)-frame.width*scale) <= 2 && abs(CGFloat($0.height)-frame.height*scale) <= 2 } == true,
              "The engine hands over the window's picture at its size (\(picture.map { "\($0.width)x\($0.height)" } ?? "none") for \(Int(frame.width*scale))x\(Int(frame.height*scale)))")
        // The page is red on the left, blue on the right, under its white heading.
        func color(_ image: CGImage, _ x: Double, _ y: Double) -> (r: Int, g: Int, b: Int)? {
            var pixel = [UInt8](repeating: 0, count: 4)
            guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let width = Double(image.width), height = Double(image.height)
            context.draw(image, in: CGRect(x: -x*width, y: -(1-y)*height, width: width, height: height))
            return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
        }
        let left = picture.flatMap { color($0, 0.05, 0.85) }, right = picture.flatMap { color($0, 0.95, 0.85) }
        check(left.map { $0.r > 150 && $0.b < 120 } == true && right.map { $0.b > 150 && $0.r < 120 } == true,
              "Its picture has the page in it (\(left.map { "\($0)" } ?? "none") left, \(right.map { "\($0)" } ?? "none") right)")
        let stand = NSApp.windows.first { $0.isVisible && $0 !== window && $0.ignoresMouseEvents && $0.frame == frame.insetBy(dx: -FloatingPageExit.margin, dy: -FloatingPageExit.margin) }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            check(stand?.contentView?.layer?.sublayers?.contains { $0.contents != nil } == true, "Rise closes it on that picture")
        }
        check(await waitUntil(2) { !window.isVisible }, "The window closes")
    }

    func checkResize(_ window: NSWindow, page: WebPage) async {
        let original = window.frame
        func width() async -> Int? {
            (try? await page.evaluate("return documentPictureInPicture.window.innerWidth", arguments: [:], in: nil, world: .page)) as? Int
        }
        let originalViewport = await width()
        let reshaped = NSRect(x: original.minX-60, y: original.minY, width: original.width+60, height: original.height)
        window.setFrame(reshaped, display: true)
        let before = window.frame
        check(before.size == reshaped.size, "A width-only resize still keeps the height")
        let resize = FloatingPageResize.shared
        check(resize.magnify(0, phase: .began, in: window) && resize.magnify(0.16, phase: .changed, in: window),
              "The floating page takes a pinch")
        _ = resize.magnify(0, phase: .ended, in: window)
        // The window takes its new frame once Chromium has drawn at that size.
        _ = await waitUntil(2, poll: 8) { window.frame.width > before.width }
        let pinched = window.frame
        check(pinched.width > before.width && pinched.height > before.height &&
              abs(pinched.width/pinched.height-before.width/before.height) < 0.01, "The pinch scales both dimensions at the freely resized aspect")
        check(await waitUntil(3) { await width().map { $0 > (originalViewport ?? .max) } == true }, "Chromium lays the page out at the enlarged viewport")

        func doubleClick(x: CGFloat, y: CGFloat) -> NSEvent? {
            NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 2, pressure: 1)
        }
        check(doubleClick(x: pinched.width-12, y: pinched.height-15).map { !resize.routeClick($0) } == true,
              "The close button keeps its own click")
        // Right to left, 4 points in: close, back to tab and sound, 28 square and 2 apart; the
        // site-info button on the left. The caption between them, up to the bar's edges, resets.
        for (x, name) in [(pinched.width-42, "back to tab button"), (pinched.width-72, "sound button"), (pinched.width-90, "sound button's left edge"), (18, "site-info button")] {
            check(!FloatingPageResize.isResetArea(NSPoint(x: x, y: pinched.height-15), in: window), "A double-click on the \(name) leaves the size alone")
        }
        check(FloatingPageResize.isResetArea(NSPoint(x: pinched.width/2, y: pinched.height-2), in: window)
              && FloatingPageResize.isResetArea(NSPoint(x: pinched.width-100, y: pinched.height-15), in: window),
              "The caption resets the size up to the bar's top edge and right beside the sound button")
        guard let click = doubleClick(x: pinched.width/2, y: pinched.height-15) else { return }
        NSApp.postEvent(click, atStart: false)
        if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: click.locationInWindow, modifierFlags: [], timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 2, pressure: 0) {
            NSApp.postEvent(up, atStart: false)
        }
        var inBetween = false
        check(await waitUntil(2, poll: 8) {
            if window.frame.width < pinched.width && window.frame.width > original.width { inBetween = true }
            return window.frame.size == original.size
        }, "A title-bar double-click restores both opening dimensions")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { check(inBetween, "The window animates through intermediate sizes") }
        check(await waitUntil(3) { await width() == originalViewport }, "The original viewport returns too")
        window.setFrameOrigin(original.origin)
    }
    /// Pinching a floating page bigger once grew the window at once, and Chromium showed the page's
    /// old picture in its corner beside black until the page caught up, which it never did while
    /// the fingers kept moving. Photographed from outside (only another process sees Chromium's
    /// drawing) while the pinch goes on, the window's right and bottom edges stay the page's colour.
    func checkPinchKeepsPicture(_ window: NSWindow, opener: BrowserTab, in browser: BrowserController) async {
        let original = window.frame, page = opener.page
        // Black behind a green page, so a gutter shows as black; the page also keeps a player's
        // pace, busy for a few milliseconds every frame.
        _ = try? await page.evaluate("""
            const d = documentPictureInPicture.window.document;
            d.documentElement.style.background = 'black';
            d.body.dataset.saved = d.body.style.cssText;
            d.body.style.cssText = 'margin:0;background:black';
            d.body.insertAdjacentHTML('beforeend', '<div id="fill" style="position:fixed;inset:0;background:rgb(40,200,90)"></div>');
            const w = documentPictureInPicture.window;
            const busy = () => { if (!d.getElementById('fill')) return; const end = performance.now()+10; while (performance.now() < end) {} w.requestAnimationFrame(busy) };
            w.requestAnimationFrame(busy);
            return true
            """, arguments: [:], in: nil, world: .page)
        // As when a site opens it on leaving its tab: the opener is in the background, and with it
        // the renderer that draws the floating page.
        let other = browser.addTab(url: URL(string: "about:blank")!)
        browser.select(other.id)
        try? await Task.sleep(for: .milliseconds(1500))
        func photograph(_ name: String) -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l\(window.windowNumber)", folder.appendingPathComponent("\(name).png").path]
            try? process.run()
            return process
        }
        func developed(_ photos: [Process]) async { _ = await waitUntil(5, poll: 20) { photos.allSatisfy { !$0.isRunning } } }
        /// The share of the bands along the right and bottom edges, clear of the bar and the
        /// rounded corners, that isn't the page's green.
        func gutter(_ name: String) -> Double? {
            guard let source = CGImageSourceCreateWithURL(folder.appendingPathComponent("\(name).png") as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            let width = image.width, height = image.height, scale = Int(window.backingScaleFactor)
            var bytes = [UInt8](repeating: 0, count: width*height*4)
            bytes.withUnsafeMutableBytes { buffer in
                CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width*4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            var total = 0, other = 0
            func sample(_ x: Int, _ y: Int) {
                let i = (y*width+x)*4
                total += 1
                if !(bytes[i+3] > 200 && bytes[i+1] > 120 && bytes[i] < 120) { other += 1 }
            }
            for y in stride(from: 60*scale, to: height-24*scale, by: 2) { for x in stride(from: width-24*scale, to: width-8*scale, by: 2) { sample(x, y) } }
            for y in stride(from: height-24*scale, to: height-8*scale, by: 2) { for x in stride(from: 24*scale, to: width-24*scale, by: 2) { sample(x, y) } }
            return total > 0 ? Double(other)/Double(total) : nil
        }
        await developed([photograph("pinch-resting")])
        let resize = FloatingPageResize.shared
        var photos: [Process] = []
        _ = resize.magnify(0, phase: .began, in: window)
        var immediate = 0
        for step in 1...60 {
            let size = window.frame.size
            _ = resize.magnify(0.01, phase: .changed, in: window)
            if window.frame.size != size { immediate += 1 }
            if step % 6 == 0 { photos.append(photograph("pinch-\(step)")) }
            try? await Task.sleep(for: .milliseconds(8))
        }
        _ = resize.magnify(0, phase: .ended, in: window)
        await developed(photos)
        check(immediate == 0, "Pinched, the window takes each size once Chromium has drawn it (\(immediate) of 60 at once)")
        check(await waitUntil(2, poll: 8) { window.frame.width > original.width*1.3 }, "A pinch grows the floating page (\(Int(original.width)) to \(Int(window.frame.width)) points wide)")
        try? await Task.sleep(for: .milliseconds(300))
        await developed([photograph("pinch-settled")])
        let percent = { (share: Double?) in share.map { String(format: "%.0f%%", $0*100) } ?? "none" }
        let resting = gutter("pinch-resting"), settled = gutter("pinch-settled")
        check((resting ?? 1) < 0.02 && (settled ?? 1) < 0.02, "The page fills its window before and after the pinch (\(percent(resting)), \(percent(settled)))")
        let during = stride(from: 6, through: 60, by: 6).map { gutter("pinch-\($0)") }
        check(!during.isEmpty && during.allSatisfy { ($0 ?? 1) < 0.02 },
              "Growing, the window never shows the old picture beside black (\(during.map(percent).joined(separator: " ")))")
        _ = try? await page.evaluate("""
            const d = documentPictureInPicture.window.document;
            d.getElementById('fill')?.remove();
            d.documentElement.style.background = '';
            d.body.style.cssText = d.body.dataset.saved;
            return true
            """, arguments: [:], in: nil, world: .page)
        browser.select(opener.id); browser.closeTab(other.id, remembering: false)
        window.setFrame(original, display: true)
        _ = await waitUntil(2, poll: 8) { window.frame == original }
    }
    /// With RISE_TUCK_PAUSE set, says where `rect` is (screen points from the top left) and waits,
    /// so the screen can be photographed from outside, which sees Chromium's drawing.
    func pause(_ name: String, _ rect: NSRect) async {
        guard ProcessInfo.processInfo.environment["RISE_TUCK_PAUSE"] != nil, let top = NSScreen.screens.first?.frame.maxY else { return }
        let r = rect.insetBy(dx: -30, dy: -30)
        print("SHOT \(name) \(Int(r.minX)),\(Int(top-r.maxY)),\(Int(r.width)),\(Int(r.height))")
        try? await Task.sleep(for: .seconds(2.5))
    }
    func finish() {
        print(failures == 0 ? "PASS floating page tuck checks" : "FAIL \(failures) floating page tuck checks")
        exit(failures == 0 ? 0 : 1)
    }
}
