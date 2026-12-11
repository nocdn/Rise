import Foundation

/// What Site Settings, in the site controls, clears for the page showing, which then reloads.
enum SiteData: CaseIterable {
    case cache, cookies, both
    var title: String {
        switch self { case .cache: "Clear Cache"; case .cookies: "Clear Cookies"; case .both: "Clear Both" }
    }
    var notice: String {
        switch self { case .cache: "Cleared Cache"; case .cookies: "Cleared Cookies"; case .both: "Cleared Cache and Cookies" }
    }
    var clearsCache: Bool { self != .cookies }
    var clearsCookies: Bool { self != .cache }

    /// Whether a cookie, as DevTools describes it, is a site's: set on its domain or any under it, or
    /// by another site's frames inside its pages (a partitioned cookie). `registered` is the domain
    /// the site registered ("example.co.uk" for www.example.co.uk), nil where it has none or can't
    /// be told, when it's the cookies `host` is sent and those of its subdomains.
    static func isCookie(_ cookie: [String: Any], ofSiteAt host: String, registered: String?) -> Bool {
        let host = host.lowercased()
        func covers(_ domain: String) -> Bool {
            let domain = (domain.hasPrefix(".") ? String(domain.dropFirst()) : domain).lowercased()
            guard !domain.isEmpty else { return false }
            if let registered = registered?.lowercased() { return domain == registered || domain.hasSuffix("."+registered) }
            return domain == host || host.hasSuffix("."+domain) || domain.hasSuffix("."+host)
        }
        if let domain = cookie["domain"] as? String, covers(domain) { return true }
        let partition = cookie["partitionKey"] as? [String: Any]
        return (partition?["topLevelSite"] as? String).flatMap { URL(string: $0)?.host }.map(covers) ?? false
    }
    /// Deletes the cookies of the site at `url`, in the profile `page` is in. False if the engine
    /// couldn't say what they are or delete one.
    @MainActor static func clearCookies(ofSiteAt url: URL, through page: WebPage) async -> Bool {
        guard let host = url.host, let all = await page.devTools("Network.getAllCookies", [:])?["cookies"] as? [[String: Any]] else { return false }
        // The page itself answers this one, so a page that's stuck doesn't hold the rest up.
        let tree = await AIChatPageDriver.within(2) { await page.devTools("Page.getFrameTree", [:]) }
        let frame = (tree?["frameTree"] as? [String: Any])?["frame"] as? [String: Any]
        let registered = (frame?["domainAndRegistry"] as? String).flatMap { domain -> String? in
            let host = host.lowercased(), domain = domain.lowercased()
            return !domain.isEmpty && (host == domain || host.hasSuffix("."+domain)) ? domain : nil
        }
        var cleared = true
        for cookie in all where isCookie(cookie, ofSiteAt: host, registered: registered) {
            // One exact cookie: its name, domain and path, and its partition if it has one.
            let exact = cookie.filter { ["name", "domain", "path", "partitionKey"].contains($0.key) }
            if await page.devTools("Network.deleteCookies", exact) == nil { cleared = false }
        }
        return cleared
    }
}

@MainActor extension BrowserController {
    /// Clears the cache, the site's cookies or both, then reloads the page. Cookies are only this
    /// site's. The cache is the whole browser's, as in Chrome's Empty Cache and Hard Reload: it's
    /// kept by each file's own address, so a site's can't be told apart, and pages only fetch theirs again.
    func clearSiteData(_ data: SiteData) {
        guard let tab = commandTab, let url = tab.url, AdBlocker.site(of: url) != nil else { return }
        historySwipe.cancel()
        // A page warmed up before this has the old ones.
        linkPreloader.cancelAll()
        Task { [weak self] in
            var cleared = true
            if data.clearsCookies { cleared = await SiteData.clearCookies(ofSiteAt: url, through: tab.page) }
            if data.clearsCache { cleared = await tab.page.devTools("Network.clearBrowserCache", [:]) != nil && cleared }
            guard let self else { return }
            guard cleared else {
                self.showMessage("Couldn’t clear this site’s data", "Rise’s browser engine didn’t finish clearing it.")
                return
            }
            // Gone somewhere else meanwhile, it isn't the page to reload.
            guard tab.url?.host == url.host else { return }
            if self.commandTab === tab {
                self.selectedBar.showNotice(data.notice, image: data == .cookies ? BarNotice.cookieImage : BarNotice.clearedImage)
                self.errorWebView = nil; self.selectedReloadButton?.armAnimation()
            }
            if tab.page.url == nil { tab.load(url) }
            else if data.clearsCache { tab.isHardReloading = true; tab.page.reloadIgnoringCache() }
            else { tab.page.reload() }
            self.update()
        }
    }
}
