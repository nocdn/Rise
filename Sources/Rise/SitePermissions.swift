import Foundation

enum SiteCapability: String, CaseIterable {
    /// `downloads` is several files from one click, and `thisMac` the apps running on it, which
    /// Chrome has a site ask for apart from other devices.
    case notifications, camera, microphone, location, downloads, clipboard, localNetwork, thisMac
    var title: String {
        switch self {
        case .notifications: return "Notifications"
        case .camera: return "Camera"
        case .microphone: return "Microphone"
        case .location: return "Location"
        case .downloads: return "Multiple Downloads"
        case .clipboard: return "Clipboard"
        case .localNetwork: return "Local Network"
        case .thisMac: return "Apps on This Mac"
        }
    }
    var symbol: String {
        switch self {
        case .notifications: return "bell.fill"
        case .camera: return "camera.fill"
        case .microphone: return "mic.fill"
        case .location: return "location.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .clipboard: return "list.clipboard.fill"
        case .localNetwork: return "network"
        case .thisMac: return "laptopcomputer"
        }
    }
    /// A page asks for these by itself as it loads, so a no is kept: it would ask again every time.
    /// The site controls change it.
    var keepsRefusal: Bool { self == .localNetwork || self == .thisMac }
}
enum SitePermission: String, CaseIterable {
    case ask, allow, block
    var subtitle: String { self == .allow ? "Allowed" : self == .block ? "Blocked" : "Ask" }
}

/// Decisions are scoped to the requesting security origin, including its port.
/// Changing a site's preference never grants another frame or another site access.
@MainActor final class SitePermissions {
    static let preferenceKey = "Rise.SitePermissions"
    static let notificationDefaultKey = "Rise.NotificationPermission"
    private let preferences: UserDefaults
    private var decisions: [String: [String: String]]
    /// A private window's go by what's been decided, but what's decided there lasts only while it's
    /// open: it isn't saved, nor told to Chrome's own profile.
    private let remembers: Bool
    /// Chrome's answer for whether a site's own floating window may open by itself, and Rise's to it.
    var chromesPictureInPicture: (String) -> SitePermission = { ChromiumEngine.automaticPictureInPicture(origin: $0) }
    var tellChromePictureInPicture: (SitePermission, String, _ unlessChosen: Bool) -> Void = { ChromiumEngine.setAutomaticPictureInPicture($0, origin: $1, unlessChosen: $2) }
    /// What sites were let use only for now, by what they were let use: until the site they were on,
    /// `site`, is no longer open.
    private struct Passing { var site: String?, capabilities: Set<SiteCapability> }
    private var passing: [String: Passing] = [:]
    /// Those, kept so that a Rise that quit, or crashed, takes them back from Chrome as it next starts.
    static let passingKey = "Rise.SitePermissionsThisTime"
    /// Chrome's own record of what a site may do, which its asking leaves at allowed.
    var tellChrome: (SitePermission, SiteCapability, String) -> Void = { ChromiumEngine.setPermission($0, for: $1, origin: $2) }
    /// Whether Chrome let go of the sites it blocked from downloading before Rise asked for them.
    var forgetBlockedDownloads: () -> Bool = { ChromiumEngine.forgetBlockedDownloads() }
    static let forgotBlockedDownloadsKey = "Rise.ForgotBlockedDownloads"
    /// A site's answers have changed.
    var onChange: (() -> Void)?
    init(preferences: UserDefaults, remembers: Bool = true) {
        self.preferences = preferences; self.remembers = remembers
        decisions = preferences.dictionary(forKey: Self.preferenceKey) as? [String: [String: String]] ?? [:]
    }
    nonisolated static func origin(_ url: URL?) -> String? {
        // The page for trying permissions has its own, so the site controls work there too.
        if let url, RisePages.isSame(url, RisePages.debug) { return RisePages.debugOrigin }
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host?.lowercased() else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(host):\(port)"
    }
    func permission(_ capability: SiteCapability, origin: String?) -> SitePermission {
        guard let origin else { return .ask }
        if isThisTime(capability, origin: origin) { return .allow }
        guard let value = decisions[origin]?[capability.rawValue] else { return capability == .notifications ? defaultNotifications : .ask }
        return SitePermission(rawValue: value) ?? .ask
    }
    var defaultNotifications: SitePermission {
        get { preferences.string(forKey: Self.notificationDefaultKey) == "block" ? .block : .ask }
        set {
            preferences.set(newValue == .block ? "block" : "ask", forKey: Self.notificationDefaultKey)
            ChromiumEngine.setNotificationsAsk(newValue != .block)
        }
    }
    func set(_ value: SitePermission, for capability: SiteCapability, origin: String) {
        decisions[origin, default: [:]][capability.rawValue] = value.rawValue
        defer { onChange?() }
        guard remembers else { return }
        if passing[origin]?.capabilities.remove(capability) != nil { savePassing() }
        shareCalls(origin)
        preferences.set(decisions, forKey: Self.preferenceKey)
        tellChrome(value, capability, origin)
    }
    /// Chrome keeps what sites are allowed, as Chrome does, so it's told every choice Rise keeps:
    /// a page checking before it asks then sees what Rise would answer.
    func shareChoices() {
        ChromiumEngine.setNotificationsAsk(defaultNotifications != .block)
        // Once, before the choices below, which may block some again.
        if !preferences.bool(forKey: Self.forgotBlockedDownloadsKey), forgetBlockedDownloads() { preferences.set(true, forKey: Self.forgotBlockedDownloadsKey) }
        // Anything let only for last time is over; what's been decided since says otherwise below.
        for (origin, names) in preferences.dictionary(forKey: Self.passingKey) as? [String: [String]] ?? [:] {
            names.compactMap(SiteCapability.init(rawValue:)).forEach { tellChrome(.ask, $0, origin) }
        }
        preferences.removeObject(forKey: Self.passingKey)
        for (origin, site) in decisions {
            switch site[Self.pictureInPictureKey] {
            case "block": tellChromePictureInPicture(.block, origin, false)
            case "allow": tellChromePictureInPicture(.allow, origin, true)
            default: shareCalls(origin)
            }
            for capability in SiteCapability.allCases {
                if let value = site[capability.rawValue].flatMap(SitePermission.init(rawValue:)) {
                    tellChrome(value, capability, origin)
                }
            }
        }
    }
    /// Forgets what the site was allowed or refused, or only some of it, so it's asked again; its
    /// other settings stay.
    func reset(origin: String, _ capabilities: [SiteCapability] = SiteCapability.allCases) {
        defer { onChange?() }
        endThisTime(for: origin, capabilities)
        guard var site = decisions[origin] else { return }
        for capability in capabilities where remembers && site[capability.rawValue] != nil {
            tellChrome(.ask, capability, origin)
        }
        capabilities.forEach { site.removeValue(forKey: $0.rawValue) }
        decisions[origin] = site.isEmpty ? nil : site
        if remembers { shareCalls(origin) }
        if remembers { preferences.set(decisions, forKey: Self.preferenceKey) }
    }
    /// Every site's decision for each capability, by site.
    var decidedSites: [(origin: String, capability: SiteCapability, permission: SitePermission)] {
        decisions.keys.sorted().flatMap { origin in
            SiteCapability.allCases.compactMap { capability in
                decisions[origin]?[capability.rawValue].flatMap(SitePermission.init(rawValue:)).map { (origin, capability, $0) }
            }
        }
    }
    func hasDecision(_ capability: SiteCapability, origin: String?) -> Bool {
        origin.flatMap { decisions[$0]?[capability.rawValue] } != nil || isThisTime(capability, origin: origin)
    }

    // MARK: Allow This Time

    func isThisTime(_ capability: SiteCapability, origin: String?) -> Bool { origin.flatMap { passing[$0] }?.capabilities.contains(capability) == true }
    /// Lets `origin` use what it asked for until no page of `site`, the one it asked on, is open.
    /// What it's already allowed for good stays so.
    func allowThisTime(_ capabilities: [SiteCapability], origin: String, site: String?) {
        guard remembers else { capabilities.forEach { set(.allow, for: $0, origin: origin) }; return }
        let new = capabilities.filter { permission($0, origin: origin) != .allow }
        guard !new.isEmpty else { return }
        passing[origin, default: Passing(site: site, capabilities: [])].capabilities.formUnion(new)
        shareCalls(origin); savePassing(); onChange?()
    }
    /// Takes back what was let for this time from the sites that aren't among those `open`.
    func endThisTime(open: () -> Set<String>) {
        guard !passing.isEmpty else { return }
        let open = open()
        for (origin, one) in passing where !open.contains(origin) && one.site.map(open.contains) != true { endThisTime(for: origin) }
    }
    private func endThisTime(for origin: String, _ capabilities: [SiteCapability] = SiteCapability.allCases) {
        guard let over = passing[origin]?.capabilities.intersection(capabilities), !over.isEmpty else { return }
        passing[origin]?.capabilities.subtract(over)
        for capability in over { tellChrome(permission(capability, origin: origin), capability, origin) }
        shareCalls(origin); savePassing(); onChange?()
    }
    private func savePassing() {
        passing = passing.filter { !$0.value.capabilities.isEmpty }
        preferences.set(passing.mapValues { $0.capabilities.map(\.rawValue).sorted() }, forKey: Self.passingKey)
        preferences.set(decisions, forKey: Self.preferenceKey)
    }

    private static let pictureInPictureKey = "automaticPictureInPicture"
    /// The one switch for what opens by itself as the site's tab is left: Rise's floating video, and
    /// a floating window of the site's own, as Meet's call has. On, unless it's been turned off here
    /// or Chrome has a no from its own question or settings.
    func automaticPictureInPicture(origin: String?) -> Bool {
        guard let origin else { return false }
        return decisions[origin]?[Self.pictureInPictureKey] != "block" && chromesPictureInPicture(origin) != .block
    }
    func setAutomaticPictureInPicture(_ allowed: Bool, origin: String) {
        decisions[origin, default: [:]][Self.pictureInPictureKey] = allowed ? "allow" : "block"
        guard remembers else { return }
        preferences.set(decisions, forKey: Self.preferenceKey)
        tellChromePictureInPicture(allowed ? .allow : .block, origin, false)
    }
    /// With the switch on, as it is from the start, a site let use the camera or microphone opens its
    /// call's window without Chrome asking again over it. Marked as Rise's own doing ("calls"), so
    /// it's taken back once the site has neither.
    private func shareCalls(_ origin: String) {
        let site = decisions[origin] ?? [:], choice = site[Self.pictureInPictureKey]
        let calls = [SiteCapability.camera, .microphone].contains { site[$0.rawValue] == SitePermission.allow.rawValue || isThisTime($0, origin: origin) }
        if calls, choice == nil || choice == "calls" {
            decisions[origin, default: [:]][Self.pictureInPictureKey] = "calls"
            tellChromePictureInPicture(.allow, origin, true)
        } else if !calls, choice == "calls" {
            decisions[origin]?[Self.pictureInPictureKey] = nil
            if decisions[origin]?.isEmpty == true { decisions[origin] = nil }
            if chromesPictureInPicture(origin) == .allow { tellChromePictureInPicture(.ask, origin, false) }
        }
    }
}
