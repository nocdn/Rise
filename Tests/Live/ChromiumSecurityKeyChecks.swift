import AppKit
import RiseChromium
import RiseCore
@testable import Rise

// A site asking for a security key, from Chromium's own request to Rise's card and back, answered
// with real clicks and typing (scripts/test-chromium-live.py securitykeys). The key is a virtual one,
// which DevTools makes; its PIN, 1234, is this check's (engine patch 0067).
@main @MainActor struct ChromiumSecurityKeyMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+170) { print("FAIL security key checks timed out"); exit(1) }
        let app = RCApplication.shared, folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.path+"/chromium", keychain: false) else { print("FAIL Chromium didn't start"); exit(1) }
        let run = SecurityKeyRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

/// The page's DevTools, over its own socket.
@MainActor final class PageDevTools {
    private let socket: URLSessionWebSocketTask, session: URLSession
    private var next = 0
    init?(port: String, showing address: String) async {
        session = URLSession(configuration: .ephemeral)
        guard let (data, _) = try? await session.data(from: URL(string: "http://127.0.0.1:\(port)/json/list")!),
              let pages = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let found = pages.first(where: { $0["url"] as? String == address })?["webSocketDebuggerUrl"] as? String, let url = URL(string: found) else { return nil }
        socket = session.webSocketTask(with: url); socket.resume()
    }
    @discardableResult func send(_ method: String, _ parameters: [String: Any] = [:]) async throws -> [String: Any] {
        next += 1; let id = next
        let body = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": parameters])
        try await socket.send(.string(String(decoding: body, as: UTF8.self)))
        while true {
            guard case .string(let text) = try await socket.receive(), let answer = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], answer["id"] as? Int == id else { continue }
            if let error = answer["error"] { throw NSError(domain: "DevTools", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(method): \(error)"]) }
            return answer["result"] as? [String: Any] ?? [:]
        }
    }
}

@MainActor final class SecurityKeyRun: NSObject, NSApplicationDelegate {
    let folder: URL, defaults = UserDefaults(suiteName: "Rise.SecurityKeys.\(UUID())")!
    var browser: BrowserController!, failures = 0
    init(folder: URL) { self.folder = folder }
    static let page = """
        <!doctype html><meta charset=utf-8><title>Keys</title><h1>Keys</h1><input id=typing><script>
        const bytes = length => crypto.getRandomValues(new Uint8Array(length));
        const settle = work => { window.answer = null; work.then(it => window.answer = 'yes ' + (it.response.userHandle ? new TextDecoder().decode(it.response.userHandle) : it.authenticatorAttachment), error => window.answer = error.name); };
        window.save = (name, more = {}) => settle(navigator.credentials.create({publicKey: {challenge: bytes(32), rp: {id: 'localhost', name: 'Keys'},
          user: {id: new TextEncoder().encode(name), name, displayName: name}, pubKeyCredParams: [{type: 'public-key', alg: -7}],
          authenticatorSelection: {authenticatorAttachment: 'cross-platform', userVerification: 'required', residentKey: 'required', ...more}, timeout: 60000}}));
        window.signIn = () => settle(navigator.credentials.get({publicKey: {challenge: bytes(32), rpId: 'localhost', userVerification: 'required', timeout: 60000}}));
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
        Task {
            do { try await run() } catch { check(false, String(describing: error)) }
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
        }
    }
    func value(_ script: String, _ tab: BrowserTab) async -> String? { (try? await tab.page.evaluate(script, arguments: [:], in: nil, world: .page)) as? String }
    func shot(_ name: String) {
        guard let window = browser.window, let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(max(0, window.windowNumber)), [.boundsIgnoreFraming, .bestResolution]) else {
            // Now and then the hidden window isn't drawn, and clicks on it are lost: a rerun gets past it.
            print("NOTE no picture of the window:", browser.window.map { "number \($0.windowNumber), visible \($0.isVisible), level \($0.level.rawValue), on this space \($0.isOnActiveSpace), app active \(NSApp.isActive), hidden \(NSApp.isHidden)" } ?? "there's none"); return
        }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    }
    func click(_ view: NSView) {
        guard let window = browser.window else { return }
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
        }
        window.postEvent(event(.leftMouseUp), atStart: false); window.sendEvent(event(.leftMouseDown))
    }
    func key(_ characters: String, _ code: UInt16) {
        guard let window = browser.window else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
        }
    }
    func type(_ text: String) { for character in text { key(String(character), [18, 19, 20, 21, 23, 22, 26, 28, 25, 29][(Int(String(character))!+9)%10]) } }
    func answer(_ expected: String, _ tab: BrowserTab) async -> Bool { await waitUntil(8) { await value("return window.answer", tab) == expected } }
    func run() async throws {
        try Self.page.write(to: folder.appendingPathComponent("keys.html"), atomically: true, encoding: .utf8)
        let ports = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",").map(String.init), address = "http://localhost:\(ports[0])/keys.html"
        StyleSet.turn(true)
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.window?.setFrameAutosaveName(""); browser.window?.setContentSize(NSSize(width: 1000, height: 700)); browser.window?.center()
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        let tab = browser.addTab(url: URL(string: address)!); browser.select(tab.id)
        _ = await waitUntil(10) { await value("return typeof window.save", tab) == "function" }; await pause(0.6)
        let passkeys = browser.passkeys, view = tab.page.view
        var card: PasskeyCard? { passkeys.request(in: view)?.card }
        func at(_ kind: PasskeyStep.Kind, _ also: (PasskeyStep) -> Bool = { _ in true }) async -> Bool {
            let there = await waitUntil(8) { card?.isPresented == true && card?.step?.kind == kind && card?.step.map(also) == true }
            // Past the moment a press on a new step is ignored.
            await pause(PageBarCard.deafFor+0.1); return there
        }
        guard let tools = await PageDevTools(port: ProcessInfo.processInfo.environment["RISE_DEVTOOLS_PORT"]!, showing: address) else { check(false, "The page's DevTools answer"); return }
        try await tools.send("WebAuthn.enable", ["enableUI": true])
        func addKey(touches: Bool) async throws -> String {
            try await tools.send("WebAuthn.addVirtualAuthenticator", ["options": ["protocol": "ctap2", "transport": "usb", "hasResidentKey": true, "hasUserVerification": false, "automaticPresenceSimulation": touches]])["authenticatorId"] as? String ?? ""
        }

        // Nobody touches the key: the card waits, and can be cancelled.
        let idle = try await addKey(touches: false)
        _ = await value("save('sam'); return ''", tab)
        // Chromium goes straight to the PIN of a key that's plugged in already, if it's quick to answer.
        func asked() async -> Bool { let there = await waitUntil(8) { card?.isPresented == true && [.touchKey, .enterPIN].contains(card?.step?.kind) }; await pause(PageBarCard.deafFor+0.6); return there }
        check(await asked(), "The site's request opens Rise's card, asking for the key")
        check(card?.step?.site == "localhost" && card?.step?.saves == true, "For the site, saving a passkey")
        check(!NSApp.windows.contains { $0.isVisible && $0.className.hasPrefix("NativeWidgetMac") }, "And Chrome's own dialog doesn't")
        let bar = browser.selectedBar
        check(bar.requestedPermission?.icon == PasskeyCard.icon && abs((card?.panel.convert(card!.panel.bounds, to: nil).maxX ?? 0)-bar.permissionButton.convert(bar.permissionButton.bounds, to: nil).maxX) < 0.5, "Under its icon in the page bar")
        check(card?.hasFocus == true, "With the keyboard, for Escape and Return")
        shot("touch")
        // Another tab, and back.
        let other = browser.addTab(url: URL(string: "about:blank")!); browser.select(other.id); await pause(0.4)
        check(card?.isPresented == false && bar.requestedPermission == nil, "Its card and icon go with its tab"); shot("other-tab")
        browser.select(tab.id)
        check(await waitUntil(3) { card?.isPresented == true && browser.selectedBar.requestedPermission?.icon == PasskeyCard.icon }, "And are back with it, the request still going"); shot("back"); await pause(0.4)
        // Its icon puts it away and brings it back.
        click(browser.selectedBar.permissionButton); check(await waitUntil(2) { card?.isPresented == false && card?.isLeaving == false }, "Its icon puts it away")
        click(browser.selectedBar.permissionButton); check(await waitUntil(2) { card?.isPresented == true }, "And brings it back"); await pause(0.5)
        if let button = card?.stepView?.cancelButton { click(button) }
        check(await answer("NotAllowedError", tab), "Cancel tells the site no")
        check(await waitUntil(3) { passkeys.requests.isEmpty && browser.selectedBar.requestedPermission == nil }, "And the card and its icon are gone")
        check(browser.window?.firstResponder === view || (browser.window?.firstResponder as? NSView)?.isDescendant(of: view) == true, "The page has the keyboard again")
        _ = await value("save('sam'); return ''", tab); _ = await asked(); key("\u{1b}", 53)
        check(await answer("NotAllowedError", tab), "Escape cancels too")
        try await tools.send("WebAuthn.removeVirtualAuthenticator", ["authenticatorId": idle])

        // A key that's touched, with a PIN: a wrong one, then its own.
        _ = try await addKey(touches: true)
        _ = await value("save('sam'); return ''", tab)
        check(await at(.enterPIN), "A key with a PIN asks for it")
        check(card?.stepView?.fields.first?.input.currentEditor() != nil, "Ready to type"); type("999"); await pause(0.2)
        shot("pin"); type("9"); key("\r", 36)
        check(await at(.enterPIN) { $0.error?.isEmpty == false }, "A wrong one is said to be: \(card?.step?.error ?? "nothing")"); shot("pin-wrong")
        type("1234"); await pause(0.1); if let button = card?.stepView?.acceptButton { click(button) }
        check(await answer("yes cross-platform", tab), "The right one saves the passkey: \(await value("return String(window.answer)", tab) ?? "")")
        check(await waitUntil(3) { passkeys.requests.isEmpty }, "And the card goes")

        // Two accounts on the key, for one site.
        _ = await value("save('alex'); return ''", tab); _ = await at(.enterPIN); type("1234"); key("\r", 36); _ = await answer("yes cross-platform", tab)
        _ = await waitUntil(3) { passkeys.requests.isEmpty }
        _ = await value("signIn(); return ''", tab)
        // Any way there is, first, if this Mac has more than keys.
        if await waitUntil(6, { [.choose, .scanCode].contains(card?.step?.kind) }) { print("NOTE first", card?.step?.kind as Any, card?.step?.options.map(\.name) ?? []); shot("ways"); await pause(0.5) }
        if card?.step?.kind == .choose, let row = card?.stepView?.rows.first(where: { $0.option.kind == .securityKey }) { click(row) }
        check(await at(.enterPIN), "Signing in asks for the PIN"); type("1234"); key("\r", 36)
        check(await at(.chooseAccount) { $0.options.count == 2 }, "Then which account: \(card?.step?.options.map(\.name) ?? [])"); shot("accounts")
        if let row = card?.stepView?.rows.first(where: { $0.option.name == "alex" }) { click(row) }
        check(await answer("yes alex", tab), "The one chosen signs in: \(await value("return String(window.answer)", tab) ?? "")")
        check(await waitUntil(3) { passkeys.requests.isEmpty && browser.selectedBar.requestedPermission == nil }, "And the card goes")

        // The page going takes its request with it.
        _ = await value("signIn(); return ''", tab); _ = await waitUntil(6) { card?.isPresented == true }
        tab.page.reload()
        check(await waitUntil(5) { passkeys.requests.isEmpty }, "Reloading the page ends its request")

        // Where a password manager's extension is in the way (its stand-in is in the script), and the
        // site is told to use a security key first.
        let managed = address.replacingOccurrences(of: "keys.html", with: "managed.html")
        try Self.page.write(to: folder.appendingPathComponent("managed.html"), atomically: true, encoding: .utf8)
        func loaded(_ tab: BrowserTab) async -> Bool { await waitUntil(10) { await value("return document.readyState === 'complete' && typeof window.save + typeof window.taken", tab) == "functionobject" } }
        func taken(_ tab: BrowserTab) async -> String? { await value("return window.taken.join()", tab) }
        func keyFirst() -> NSMenuItem? { browser.makeSiteControlsMenu().item(withTitle: "Site Settings")?.submenu?.item(withTitle: "Use Security Key First") }
        func choose() async { _ = await value("window.old = 1; return ''", tab); if let item = keyFirst() { NSApp.sendAction(item.action!, to: item.target, from: item) }
            _ = await waitUntil(8) { await value("return String(window.old)", tab) == "undefined" }; _ = await loaded(tab); await pause(0.3) }
        tab.load(URL(string: managed)!)
        check(await loaded(tab), "A page a password manager's extension watches")
        _ = await value("signIn(); return ''", tab); await pause(1.5)
        check(await taken(tab) == "get" && passkeys.requests.isEmpty, "The extension takes its request, and Rise hears nothing")
        check(keyFirst()?.state == .off, "Use Security Key First is off, in the site controls"); await choose()
        check(keyFirst()?.state == .on, "Chosen, it's on, and the page reloads"); shot("key-first")
        _ = await value("signIn(); return ''", tab)
        check(await asked(), "The same request now opens Rise's card, at the key: \(card?.step?.kind as Any)"); shot("key-first-card")
        check(await taken(tab) == "", "And the extension has nothing")
        if card?.step?.kind == .enterPIN { type("1234"); key("\r", 36) }
        check(await at(.chooseAccount), "It goes on as before"); if let row = card?.stepView?.rows.first(where: { $0.option.name == "sam" }) { click(row) }
        check(await answer("yes sam", tab), "To signing in")
        _ = await waitUntil(3) { passkeys.requests.isEmpty }
        _ = await value("const frame = document.createElement('iframe'); frame.src = 'managed.html?frame'; frame.onload = () => { frame.contentWindow.signIn(); }; document.body.append(frame); return ''", tab)
        check(await asked(), "So does one from a frame in the page"); key("\u{1b}", 53)
        _ = await waitUntil(5) { passkeys.requests.isEmpty }
        check(await value("return String(frames[0].taken.length)", tab) == "0", "Which the extension didn't have either")
        let count = browser.tabs.count
        _ = await value("window.open('managed.html?window'); return ''", tab)
        _ = await waitUntil(5) { browser.tabs.count == count+1 }
        if let window = browser.tabs.first(where: { $0.url?.query == "window" }) ?? browser.selectedTab, window !== tab {
            _ = await loaded(window); _ = await value("signIn(); return ''", window)
            check(await waitUntil(8) { passkeys.request(in: window.page.view)?.card.isPresented == true }, "And one from a window it opens")
            check(await taken(window) == "", "Before the extension there too")
            browser.closeTab(window.id); browser.select(tab.id); await pause(0.4)
        } else { check(false, "The page opens a window") }
        await choose()
        _ = await value("signIn(); return ''", tab); await pause(1.5)
        check(keyFirst()?.state == .off && passkeys.requests.isEmpty, "Off again, the card stays away")
        check(await taken(tab) == "get", "And the extension has its requests back")
        browser.saveWork?.cancel()
    }
}
