import AppKit
import UserNotifications

/// What hangs from a page's bar over the page: a permission's card, and the notices.
@MainActor protocol PageBarPanel: NSView {
    /// The height of the bar over the page, and the bookmarks bar's under it.
    var topInset: CGFloat { get set }
    /// How far below Find's place it sits, clear of an open find panel.
    var stackOffset: CGFloat { get set }
    var developer: Bool { get set }
}

/// A single native prompt owns its completion. Its ✕, tab changes and navigation deny it once;
/// a permission can only be given by choosing Allow. A click elsewhere leaves the prompt, and its
/// icon in the bar puts it away unanswered and brings it back.
@MainActor final class PermissionCoordinator: NSObject, UNUserNotificationCenterDelegate {
    weak var browser: BrowserController?
    /// The prompt: a card out of its icon in the asking page's bar.
    let panel = PermissionCard()
    /// The page asking, as its view, and the bar over it, whose icon for what it asks shows meanwhile.
    private weak var requestingWebView: NSView?
    private weak var requestingBar: PlainNavBar?
    /// Given the answer, and whether it was chosen, rather than the page or its tab being left.
    private var reply: ((PermissionCard.Answer, _ chosen: Bool) -> Void)?
    var requestNotificationAuthorization: (@escaping (Bool) -> Void) -> Void = { done in
        guard Bundle.main.bundleIdentifier != nil else { done(false); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            Task { @MainActor in done(allowed) }
        }
    }
    init(browser: BrowserController) {
        self.browser = browser; super.init()
        panel.applyTheme(browser.theme)
        panel.answer = { [weak self] in self?.resolve($0) }
        panel.onGone = { [weak self] in self?.panelGone() }
        // The pages under the card would otherwise take its pointer for their own hover.
        panel.onPointer = { [weak browser] inside in
            guard let browser else { return }
            if inside { (browser.tabs+[browser.peekTab].compactMap { $0 }).forEach { browser.setCovered(true, $0) } } else { browser.updatePeekCovers() }
        }
    }
    private let pages = NSHashTable<AnyObject>.weakObjects()
    /// Only for an engine from before Chrome showed sites' notifications itself (patch 0039).
    func install(on page: WebPage) {
        guard !ChromiumEngine.showsSiteNotifications, !pages.contains(page) else { return }
        pages.add(page)
        page.addMessageHandler("riseSiteControls", world: .page) { [weak self] message, reply in
            let origin = message.frame.origin.flatMap(URL.init(string:))
            guard let self, message.frame.isMain, let view = message.page?.view else { reply(nil, "Invalid origin"); return }
            self.receive(message.body, origin: SitePermissions.origin(origin), host: origin?.host, in: view, reply: reply)
        }
        page.addUserScript(Self.script, world: .page, mainFrameOnly: true, handlers: ["riseSiteControls"])
    }
    /// `web` is the asking page's view.
    func request(in web: NSView, origin: String?, capabilities: [SiteCapability], completion: @escaping (Bool) -> Void) {
        guard !capabilities.isEmpty, let browser, let origin, let url = URL(string: origin),
              url.scheme == "https" || ["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host ?? ""),
              web.window === browser.window, !web.isHidden,
              browser.visibleTabIDs.contains(where: { id in browser.tabs.contains { $0.id == id && $0.page.view === web } }) || browser.peekTab?.page.view === web else { completion(false); return }
        let decisions = capabilities.map { browser.sitePermissions.permission($0, origin: origin) }
        guard !decisions.contains(.block) else { completion(false); return }
        if decisions.allSatisfy({ $0 == .allow }) { completion(true); return }
        // The page asking the same again while it waits brings a prompt put away back down, and
        // is answered with it.
        if reply != nil, let waiting, requestingWebView === web, waiting.origin == origin, waiting.capabilities == capabilities {
            waiting.completions.append(completion)
            if !panel.isPresented { snoozed = false; showPrompt() }
            return
        }
        guard reply == nil, browser.passkeys.request(in: web) == nil else { completion(false); return }
        browser.siteInfoPopover.close()
        requestingWebView = web
        let documentURL = browser.page(showing: web)?.url
        let waiting = Waiting(origin: origin, capabilities: capabilities, completion: completion)
        self.waiting = waiting
        reply = { [weak self, weak browser, weak web] answer, chosen in
            let allowed = answer != .deny
            guard let browser, let web, web.window === browser.window else { waiting.answer(false); return }
            let finish: (Bool) -> Void = { [weak web, weak browser] granted in
                guard let browser, let web, browser.page(showing: web)?.url == documentURL, web.window === browser.window else { waiting.answer(false); return }
                if granted, answer == .allowThisTime { browser.sitePermissions.allowThisTime(capabilities, origin: origin, site: SitePermissions.origin(documentURL)) }
                else if granted { capabilities.forEach { browser.sitePermissions.set(.allow, for: $0, origin: origin) } }
                else if chosen, !allowed { capabilities.filter(\.keepsRefusal).forEach { browser.sitePermissions.set(.block, for: $0, origin: origin) } }
                waiting.answer(granted)
            }
            if allowed && capabilities.contains(.notifications), let self { self.requestNotificationAuthorization(finish) }
            else { finish(allowed) }
        }
        question = PermissionQuestion(host: PermissionQuestion.host(of: origin), capabilities: capabilities)
        // Its icon shows in the bar over the asking page, and the prompt comes down under it.
        let bar = browser.allPageBarTabs.first { $0.tab.page.view === web }?.bar ?? browser.selectedBar
        requestingBar = bar
        bar.requestedPermission = (capabilities.first?.tablerIcon ?? TablerIcon.camera, question?.heading ?? "")
        browser.layoutChrome(); bar.layoutSubtreeIfNeeded()
        // The icon grows in first, and the prompt comes down as it nears its size.
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let show = DispatchWorkItem { [weak self] in self?.pendingShow = nil; self?.showPrompt() }
        pendingShow = show
        DispatchQueue.main.asyncAfter(deadline: .now()+(still ? 0 : PlainNavBar.PermissionMotion.promptDelay), execute: show)
    }
    private var pendingShow: DispatchWorkItem?
    /// What the page now waiting asked for, and everyone waiting on the answer: it may ask again.
    private final class Waiting {
        let origin: String, capabilities: [SiteCapability]
        var completions: [(Bool) -> Void]
        init(origin: String, capabilities: [SiteCapability], completion: @escaping (Bool) -> Void) {
            self.origin = origin; self.capabilities = capabilities; completions = [completion]
        }
        func answer(_ granted: Bool) { let all = completions; completions = []; all.forEach { $0(granted) } }
    }
    private var waiting: Waiting?
    /// What the request now asks, which the panel takes as it comes down.
    private(set) var question: PermissionQuestion?
    /// A bar whose answered prompt is going back up under it, whose icon goes once it has.
    private weak var leavingBar: PlainNavBar?
    var isShowingPrompt: Bool { panel.isPresented }
    /// Its icon puts the prompt away unanswered, and brings it back.
    func togglePrompt() {
        guard reply != nil else { return }
        if panel.isPresented { snoozed = true; panel.hide() } else { snoozed = false; showPrompt() }
    }
    /// Put away from its icon, it stays away until the icon brings it back.
    private var snoozed = false
    /// The prompt, again if it was put away; one going away from an earlier request finishes first.
    func showPrompt() {
        guard reply != nil, let question, !panel.isPresented, !panel.isLeaving, let browser,
              let web = requestingWebView, web.window === browser.window else { return }
        snoozed = false
        let origin = waiting?.origin
        // Only the page's own icon: a frame's site mustn't ask under it. In a private window every
        // answer lasts only as long as the window.
        panel.ask(question, offersThisTime: !browser.isPrivate) { [weak browser, weak web] theme in
            guard let browser, let web, let tab = (browser.tabs+browser.allPeekTabs).first(where: { $0.page.view === web }),
                  SitePermissions.origin(tab.url) == origin else { return nil }
            return tab.favicon(for: theme)
        }
        layoutPanel()
        panel.present()
    }
    /// Over the asking page, under its bar, in front of the pages and behind Find, held below an open find panel.
    func layoutPanel() {
        guard let browser, let web = requestingWebView ?? (panel.isHidden ? nil : lastPageView) else { return }
        lastPageView = web
        Self.place(panel, over: web, in: browser)
        if let bar = requestingBar ?? leavingBar, reply != nil || !panel.isHidden {
            bar.layoutSubtreeIfNeeded()
            let icon = bar.permissionButton
            if !icon.isHidden { panel.iconFrame = icon.convert(icon.bounds, to: panel) }
            panel.refreshPicture()
        }
    }
    /// `panel` over `web`'s page, under its bar, in front of the pages and behind Find, held below an open find panel.
    static func place(_ panel: any PageBarPanel, over web: NSView, in browser: BrowserController) {
        if let peek = browser.peekTab, peek.page.view === web, let clip = browser.peekCard?.subviews.first {
            let find = browser.findBars[peek.id]
            if panel.superview !== clip {
                if let find, find.superview === clip { clip.addSubview(panel, positioned: .below, relativeTo: find) }
                else { clip.addSubview(panel) }
            }
            panel.frame = clip.bounds; panel.topInset = browser.peekContentInset; panel.developer = peek.developer
            panel.stackOffset = find?.isPresented == true ? (find?.panel.frame.height ?? 0)+FindBar.top : 0
            return
        }
        let root = browser.root
        let findBar = browser.selectedFindBar
        if panel.superview !== root {
            if findBar.superview === root { root.addSubview(panel, positioned: .below, relativeTo: findBar) }
            else { root.addSubview(panel, positioned: .below, relativeTo: browser.linkStatus) }
        }
        let page = browser.pageShadow.frame, column = web.convert(web.bounds, to: root)
        let left = max(page.minX, column.minX), right = min(page.maxX, column.maxX)
        panel.frame = right-left > 100 ? NSRect(x: left, y: page.minY, width: right-left, height: page.height) : page
        panel.topInset = browser.pageHeaderHeight
        panel.developer = (browser.tabs.first { $0.page.view === web } ?? browser.selectedTab)?.developer == true
        let findOpen = findBar.isPresented && findBar.superview === root && abs(findBar.frame.maxX-panel.frame.maxX) < 1
        panel.stackOffset = findOpen ? findBar.panel.frame.height+FindBar.top : 0
    }
    private weak var lastPageView: NSView?
    func applyTheme(_ theme: RiseTheme) { panel.applyTheme(theme) }
    /// Answered, the page hears at once, and the prompt goes back up under the bar, its icon then going.
    func resolve(_ allowed: Bool) { resolve(allowed ? .allow : .deny) }
    func resolve(_ answer: PermissionCard.Answer, chosen: Bool = true) {
        guard let completion = reply else { return }
        reply = nil; requestingWebView = nil; waiting = nil; snoozed = false
        pendingShow?.cancel(); pendingShow = nil
        let bar = requestingBar; requestingBar = nil
        if panel.isPresented || panel.isLeaving { leavingBar = bar; panel.hide() } else { removeIcon(from: bar) }
        completion(answer, chosen)
    }
    private func removeIcon(from bar: PlainNavBar?) {
        // A page asking again from the same bar meanwhile keeps its icon.
        guard let bar, bar !== requestingBar else { return }
        bar.requestedPermission = nil; browser?.layoutChrome()
    }
    func cancel(for web: NSView? = nil) {
        if web == nil || requestingWebView === web { resolve(.deny, chosen: false) }
    }
    /// A page that asked again while one went gets its prompt once it's gone, unless its icon
    /// put the prompt away.
    private func panelGone() {
        removeIcon(from: leavingBar); leavingBar = nil
        if reply != nil, !snoozed, pendingShow == nil { showPrompt() }
    }
    /// A request from the site controls script in a page's main frame, as its view, from
    /// `origin`, which must still be the page's own.
    func receive(_ message: Any, origin: String?, host: String?, in web: NSView, reply: @escaping (Any?, String?) -> Void) {
        guard let browser, let origin, origin == SitePermissions.origin(browser.page(showing: web)?.url),
              let body = message as? [String: Any], let kind = body["kind"] as? String else { reply(nil, "Invalid origin"); return }
        switch kind {
        case "status":
            let status = browser.sitePermissions.permission(.notifications, origin: origin)
            reply(["notifications": status == .allow ? "granted" : status == .block ? "denied" : "default"], nil)
        case "permission":
            request(in: web, origin: origin, capabilities: [.notifications]) { [weak browser] allowed in
                reply(allowed ? "granted" : browser?.sitePermissions.permission(.notifications, origin: origin) == .block ? "denied" : "default", nil)
            }
        case "notify":
            guard browser.sitePermissions.permission(.notifications, origin: origin) == .allow,
                  Bundle.main.bundleIdentifier != nil, let title = body["title"] as? String else { reply(nil, "Notifications not allowed"); return }
            let content = UNMutableNotificationContent()
            content.title = String(title.prefix(200)); content.subtitle = host ?? ""
            content.body = String((body["body"] as? String ?? "").prefix(2000)); content.sound = body["silent"] as? Bool == true ? nil : .default
            let id = Self.notificationID(origin: origin, identifier: body["id"] as? String ?? UUID().uuidString)
            let center = UNUserNotificationCenter.current(); center.delegate = self
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
                Task { @MainActor in reply(error == nil, error?.localizedDescription) }
            }
        case "close":
            if Bundle.main.bundleIdentifier != nil, let id = body["id"] as? String {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notificationID(origin: origin, identifier: id)])
            }
            reply(true, nil)
        default: reply(nil, "Unknown request")
        }
    }
    private static func notificationID(origin: String, identifier: String) -> String { "Rise.Web.\(origin).\(identifier.prefix(200))" }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // Pages' notifications, asked for in Rise's own prompt and shown through UserNotifications,
    // without claiming Push API support.
    static let script = #"""
    (() => {
      if (window.riseSiteControls || !window.isSecureContext) return;
      const send = body => riseHandlers.riseSiteControls.postMessage(body);
      let permission = 'default';
      const refresh = () => send({kind:'status'}).then(value => { permission = value.notifications; }).catch(() => {});
      window.riseSiteControls = { refresh };
      refresh();
      // Own the page-open API so every request uses the same native site prompt.
      class RiseNotification extends EventTarget {
        static get permission() { return permission; }
        static async requestPermission(callback) {
          if (permission === 'default') {
            if (!navigator.userActivation?.isActive) return 'default';
            permission = await send({kind:'permission'}).catch(() => 'default');
          }
          callback?.(permission); return permission;
        }
        constructor(title, options = {}) {
          super();
          if (permission !== 'granted') throw new DOMException('Notifications are not allowed', 'NotAllowedError');
          this.title = String(title); this.body = String(options.body || ''); this.tag = String(options.tag || '');
          this.id = this.tag || crypto.randomUUID();
          send({kind:'notify', id:this.id, title:this.title, body:this.body, silent:!!options.silent})
            .then(() => { const event = new Event('show'); this.dispatchEvent(event); this.onshow?.(event); })
            .catch(() => { const event = new Event('error'); this.dispatchEvent(event); this.onerror?.(event); });
        }
        close() { send({kind:'close', id:this.id}).catch(() => {}); const event = new Event('close'); this.dispatchEvent(event); this.onclose?.(event); }
      }
      window.Notification = RiseNotification;
    })();
    """#
}
