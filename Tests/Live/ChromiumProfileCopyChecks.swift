import AppKit
import RiseChromium
@testable import Rise

/// The probe's half of `scripts/test-chromium-live.py profile`: it opens a copy of the everyday
/// profile (made in RISE_PEEK_OUT/profile by the script, which deletes it afterwards) with this
/// build's engine, as Rise opens it, with its key from Rise's Keychain item, and offline: every
/// site's address is the script's local server, which notes only the names of the cookies it's
/// sent. It visits a few of the profile's sites there and counts what each still has (cookies the
/// page can read, local storage, IndexedDB databases), finds the profile's Web Store extensions
/// still installed, then quits as Rise quits, so Chromium writes down whatever it changed. The
/// script compares all of it with the copy as it was. A new engine that can't read what an older
/// one kept drops it, as Chromium 158 dropped the cookies and extensions of profiles outside its
/// default folder; this finds that on the real profile, before the real one is opened.
@main @MainActor struct ChromiumProfileCopyMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+300) { print("FAIL the check stopped answering"); exit(1) }
        let app = RCApplication.shared
        let folder = ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!
        // The key in Rise's own Keychain item, as Rise opens the everyday profile
        // (ChromiumEngine.start), only read: the check never writes to the Keychain.
        if case .found = ChromiumKeychainKey.LoginKeychain().password(ChromiumKeychainKey.rise) {
            RCEngine.setKeychainService(ChromiumKeychainKey.rise.service, account: ChromiumKeychainKey.rise.account)
            print("Key: Rise's Keychain item")
        } else {
            print("Key: Chromium's Keychain item")
        }
        guard RCEngine.start(withCachePath: folder + "/profile", keychain: true) else { print("FAIL Chromium didn't start"); exit(1) }
        let run = ChromiumProfileCopyChecks(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class ChromiumProfileCopyChecks: NSObject, NSApplicationDelegate {
    let folder: URL
    var browser: BrowserController!
    var failures = 0
    let suite = "RiseProfileCopyCheck-\(UUID().uuidString)"
    let environment = ProcessInfo.processInfo.environment
    init(folder: String) { self.folder = URL(fileURLWithPath: folder) }

    func check(_ condition: Bool, _ message: String) {
        print(condition ? "PASS" : "FAIL", message); if !condition { failures += 1 }
    }
    func waitUntil(_ timeout: TimeInterval, _ condition: () async -> Bool) async -> Bool {
        let start = Date()
        while !(await condition()) {
            if Date().timeIntervalSince(start) > timeout { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }
    func value(_ script: String, in page: WebPage) async -> Any? {
        try? await page.evaluate(script, arguments: [:], in: nil, world: .page)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            var results: [String: Any] = [:]
            await checks(&results)
            results["failures"] = failures
            try? JSONSerialization.data(withJSONObject: results, options: [.sortedKeys, .prettyPrinted])
                .write(to: folder.appendingPathComponent("profile-probe.json"))
            UserDefaults.standard.removePersistentDomain(forName: suite)
            print(failures == 0 ? "PROBE PASSED" : "PROBE: \(failures) FAILED")
            // Quit as Rise does, so Chromium writes down what it changed, for the script to compare.
            try? await Task.sleep(for: .seconds(2))
            NSApp.terminate(nil)
        }
    }

    func checks(_ results: inout [String: Any]) async {
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false,
                                    preferences: UserDefaults(suiteName: suite)!)
        browser.window?.setContentSize(NSSize(width: 1200, height: 780)); browser.window?.center(); browser.showWindow(nil)

        // The profile's Web Store extensions, still installed.
        let extensions = (environment["RISE_PROFILE_EXTENSIONS"] ?? "").split(separator: ",").map(String.init)
        var installed: [String: Bool] = [:]
        for (index, id) in extensions.enumerated() {
            installed[id] = await waitUntil(30) { self.browser.isExtensionInstalled(id) }
            check(installed[id]!, "Web Store extension \(index+1) of \(extensions.count) (\(id)) is still installed")
        }

        // Each site, at the local server: what it can still read of what the profile kept for it.
        let hosts = (environment["RISE_PROFILE_HOSTS"] ?? "").split(separator: ",").map(String.init)
        var sites: [[String: Any]] = []
        for (index, host) in hosts.enumerated() {
            let url = URL(string: "https://\(host)/")!
            let tab = browser.addTab(url: url)
            browser.select(tab.id)
            let loaded = await waitUntil(20) { tab.page.url?.host == host && !tab.page.isLoading && tab.page.title == "Rise profile check" }
            check(loaded, "Site \(index+1) of \(hosts.count) loads from the check's server")
            let cookies = await value("return document.cookie.split('; ').filter(Boolean).map(c => c.split('=')[0])", in: tab.page) as? [String] ?? []
            let storage = await value("return localStorage.length", in: tab.page) as? Int ?? -1
            let databases = await value("return indexedDB.databases().then(all => all.length)", in: tab.page) as? Int ?? -1
            sites.append(["host": host, "loaded": loaded, "scriptCookies": cookies.sorted(), "localStorage": storage, "indexedDB": databases])
            print("Site \(index+1): \(cookies.count) cookies its page can read, \(storage) local storage items, \(databases) IndexedDB databases")
        }
        results["sites"] = sites

        // Still there after Chromium has had time to tidy up what it thinks is gone.
        try? await Task.sleep(for: .seconds(35))
        for (index, id) in extensions.enumerated() where installed[id] == true {
            check(browser.isExtensionInstalled(id), "Web Store extension \(index+1) is still installed half a minute on")
        }
        results["extensions"] = installed
    }
}
