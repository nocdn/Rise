import AppKit

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var browser: BrowserController!
    /// Open private windows (`PrivateWindows.swift`), and the browser window last in front.
    var privateBrowsers: [BrowserController] = []
    weak var frontBrowser: BrowserController?
    /// What the menu bar acts on: the browser window in front.
    lazy var frontTarget = FrontBrowserTarget { [weak self] in self?.front }
    func applicationDidFinishLaunching(_ notification: Notification) {
        MediaAirDrop.clearLeftovers()
        PrivateWindows.sweep()
        prepareBrowser()
        if PaletteLab.isOn { browser.installPaletteLab() }
        browser.showWindow(nil)
        FloatingPageGestures.shared.install()
        if Bundle.main.object(forInfoDictionaryKey: "RiseCloudKitEnabled") as? Bool == true {
            NSApp.registerForRemoteNotifications(matching: [])
        }
        // scripts/restart.sh opens a new build behind the app in use.
        if ProcessInfo.processInfo.environment["RISE_OPENS_BEHIND"] != "1" { NSApp.activate(ignoringOtherApps: true) }
    }
    func applicationWillTerminate(_ notification: Notification) {
        browser?.annotations.close(); browser?.smartTabSearch.tearDown(); browser?.pictureInPicture.tearDown(); browser?.saveNow()
        // Private windows keep nothing past quitting.
        PrivateWindows.sweep()
        ChromiumEngine.shutdown()
    }
    func applicationDidBecomeActive(_ notification: Notification) { browser?.applyPendingSharedTabs(); browser?.tabSync?.refresh() }
    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) { browser?.tabSync?.refresh() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func application(_ application: NSApplication, open urls: [URL]) {
        prepareBrowser()
        for url in urls { browser.openExternalURL(url) }
        browser.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    /// URL delivery can precede didFinishLaunching. Restore once, before matching incoming links.
    private func prepareBrowser() {
        guard browser == nil else { return }
        let session = RiseProfile.directory?.appendingPathComponent("session.json")
        let isNew = Onboarding.isDue(session: session ?? BrowserController.everydaySession, preferences: .standard)
        browser = BrowserController(sessionURL: session); buildMenu()
        if isNew { browser.showOnboarding() }
    }
    @objc func showBrowser() { browser.showWindow(nil); browser.newTab() }
    @objc func toggleTabSync() {
        guard let browser, browser.tabSync != nil else { return }
        browser.setTabSync(!browser.isTabSyncOn); browser.refreshOnboarding()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(toggleTabSync) else { return true }
        guard let sync = browser?.tabSync else { return false }
        item.state = sync.isEnabled ? .on : .off
        item.toolTip = sync.status.message
        return true
    }
}
