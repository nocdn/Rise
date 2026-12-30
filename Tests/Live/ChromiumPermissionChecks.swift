import AppKit
import RiseChromium
import RiseCore
@testable import Rise

// A site's permission request, as a card under its icon in the page bar, answered with real clicks,
// and what Chrome keeps of each answer (scripts/test-chromium-live.py permissions).
@main @MainActor struct ChromiumPermissionMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+110) { print("FAIL permission checks timed out"); exit(1) }
        let app = RCApplication.shared, folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.path+"/chromium", keychain: false) else { print("FAIL Chromium didn't start"); exit(1) }
        let run = PermissionRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class PermissionRun: NSObject, NSApplicationDelegate {
    let folder: URL, origin = "https://meet.google.com:443", defaults = UserDefaults(suiteName: "Rise.Permissions.\(UUID())")!
    var browser: BrowserController!, failures = 0
    init(folder: URL) { self.folder = folder }
    static let page = """
        <!doctype html><title>Call</title><link rel=icon href="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'><rect width='32' height='32' rx='8' fill='green'/></svg>"><h1>Call</h1><script>
        window.ask = what => { window.answer = null; navigator.mediaDevices.getUserMedia(what)
          .then(stream => { window.answer = 'yes ' + stream.getTracks().length; stream.getTracks().forEach(track => track.stop()); }, error => window.answer = error.name); };
        window.state = async name => (await navigator.permissions.query({name})).state;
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
        Task { await run(); print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1) }
    }
    func value(_ script: String, _ tab: BrowserTab) async -> String? { (try? await tab.page.evaluate(script, arguments: [:], in: nil, world: .page)) as? String }
    func serve(_ address: String, _ html: String) {
        let pages = folder.appendingPathComponent("pages"); try? FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        try? html.write(to: pages.appendingPathComponent(address.utf8.map { String(format: "%02x", $0) }.joined()), atomically: true, encoding: .utf8)
    }
    func shot(_ name: String) {
        guard let window = browser.window, let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    }
    var coordinator: PermissionCoordinator { browser.permissionCoordinator }
    var card: PermissionCard { coordinator.panel }
    /// The pointer's own events, through the window, over the page.
    func click(_ view: NSView) {
        guard let window = browser.window else { return }
        let point = view.convert(NSPoint(x: view.bounds.midX+20, y: view.bounds.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        window.postEvent(event(.leftMouseUp), atStart: false); window.sendEvent(event(.leftMouseDown))
    }
    func asked() async -> Bool { await waitUntil(6) { coordinator.isShowingPrompt && CACurrentMediaTime()-card.presentedAt > PermissionCard.deafFor } }
    func load(_ address: String, in tab: BrowserTab) async {
        tab.load(URL(string: address)!)
        _ = await waitUntil(8) { tab.page.url?.host == URL(string: address)!.host && !tab.page.isLoading }; await pause(0.4)
    }
    func run() async {
        serve("https://meet.google.com/", Self.page)
        serve("https://other.example/", "<!doctype html><title>Other</title><h1>Other</h1><iframe src='https://meet.google.com/' allow='camera; microphone; geolocation' width=300 height=200></iframe>")
        StyleSet.turn(true)
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.window?.setFrameAutosaveName(""); browser.window?.setContentSize(NSSize(width: 1000, height: 640)); browser.window?.center()
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        let tab = browser.addTab(url: URL(string: "https://meet.google.com/")!); browser.select(tab.id)
        _ = await waitUntil(10) { await value("return typeof window.ask", tab) == "function" }; await pause(1)

        _ = await value("ask({video: true, audio: true}); return ''", tab)
        check(await asked(), "The site's request opens the card")
        let icon = browser.selectedBar.permissionButton, edge = card.panel.convert(card.panel.bounds, to: nil).maxX
        check(abs(edge-icon.convert(icon.bounds, to: nil).maxX) < 0.5, "Under its icon in the bar")
        let bar = browser.selectedBar
        check(icon.frame.minX > bar.copyButton.frame.maxX && bar.copyButton.frame.minX > bar.settingsButton.frame.minX, "Which is right of the site controls and copy icons")
        bar.setHovered(true); await pause(0.4); shot("bar-hovered"); bar.setHovered(false); await pause(0.3)
        shot("call-light")
        browser.chooseTheme(.dark); await pause(0.6); shot("call-dark"); browser.chooseTheme(.neutral); await pause(0.4)

        // Its way out and back in, frame by frame, as its icon puts it away and brings it back.
        coordinator.togglePrompt(); for frame in 0..<4 { shot("out-\(frame)"); await pause(0.016) }
        _ = await waitUntil(2) { !card.isLeaving }; await pause(0.2)
        coordinator.togglePrompt(); for frame in 0..<9 { shot("in-\(frame)"); await pause(0.012) }
        _ = await asked()
        // On a right-click of Allow, whose menu a hidden window can't show.
        let thisTime = card.allowButton.makeMenu?()?.items.first; _ = thisTime?.target?.perform(thisTime?.action, with: thisTime)
        check(await waitUntil(6) { await value("return window.answer", tab) == "yes 2" }, "Allow This Time gives the site its camera and microphone")
        check(!coordinator.isShowingPrompt && browser.sitePermissions.isThisTime(.camera, origin: origin), "And Rise has it as for this time")
        tab.page.reload(); await pause(1.2)
        _ = await value("ask({video: true}); return ''", tab)
        check(await waitUntil(4) { await value("return window.answer", tab) == "yes 1" } && !coordinator.isShowingPrompt, "It isn't asked again while the site is open, reloaded or not")
        check(await value("return await state('camera')", tab) == "granted", "Chrome has it allowed meanwhile")

        // Gone to another site and back, the time's over, for Chrome as well.
        await load("https://other.example/", in: tab)
        check(await waitUntil(3) { !browser.sitePermissions.isThisTime(.camera, origin: origin) }, "Leaving the site ends it")
        await load("https://meet.google.com/", in: tab)
        check(await value("return await state('camera')", tab) == "prompt", "And Chrome has to ask again")

        _ = await value("ask({video: true}); return ''", tab)
        check(await asked(), "So the card's back"); click(card.denyButton)
        check(await waitUntil(4) { await value("return window.answer", tab) == "NotAllowedError" }, "Don't Allow refuses it")
        check(await value("return await state('camera')", tab) == "prompt", "For now only")

        _ = await waitUntil(3) { !card.isLeaving }
        _ = await value("ask({video: true}); return ''", tab)
        check(await asked(), "Asked once more"); click(card.allowButton)
        check(await waitUntil(4) { await value("return window.answer", tab) == "yes 1" }, "Allow gives it the camera")
        await load("https://other.example/", in: tab); await load("https://meet.google.com/", in: tab)
        check(await value("return await state('camera')", tab) == "granted" && browser.sitePermissions.permission(.camera, origin: origin) == .allow, "For good, gone and back")

        // Notifications, and the keys.
        coordinator.requestNotificationAuthorization = { $0(true) }
        _ = await value("window.answer = null; Notification.requestPermission().then(answer => window.answer = answer); return ''", tab)
        check(await asked(), "Notifications ask in the card too")
        shot("notifications-light")
        let binding = KeyboardShortcut("Command+Alt+Enter")!
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: binding.modifiers, timestamp: 0, windowNumber: browser.window!.windowNumber,
                                   context: nil, characters: binding.key, charactersIgnoringModifiers: binding.key, isARepeat: false, keyCode: 36)!
        check(browser.handleTabSwitchEvent(key), "Its keys answer it")
        check(await waitUntil(4) { await value("return window.answer", tab) == "granted" }, "And the site may notify")
        browser.saveWork?.cancel()
    }
}
