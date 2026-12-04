// Run: python3 scripts/test-chromium-live.py Tests/Live/ChromiumFloatingPageSoundChecks.swift
import AppKit
import RiseChromium
import RiseCore
@testable import Rise

@main @MainActor struct ChromiumFloatingPageSoundMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+90) { print("FAIL floating page sound checks timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.path+"/chromium", keychain: false) else { exit(1) }
        let run = FloatingPageSoundRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

/// A page's own floating window (Document Picture-in-Picture, as Meet's call uses) has a sound
/// button left of its back to tab button. It mutes and unmutes the tab, which Rise's tab follows,
/// and follows Rise's tab being muted and unmuted.
@MainActor final class FloatingPageSoundRun: NSObject, NSApplicationDelegate {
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
        let defaults = UserDefaults(suiteName: "Rise.FloatingPageSound.\(UUID())")!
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
        guard let window = found, let engine = (tab.page as? ChromiumPage)?.browserView else { finish(); return }
        try? await Task.sleep(for: .milliseconds(800))

        // Right to left from the window's top right corner, 4 points in: the close button, the
        // back to tab button and the sound button, 28 points square and 2 apart, in the 36-point bar.
        let sound = NSPoint(x: window.frame.width-4-28-2-28-2-14, y: window.frame.height-18)
        func click(_ point: NSPoint) async {
            for (type, pressure) in [(NSEvent.EventType.mouseMoved, 0.0), (.leftMouseDown, 1), (.leftMouseUp, 0)] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: Float(pressure)) {
                    NSApp.postEvent(event, atStart: false)
                }
                try? await Task.sleep(for: .milliseconds(type == .mouseMoved ? 300 : 30))
            }
        }
        check(!tab.isAudioMuted && !engine.isAudioMuted, "The tab starts with its sound on")
        await click(sound)
        check(await waitUntil(2) { tab.isAudioMuted }, "The window's sound button mutes the tab, and Rise's tab follows")
        check(engine.isAudioMuted, "The engine has the tab muted")
        await click(sound)
        check(await waitUntil(2) { !tab.isAudioMuted }, "Pressed again, it unmutes the tab")
        check(!engine.isAudioMuted, "The engine has the tab's sound on")

        // Muted from Rise's tab, the button follows: its next press unmutes.
        tab.setAudioMuted(true)
        try? await Task.sleep(for: .milliseconds(300))
        check(tab.isAudioMuted && engine.isAudioMuted, "Rise's tab mutes the page")
        await click(sound)
        check(await waitUntil(2) { !tab.isAudioMuted }, "After Rise's tab muted it, the window's button unmutes it")
        tab.setAudioMuted(true)
        let picture = await closePicture(window, at: sound)

        // The bar as it shows under the pointer, muted, from the engine's own picture of the window.
        // Kept where RISE_CHECK_PICTURES says, as the run's own folder goes when it ends.
        if let picture, let png = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) {
            let kept = ProcessInfo.processInfo.environment["RISE_CHECK_PICTURES"].map { URL(fileURLWithPath: $0) } ?? folder
            try? png.write(to: kept.appendingPathComponent("floating-page-muted.png"))
            print("Picture:", kept.appendingPathComponent("floating-page-muted.png").path)
        }
        check(picture != nil, "The window's picture shows its bar")
        finish()
    }

    /// The window's picture, page and all, as the engine hands it over when its X closes it, with
    /// the pointer over `point`; the window is then closed.
    func closePicture(_ window: NSWindow, at point: NSPoint) async -> CGImage? {
        var picture: CGImage?, announced = false
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name("RisePictureInPictureWillClose"), object: window, queue: nil) { note in
            announced = true
            picture = note.userInfo?["picture"].flatMap { CFGetTypeID($0 as CFTypeRef) == CGImage.typeID ? ($0 as! CGImage) : nil }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        // The bar shows while the pointer is over the window: Chrome checks where the pointer
        // really is on each mouse move, so it goes there a moment, and back after. The slash
        // settles in its spring meanwhile.
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let was = NSEvent.mouseLocation, over = window.convertPoint(toScreen: point)
        CGWarpMouseCursorPosition(CGPoint(x: over.x, y: primary-over.y))
        defer { CGWarpMouseCursorPosition(CGPoint(x: was.x, y: primary-was.y)) }
        if let moved = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0) {
            window.contentView?.mouseMoved(with: moved)
        }
        try? await Task.sleep(for: .milliseconds(700))
        // The engine hands over its picture only as its own X closes it.
        let cross = NSPoint(x: window.frame.width-12, y: window.frame.height-15)
        for (type, pressure) in [(NSEvent.EventType.leftMouseDown, 1.0), (.leftMouseUp, 0)] {
            if let event = NSEvent.mouseEvent(with: type, location: cross, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: Float(pressure)) {
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(30))
        }
        _ = await waitUntil(2, poll: 5) { announced }
        if picture == nil { print("No picture: \(announced ? "the close came without one" : "no close announced"), window visible \(window.isVisible)") }
        return picture
    }

    func finish() {
        print(failures == 0 ? "PASS floating page sound checks" : "FAIL \(failures) floating page sound checks")
        exit(failures == 0 ? 0 : 1)
    }
}
