// Rise's own pages and rows in rise://settings, and Chrome's pages Rise's patches change, in a real
// Rise window: what an engine update can break as Chrome's settings move underneath the patches.
// Run: python3 scripts/test-chromium-live.py Tests/Live/ChromiumSettingsPagesChecks.swift
// It writes settings-structure.json (menu, sections, row counts) to RISE_PEEK_OUT, to compare engines.
import AppKit
@testable import Rise
import RiseChromium

@main @MainActor struct SettingsPagesMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+240) { print("FAIL settings pages timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!
        guard RCEngine.start(withCachePath: folder+"/chromium", keychain: false) else { exit(1) }
        let run = SettingsPagesRun(folder: URL(fileURLWithPath: folder))
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class SettingsPagesRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0
    var tab: BrowserTab!
    var menus: AppDelegate!
    var structure: [String: Any] = [:]
    init(folder: URL) { self.folder = folder }
    func check(_ value: Bool, _ name: String) { print(value ? "PASS" : "FAIL", name); if !value { failures += 1 } }
    let deep = """
    function find(root, selector) {
      return root.querySelector(selector) || [...root.querySelectorAll('*')]
        .map(node => node.shadowRoot && find(node.shadowRoot, selector)).find(Boolean);
    }
    function findAll(root, selector, found = []) {
      found.push(...root.querySelectorAll(selector));
      for (const node of root.querySelectorAll('*')) if (node.shadowRoot) findAll(node.shadowRoot, selector, found);
      return found;
    }
    const shown = node => !!node && node.checkVisibility();
    window.__errors = window.__errors || [];
    if (!window.__watching) {
      window.__watching = true;
      addEventListener('error', event => __errors.push(String(event.error?.stack || event.message)));
      addEventListener('unhandledrejection', event => __errors.push(String(event.reason?.stack || event.reason)));
    }
    const main = find(document, 'settings-main');
    const rows = section => {
      const element = findAll(document, 'rise-settings-rows').find(node => node.getAttribute('section') === section && shown(node));
      return element ? element.shadowRoot.querySelectorAll('.cr-row').length : -1;
    };
    """
    func js(_ source: String) async -> Any? {
        do { return try await tab.page.evaluate(deep+source, arguments: [:], in: nil, world: .page) }
        catch { print("JavaScript:", source.prefix(100), error.localizedDescription); return nil }
    }
    func waitUntil(_ seconds: Double, _ ready: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if await ready() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        } while Date() < deadline
        return false
    }
    /// Opens a settings address in the tab and waits for Settings to come up on it, in the new
    /// document rather than the one it's leaving.
    func open(_ path: String) async -> Bool {
        _ = await js("window.__leaving = true; return true")
        tab.load(URL(string: "rise://settings"+path)!)
        // The top level settles on its first section's address.
        let loaded = await waitUntil(20) {
            await self.js("return !window.__leaving && !!main && \(path.isEmpty ? "true" : "location.pathname === \(String(reflecting: path))")") as? Bool == true
        }
        try? await Task.sleep(for: .milliseconds(600))
        return loaded
    }
    /// The rows Rise's script gives a section, once they've arrived (-1 when the section isn't showing).
    func rows(_ section: String) async -> Int {
        _ = await waitUntil(8) { (await self.js("return rows('\(section)')") as? Int ?? -1) > 0 }
        return await js("return rows('\(section)')") as? Int ?? -1
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            let suite = "rise-settings-pages-\(UUID())"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: UserDefaults(suiteName: suite)!)
            browser.showWindow(nil)
            // Wide enough that Settings keeps its menu beside the page, not in a drawer.
            browser.window?.setFrame(NSRect(x: 40, y: 40, width: 1400, height: 900), display: true)
            browser.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            // Keyboard shortcuts lists the menu's actions.
            menus = AppDelegate(); menus.browser = browser; menus.buildMenu()
            tab = browser.addTab(url: URL(string: "rise://settings")!)
            check(await waitUntil(20) { await self.js("return !!main && !!find(document, 'settings-menu')") as? Bool == true }, "Settings loads")
            try? await Task.sleep(for: .seconds(1))
            await menu()
            await risePages()
            await chromePages()
            await clearingBrowsingData()
            await searchEngine()
            let errors = await js("return __errors") as? [String] ?? []
            check(errors.isEmpty, "No errors in the page: \(errors.map { $0.prefix(160) })")
            if let data = try? JSONSerialization.data(withJSONObject: structure, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: folder.appendingPathComponent("settings-structure.json"))
                print("STRUCTURE", String(data: data, encoding: .utf8)!)
            }
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
        }
    }

    /// Settings' menu: Rise's sections after Appearance, one Search, About Rise with Rise's mark.
    func menu() async {
        let items = await js("""
        const menu = find(document, 'settings-menu');
        return [...menu.shadowRoot.querySelectorAll('a[role=menuitem]')].filter(shown)
          .map(item => item.id + '=' + item.textContent.trim().replace(/\\s+/g, ' ')).join('|')
        """) as? String ?? ""
        let entries = items.split(separator: "|").map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
        let ids = entries.map { $0.first ?? "" }
        let titles = Dictionary(entries.map { ($0.first ?? "", $0.count > 1 ? $0[1] : "") }, uniquingKeysWith: { first, _ in first })
        structure["menu"] = entries.map { $0.joined(separator: "=") }
        print("Menu:", items)
        let order = ["appearance", "riseTabs", "riseShortcuts", "riseAi"].map { ids.firstIndex(of: $0) ?? -1 }
        check(!order.contains(-1) && order == order.sorted(), "Tabs, Keyboard shortcuts and AI follow Appearance in the menu: \(ids)")
        check(titles["riseTabs"] == "Tabs" && titles["riseShortcuts"] == "Keyboard shortcuts" && titles["riseAi"] == "AI", "and are named Tabs, Keyboard shortcuts and AI: \(titles)")
        check(ids.filter { $0 == "search" }.count == 1 && titles["search"] == "Search", "One Search item, named Search (Site search is part of it): \(titles["search"] ?? "none")")
        check(!entries.contains { ($0.last ?? "").localizedCaseInsensitiveContains("site search") }, "No separate Site search item")
        check(!ids.contains("people"), "No You and Google")
        check(["privacy", "search", "defaultBrowser", "languages", "system", "reset"].allSatisfy(ids.contains), "Chrome's own sections are still there")
        check(!items.contains("Chromium") && !items.contains("Google Chrome"), "The menu names Rise, not Chromium")
        check(titles["about-menu"]?.contains("Rise") == true, "About Rise: \(titles["about-menu"] ?? "none")")
        check(await js("return find(document, 'settings-menu').shadowRoot.querySelector('#about-menu cr-icon')?.icon") as? String == "settings:rise-product", "About Rise has Rise's mark")
        let banner = await js("return find(document, 'rise-default-browser-banner') ? (shown(find(document, 'rise-default-browser-banner').shadowRoot.querySelector('#card')) ? 'shown' : 'hidden') : 'missing'") as? String
        structure["defaultBrowserBanner"] = banner ?? "nil"
        check(banner == "shown" || banner == "hidden", "Rise's default browser banner is in Settings: \(banner ?? "nil")")
    }

    /// Rise's own sections, their rows from Rise, and a row's change going through Rise and back.
    func risePages() async {
        var counts: [String: Int] = [:]
        for (path, view, section, title) in [("/tabs", "riseTabs", "tabs", "Tabs"), ("/assistant", "riseAi", "ai", "AI")] {
            check(await open(path), "rise://settings\(path) opens")
            check(await js("return shown(main.shadowRoot.querySelector('#\(view)'))") as? Bool == true, "\(title) shows its own section")
            check(await js("return findAll(document, 'settings-section').some(node => shown(node) && node.getAttribute('page-title') === '\(title)')") as? Bool == true, "titled \(title)")
            let count = await rows(section); counts[section] = count
            check(count > 0, "with Rise's rows: \(count)")
        }
        check(await open("/keyboardShortcuts"), "rise://settings/keyboardShortcuts opens")
        let commands = await waitUntil(10) { (await self.js("return find(document, 'settings-rise-keyboard-shortcuts')?.shadowRoot?.querySelectorAll('.command-row[data-command]').length || 0") as? Int ?? 0) > 65 }
        check(commands, "Keyboard shortcuts lists Rise's actions")
        for (path, section) in [("/appearance", "appearance"), ("/privacy", "privacy"), ("/system", "system")] {
            check(await open(path), "rise://settings\(path) opens")
            let count = await rows(section); counts[section] = count
            check(count > 0, "Rise's rows in \(path): \(count)")
        }
        structure["rows"] = counts

        // A toggle in Appearance goes to Rise and comes back after a reload.
        check(await open("/appearance"), "Back to Appearance")
        _ = await rows("appearance")
        let toggle = """
        const rowsElement = findAll(document, 'rise-settings-rows').find(node => node.getAttribute('section') === 'appearance');
        const toggle = rowsElement.shadowRoot.querySelector('cr-toggle[data-key=hideAddressWWW]');
        """
        guard let before = await js(toggle+"return toggle ? toggle.checked : null") as? Bool else {
            check(false, "Appearance has the Hide www row"); return
        }
        _ = await js(toggle+"toggle.click(); return true")
        try? await Task.sleep(for: .milliseconds(500))
        check(await open("/appearance"), "Appearance reopens")
        _ = await rows("appearance")
        check(await js(toggle+"return toggle ? toggle.checked : null") as? Bool == !before, "A Rise row's change is kept by Rise and shows after a reload")
        _ = await js(toggle+"toggle.click(); return true")
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// Chrome's pages that Rise's patches touch still come up whole.
    func chromePages() async {
        check(await open(""), "rise://settings opens at the top")
        let views = await js("return [...main.shadowRoot.querySelectorAll('#switcher [slot=view]')].filter(shown).map(view => view.id).join(',')") as? String ?? ""
        structure["topLevel"] = views
        check(!views.isEmpty, "The top level shows sections, with no You and Google to fall back on: \(views)")

        check(await open("/appearance"), "rise://settings/appearance opens")
        check(await js("return shown(find(document, 'settings-appearance-page'))") as? Bool == true, "Chrome's Appearance page shows with Rise's rows")

        check(await open("/search"), "rise://settings/search opens")
        check(await waitUntil(8) { await self.js("return shown(find(document, 'settings-search-page')) && shown(find(document, 'settings-rise-site-search-page'))") as? Bool == true },
              "Search shows Chrome's search engine and Rise's site search together")
        check(await js("return shown(find(document, 'settings-rise-site-search-page').shadowRoot.querySelector('#add'))") as? Bool == true, "Site search can add a site")
        let engine = await js("return find(document, 'settings-search-page').shadowRoot.querySelector('settings-search-engine-icon')?.parentElement?.textContent.trim().replace(/\\s+/g, ' ') || ''") as? String ?? ""
        structure["defaultEngine"] = engine
        check(!engine.isEmpty, "Search names the default search engine: \(engine)")

        check(await open("/help"), "rise://settings/help opens")
        let about = await js("return find(document, 'settings-about-page')?.shadowRoot?.textContent.replace(/\\s+/g, ' ') || ''") as? String ?? ""
        check(about.contains("Rise") && !about.contains("Google Chrome"), "About names Rise")
    }

    /// Clearing browsing data tells Chrome's window, which Rise doesn't have (patch 0051): cancelling
    /// the dialog and clearing history both used to crash Rise.
    func clearingBrowsingData() async {
        let dialog = "const dialog = find(document, 'settings-clear-browsing-data-dialog');"
        check(await open("/clearBrowserData"), "rise://settings/clearBrowserData opens")
        check(await waitUntil(10) { await self.js(dialog+"return !!dialog && !!dialog.shadowRoot.querySelector('#deleteBrowsingDataDialog')?.open") as? Bool == true }, "The dialog opens")
        _ = await js(dialog+"dialog.shadowRoot.querySelector('#cancelButton').click(); return true")
        check(await waitUntil(10) { await self.js(dialog+"return !dialog?.shadowRoot?.querySelector('#deleteBrowsingDataDialog')?.open") as? Bool == true }, "Cancel closes it, and Rise is still running")
        check(await open("/clearBrowserData"), "It opens again")
        check(await waitUntil(10) { await self.js(dialog+"return !!dialog?.shadowRoot?.querySelector('#deleteBrowsingDataDialog')?.open && !dialog.shadowRoot.querySelector('#deleteButton').disabled") as? Bool == true }, "Delete data is ready")
        let types = await js(dialog+"return [...dialog.shadowRoot.querySelectorAll('settings-checkbox, cr-checkbox')].filter(box => box.checked).map(box => box.pref?.key || box.id || box.label || box.textContent.trim()).join(',')") as? String ?? ""
        print("Clearing:", types)
        _ = await js(dialog+"dialog.shadowRoot.querySelector('#deleteButton').click(); return true")
        check(await waitUntil(20) { await self.js(dialog+"return !dialog?.shadowRoot?.querySelector('#deleteBrowsingDataDialog')?.open") as? Bool == true }, "Deleting this test's browsing data finishes, and Rise is still running")
    }

    /// Choosing another default search engine (Chromium 158 crashed Rise here; 159 skips the window itself).
    func searchEngine() async {
        let page = "const page = find(document, 'settings-search-page');"
        check(await open("/search"), "Back to Search")
        let before = await js(page+"return page.shadowRoot.querySelector('settings-search-engine-icon')?.parentElement?.textContent.trim() || ''") as? String ?? ""
        _ = await js(page+"page.shadowRoot.querySelector('#openDialogButton').click(); return true")
        let list = "const list = find(document, 'settings-search-engine-list-dialog');"
        check(await waitUntil(10) { await self.js(list+"return !!list?.shadowRoot?.querySelector('#dialog')?.open") as? Bool == true }, "The search engine list opens")
        let chosen = await js(list+"""
        const group = list.shadowRoot.querySelector('cr-radio-group');
        const other = [...group.querySelectorAll('cr-radio-button')].find(button => button.name !== String(group.selected));
        if (!other) return '';
        other.click();
        return other.name + '=' + other.querySelector('.search-engine').textContent.trim().replace(/\\s+/g, ' ');
        """) as? String ?? ""
        let parts = chosen.split(separator: "=", maxSplits: 1).map(String.init)
        check(parts.count == 2, "Another engine to choose: \(chosen)")
        guard parts.count == 2 else { return }
        check(await waitUntil(5) { await self.js(list+"return String(list.shadowRoot.querySelector('cr-radio-group').selected)") as? String == parts[0] }, "Choosing it selects it")
        _ = await js(list+"list.shadowRoot.querySelector('#setAsDefaultButton').click(); return true")
        check(await waitUntil(10) {
            let now = await self.js(page+"return page.shadowRoot.querySelector('settings-search-engine-icon')?.parentElement?.textContent.trim() || ''") as? String ?? ""
            return now.contains(parts[1]) && now != before
        }, "Set as default makes it the default (\(parts[1])), and Rise is still running")
    }
}
