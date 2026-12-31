import AppKit

/// Sites whose requests for a passkey go to Rise's card, and to a security key first, rather than to
/// a password manager's extension (Site Settings ▸ Use Security Key First, in the site controls).
///
/// Such an extension puts its own functions in the place of the page's `navigator.credentials.get`
/// and `create`, and only hands on what it doesn't want: 1Password, locked, asks to be unlocked
/// before it can tell, so its popup is in the way of a YubiKey each time. The engine runs Rise's
/// scripts before any extension's, so on these sites one puts the browser's own two there for good,
/// each telling the engine that a security key is wanted. Everywhere else there's no such script.
@MainActor final class SecurityKeyFirst {
    static let key = "Rise.SecurityKeyFirstSites"
    private let preferences: UserDefaults
    /// A private window goes by the sites chosen, but its own choices last only while it's open.
    private let remembers: Bool
    /// Each named as `AdBlocker.site` does, which covers the subdomains under it.
    private(set) var sites: Set<String>
    private let scriptedPages = NSHashTable<AnyObject>.weakObjects()

    init(preferences: UserDefaults = .standard, remembers: Bool = true) {
        self.preferences = preferences; self.remembers = remembers
        sites = Set(preferences.stringArray(forKey: Self.key) ?? [])
    }
    /// The entry that covers a page: its own site's or one above it.
    func chosenSite(for url: URL?) -> String? {
        guard let site = AdBlocker.site(of: url) else { return nil }
        return sites.filter { site == $0 || site.hasSuffix("."+$0) }.max { $0.count < $1.count }
    }
    func isOn(for url: URL?) -> Bool { chosenSite(for: url) != nil }

    func install(on page: WebPage) {
        scriptedPages.add(page)
        if !sites.isEmpty { page.addUserScript(Self.script(sites), world: .page, mainFrameOnly: false, handlers: []) }
    }
    /// For each page from its next load on: one that's open has given its functions out already.
    func set(_ on: Bool, for url: URL?) {
        guard let site = AdBlocker.site(of: url) else { return }
        if on { sites.insert(site) } else { while let chosen = chosenSite(for: url) { sites.remove(chosen) } }
        if remembers { preferences.set(sites.sorted(), forKey: Self.key) }
        for case let page as ChromiumPage in scriptedPages.allObjects {
            page.browserView.removeUserScripts(withPrefix: Self.marker)
            if !sites.isEmpty { page.addUserScript(Self.script(sites), world: .page, mainFrameOnly: false, handlers: []) }
        }
    }

    static let marker = "// Rise security key first"
    static func script(_ sites: Set<String>) -> String {
        let list = (try? JSONEncoder().encode(sites.sorted())).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return marker + "\n" + source.replacingOccurrences(of: "__RISE_SITES__", with: list)
    }
    static let source = #"""
    (() => {
      // By the page's own site, as the site controls show it, in its frames too.
      const above = location.ancestorOrigins;
      let host = location.hostname;
      if (above?.length) try { host = new URL(above[above.length - 1]).hostname; } catch { return; }
      if (!__RISE_SITES__.some(site => host === site || host.endsWith('.' + site))) return;
      const credentials = navigator.credentials;
      if (!credentials) return;
      const keyFirst = options => {
        const asked = options?.publicKey;
        // A passkey to be kept on this Mac can't be on a key.
        if (!asked || asked.authenticatorSelection?.authenticatorAttachment === 'platform') return options;
        return {...options, publicKey: {...asked, hints: ['security-key']}};
      };
      const {get, create} = credentials;
      const own = {
        get(options) { return get.call(credentials, keyFirst(options)); },
        create(options) { return create.call(credentials, keyFirst(options)); },
      };
      for (const name of ['get', 'create']) {
        // Setting it does nothing, rather than stopping the script that tries.
        try { Object.defineProperty(credentials, name, {configurable: false, enumerable: true, get: () => own[name], set() {}}); } catch {}
      }
    })();
    """#
}

@MainActor extension BrowserController {
    /// Turns it on or off for the site showing, whose page then asks again.
    func toggleSecurityKeyFirst() {
        guard let tab = commandTab, let url = tab.url, AdBlocker.site(of: url) != nil else { return }
        historySwipe.cancel()
        // A page warmed up before this has the old functions.
        linkPreloader.cancelAll()
        let on = !securityKeyFirst.isOn(for: url)
        securityKeyFirst.set(on, for: url)
        selectedBar.showNotice(on ? "Security key first on this site" : "Security key no longer first on this site", image: BarNotice.keyImage)
        if tab.page.url == nil { tab.load(url) } else { tab.page.reload() }
        update()
    }
}
