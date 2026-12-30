import AppKit
import RiseChromium
import RiseCore
@testable import Rise

// What else a site asks to use: several downloads, the clipboard, devices on the network and apps on
// this Mac, answered on the permission card with real clicks, with what Chrome keeps of each answer
// (scripts/test-chromium-live.py access). The sites are at addresses Chrome is told are out on the
// web, and the two servers they reach for are this Mac's own and one it's told is another device.
@main @MainActor struct ChromiumAccessMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+110) { print("FAIL access checks timed out"); exit(1) }
        let app = RCApplication.shared, folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.path+"/chromium", keychain: false) else { print("FAIL Chromium didn't start"); exit(1) }
        let run = AccessRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class AccessRun: NSObject, NSApplicationDelegate {
    let folder: URL, defaults = UserDefaults(suiteName: "Rise.Access.\(UUID())")!
    var browser: BrowserController!, failures = 0
    init(folder: URL) { self.folder = folder }
    static let page = """
        <!doctype html><title>Site</title><h1>Site</h1><script>
        window.save = (...names) => (async () => { for (const name of names) {
          const link = document.createElement('a'); link.href = '/'+name; link.download = name; document.body.append(link); link.click();
          await new Promise(done => setTimeout(done, 250));
        } })();
        window.ask = work => { window.answer = null; work().then(value => window.answer = String(value), error => window.answer = error.name); };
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
    var saved: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: browser.downloadsFolder.path)) ?? []) }
    func arrives(_ names: String...) async -> Bool { await waitUntil(4) { names.allSatisfy(saved.contains) } }
    func open(_ address: String) async -> BrowserTab {
        let tab = browser.addTab(url: URL(string: address)!); browser.select(tab.id)
        _ = await waitUntil(8) { await value("return typeof window.ask", tab) == "function" }; await pause(0.3)
        browser.window?.makeFirstResponder(pageFocusTarget(tab.page.view)); await pause(0.2)
        return tab
    }
    func answered(_ tab: BrowserTab) async -> String? {
        let start = CACurrentMediaTime()
        _ = await waitUntil(20) { await value("return window.answer", tab) != nil }
        if CACurrentMediaTime()-start > 3 { print("NOTE an answer took \(String(format: "%.1f", CACurrentMediaTime()-start)) s") }
        return await value("return window.answer", tab)
    }
    func settled() async { _ = await waitUntil(3) { !card.isLeaving && !card.isPresented }; await pause(0.1) }
    func run() async {
        let ports = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",").map(String.init), device = "http://127.0.0.1:\(ports[0])/", mac = "http://localhost:\(ports[1])/"
        for name in "abcdefghijkl" { try? "file \(name)".write(to: folder.appendingPathComponent("\(name).bin"), atomically: true, encoding: .utf8) }
        for host in ["example.com", "other.example", "media.example", "videos.example", "lamps.example"] { serve("https://\(host)/", Self.page) }
        StyleSet.turn(true)
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.downloadsFolder = folder.appendingPathComponent("Downloads"); try? FileManager.default.createDirectory(at: browser.downloadsFolder, withIntermediateDirectories: true)
        browser.window?.setFrameAutosaveName(""); browser.window?.setContentSize(NSSize(width: 1000, height: 640)); browser.window?.center()
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        let permissions = browser.sitePermissions

        // Several files from one click.
        let photos = await open("https://example.com/")
        _ = await value("save('a.bin', 'b.bin', 'c.bin'); return ''", photos)
        check(await asked() && card.question?.capabilities == [.downloads], "A second file opens the card"); await pause(0.6)
        check(saved == ["a.bin"], "With the first one saved: \(saved.sorted())"); shot("downloads")
        click(card.allowButton)
        check(await arrives("a.bin", "b.bin", "c.bin"), "Allow brings the rest")
        check(permissions.permission(.downloads, origin: "https://example.com:443") == .allow, "And stays for the site"); await settled()
        let bills = await open("https://other.example/")
        _ = await value("save('d.bin', 'e.bin', 'f.bin'); return ''", bills)
        check(await asked(), "Another site asks for itself"); click(card.denyButton); await settled(); await pause(1)
        check(saved.contains("d.bin") && saved.isDisjoint(with: ["e.bin", "f.bin"]), "Don't Allow refuses the rest")
        _ = await value("save('g.bin'); return ''", bills); await pause(1)
        check(!saved.contains("g.bin") && !coordinator.isShowingPrompt, "And what the page sends by itself after, without asking again")
        click(bills.page.view); await pause(0.4)
        _ = await value("save('h.bin'); return ''", bills)
        check(await arrives("h.bin"), "Once the page is clicked, a download comes")
        let later = await open("https://other.example/")
        _ = await value("save('i.bin'); return ''", later)
        check(await arrives("i.bin"), "And in a new tab: the site isn't blocked")
        // As every site refused before Rise asked was left: a file each time a page opens, and no more.
        ChromiumEngine.setPermission(.block, for: .downloads, origin: "https://media.example:443")
        let old = await open("https://media.example/")
        _ = await value("save('j.bin'); return ''", old); check(await arrives("j.bin"), "A site Chrome has blocked saves one file")
        click(old.page.view); await pause(0.4); _ = await value("save('k.bin'); return ''", old); await pause(1)
        check(!saved.contains("k.bin") && !coordinator.isShowingPrompt, "But not the next one clicked, and nothing says so")
        _ = ChromiumEngine.forgetBlockedDownloads(); let freed = await open("https://media.example/")
        for name in ["k", "l"] { click(freed.page.view); await pause(0.4); _ = await value("save('\(name).bin'); return ''", freed) }
        check(await arrives("k.bin", "l.bin"), "Let go of, each one clicked comes")

        // The clipboard, only looked at where macOS wouldn't ask over the screen for it.
        let writer = await open("https://videos.example/")
        _ = await value("ask(() => navigator.clipboard.readText()); return ''", writer)
        check(await asked() && card.question?.capabilities == [.clipboard], "Reading the clipboard asks"); shot("clipboard"); click(card.denyButton)
        check(await answered(writer) == "NotAllowedError", "Don't Allow refuses it"); await settled()
        check(await value("return await state('clipboard-read')", writer) == "prompt", "For now only")
        var quiet = true
        if #available(macOS 15.4, *) { quiet = NSPasteboard.general.accessBehavior == .alwaysAllow }
        if quiet {
            _ = await value("ask(async () => typeof await navigator.clipboard.readText()); return ''", writer)
            check(await asked(), "It asks again"); click(card.allowButton)
            check(await answered(writer) == "string", "Allow lets the page read it, from the click on the card"); await settled()
        } else { print("NOTE macOS would ask for the clipboard itself, so it wasn't read") }

        // This Mac's own apps, then another device.
        let tools = await open("https://lamps.example/"), origin = "https://lamps.example:443"
        let reach = { (address: String) in "ask(async () => { await fetch('\(address)a.bin', {mode: 'no-cors'}); return 'reached'; }); return ''" }
        _ = await value(reach(mac), tools)
        check(await asked() && card.question?.capabilities == [.thisMac], "Reaching an app on this Mac asks: \(card.question?.capabilities.map(\.rawValue) ?? [])"); shot("this-mac"); click(card.denyButton)
        check(await answered(tools) == "TypeError", "Don't Allow refuses it"); await settled()
        _ = await value("window.old = true; return ''", tools); tools.page.reload()
        _ = await waitUntil(6) { await value("return String(!window.old && document.readyState == 'complete')", tools) == "true" }; await pause(0.3)
        _ = await value(reach(mac), tools)
        let again = await answered(tools)
        check(again == "TypeError" && !coordinator.isShowingPrompt && permissions.permission(.thisMac, origin: origin) == .block, "It isn't asked again as the page loads")
        let item = browser.makeSiteControlsMenu().items.first { $0.title == "Apps on This Mac" }?.submenu?.items.first { $0.title == "Allow" }
        _ = item?.target?.perform(item?.action, with: item); await pause(0.3)
        _ = await value(reach(mac), tools)
        let there = await answered(tools)
        check(there == "reached", "Allowed in the site controls, it gets there: \(there ?? "no answer")")
        _ = await value(reach(device), tools)
        check(await asked() && card.question?.capabilities == [.localNetwork], "Another device is a question of its own: \(card.question?.capabilities.map(\.rawValue) ?? [])"); shot("network"); click(card.allowButton)
        check(await answered(tools) == "reached", "Allow lets the page reach it"); await settled()

        // Chrome's own list of USB devices to choose from. Not the serial one, which looks for Bluetooth's.
        let before = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        _ = await value("ask(() => navigator.usb.requestDevice({filters: []})); return ''", tools)
        let list = { NSApp.windows.first { $0.isVisible && !before.contains($0.windowNumber) && $0.frame.height > 80 } }
        check(await waitUntil(4) { list() != nil }, "A site asking for a USB device gets a list to choose from")
        browser.saveWork?.cancel()
    }
}
