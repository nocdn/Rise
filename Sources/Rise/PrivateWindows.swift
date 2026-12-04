import AppKit
import RiseChromium

/// Private windows (File › New Private Window, ⇧⌘N), as Chrome's incognito ones are. Their pages
/// are of Chrome's incognito profile (`RCBrowserView`'s `offTheRecord`): cookies, cache and site
/// storage kept apart from Rise's, in memory, shared between private windows while any is open,
/// and gone once the last has closed, when Chrome destroys the profile. What Rise keeps for a window
/// itself (its history, downloads list, closed tabs, tab pictures and the like) goes to a folder of
/// its own, removed as it closes; nothing is restored or synced. Bookmarks are the main window's.
/// A private window is Dark with a trace of purple (`RiseTheme.privateDark`).
@MainActor enum PrivateWindows {
    /// Each private window's folder is in here, gone when it closes; any a Rise that didn't quit
    /// cleanly left go at the next launch (`sweep`).
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("Rise Private Windows", isDirectory: true)
    static func makeFolder() -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }
    static func discard(_ folder: URL) {
        guard folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: folder)
    }
    /// At launch, before any private window opens.
    static func sweep() { try? FileManager.default.removeItem(at: root) }
    /// The size of the window in front, a step down and across from it, as macOS cascades windows.
    static let cascade: CGFloat = 26
    static func place(_ window: NSWindow) {
        guard let source = NSApp.mainWindow ?? NSApp.orderedWindows.first(where: { $0.windowController is BrowserController && $0.isVisible }) else {
            window.center(); return
        }
        var frame = source.frame.offsetBy(dx: cascade, dy: -cascade)
        if let visible = (source.screen ?? NSScreen.main)?.visibleFrame, !visible.contains(frame) {
            frame.origin.x = min(max(frame.minX, visible.minX), max(visible.minX, visible.maxX-frame.width))
            frame.origin.y = min(max(frame.minY, visible.minY), max(visible.minY, visible.maxY-frame.height))
        }
        window.setFrame(frame, display: false)
    }
}

/// The menu bar's target: the browser window in front, main or private, so its menus act on the
/// window being used. It stands in for that window's `BrowserController`, or the window itself
/// for what only the window does, such as Close Window.
@MainActor final class FrontBrowserTarget: NSObject, NSMenuItemValidation {
    private let front: () -> BrowserController?
    init(front: @escaping () -> BrowserController?) { self.front = front }
    private func target(for selector: Selector) -> AnyObject? {
        guard let browser = front() else { return nil }
        if browser.responds(to: selector) { return browser }
        if let window = browser.window, window.responds(to: selector) { return window }
        return nil
    }
    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || selector.map { target(for: $0) != nil } ?? false
    }
    override func forwardingTarget(for selector: Selector!) -> Any? { selector.flatMap { target(for: $0) } }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = item.action, let target = target(for: action) else { return false }
        return (target as? NSMenuItemValidation)?.validateMenuItem(item) ?? true
    }
}

@MainActor extension AppDelegate {
    static var shared: AppDelegate? { NSApp.delegate as? AppDelegate }
    /// The browser window last in front: a private one, or the main window.
    var front: BrowserController? { frontBrowser.flatMap { $0.window?.isVisible == true ? $0 : nil } ?? browser }

    @objc func newPrivateWindow() { openPrivateWindow() }
    /// A new private window, at `url` or, as a new tab opens, straight to the address.
    func openPrivateWindow(_ url: URL? = nil) {
        let window = BrowserController(isPrivate: true)
        privateBrowsers.append(window)
        window.showWindow(nil); window.window?.makeKeyAndOrderFront(nil)
        frontBrowser = window
        if let url { window.addTab(url: url) } else { window.newTab() }
        NSApp.activate(ignoringOtherApps: true)
    }
    /// A private window has closed, and with it all it kept. With the main window put away while it
    /// was open, Rise quits as it would have closing the main window.
    func privateWindowClosed(_ window: BrowserController) {
        privateBrowsers.removeAll { $0 === window }
        if frontBrowser === window { frontBrowser = privateBrowsers.last ?? browser }
        if privateBrowsers.isEmpty, browser?.window?.isVisible != true { NSApp.terminate(nil) }
    }
    @objc func showSettings() { showMainWindow(); browser?.showSettings() }
    @objc func manageExtensions() { showMainWindow(); browser?.manageExtensions() }
    func showMainWindow() { browser?.showWindow(nil); browser?.window?.makeKeyAndOrderFront(nil) }
    /// Clicking Rise in the Dock brings the main window back when it was put away.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if browser?.window?.isVisible != true { showMainWindow() }
        return true
    }
}

@MainActor extension BrowserController {
    func windowDidBecomeMain(_ notification: Notification) { AppDelegate.shared?.frontBrowser = self }
    /// Closing the main window while private ones are open puts it away instead, as its tabs and
    /// the rest stay for when Rise is next brought back; quitting saves them as ever.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !isPrivate, AppDelegate.shared?.privateBrowsers.isEmpty == false else { return true }
        sender.orderOut(nil)
        if let next = AppDelegate.shared?.privateBrowsers.last { next.window?.makeKeyAndOrderFront(nil) }
        return false
    }
    /// The private window has closed: its pages close, so Chrome can let the incognito profile go
    /// once no private window is left, and the folder of what Rise kept for it goes.
    func closePrivateWindow() {
        guard isPrivate else { return }
        let pages = (tabs + allPeekTabs + [peekStandby?.tab].compactMap { $0 }).compactMap { $0.page as? ChromiumPage }
        for page in pages { page.view.removeFromSuperview(); page.browserView.close() }
        linkPreloader.cancelAll()
        PrivateWindows.discard(sessionURL.deletingLastPathComponent())
        AppDelegate.shared?.privateWindowClosed(self)
    }
}

/// "Private", with an incognito mark, in a quiet lavender on a faint purple capsule: in the
/// titlebar beside the traffic lights, so a private window is told apart at a glance.
@MainActor final class PrivateBadge: NSView {
    static let ink = NSColor(hex: 0xC9BBE6), fill = NSColor(hex: 0x8B6CC7).withAlphaComponent(0.2)
    private let icon = NSImageView(), label = NSTextField(labelWithString: "Private")
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.backgroundColor = Self.fill.cgColor; layer?.cornerCurve = .continuous
        icon.image = TablerIcon.image(TablerIcon.spy, size: 14, strokeWidth: 1.15)
        icon.image?.isTemplate = true; icon.contentTintColor = Self.ink
        label.font = .systemFont(ofSize: 11.5, weight: .medium); label.textColor = Self.ink
        addSubview(icon); addSubview(label)
        setAccessibilityElement(true); setAccessibilityRole(.staticText); setAccessibilityLabel("Private Browsing")
        toolTip = "Private Browsing: pages, cookies and history are forgotten when the last private window closes."
    }
    required init?(coder: NSCoder) { fatalError() }
    static let height: CGFloat = 20
    /// The label's own width, with room for its last letter, which a text field's fit can clip.
    private var labelWidth: CGFloat { ceil(label.intrinsicContentSize.width)+2 }
    override var intrinsicContentSize: NSSize { NSSize(width: 7+14+3+labelWidth+7, height: Self.height) }
    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height/2
        icon.frame = NSRect(x: 7, y: (bounds.height-14)/2, width: 14, height: 14)
        let text = label.intrinsicContentSize
        label.frame = NSRect(x: icon.frame.maxX+3, y: ((bounds.height-text.height)/2).rounded(), width: labelWidth, height: text.height)
    }
    // Clicks go to the titlebar, which drags the window.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor extension BrowserController {
    /// After the traffic lights, while there's room before the titlebar's plus.
    func placePrivateBadge(before limit: CGFloat) {
        guard isPrivate, let zoom = window?.standardWindowButton(.zoomButton) else { return }
        let badge = privateBadge
        if badge.superview !== toolbarHost { toolbarHost.addSubview(badge) }
        let size = badge.intrinsicContentSize
        let left = max(4, zoom.convert(NSPoint(x: zoom.bounds.maxX, y: 0), to: toolbarHost).x+10)
        let y = zoom.convert(NSPoint(x: 0, y: zoom.bounds.midY), to: toolbarHost).y
        let frame = NSRect(x: left.rounded(), y: (y-size.height/2).rounded(), width: size.width, height: size.height)
        badge.isHidden = frame.maxX > limit-4
        if badge.frame != frame { badge.frame = frame }
    }
}
