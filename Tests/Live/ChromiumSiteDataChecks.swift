// Run: python3 scripts/test-chromium-live.py Tests/Live/ChromiumSiteDataChecks.swift
import AppKit
import Network
import RiseChromium
@testable import Rise

@main @MainActor struct ChromiumSiteDataMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+120) { print("FAIL site data checks timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.path+"/chromium", keychain: false) else { exit(1) }
        let run = SiteDataRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

/// A server that counts what it's asked for and the cookies sent with it. Its script may be cached
/// for a day, so it's asked for again only once it's out of the cache.
final class CountingServer: @unchecked Sendable {
    let listener: NWListener
    private let lock = NSLock()
    private var requests: [(host: String, path: String, cookies: String)] = []
    init() throws { listener = try NWListener(using: .tcp, on: .any) }
    func start() async -> UInt16 {
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { [listener] in if case .ready = $0 { listener.stateUpdateHandler = nil; ready.resume(returning: listener.port!.rawValue) } }
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    let lines = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n")
                    func header(_ name: String) -> String { lines.first { $0.lowercased().hasPrefix(name+":") }.map { String($0.dropFirst(name.count+1)).trimmingCharacters(in: .whitespaces) } ?? "" }
                    let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    let host = header("host").components(separatedBy: ":")[0]
                    self?.note(host, path, header("cookie"))
                    let body = path == "/kept.js" ? "window.kept = true" : "<title>\(host)</title><script src=/kept.js></script><p>Page</p>"
                    let type = path == "/kept.js" ? "text/javascript\r\nCache-Control: max-age=86400" : "text/html\r\nCache-Control: no-store"
                    let reply = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            listener.start(queue: .global())
        }
    }
    private func note(_ host: String, _ path: String, _ cookies: String) { lock.withLock { requests.append((host, path, cookies)) } }
    func count(_ host: String, _ path: String) -> Int { lock.withLock { requests.filter { $0.host == host && $0.path == path }.count } }
    func cookies(_ host: String) -> String { lock.withLock { requests.last { $0.host == host && $0.path == "/" }?.cookies ?? "" } }
}

/// Site Settings in the site controls: clearing the cache, a site's cookies or both, then reloading,
/// with every other site's cookies left alone.
@MainActor final class SiteDataRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0
    init(folder: URL) { self.folder = folder }
    func check(_ value: Bool, _ name: String) {
        print(value ? "PASS" : "FAIL", name)
        if !value { failures += 1 }
    }
    func waitUntil(_ seconds: Double, _ ready: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !(await ready()), Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        return await ready()
    }
    func applicationDidFinishLaunching(_ notification: Notification) { Task { await run() } }
    func run() async {
        let defaults = UserDefaults(suiteName: "Rise.SiteData.\(UUID())")!
        let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.showWindow(nil)
        guard let server = try? CountingServer() else { print("FAIL no server"); exit(1) }
        let port = await server.start()
        let site = "www.rise-check.test", sibling = "mail.rise-check.test", other = "other-check.test"
        func open(_ host: String, cookie: String) async -> BrowserTab {
            let tab = browser.addTab(url: URL(string: "http://\(host):\(port)/")!)
            _ = await waitUntil(15) { tab.page.url?.host == host && !tab.page.isLoading }
            _ = try? await tab.page.evaluate("document.cookie = cookie; return true", arguments: ["cookie": cookie], in: nil, world: .page)
            return tab
        }
        func cookies(_ tab: BrowserTab) async -> String {
            (try? await tab.page.evaluate("return document.cookie", arguments: [:], in: nil, world: .page)) as? String ?? "?"
        }
        let siblingTab = await open(sibling, cookie: "own=1; max-age=86400")
        let otherTab = await open(other, cookie: "other=1; max-age=86400")
        let tab = await open(site, cookie: "whole=1; domain=rise-check.test; max-age=86400")
        _ = try? await tab.page.evaluate("document.cookie = 'deep=1; path=/some/where'; document.cookie = 'own=1'; localStorage.kept = '1'; return true", arguments: [:], in: nil, world: .page)
        check(await cookies(tab) == "whole=1; own=1", "The site has cookies: \(await cookies(tab))")
        browser.select(tab.id); browser.update()

        /// Picks one from the site controls' Site Settings and waits for the page to come back.
        func choose(_ title: String) async {
            let before = server.count(site, "/")
            guard let item = browser.makeSiteControlsMenu().item(withTitle: "Site Settings")?.submenu?.item(withTitle: title) else { check(false, "The menu has \(title)"); return }
            _ = item.target?.perform(item.action)
            check(await waitUntil(15) { server.count(site, "/") == before+1 && !tab.page.isLoading }, "\(title) reloads the page")
        }
        func says(_ words: String) async -> Bool { await waitUntil(3) { browser.selectedBar.notice?.text == words } }

        // An ordinary reload keeps the script in the cache and sends the cookies.
        var scripts = server.count(site, "/kept.js")
        tab.page.reload()
        _ = await waitUntil(10) { server.count(site, "/") == 2 && !tab.page.isLoading }
        check(server.count(site, "/kept.js") == scripts, "A reload takes the script from the cache")
        check(server.cookies(site).contains("whole=1"), "And sends the cookies: \(server.cookies(site))")

        await choose("Clear Cookies")
        check(await says("Cleared Cookies"), "The bar says so: \(browser.selectedBar.notice?.text ?? "nothing")")
        check(server.cookies(site).isEmpty, "The page is asked for with none: \(server.cookies(site))")
        let mine = await cookies(tab), siblings = await cookies(siblingTab)
        check(mine.isEmpty && siblings.isEmpty, "The whole site's are gone, its subdomains' too")
        let left = await tab.page.devTools("Network.getAllCookies", [:])?["cookies"] as? [[String: Any]] ?? []
        check(left.map { "\($0["domain"] ?? "")" } == [other], "And only its own: \(left.map { "\($0["name"] ?? "") \($0["domain"] ?? "") \($0["path"] ?? "")" })")
        check(await cookies(otherTab) == "other=1", "Another site keeps its cookies")
        check(server.count(site, "/kept.js") == scripts, "The cache is kept")
        check((try? await tab.page.evaluate("return localStorage.kept", arguments: [:], in: nil, world: .page)) as? String == "1", "So is what the site saved itself")

        _ = try? await tab.page.evaluate("document.cookie = 'again=1; max-age=86400'; return true", arguments: [:], in: nil, world: .page)
        await choose("Clear Cache")
        check(await says("Cleared Cache"), "The bar says so")
        check(server.count(site, "/kept.js") == scripts+1, "The script is fetched again")
        check(server.cookies(site) == "again=1", "The cookies are kept")
        // Out of the cache altogether, not only passed over by that reload.
        let elsewhere = server.count(other, "/kept.js")
        otherTab.page.reload()
        _ = await waitUntil(10) { server.count(other, "/") == 2 && !otherTab.page.isLoading }
        check(server.count(other, "/kept.js") == elsewhere+1, "The whole cache was cleared")

        scripts = server.count(site, "/kept.js")
        await choose("Clear Both")
        check(await says("Cleared Cache and Cookies"), "The bar says so")
        check(server.count(site, "/kept.js") == scripts+1 && server.cookies(site).isEmpty, "Both are gone")
        check(await cookies(otherTab) == "other=1", "With another site's cookies still there")
        print(failures == 0 ? "PASS site data checks" : "FAIL \(failures) site data checks")
        exit(failures == 0 ? 0 : 1)
    }
}
