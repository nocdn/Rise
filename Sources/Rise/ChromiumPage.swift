import AppKit
import RiseChromium
import RiseCore

/// A separate place for the session, history and website data, for trying Rise out (with
/// another engine, say) without touching the everyday ones: `RISE_PROFILE_DIR=<folder>`.
enum RiseProfile {
    static var directory: URL? {
        ProcessInfo.processInfo.environment["RISE_PROFILE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            // The palette lab keeps its own, beside the everyday one.
            ?? (PaletteLab.isOn ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Rise Palette Lab", isDirectory: true) : nil)
    }
}

/// Chrome's own pages Rise shows as its own: rise://settings is chrome://settings, with every page
/// under it, as are rise://extensions and rise://flags. Only Rise opens them; to sites they're
/// another app's addresses.
enum RisePages {
    static let hosts: Set<String> = ["settings", "extensions", "flags"]
    static let settings = URL(string: "rise://settings")!
    /// Every piece of Rise's interface on one page, which Rise draws itself: the app's own views.
    static let components = URL(string: "rise://components")!
    /// Setting Rise up, in the first tab a new Rise opens, which Rise draws itself too.
    static let onboarding = URL(string: "rise://onboarding")!
    /// Every permission a site can ask for, to try, which Rise draws itself as well.
    static let debug = URL(string: "rise://debug")!
    /// The site that page asks as: a real one's shape, at an address no one can have.
    static let debugOrigin = "https://debug.rise:443"
    /// The page Rise draws for an address, rather than its engine; nil for any other.
    @MainActor static func nativePage(for url: URL) -> NativePage? {
        isSame(url, components) ? ComponentsPage() : isSame(url, onboarding) ? OnboardingPage() : isSame(url, debug) ? DebugPage() : nil
    }
    /// The icon those have in the sidebar.
    @MainActor static let icon: NSImage = {
        let image = NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
        // The app's icon has room round it for its shadow, which a tab's hasn't.
        return NSImage(size: NSSize(width: 32, height: 32), flipped: false) { bounds in
            image.draw(in: bounds.insetBy(dx: -3.6, dy: -3.6), from: .zero, operation: .sourceOver, fraction: 1); return true
        }
    }()
    static func isNative(_ url: URL) -> Bool { [components, onboarding, debug].contains { isSame(url, $0) } }
    /// The same one of Rise's pages, whatever's after its name.
    static func isSame(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == "rise" && b.scheme?.lowercased() == "rise" && a.host?.lowercased() == b.host?.lowercased()
    }
    /// The Chrome page to load for a Rise address. Settings open on their first section Rise shows,
    /// as Chrome's first, You and Google, isn't one.
    static func page(for url: URL) -> URL {
        guard var page = swap(url, from: "rise", to: "chrome") else { return url }
        if page.host == "settings", ["", "/"].contains(page.path) { page = URL(string: "chrome://settings/privacy")! }
        return page
    }
    /// The Rise address to show for a Chrome page.
    static func address(for url: URL?) -> URL? { url.flatMap { swap($0, from: "chrome", to: "rise") } ?? url }
    private static func swap(_ url: URL, from: String, to: String) -> URL? {
        guard url.scheme?.lowercased() == from, let host = url.host?.lowercased(), hosts.contains(host),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = to
        // Shown as typed: rise://settings, not Chromium's rise://settings/.
        if to == "rise", parts.path == "/" { parts.path = "" }
        return parts.url
    }
}

/// Chromium, which draws every page (see Engine/README.md).
@MainActor enum ChromiumEngine {
    /// The application class Chromium needs, made before anything else asks for `NSApp`.
    static func makeApplication() -> NSApplication { RCApplication.shared }
    /// Starts Chromium, packaged with the app; Rise can't run without it.
    static func start() {
        let framework = Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/Chromium Framework.framework")
        // Chromium's data directly in Rise's folder, as Chrome's is in its own.
        let profile = ChromiumProfileLayout.prepare(RiseProfile.directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Rise"))
        try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        if RiseProfile.directory == nil { ChromiumFlags.prepare(profile) }
        AuthenticationDiagnostics.engine.notice("Chromium profile at \(profile.lastPathComponent, privacy: .public)")
        let packaged = FileManager.default.fileExists(atPath: framework.path)
        AuthenticationDiagnostics.startup(isolated: RiseProfile.directory != nil, packaged: packaged)
        // Extensions reach the desktop apps they unlock with, as they do in Chrome.
        if RiseProfile.directory == nil { NativeMessagingHosts.link(into: profile.appendingPathComponent("NativeMessagingHosts")) }
        // Rise's own Keychain item for its key, as Chrome has its own, once it holds the key.
        // An engine built before it could name the item (patch 0027) keeps Chromium's.
        if RiseProfile.directory == nil, (RCEngine.self as AnyObject).responds(to: #selector(RCEngine.setKeychainService(_:account:))) {
            let own = ChromiumKeychainKey.prepareRiseItem(in: ChromiumKeychainKey.LoginKeychain())
            if own { RCEngine.setKeychainService(ChromiumKeychainKey.rise.service, account: ChromiumKeychainKey.rise.account) }
            AuthenticationDiagnostics.engine.notice("Chromium key in \(own ? ChromiumKeychainKey.rise.service : ChromiumKeychainKey.chromium.service, privacy: .public)")
        }
        // A test profile is thrown away, so its key needn't outlive it in the Keychain.
        guard packaged, RCEngine.start(withCachePath: profile.path, keychain: RiseProfile.directory == nil) else {
            AuthenticationDiagnostics.engine.error("Chromium startup failed framework=\(packaged)")
            let alert = NSAlert(); alert.messageText = "Rise couldn’t start its engine"
            alert.informativeText = packaged ? "Chromium didn’t start." : "This copy of Rise has no Chromium framework."
            alert.runModal(); exit(1)
        }
        AuthenticationDiagnostics.engine.notice("Chromium ready")
    }
    static var isRunning: Bool { RCEngine.isRunning }
    static func shutdown() { RCEngine.shutdown() }
    /// Whether Chrome shows sites' notifications itself, in Notification Centre as Rise's (patch
    /// 0039): it asks Rise's prompt, and keeps Rise's choices.
    static var showsSiteNotifications: Bool {
        isRunning && (RCEngine.self as AnyObject).responds(to: #selector(RCEngine.setNotificationPermission(_:forOrigin:)))
    }
    /// Tells Chrome what a site may do with notifications, as Rise's site settings say.
    static func setNotifications(_ permission: SitePermission, origin: String) {
        guard showsSiteNotifications else { return }
        RCEngine.setNotificationPermission(permission == .allow ? 1 : permission == .block ? -1 : 0, forOrigin: origin)
    }
    static func setNotificationsAsk(_ ask: Bool) {
        guard showsSiteNotifications else { return }
        RCEngine.setNotificationsAsk(ask)
    }
    /// Whether Chrome keeps sites' allowed camera, microphone and location as Rise's site settings
    /// say (patch 0043), so a page that checks before asking, as Meet does, sees them allowed.
    static var keepsSitePermissions: Bool {
        isRunning && (RCEngine.self as AnyObject).responds(to: #selector(RCEngine.setPermissions(_:state:forOrigin:)))
    }
    /// Tells Chrome what a site may do, as Rise's site settings say.
    static func setPermission(_ permission: SitePermission, for capability: SiteCapability, origin: String) {
        let kind: RCPermission
        switch capability {
        case .camera: kind = .camera
        case .microphone: kind = .microphone
        case .location: kind = .location
        case .notifications: setNotifications(permission, origin: origin); return
        case .downloads: kind = .downloads
        case .clipboard: kind = .clipboard
        case .localNetwork: kind = .localNetwork
        case .thisMac: kind = .thisMac
        }
        guard keepsSitePermissions else { return }
        RCEngine.setPermissions(kind.rawValue, state: permission == .allow ? 1 : permission == .block ? -1 : 0, forOrigin: origin)
    }
    /// Lets the sites refused several downloads, before Rise asked for them, download again (patch
    /// 0065). Whether it's been done.
    static func forgetBlockedDownloads() -> Bool {
        guard isRunning, (RCEngine.self as AnyObject).responds(to: #selector(RCEngine.forgetBlockedDownloads)) else { return false }
        RCEngine.forgetBlockedDownloads(); return true
    }
    /// Whether Chrome takes Rise's word for which sites open a floating window of their own as their
    /// tab is left, as Meet's call does (patch 0064).
    private static var sharesAutomaticPictureInPicture: Bool {
        isRunning && (RCEngine.self as AnyObject).responds(to: #selector(RCEngine.setAutomaticPictureInPicture(_:forOrigin:unlessChosen:)))
    }
    /// `unlessChosen` leaves a site alone that Chrome's own question or settings have an answer for.
    static func setAutomaticPictureInPicture(_ permission: SitePermission, origin: String, unlessChosen: Bool) {
        guard sharesAutomaticPictureInPicture else { return }
        RCEngine.setAutomaticPictureInPicture(permission == .allow ? 1 : permission == .block ? -1 : 0, forOrigin: origin, unlessChosen: unlessChosen)
    }
    /// Chrome's own answer for the site, whoever gave it.
    static func automaticPictureInPicture(origin: String) -> SitePermission {
        guard sharesAutomaticPictureInPicture else { return .ask }
        let state = RCEngine.automaticPictureInPicture(forOrigin: origin)
        return state > 0 ? .allow : state < 0 ? .block : .ask
    }
}

/// Focusing a page's view focuses the page itself, as Chrome does: the view holding it takes no keys.
@MainActor func pageFocusTarget(_ responder: NSResponder?) -> NSResponder? { (responder as? RCBrowserView)?.focusView ?? responder }

/// A page drawn by Chromium.
@MainActor final class ChromiumPage: NSObject, WebPage, RCBrowserViewDelegate {
    let browserView: RCBrowserView
    var view: NSView { browserView }
    /// Whether the page is in a call it floats itself as its tab is left, as Meet does (patch 0064).
    var opensOwnFloatingWindow: Bool {
        browserView.responds(to: #selector(getter: RCBrowserView.opensOwnFloatingWindow)) && browserView.opensOwnFloatingWindow
    }
    /// Find in the PDFs Chromium draws itself.
    let documentFinder = DocumentFinder()
    var onChange: ((WebPageChange) -> Void)?
    var onHoverLink: ((URL?) -> Void)?
    var onOpenElsewhere: ((URL, Bool) -> Bool)?
    var onOpenInPeek: ((URL) -> Void)?
    /// The page wants to save a file; where to, or nil not to.
    var onDownload: ((RCDownload, _ suggestedName: String) -> URL?)?
    /// Takes the next download instead of `onDownload`, once.
    var nextDownload: ((RCDownload, _ suggestedName: String) -> URL?)?
    /// The page asks for these; `decide` takes whether they're allowed.
    var onPermissionRequest: ((_ capabilities: [SiteCapability], _ origin: String?, _ decide: @escaping (Bool) -> Void) -> Void)?
    var onPermissionWithdrawn: (() -> Void)?
    /// The page's request for a passkey or security key is at this step; false leaves it to Chrome's
    /// own dialog.
    var onPasskeyStep: ((PasskeyStep) -> Bool)?
    var onPasskeyEnd: (() -> Void)?
    var onEvent: ((PageEvent) -> Void)?
    private var handlers: [String: (PageMessage) -> Void] = [:]
    private var replyingHandlers: [String: (PageMessage, @escaping (Any?, String?) -> Void) -> Void] = [:]
    /// Until it's asked to load something, the page is Chromium's blank start, not a page of its own.
    private var hasLoaded = false
    private var seen: (url: URL?, title: String?, loading: Bool, back: Bool, forward: Bool, progress: Double) = (nil, nil, false, false, false, 0)

    /// A page of its own, or, given `browserView`, a window another page opened, already loading.
    /// A private window's page (`isPrivate`) keeps its cookies, cache and storage apart, in
    /// Chrome's incognito profile, which forgets them once the last private window closes.
    init(browserView: RCBrowserView? = nil, isPrivate: Bool = false) {
        self.browserView = browserView ?? RCBrowserView(frame: .zero, url: nil, offTheRecord: isPrivate)
        hasLoaded = browserView != nil
        super.init()
        self.browserView.delegate = self
        LookUpPopover.install()
        addUserScript(NativeContextMenuOverride.source, world: NativeContextMenuOverride.world,
                      mainFrameOnly: false, handlers: [])
        // Chromium zooms a pinch into the visual viewport, which only the page knows about.
        addMessageHandler("riseMagnified", world: .named("Rise.Magnify")) { [weak self] message in
            guard message.frame.isMain else { return }
            self?.magnified = message.body as? Bool ?? false
        }
        addUserScript("""
        if (window.visualViewport) {
          let magnified = false;
          const report = () => {
            const now = Math.abs(visualViewport.scale - 1) > 0.01;
            if (now !== magnified) { magnified = now; riseHandlers.riseMagnified.postMessage(now); }
          };
          visualViewport.addEventListener('resize', report);
          riseHandlers.riseMagnified.postMessage(false);
        }
        """, world: .named("Rise.Magnify"), mainFrameOnly: true, handlers: ["riseMagnified"])
    }
    private var magnified = false
    /// A private window's page; any window it opens is private too.
    var isPrivate: Bool { browserView.offTheRecord }
    /// A window this page opens itself, still its popup; returns whether Rise took it.
    var onPopup: ((_ popup: ChromiumPage, URL) -> Bool)?
    nonisolated func browserView(_ browserView: RCBrowserView, adoptPopup popup: RCBrowserView, url: URL, userGesture: Bool) -> Bool {
        MainActor.assumeIsolated { onPopup?(ChromiumPage(browserView: popup), url) ?? false }
    }
    nonisolated func browserViewDidChange(_ browserView: RCBrowserView) {
        MainActor.assumeIsolated { reportChanges() }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, didHoverLink url: URL?) {
        MainActor.assumeIsolated { onHoverLink?(url) }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, open url: URL, disposition: RCOpenDisposition, userGesture: Bool) -> Bool {
        MainActor.assumeIsolated { onOpenElsewhere?(url, disposition == .backgroundTab) ?? false }
    }
    /// An extension popup's page's size, when the engine sizes popups.
    var onPreferredSize: ((NSSize) -> Void)?
    nonisolated func browserView(_ browserView: RCBrowserView, didChangePreferredSize size: NSSize) {
        MainActor.assumeIsolated { onPreferredSize?(size) }
    }
    nonisolated func browserView(_ view: RCBrowserView, showExtensionPopup url: URL, extensionID: String,
                                 completion: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated {
            guard let browser = view.window?.windowController as? BrowserController,
                  browser.commandChromiumView === view else { completion(false); return }
            browser.showExtensionPopup(url, extensionID: extensionID, completion: completion)
        }
    }
    /// A right-click, for Rise's menu.
    var onContextMenu: ((RCContextMenu) -> Void)?
    nonisolated func browserView(_ browserView: RCBrowserView, showContextMenu menu: RCContextMenu) {
        // AppKit tracks the popup in a nested run loop. Return from Chromium's
        // IPC task first so it can process compositor and PiP frame messages
        // while the menu is open.
        let main = CFRunLoopGetMain()
        CFRunLoopPerformBlock(main, RunLoop.Mode.default.rawValue as CFString) { [weak self] in
            MainActor.assumeIsolated { self?.onContextMenu?(menu) }
        }
        CFRunLoopWakeUp(main)
    }
    /// A dialog the page asks for: `finish` takes whether it was accepted and a prompt's text.
    /// Returns the sheet showing it, or nil if it couldn't be shown (having finished it).
    var onDialog: ((PageDialog, _ finish: @escaping (Bool, String?) -> Void) -> NSWindow?)?
    private var dialog: (token: UUID, sheet: NSWindow?, completion: (Bool, String?) -> Void)?
    nonisolated func browserView(_ browserView: RCBrowserView, runDialog kind: RCDialogKind, message: String, defaultText: String,
                                 origin: URL?, completion: @escaping (Bool, String?) -> Void) {
        MainActor.assumeIsolated {
            let token = UUID()
            dialog = (token, nil, completion)
            let finish: (Bool, String?) -> Void = { [weak self] accepted, text in
                // A dialog closed for the page, below, was answered then.
                guard let self, self.dialog?.token == token else { return }
                self.dialog = nil
                completion(accepted, text)
            }
            // A page no one sees, such as a card's companion, can't be asked to stay: it would
            // keep Rise from quitting, as Chrome waits for every page to agree to leave.
            guard let onDialog else {
                finish(kind == .leave || kind == .reload, nil); return
            }
            let sheet = onDialog(PageDialog(kind: kind, message: message, defaultText: defaultText), finish)
            if dialog?.token == token { dialog?.sheet = sheet }
        }
    }
    nonisolated func browserViewDidCancelDialog(_ browserView: RCBrowserView) {
        MainActor.assumeIsolated { dismissDialog() }
    }
    /// Closes the page's dialog as cancelled: the page is going elsewhere, as Chrome closes one
    /// for a tab that navigates. The page waits for an answer until it has one.
    private func dismissDialog() {
        guard let open = dialog else { return }
        dialog = nil
        if let sheet = open.sheet { (sheet.sheetParent ?? browserView.window)?.endSheet(sheet) }
        open.completion(false, nil)
    }
    /// A site asks for a certificate to identify the person, one of `identities` (the keychain's
    /// that suit it): `finish` takes the index of the one chosen, or nil to go on without one.
    /// The page used a shortcut Rise let it try first, or had no use for one, which Rise can take.
    var onPageUsedKey: ((UInt16) -> Void)?
    var onUnusedKey: ((NSEvent) -> Bool)?
    nonisolated func browserView(_ browserView: RCBrowserView, pageUsedKeyCode keyCode: UInt16) {
        MainActor.assumeIsolated { onPageUsedKey?(keyCode) }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, handleUnusedKey event: NSEvent) -> Bool {
        MainActor.assumeIsolated { onUnusedKey?(event) ?? false }
    }
    var onChooseClientCertificate: (([SecIdentity], _ host: String, _ finish: @escaping (Int?) -> Void) -> Void)?
    /// The site's request for a certificate went away before one was chosen.
    var onClientCertificateCancelled: (() -> Void)?
    nonisolated func browserView(_ browserView: RCBrowserView, chooseClientCertificate identities: [Any], host: String,
                                 completion: @escaping (Int) -> Void) {
        MainActor.assumeIsolated {
            let identities = identities.map { ($0 as AnyObject) as! SecIdentity }
            guard let onChooseClientCertificate, !identities.isEmpty else { completion(-1); return }
            onChooseClientCertificate(identities, host) { completion($0 ?? -1) }
        }
    }
    nonisolated func browserViewDidCancelClientCertificate(_ browserView: RCBrowserView) {
        MainActor.assumeIsolated { onClientCertificateCancelled?() }
    }
    /// The page asks for files: `finish` takes those chosen, or nil.
    var onChooseFiles: ((RCFileChooserMode, _ defaultPath: String, _ finish: @escaping ([URL]?) -> Void) -> Void)?
    nonisolated func browserView(_ browserView: RCBrowserView, chooseFiles mode: RCFileChooserMode, title: String, defaultPath: String,
                                 extensions: [String], completion: @escaping ([URL]?) -> Void) {
        MainActor.assumeIsolated {
            guard let onChooseFiles else { completion(nil); return }
            onChooseFiles(mode, defaultPath, completion)
        }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, didReceiveMessage body: Any, handler: String, frame: RCFrame,
                                 reply: ((Any?, String?) -> Void)?) {
        MainActor.assumeIsolated {
            let message = PageMessage(body: body is NSNull ? NSNull() : body,
                                      frame: PageFrame(isMain: frame.isMain, origin: SitePermissions.origin(URL(string: frame.origin)), handle: frame),
                                      page: self)
            if let reply, let receive = replyingHandlers[handler] { receive(message) { reply($0, $1) } }
            else if let receive = handlers[handler] { receive(message); reply?(nil, nil) }
            else { reply?(nil, "No handler") }
        }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, destinationFor download: RCDownload, suggestedName: String) -> URL? {
        MainActor.assumeIsolated {
            if let next = nextDownload { nextDownload = nil; return next(download, suggestedName) }
            return onDownload?(download, suggestedName)
        }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, requestPermissions permissions: RCPermission, origin: String,
                                 decide: @escaping (RCPermission) -> Void) {
        MainActor.assumeIsolated {
            var capabilities: [SiteCapability] = []
            if permissions.contains(.camera) { capabilities.append(.camera) }
            if permissions.contains(.microphone) { capabilities.append(.microphone) }
            if permissions.contains(.location) { capabilities.append(.location) }
            if permissions.contains(.notifications) { capabilities.append(.notifications) }
            if permissions.contains(.downloads) { capabilities.append(.downloads) }
            if permissions.contains(.clipboard) { capabilities.append(.clipboard) }
            if permissions.contains(.localNetwork) { capabilities.append(.localNetwork) }
            if permissions.contains(.thisMac) { capabilities.append(.thisMac) }
            guard let onPermissionRequest else { decide([]); return }
            onPermissionRequest(capabilities, SitePermissions.origin(URL(string: origin))) { decide($0 ? permissions : []) }
        }
    }
    nonisolated func browserViewDidWithdrawPermissionRequest(_ browserView: RCBrowserView) {
        MainActor.assumeIsolated { onPermissionWithdrawn?() }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, show step: RCPasskeyStep) -> Bool {
        MainActor.assumeIsolated { onPasskeyStep?(PasskeyStep(step)) ?? false }
    }
    nonisolated func browserViewDidEndPasskeyRequest(_ browserView: RCBrowserView) {
        MainActor.assumeIsolated { onPasskeyEnd?() }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, willNavigate kind: RCNavigationKind) {
        MainActor.assumeIsolated {
            dismissDialog()
            onEvent?(.willNavigate(kind == .history ? .history : kind == .reload ? .reload : .newPage))
        }
    }
    nonisolated func browserViewDidFinishLoad(_ browserView: RCBrowserView) {
        MainActor.assumeIsolated { onEvent?(.finished) }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, didFailLoadWithCode code: Int, description: String, url: URL?) {
        MainActor.assumeIsolated { onEvent?(.failed(Self.errorMessage(code, description))) }
    }
    nonisolated func browserViewDidRequestClose(_ browserView: RCBrowserView) {
        MainActor.assumeIsolated { onEvent?(.closed) }
    }
    nonisolated func browserViewDidCrash(_ browserView: RCBrowserView) {
        MainActor.assumeIsolated { onEvent?(.crashed) }
    }
    nonisolated func browserView(_ browserView: RCBrowserView, openInOtherApp url: URL) {
        MainActor.assumeIsolated { onEvent?(.openInOtherApp(url)) }
    }
    /// Chromium's network errors, worded as WebKit words the common ones.
    static func errorMessage(_ code: Int, _ description: String) -> String {
        switch code {
        case -105, -137: return "A server with the specified hostname could not be found."
        case -106: return "The Internet connection appears to be offline."
        case -102, -109, -104: return "Could not connect to the server."
        case -7, -118: return "The request timed out."
        case -101, -100: return "The network connection was lost."
        case -21: return "The network connection changed."
        case -299 ... -200: return "The certificate for this server is invalid."
        default: return description.replacingOccurrences(of: "net::", with: "")
        }
    }

    func addMessageHandler(_ name: String, world: ScriptWorld, receive: @escaping (PageMessage) -> Void) {
        handlers[name] = receive
        browserView.addMessageHandler(name, world: world.name, replies: false)
    }
    func addMessageHandler(_ name: String, world: ScriptWorld, replying: @escaping (PageMessage, @escaping (Any?, String?) -> Void) -> Void) {
        replyingHandlers[name] = replying
        browserView.addMessageHandler(name, world: world.name, replies: true)
    }
    func addUserScript(_ source: String, world: ScriptWorld, mainFrameOnly: Bool, handlers: [String]) {
        browserView.addUserScript(source, world: world.name, mainFrameOnly: mainFrameOnly, handlers: handlers)
    }
    func evaluate(_ body: String, arguments: [String: Any], in frame: PageFrame?, world: ScriptWorld,
                  completion: @escaping (Result<Any?, Error>) -> Void) {
        evaluate(body, arguments: arguments, in: frame, world: world, userGesture: true, completion: completion)
    }
    func evaluate(_ body: String, arguments: [String: Any], in frame: PageFrame?, world: ScriptWorld, userGesture: Bool,
                  completion: @escaping (Result<Any?, Error>) -> Void) {
        browserView.evaluateFunctionBody(body, arguments: arguments, frame: frame?.handle as? RCFrame, world: world.name, userGesture: userGesture) { value, error in
            MainActor.assumeIsolated { completion(error.map { .failure(PageScriptError(message: $0)) } ?? .success(value)) }
        }
    }
    private func reportChanges() {
        let now = (url: url, title: title, loading: browserView.isLoading,
                   back: browserView.canGoBack, forward: browserView.canGoForward, progress: browserView.progress)
        let before = seen; seen = now
        if now.url != before.url || now.title != before.title || now.loading != before.loading
            || now.back != before.back || now.forward != before.forward { savedState = nil }
        if now.url != before.url { applyBaseBackground(); onChange?(.url) }
        if now.title != before.title { onChange?(.title) }
        if now.loading != before.loading { onChange?(.loading) }
        if now.back != before.back || now.forward != before.forward { onChange?(.navigation) }
        if now.progress != before.progress { onChange?(.progress) }
        if browserView.audible != audible { audible = browserView.audible; onChange?(.audio) }
        if browserView.isAudioMuted != muted { muted = browserView.isAudioMuted; onChange?(.muted(muted)) }
        if browserView.fullscreen != (fullscreenWindow != nil) { followFullscreen() }
    }
    private var audible = false
    /// As Rise last set it, or as the engine last reported it changed without Rise.
    private var muted = false

    var url: URL? { hasLoaded ? RisePages.address(for: browserView.url) : nil }
    var title: String? { hasLoaded ? browserView.title : nil }
    var isLoading: Bool { browserView.isLoading }
    var estimatedProgress: Double { browserView.progress }
    var canGoBack: Bool { browserView.canGoBack }
    var canGoForward: Bool { browserView.canGoForward }
    /// While an element is full screen, the page shows in a window of its own, in its own
    /// Space, as WebKit's full screen does; Rise's layout leaves it be until it's back.
    var isInNativeFullscreen: Bool { fullscreenWindow != nil }
    private var fullscreenWindow: ChromiumFullscreenWindow?
    private func followFullscreen() {
        if browserView.fullscreen, fullscreenWindow == nil {
            let window = ChromiumFullscreenWindow(showing: browserView)
            window.onLeave = { [weak self] in self?.browserView.exitFullscreen() }
            window.onClosed = { [weak self, weak window] in
                guard let self, self.fullscreenWindow === window else { return }
                self.fullscreenWindow = nil; self.onChange?(.fullscreen)
            }
            fullscreenWindow = window
            onChange?(.fullscreen)
            window.enter()
        } else if !browserView.fullscreen, let window = fullscreenWindow {
            window.leave()
        }
    }
    var isMagnified: Bool { magnified }
    var isCovered: Bool {
        get { browserView.covered }
        set { browserView.covered = newValue }
    }
    var isPlayingAudio: Bool { audible }
    var zoom: CGFloat {
        get { browserView.zoom }
        set { browserView.zoom = newValue }
    }
    func load(_ url: URL) { hasLoaded = true; applyBaseBackground(for: url); browserView.open(RisePages.page(for: url)) }
    func goBack() { browserView.goBack() }
    func goForward() { browserView.goForward() }
    func reload() { browserView.reload() }
    func reloadIgnoringCache() { browserView.reloadIgnoringCache() }
    func stopLoading() { browserView.stopLoading() }
    @discardableResult func setAudioMuted(_ muted: Bool) -> Bool {
        // Set first, so the engine's report of it isn't taken for a change made elsewhere.
        self.muted = muted; browserView.setAudioMuted(muted); return true
    }
    /// Chromium's history is tagged, so a WebKit page's saved history is never handed to it.
    private static let stateTag = Data("RiseChromium1\0".utf8)
    /// What saving reads of the page: its engine state and history, kept between saves, as the
    /// engine writes out every entry each time it's asked. A change of address, title, load or
    /// back and forward lets them go, and they're read again after `savedStateLifetime` anyway, for
    /// what changes without telling, such as where the page is scrolled to.
    private var savedState: (state: Data?, history: TabNavigationHistory?, at: CFTimeInterval)?
    static let savedStateLifetime: CFTimeInterval = 10
    private var currentSavedState: (state: Data?, history: TabNavigationHistory?) {
        if let saved = savedState, CACurrentMediaTime()-saved.at < Self.savedStateLifetime { return (saved.state, saved.history) }
        let state = browserView.navigationState.map { Self.stateTag + $0 }
        let history = browserView.navigationHistory.flatMap { value -> TabNavigationHistory? in
            guard let data = try? JSONSerialization.data(withJSONObject: value),
                  let history = try? JSONDecoder().decode(TabNavigationHistory.self, from: data) else { return nil }
            return history.validated()
        }
        savedState = (state, history, CACurrentMediaTime())
        return (state, history)
    }
    /// Reads the page afresh next time, as before quitting or letting the page sleep.
    func forgetSavedState() { savedState = nil }
    var sessionState: Data? { currentSavedState.state }
    var navigationHistory: TabNavigationHistory? { currentSavedState.history }
    var backForwardList: TabNavigationHistory? {
        guard let value = browserView.navigationHistory, let data = try? JSONSerialization.data(withJSONObject: value),
              let history = try? JSONDecoder().decode(TabNavigationHistory.self, from: data),
              history.entries.indices.contains(history.index) else { return nil }
        return history
    }
    func restoreNavigationHistory(_ history: TabNavigationHistory, fallback url: URL) -> Bool {
        guard let history = history.validated(for: url.absoluteString), let data = try? JSONEncoder().encode(history),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        hasLoaded = true
        return browserView.restoreNavigationHistory(value, fallback: url)
    }
    func restoreSession(_ data: Data, fallback url: URL) -> Bool {
        guard data.starts(with: Self.stateTag) else { return false }
        hasLoaded = true
        browserView.restoreNavigationState(data.dropFirst(Self.stateTag.count), fallback: url)
        return true
    }
    /// Rise's page tools share one world, as WebKit's default client world.
    static let toolsWorld = "Rise"
    func snapshot(width: CGFloat?) async -> NSImage? {
        guard let image = await wholeSnapshot() else { return nil }
        if let width, image.size.width > 0 { image.size = NSSize(width: width, height: image.size.height*width/image.size.width) }
        return image
    }
    /// The colour along the page's top edge as it's drawn (`PageTopColor`), nil while it isn't drawing.
    func topColor() async -> NSColor? {
        let width = browserView.bounds.width
        guard width >= 1 else { return nil }
        let image: NSImage? = await withCheckedContinuation { continuation in
            browserView.snapshotRect(NSRect(x: 0, y: PageTopColor.strip.top, width: width, height: PageTopColor.strip.height),
                                 size: NSSize(width: min(PageTopColor.pixels.width, ceil(width)), height: PageTopColor.pixels.height)) { continuation.resume(returning: $0) }
        }
        return image?.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap(PageTopColor.dominant)
    }
    var showsLiveLayers: Bool { true }
    func liveLayer(showing rect: NSRect?) -> CALayer? { browserView.liveLayerShowing(rect ?? browserView.bounds) }
    /// Only `rect` is copied from the engine's GPU process: the whole page takes long enough to see.
    func snapshot(rect: NSRect) async -> NSImage? {
        let bounds = browserView.bounds, shown = rect.intersection(bounds), scale = browserView.window?.backingScaleFactor ?? 2
        guard !shown.isEmpty else { return nil }
        // The engine's rows run top down; the view's may not.
        let top = browserView.isFlipped ? shown.minY : bounds.height-shown.maxY
        let image: NSImage? = await withCheckedContinuation { continuation in
            browserView.snapshotRect(NSRect(x: shown.minX, y: top, width: shown.width, height: shown.height),
                                     size: NSSize(width: (shown.width*scale).rounded(), height: (shown.height*scale).rounded())) { continuation.resume(returning: $0) }
        }
        image?.size = shown.size
        return image
    }
    /// A DevTools command to the page's engine, and its result.
    private func send(_ method: String, _ params: [String: Any] = [:]) async -> [String: Any]? {
        await withCheckedContinuation { continuation in
            browserView.devTools(method, params: params) { continuation.resume(returning: $0) }
        }
    }
    func devTools(_ method: String, _ params: [String: Any]) async -> [String: Any]? { await send(method, params) }
    func setKeepsVisible(_ keeps: Bool) { if browserView.keepsVisible != keeps { browserView.keepsVisible = keeps } }
    func layoutMetrics() async -> PageLayoutMetrics? {
        guard let metrics = await send("Page.getLayoutMetrics"),
              let viewport = metrics["cssVisualViewport"] as? [String: Any], let content = metrics["cssContentSize"] as? [String: Any] else { return nil }
        func number(_ dictionary: [String: Any], _ key: String) -> Double { (dictionary[key] as? NSNumber)?.doubleValue ?? 0 }
        return PageLayoutMetrics(scrollY: number(viewport, "pageY"), viewportWidth: number(viewport, "clientWidth"), viewportHeight: number(viewport, "clientHeight"),
                                 contentWidth: number(content, "width"), contentHeight: number(content, "height"))
    }
    func screenshot(clip: CGRect, scale: Double, beyondViewport: Bool) async -> Data? {
        guard clip.width > 0, clip.height > 0 else { return nil }
        let result = await send("Page.captureScreenshot", ["format": "jpeg", "quality": 85, "captureBeyondViewport": beyondViewport, "fromSurface": true,
                                                           "clip": ["x": clip.minX, "y": clip.minY, "width": clip.width, "height": clip.height, "scale": scale]])
        return (result?["data"] as? String).flatMap { Data(base64Encoded: $0) }
    }
    func capture(_ format: PageCaptureFormat) async -> Data? {
        guard let metrics = await send("Page.getLayoutMetrics"), let content = metrics["cssContentSize"] as? [String: Any],
              let width = (content["width"] as? NSNumber)?.doubleValue, let height = (content["height"] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let result: [String: Any]?
        switch format {
        case .jpeg:
            // Chromium draws at most 16,384 pixels down.
            let scale = Double(browserView.window?.backingScaleFactor ?? 2)
            result = await send("Page.captureScreenshot", ["format": "jpeg", "quality": 90, "captureBeyondViewport": true, "fromSurface": true,
                                                           "clip": ["x": 0, "y": 0, "width": width, "height": min(height, 16384/scale), "scale": 1]])
        case .pdf:
            // One page the size of the page, as it shows on screen rather than printed.
            _ = await send("Emulation.setEmulatedMedia", ["media": "screen"])
            result = await send("Page.printToPDF", ["printBackground": true, "preferCSSPageSize": false, "pageRanges": "1",
                                                    "paperWidth": width/96, "paperHeight": (height+1)/96,
                                                    "marginTop": 0, "marginBottom": 0, "marginLeft": 0, "marginRight": 0])
            _ = await send("Emulation.setEmulatedMedia", ["media": ""])
        }
        return (result?["data"] as? String).flatMap { Data(base64Encoded: $0) }
    }
    private func wholeSnapshot() async -> NSImage? {
        await withCheckedContinuation { continuation in browserView.snapshot { continuation.resume(returning: $0) } }
    }
    func evaluate(_ body: String, arguments: [String: Any], world: String?) async -> Any? {
        await withCheckedContinuation { continuation in
            browserView.evaluateFunctionBody(body, arguments: arguments, world: world ?? Self.toolsWorld) { continuation.resume(returning: $0) }
        }
    }
    func addScriptToEveryDocument(_ source: String, world: String) { browserView.addScript(toEveryDocument: source, world: world) }
    func setTheme(_ appearance: NSAppearance, background: NSColor) {
        // Each change reaches the page's renderer, so only a change is sent.
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if browserView.prefersDark?.boolValue != dark { browserView.prefersDark = NSNumber(value: dark) }
        themeBackground = background; applyBaseBackground()
    }
    private var themeBackground = NSColor.white
    /// What Chromium paints under a page that paints no background of its own: white, as Chrome
    /// has it, in Dark too, as such a page's text is black. One asking for dark gets Chromium's
    /// dark canvas instead. A blank page, with nothing on it, takes the theme's colour.
    private func applyBaseBackground(for next: URL? = nil) {
        let shown = next ?? url
        let color = shown == nil || shown?.absoluteString == "about:blank" ? themeBackground : .white
        if browserView.pageBackgroundColor != color { browserView.pageBackgroundColor = color }
    }
    func setMediaSuspended(_ suspended: Bool) {
        // Plays again only what was playing when it was held.
        Task { _ = await evaluate(Self.suspendMedia, arguments: ["suspend": suspended], world: nil) }
    }
    private static let suspendMedia = """
    for (const media of document.querySelectorAll('video, audio')) {
      if (suspend) { if (!media.paused) { media.dataset.riseSuspended = '1'; media.pause(); } }
      else if (media.dataset.riseSuspended) { delete media.dataset.riseSuspended; media.play().catch(() => {}); }
    }
    """
}
/// The window a Chromium page shows an element full screen in.
@MainActor final class ChromiumFullscreenWindow: NSWindow, NSWindowDelegate {
    /// Takes the page out of its full screen: the person left it, by Escape or the window's own
    /// button, or the window is going.
    var onLeave: (() -> Void)?
    /// Out of full screen; the page can go back where it was.
    var onClosed: (() -> Void)?
    init(showing page: NSView) {
        let start = page.window.map { $0.convertToScreen(page.convert(page.bounds, to: nil)) } ?? NSScreen.main?.frame ?? .zero
        super.init(contentRect: start, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        titleVisibility = .hidden; titlebarAppearsTransparent = true
        backgroundColor = .black; isReleasedWhenClosed = false
        collectionBehavior = [.fullScreenPrimary]; delegate = self
        let content = NSView(frame: NSRect(origin: .zero, size: start.size))
        contentView = content
        page.frame = content.bounds; page.autoresizingMask = [.width, .height]
        content.addSubview(page)
    }
    /// Going into full screen; macOS ignores a toggle until it's in.
    private var entering = false
    /// The engine's exit callback can arrive inside windowWillExitFullScreen.
    /// Never toggle again during that transition: AppKit may queue it as re-entry.
    private var exiting = false
    /// Out of full screen is where it's headed, whoever asked.
    private var wantsOut = false
    private var closed = false
    func enter() {
        makeKeyAndOrderFront(nil)
        entering = true
        toggleFullScreen(nil)
        makeFirstResponder(contentView?.subviews.first)
    }
    /// Heads out of full screen, as soon as macOS allows.
    func leave() {
        wantsOut = true
        guard !entering, !exiting, !closed else { return }
        if styleMask.contains(.fullScreen) { exiting = true; toggleFullScreen(nil) } else { finish() }
    }
    func windowDidEnterFullScreen(_ notification: Notification) {
        entering = false
        // Not from inside this notice, which macOS ignores.
        if wantsOut { DispatchQueue.main.async { [weak self] in self?.leave() } }
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        exiting = true
        // The window's own button, or Mission Control: the page goes too.
        if !wantsOut { wantsOut = true; onLeave?() }
    }
    func windowDidExitFullScreen(_ notification: Notification) { exiting = false; finish() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { entering = false; finish() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { exiting = false; finish() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Closing the temporary window leaves the video, not the browser tab.
        onLeave?(); leave()
        return false
    }
    private func finish() {
        guard !closed else { return }
        closed = true
        // The page leaves its full screen with the window, whichever went first.
        onLeave?()
        contentView?.subviews.first?.autoresizingMask = []
        onClosed?()
        orderOut(nil)
        // AppKit restores/orders the window after its did-exit delegate callback.
        // Merely hiding it here can leave a black shell above Rise. Close it on
        // the next turn, after restoration, retaining it through that final close.
        DispatchQueue.main.async { [self] in close() }
    }
    override func sendEvent(_ event: NSEvent) {
        // Escape leaves full screen before the page sees it, as in Chrome.
        if event.type == .keyDown, event.keyCode == 53 { onLeave?(); leave(); return }
        super.sendEvent(event)
    }
}
/// A Chromium page loaded out of sight with its scripts off, only to put a link the pointer
/// rests on into the cache the tab then loads it from.
@MainActor final class ChromiumPreload: NSObject, RCBrowserViewDelegate {
    private let view: RCBrowserView
    private var done: ((Bool) -> Void)?
    init(_ url: URL, size: NSSize, isPrivate: Bool = false, done: @escaping (Bool) -> Void) {
        view = RCBrowserView(frame: NSRect(origin: .zero, size: size), url: nil, offTheRecord: isPrivate)
        self.done = done
        super.init()
        view.scriptsDisabled = true; view.delegate = self
        view.setAudioMuted(true); view.open(url)
    }
    func cancel() { done = nil; view.close() }
    private func finish(_ loaded: Bool) { let done = done; self.done = nil; done?(loaded) }
    nonisolated func browserViewDidChange(_ browserView: RCBrowserView) {}
    nonisolated func browserViewDidFinishLoad(_ browserView: RCBrowserView) { MainActor.assumeIsolated { finish(true) } }
    nonisolated func browserView(_ browserView: RCBrowserView, didFailLoadWithCode code: Int, description: String, url: URL?) {
        MainActor.assumeIsolated { finish(false) }
    }
    nonisolated func browserViewDidCrash(_ browserView: RCBrowserView) { MainActor.assumeIsolated { finish(false) } }
    // Never anything more than the page: no downloads, other apps or new tabs.
    nonisolated func browserView(_ browserView: RCBrowserView, destinationFor download: RCDownload, suggestedName: String) -> URL? { nil }
    nonisolated func browserView(_ browserView: RCBrowserView, open url: URL, disposition: RCOpenDisposition, userGesture: Bool) -> Bool { true }
}
