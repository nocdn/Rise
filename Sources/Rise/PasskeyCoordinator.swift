import AppKit

/// Shows each page's request for a passkey or a security key on a card of its own under that page's
/// bar, for as long as Chromium runs it. Unlike a permission's, a request outlives its tab being
/// left, as when a code is looked up elsewhere: its card is back with the tab.
@MainActor final class PasskeyCoordinator {
    weak var browser: BrowserController?
    init(browser: BrowserController) { self.browser = browser }

    @MainActor final class Request {
        weak var web: NSView?
        let card = PasskeyCard()
        /// The bar its icon is in, while its page shows.
        weak var bar: PlainNavBar?
        /// Put away from its icon, it stays away until the icon brings it back, or the next step does.
        var isSnoozed = false
        var hasEnded = false
        /// Its key's been asked to be touched.
        var hasTouched = false
        /// The page had the keyboard, and gets it back.
        var hadFocus = false
        var opening: DispatchWorkItem?
        init(web: NSView) { self.web = web }
    }
    private(set) var requests: [Request] = []
    private var isLayingOut = false
    func request(in web: NSView?) -> Request? { web.flatMap { web in requests.first { $0.web === web && !$0.hasEnded } } }
    /// The request over the page commands act on, if its card is up.
    var frontRequest: Request? { request(in: browser?.commandTab?.page.view).flatMap { $0.card.isPresented ? $0 : nil } }

    /// `web`'s request is at `step`.
    func show(_ step: PasskeyStep, in web: NSView) {
        guard let browser else { return }
        var step = step
        if let request = request(in: web) {
            if step.kind == .touchKey { request.hasTouched = true }
            step.isFirstTouch = step.kind == .touchAgain && !request.hasTouched
            let next = request.card.step?.number != step.number
            request.card.show(step)
            if next { request.isSnoozed = false }
            layoutPanels()
            return
        }
        // A permission asked at once gives way, unanswered.
        browser.permissionCoordinator.cancel(for: web)
        let request = Request(web: web)
        requests.append(request); request.hasTouched = step.kind == .touchKey
        request.card.applyTheme(browser.theme); request.card.show(step)
        request.card.onGone = { [weak self, weak request] in if let request { self?.gone(request) } }
        // The pages under the card would otherwise take its pointer for their own hover.
        request.card.onPointer = { [weak browser] inside in
            guard let browser else { return }
            if inside { (browser.tabs+[browser.peekTab].compactMap { $0 }).forEach { browser.setCovered(true, $0) } } else { browser.updatePeekCovers() }
        }
        browser.siteInfoPopover.close()
        layoutPanels(opening: request)
    }
    /// Over, however it ended.
    func end(in web: NSView) {
        guard let request = request(in: web) else { return }
        request.hasEnded = true; request.opening?.cancel(); request.opening = nil
        giveBackFocus(request)
        if request.card.isPresented { request.card.hide() } else if !request.card.isLeaving { gone(request) }
    }
    private func gone(_ request: Request) {
        guard request.hasEnded else { return }
        requests.removeAll { $0 === request }
        removeIcon(request)
        request.card.removeFromSuperview()
    }
    private func removeIcon(_ request: Request) {
        guard let bar = request.bar else { return }
        request.bar = nil
        // A page asking again from the same bar meanwhile keeps its icon.
        guard !requests.contains(where: { $0.bar === bar }), bar.requestedPermission?.title == PasskeyCard.iconTitle else { return }
        bar.requestedPermission = nil; browser?.layoutChrome()
    }
    private func giveBackFocus(_ request: Request) {
        guard request.card.hasFocus, let web = request.web, web.window === request.card.window else { return }
        web.window?.makeFirstResponder(web)
    }
    func applyTheme(_ theme: RiseTheme) { requests.forEach { $0.card.applyTheme(theme) } }

    /// Its icon puts the card away, its request going on, and brings it back.
    func toggle(from bar: PlainNavBar) -> Bool {
        guard let request = requests.first(where: { $0.bar === bar && !$0.hasEnded }) else { return false }
        if request.card.isPresented { request.isSnoozed = true; giveBackFocus(request); request.card.hide() }
        else if !request.card.isLeaving { request.isSnoozed = false; present(request) }
        return true
    }
    /// The keys that answer a permission answer this too.
    func handleKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let browser, let request = frontRequest else { return false }
        if browser.keyboardShortcuts.matches("allowPermission", event) { request.card.accept(); return true }
        if browser.keyboardShortcuts.matches("denyPermission", event) { request.card.cancel(); return true }
        return false
    }
    private func isShown(_ web: NSView, in browser: BrowserController) -> Bool {
        web.window === browser.window && !web.isHidden
            && (browser.visibleTabIDs.contains { id in browser.tabs.contains { $0.id == id && $0.page.view === web } } || browser.peekTab?.page.view === web)
    }
    /// Each over its page, under its bar, and out of sight while that page's tab is.
    func layoutPanels() { layoutPanels(opening: nil) }
    private func layoutPanels(opening new: Request?) {
        guard !isLayingOut, let browser, !requests.isEmpty else { return }
        isLayingOut = true; defer { isLayingOut = false }
        for request in requests {
            // Its tab was closed in the middle of it, page and all.
            if request.web == nil { request.hasEnded = true }
            guard let web = request.web, isShown(web, in: browser) else {
                request.opening?.cancel(); request.opening = nil
                if !request.card.isHidden { request.card.vanish(); request.card.isHidden = true }
                if request.hasEnded { gone(request) } else { removeIcon(request) }
                continue
            }
            let bar = browser.allPageBarTabs.first { $0.tab.page.view === web }?.bar ?? browser.selectedBar
            if request.bar !== bar { removeIcon(request); request.bar = bar }
            if !request.hasEnded, bar.requestedPermission?.title != PasskeyCard.iconTitle {
                bar.requestedPermission = (PasskeyCard.icon, PasskeyCard.iconTitle); browser.layoutChrome()
            }
            place(request, in: browser)
            guard !request.hasEnded, !request.isSnoozed, !request.card.isPresented, !request.card.isLeaving, request.opening == nil else { continue }
            guard request === new else { present(request, animated: request.card.presentedAt == 0); continue }
            // The icon grows in first, and the card comes down as it nears its size.
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let open = DispatchWorkItem { [weak self, weak request] in request?.opening = nil; if let request, !request.hasEnded { self?.present(request) } }
            request.opening = open
            DispatchQueue.main.asyncAfter(deadline: .now()+(still ? 0 : PlainNavBar.PermissionMotion.promptDelay), execute: open)
        }
    }
    private func place(_ request: Request, in browser: BrowserController) {
        guard let web = request.web, let bar = request.bar else { return }
        PermissionCoordinator.place(request.card, over: web, in: browser)
        bar.layoutSubtreeIfNeeded()
        if !bar.permissionButton.isHidden { request.card.iconFrame = bar.permissionButton.convert(bar.permissionButton.bounds, to: request.card) }
    }
    private func present(_ request: Request, animated: Bool = true) {
        guard let browser, let web = request.web, isShown(web, in: browser) else { return }
        place(request, in: browser)
        // Return and Escape are the card's while it's up, and so is typing, for a PIN; but only
        // from the page, not from an address being typed.
        let window = web.window, holder = window?.firstResponder as? NSView
        request.card.present(animated: animated)
        if holder == nil || holder === window?.contentView || holder?.isDescendant(of: web) == true { request.card.takeFocus() }
    }
}
