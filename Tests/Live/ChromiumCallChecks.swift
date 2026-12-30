import AppKit
import RiseChromium
import RiseCore
@testable import Rise

// A call's own floating window, as Google Meet's: it opens by itself as the call's tab is left, and
// Rise's Automatic PiP is the one switch for it (scripts/test-chromium-live.py calls).
@main @MainActor struct ChromiumCallMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+110) { print("FAIL call checks timed out"); exit(1) }
        let app = RCApplication.shared, folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.path+"/chromium", keychain: false) else { print("FAIL Chromium didn't start"); exit(1) }
        let run = CallRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class CallRun: NSObject, NSApplicationDelegate {
    let folder: URL
    let origin = "https://meet.google.com:443", defaults = UserDefaults(suiteName: "Rise.Calls.\(UUID())")!
    var browser: BrowserController!, failures = 0
    init(folder: URL) { self.folder = folder }
    /// Asks for a camera, and for its window as Meet does: when the browser says its tab is left.
    static let call = """
        <!doctype html><title>Call</title><h1>Call</h1><video id=v autoplay playsinline></video><script>
        window.ready = ''; window.opened = 0;
        (async () => {
          v.muted = !location.search.includes('sound');
          try { v.srcObject = await navigator.mediaDevices.getUserMedia({video: true, audio: true}); await v.play(); } catch (error) { window.problem = String(error); }
          navigator.mediaSession.setActionHandler('enterpictureinpicture', async () => {
            const call = await documentPictureInPicture.requestWindow({width: 420, height: 260});
            call.document.body.innerHTML = '<h2>Call</h2>'; window.opened++;
          });
          window.ready = window.problem ?? 'yes';
        })();
        </script>
        """
    func check(_ value: Bool, _ name: String) { print(value ? "PASS" : "FAIL", name); if !value { failures += 1 } }
    func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    func waitUntil(_ seconds: Double, _ ready: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !(await ready()), Date() < deadline { await pause(0.05) }
        return await ready()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        FloatingPageGestures.shared.install()
        Task { await run(); print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1) }
    }
    func value(_ script: String, _ tab: BrowserTab) async -> Any? { try? await tab.page.evaluate(script, arguments: [:], in: nil, world: .page) }
    func page(_ address: String, _ html: String) {
        let pages = folder.appendingPathComponent("pages"); try? FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        try? html.write(to: pages.appendingPathComponent(address.utf8.map { String(format: "%02x", $0) }.joined()), atomically: true, encoding: .utf8)
    }
    /// The call's own floating window, Chrome's; Rise's floating video is another kind.
    var windows: [NSWindow] { NSApp.windows.filter { $0.isVisible && FloatingPageGestures.isFloatingPage($0) } }
    func question(over window: NSWindow) -> Bool { (window.childWindows ?? []).contains { $0.isVisible && $0.frame.height > 100 } }
    func join(_ query: String = "") async -> BrowserTab {
        let tab = browser.addTab(url: URL(string: "https://meet.google.com/call"+query)!); browser.select(tab.id)
        let ready = await waitUntil(15) { (await value("return window.ready", tab) as? String)?.isEmpty == false }
        let said = await value("return window.ready", tab) as? String
        check(ready && said == "yes", "The call\(query) has its camera (\(said ?? "no answer"))"); await pause(0.6)
        return tab
    }
    func menuState(_ call: BrowserTab) -> NSControl.StateValue {
        browser.select(call.id)
        let item = NSMenuItem(title: "Automatic PiP", action: #selector(BrowserController.toggleAutomaticPictureInPicture), keyEquivalent: "")
        _ = browser.validateMenuItem(item); return item.state
    }
    func run() async {
        page("https://meet.google.com/call", Self.call); page("https://other.example/", "<!doctype html><title>Other</title><h1>Other</h1>")
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        let other = browser.addTab(url: URL(string: "https://other.example/")!); browser.select(other.id); await pause(1)

        check(RCEngine.automaticPictureInPicture(forOrigin: origin) == 0, "Chrome asks for a site that's been let do nothing")
        // As the camera question's Allow does.
        browser.sitePermissions.set(.allow, for: .camera, origin: origin); browser.sitePermissions.set(.allow, for: .microphone, origin: origin)
        check(RCEngine.automaticPictureInPicture(forOrigin: origin) == 1, "Let use the camera, it needn't be asked about")
        let call = await join()
        check(menuState(call) == .on, "Automatic PiP is on")
        browser.select(other.id)
        check(await waitUntil(4) { windows.count == 1 }, "Leaving the call's tab opens its window")
        await pause(0.8)
        if let window = windows.first {
            check(!question(over: window), "With no question over it")
            let before = window.frame.origin, gestures = FloatingPageGestures.shared, bar = NSPoint(x: window.frame.width/2, y: window.frame.height-12)
            _ = gestures.route(.init(phase: .began, timestamp: 10), in: window, at: bar)
            for step in 1...20 { _ = gestures.route(.init(phase: .changed, translation: CGVector(dx: -5, dy: -4), timestamp: 10+Double(step)/60), in: window, at: bar) }
            _ = gestures.route(.init(phase: .ended, timestamp: 10.4), in: window, at: bar); await pause(1)
            check(window.frame.origin != before, "Two fingers move it")
        }
        browser.select(call.id)
        check(await waitUntil(4) { windows.isEmpty }, "Coming back closes it")

        browser.toggleAutomaticPictureInPicture()
        check(menuState(call) == .off && RCEngine.automaticPictureInPicture(forOrigin: origin) == -1, "Turned off in the menu, it's off in Chrome")
        browser.select(other.id); await pause(2)
        check(windows.isEmpty, "And leaving the call opens nothing")
        browser.select(call.id); browser.toggleAutomaticPictureInPicture()
        check(menuState(call) == .on && RCEngine.automaticPictureInPicture(forOrigin: origin) == 1, "Turned on again, it's on in Chrome")
        // Chrome hears of the tab a turn later: nobody leaves one in the same moment they came to it.
        await pause(0.5)
        browser.select(other.id)
        check(await waitUntil(4) { windows.count == 1 }, "And its window opens again")
        browser.select(call.id); _ = await waitUntil(4) { windows.isEmpty }

        // A no in Chrome's own settings, or to its question.
        RCEngine.setAutomaticPictureInPicture(-1, forOrigin: origin, unlessChosen: false)
        check(menuState(call) == .off, "A no in Chrome's settings shows in the menu")
        browser.toggleAutomaticPictureInPicture()
        check(menuState(call) == .on && RCEngine.automaticPictureInPicture(forOrigin: origin) == 1, "Which can turn it on again")
        browser.closeTab(call.id)

        // A call heard through its video, which Rise would float itself, has the one window.
        let heard = await join("?sound"); await pause(1.5)
        browser.select(other.id)
        check(await waitUntil(4) { windows.count == 1 }, "A call whose video has its sound opens its window")
        await pause(1.5)
        check(browser.pictureInPicture.panel == nil, "And Rise doesn't float its video as well")
        browser.select(heard.id); check(await waitUntil(4) { windows.isEmpty && browser.pictureInPicture.panel == nil }, "Coming back closes it")
        browser.saveWork?.cancel()
    }
}
