import UIKit
import WebKit

/// What the browser tells the log (`RiseLog`), and Send Logs, in the menu that holding the space
/// between New Page and More opens. Only in builds with somewhere to send them.
extension BrowserViewController {
    func setUpLogs() {
        guard RiseLog.isOn else { return }
        bottomBar.onSendLogs = { [weak self] in self?.sendLogs() }
        TouchWatch.shared.screen = { [weak self] in self?.screenForLogs ?? "none" }
        PerformanceWatch.shared.browser = { [weak self] in
            guard let self else { return [:] }
            return ["tabs": tabs.count, "pages": tabs.count { $0.livePage != nil }, "live": tabs.count { $0.livePage?.url != nil }, "loading": tabs.count { $0.livePage?.isLoading == true },
                    "pictures": tabs.count { $0.snapshot != nil }, "icons": tabs.count { $0.favicon != nil }, "screen": screenForLogs]
        }
    }
    private var screenForLogs: String {
        if summarise != nil { return "summarise" }
        if isPanelOpen { return "panel \(bottomBar.panel)" }
        if isTabSwitcherOpen { return "tab switcher" }
        return navigationStatus.isHidden ? "page" : "page, waiting"
    }

    func sendLogs() {
        guard !(toast is LogSendingToast) || toast?.dismissed == true else { return }
        let sending = LogSendingToast()
        showToast(sending)
        RiseLog.note(.app, "send logs")
        let facts = factsForLogs
        // Long enough to finish if the app's left meanwhile.
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            do {
                _ = try await LogSender.send(facts: facts)
                sending.finish(nil)
            } catch {
                let reason = error as NSError
                RiseLog.note(.app, "logs not sent", ["domain": reason.domain, "code": reason.code, "why": error.localizedDescription])
                sending.finish(error)
            }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// The phone, the build, the settings, how big Rise's files are, and each tab without its page's
    /// title or address beyond the site; of private tabs, only how many there are.
    private var factsForLogs: Data {
        let info = Bundle.main.infoDictionary ?? [:], device = UIDevice.current, screen = view.window?.windowScene?.screen
        let regular = tabs.filter { !$0.isPrivateBrowsing }
        let settings = (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]).filter { key, value in
            // Switches and numbers; never text, nor anything set for a site, whose name is in its key.
            value is NSNumber && key.wholeMatch(of: /[A-Z][A-Za-z0-9]*(\.[A-Z][A-Za-z0-9]*)*/) != nil
        }
        func sizes(of folder: URL) -> [String: Int] {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return Dictionary(uniqueKeysWithValues: files.map { file in
                let inside = FileManager.default.enumerator(at: file, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { ($0 as? URL).flatMap(Self.bytes) } ?? []
                return (file.lastPathComponent, (Self.bytes(of: file) ?? 0)+inside.reduce(0, +))
            })
        }
        let facts: [String: Any] = [
            "sent": Date().ISO8601Format(), "run": RiseLog.runID, "runSeconds": RiseLog.elapsed/1000,
            "version": info["CFBundleShortVersionString"] ?? "?", "build": info["CFBundleVersion"] ?? "?",
            "binary": MainThreadWatch.binary.name, "binaryUUID": MainThreadWatch.binary.uuid,
            "model": PerformanceWatch.model, "system": device.systemVersion,
            "systemBuild": ProcessInfo.processInfo.operatingSystemVersionString, "timeZone": TimeZone.current.identifier,
            "screen": ["width": view.bounds.width, "height": view.bounds.height, "scale": screen?.scale ?? 0, "fps": screen?.maximumFramesPerSecond ?? 0],
            "textSize": traitCollection.preferredContentSizeCategory.rawValue, "dark": traitCollection.userInterfaceStyle == .dark,
            "reduceMotion": UIAccessibility.isReduceMotionEnabled,
            "freeBytes": (try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0,
            "settings": settings,
            "files": ["support": sizes(of: .applicationSupportDirectory), "caches": sizes(of: .cachesDirectory)],
            "privateTabs": tabs.count-regular.count,
            "tabs": regular.map { tab -> [String: Any] in
                let saved = tab.sessionTab
                return ["site": saved.url?.host() ?? "none", "live": tab.livePage?.url != nil, "loading": tab.livePage?.isLoading == true,
                        "history": saved.navigationHistory?.entries.count ?? 0, "stateBytes": saved.interactionState?.count ?? 0,
                        "picture": tab.snapshot != nil, "icon": tab.favicon != nil]
            },
        ]
        return (try? JSONSerialization.data(withJSONObject: facts, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
    private static func bytes(of file: URL) -> Int? {
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true else { return nil }
        return values.fileSize
    }

    // MARK: Pages

    /// What the log calls a page: the tab's place among the others and its address, if it may say.
    func logPage(_ page: WKWebView, _ name: String, _ details: @autoclosure () -> [String: any LogValue] = [:]) {
        guard RiseLog.isOn else { return }
        let index = tabs.firstIndex { $0.livePage === page }
        let isPrivate = !page.configuration.websiteDataStore.isPersistent
        if name == "started" { PageClock.shared.start(page) }
        var all = details()
        all["url"] = RiseLog.address(page.url, isPrivate: isPrivate)
        all["tab"] = index ?? -1; all["shown"] = page === webView
        if name != "started", let since = PageClock.shared.elapsed(page) { all["took"] = since }
        RiseLog.note(.page, name, all)
    }
    /// Once a page has loaded, how it went by its own clock.
    func logTimings(of page: WKWebView) {
        guard RiseLog.isOn, page.configuration.websiteDataStore.isPersistent else { return }
        Task { [weak self, weak page] in
            guard let page, let timings = try? await page.callAsyncJavaScript(Self.timingsScript, contentWorld: .world(name: "RiseLog")) as? String else { return }
            self?.logPage(page, "timings", ["page": RawLogValue(json: timings)])
        }
    }
    private static let timingsScript = """
    const round = value => Math.round(value || 0), nav = performance.getEntriesByType('navigation')[0] || {};
    const files = performance.getEntriesByType('resource');
    return JSON.stringify({
      kind: String(nav.type || ''), dns: round(nav.domainLookupEnd-nav.domainLookupStart), connect: round(nav.connectEnd-nav.connectStart),
      firstByte: round(nav.responseStart), htmlDone: round(nav.responseEnd), ready: round(nav.domContentLoadedEventEnd), loaded: round(nav.loadEventEnd),
      firstPaint: round((performance.getEntriesByName('first-contentful-paint')[0] || {}).startTime),
      files: files.length, bytes: round(files.reduce((sum, file) => sum+(file.transferSize || 0), nav.transferSize || 0)),
      slowest: round(Math.max(0, ...files.map(file => file.duration))), elements: document.getElementsByTagName('*').length
    });
    """
}

/// When each page began its latest load.
@MainActor private final class PageClock {
    static let shared = PageClock()
    private let started = NSMapTable<WKWebView, NSNumber>.weakToStrongObjects()
    func start(_ page: WKWebView) { started.setObject(NSNumber(value: CACurrentMediaTime()), forKey: page) }
    func elapsed(_ page: WKWebView) -> Double? { started.object(forKey: page).map { (CACurrentMediaTime()-$0.doubleValue)*1000 } }
}
