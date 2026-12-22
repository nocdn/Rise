import WebKit
import OSLog

extension BrowserViewController {
    func webView(_ page: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        blocker(for: page).popups.noteNavigation("navigation.started", in: page, details: ["hasNavigationObject": String(navigation != nil)])
        // WebKit may omit the navigation object for a script-created blank window.
        if let navigation { tabs.first { $0.livePage === page }?.didStart(navigation) }
        if page === webView { pageLoadingStarted(in: page); updateNavigationStatus() }
        logPage(page, "started")
    }
    func handlePageFailure(_ page: WKWebView, navigation: WKNavigation?, error: Error) {
        finishOpeningHere(page, navigation: navigation)
        let diagnosticError = error as NSError
        blocker(for: page).popups.noteNavigation("navigation.failed", in: page,
            details: ["errorDomain": diagnosticError.domain, "errorCode": String(diagnosticError.code)])
        logPage(page, "failed", ["domain": diagnosticError.domain, "code": diagnosticError.code])
        guard let tab = tabs.first(where: { $0.livePage === page }) else { return }
        addressSuggestions.failed(page, error: error)
        let retry = tab.didFail(navigation, error: error)
        if retry {
            DispatchQueue.main.async { [weak self, weak tab] in
                guard let self, let tab, self.tabs.contains(where: { $0 === tab }) else { return }
                tab.loadIfNeeded()
                if page === self.webView { self.updateNavigationStatus() }
            }
        }
        let code = (error as NSError).code
        Logger(subsystem: "dev.bartosz.Rise", category: "Navigation").notice("Page navigation failed: \(code)")
        if page === webView { updateNavigationStatus(); updateAddress() }
    }
    func handlePageProcessTermination(_ page: WKWebView) {
        blocker(for: page).popups.noteNavigation("process.terminated", in: page)
        logPage(page, "process ended", ["memory": PerformanceWatch.footprint])
        guard let tab = tabs.first(where: { $0.livePage === page }) else { return }
        tab.processTerminated()
        if page === webView { tab.loadIfNeeded(); updateNavigationStatus() }
    }
    func webView(_ page: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        blocker(for: page).popups.noteNavigation("navigation.server_redirect", in: page)
    }
}
