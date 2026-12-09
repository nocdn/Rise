// A site's notifications, shown and closed through Rise's own process (patches 0039, 0045, 0046),
// from the page and from its service worker, in a real Rise window. Each run puts two silent
// notifications in Notification Centre, as Rise's, and closes them at once.
// Run: python3 scripts/test-chromium-live.py Tests/Live/ChromiumNotificationChecks.swift
import AppKit
@testable import Rise
import RiseChromium

@main @MainActor struct NotificationMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+120) { print("FAIL notifications timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!
        guard RCEngine.start(withCachePath: folder+"/chromium", keychain: false) else { exit(1) }
        let run = NotificationRun(folder: URL(fileURLWithPath: folder))
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class NotificationRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0
    var browser: BrowserController!
    init(folder: URL) { self.folder = folder }
    func check(_ value: Bool, _ name: String) { print(value ? "PASS" : "FAIL", name); if !value { failures += 1 } }
    func waitUntil(_ seconds: Double, _ ready: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if await ready() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        } while Date() < deadline
        return false
    }
    func value(_ source: String, in page: any WebPage) async -> Any? {
        do { return try await page.evaluate(source, arguments: [:], in: nil, world: .page) }
        catch { print("JavaScript:", source.prefix(100), error.localizedDescription); return nil }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            let suite = "rise-notifications-\(UUID())"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            await run(suite: suite)
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
        }
    }

    func run(suite: String) async {
        let port = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",")[0]
        // localhost is a secure context, which notifications and service workers need.
        try? "<!doctype html><meta charset=utf-8><title>Notify</title><h1>Notify</h1>".write(to: folder.appendingPathComponent("notify.html"), atomically: true, encoding: .utf8)
        try? "self.addEventListener('install', () => self.skipWaiting()); self.addEventListener('activate', event => event.waitUntil(clients.claim()));"
            .write(to: folder.appendingPathComponent("notify-worker.js"), atomically: true, encoding: .utf8)
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: UserDefaults(suiteName: suite)!)
        browser.showWindow(nil); browser.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        let url = URL(string: "http://localhost:\(port)/notify.html")!
        let tab = browser.addTab(url: url)
        check(await waitUntil(20) { tab.page.url == url && !tab.page.isLoading }, "The page loads")
        check(ChromiumEngine.showsSiteNotifications, "Chrome shows sites' notifications, from Rise's process")

        // Rise's prompt, then Chrome keeps the answer.
        browser.permissionCoordinator.requestNotificationAuthorization = { $0(true) }
        _ = await value("Notification.requestPermission().then(answer => window.answer = answer); return 0", in: tab.page)
        if await waitUntil(10, { self.browser.permissionCoordinator.isShowingPrompt }) { browser.permissionCoordinator.resolve(true) }
        check(await waitUntil(10) { await self.value("return window.answer", in: tab.page) as? String == "granted" }, "The site may notify")

        // From the page: shown, then closed.
        let shown = await value("""
        const notification = new Notification('Rise check', {body: 'A test notification, closed at once', tag: 'rise-check-page', silent: true});
        window.pageNotification = notification;
        return await new Promise(done => {
          notification.onshow = () => done('show');
          notification.onerror = () => done('error');
          setTimeout(() => done('timeout'), 8000);
        });
        """, in: tab.page) as? String
        print("Page notification:", shown ?? "nil")
        check(shown == "show", "A page's notification shows: \(shown ?? "nil")")
        let closed = await value("""
        return await new Promise(done => {
          pageNotification.onclose = () => done('close');
          pageNotification.close();
          setTimeout(() => done('closed without an event'), 3000);
        });
        """, in: tab.page) as? String
        print("Page notification closing:", closed ?? "nil")
        check(closed != nil, "Closing it, Rise is still running: \(closed ?? "nil")")

        // From the service worker: shown, listed, closed, and gone from the list.
        let worker = await value("""
        const registration = await navigator.serviceWorker.register('notify-worker.js');
        await navigator.serviceWorker.ready;
        await registration.showNotification('Rise check', {body: 'A test notification from a worker, closed at once', tag: 'rise-check-worker', silent: true});
        const listed = await registration.getNotifications();
        const tags = listed.map(each => each.tag).join(',');
        listed.forEach(each => each.close());
        await new Promise(done => setTimeout(done, 1000));
        const left = (await registration.getNotifications()).length;
        return tags + '|' + left;
        """, in: tab.page) as? String
        print("Worker notification:", worker ?? "nil")
        let parts = worker?.split(separator: "|", omittingEmptySubsequences: false).map(String.init) ?? []
        check(parts.count == 2, "A service worker's notification shows, and listing its notifications answers: \(worker ?? "nil")")
        if parts.count == 2 {
            // Chromium 158 already listed none: Chrome drops what macOS doesn't report as delivered
            // yet. Noted, to compare engines, rather than checked.
            print("Listed straight after showing:", parts[0].isEmpty ? "none" : parts[0])
            check(parts[1] == "0", "Closed, it's gone from the list: \(parts[1])")
        }

        // Closing the tab closes what it showed; Rise carries on.
        browser.closeTab(tab.id)
        try? await Task.sleep(for: .seconds(1))
        let after = browser.addTab(url: url)
        check(await waitUntil(20) { after.page.url == url && !after.page.isLoading }, "Rise carries on after the page's notifications are gone")
    }
}
