import Foundation

enum SiteCapability: String, CaseIterable {
    case notifications, camera, microphone, location
    var title: String {
        switch self {
        case .notifications: return "Notifications"
        case .camera: return "Camera"
        case .microphone: return "Microphone"
        case .location: return "Location"
        }
    }
    var symbol: String {
        switch self {
        case .notifications: return "bell.fill"
        case .camera: return "camera.fill"
        case .microphone: return "mic.fill"
        case .location: return "location.fill"
        }
    }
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
    init(preferences: UserDefaults, remembers: Bool = true) {
        self.preferences = preferences; self.remembers = remembers
        decisions = preferences.dictionary(forKey: Self.preferenceKey) as? [String: [String: String]] ?? [:]
    }
    nonisolated static func origin(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host?.lowercased() else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(host):\(port)"
    }
    func permission(_ capability: SiteCapability, origin: String?) -> SitePermission {
        guard let origin else { return .ask }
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
        guard remembers else { return }
        preferences.set(decisions, forKey: Self.preferenceKey)
        ChromiumEngine.setPermission(value, for: capability, origin: origin)
    }
    /// Chrome keeps what sites are allowed, as Chrome does, so it's told every choice Rise keeps:
    /// a page checking before it asks then sees what Rise would answer.
    func shareChoices() {
        ChromiumEngine.setNotificationsAsk(defaultNotifications != .block)
        for (origin, site) in decisions {
            for capability in SiteCapability.allCases {
                if let value = site[capability.rawValue].flatMap(SitePermission.init(rawValue:)) {
                    ChromiumEngine.setPermission(value, for: capability, origin: origin)
                }
            }
        }
    }
    /// Forgets what the site was allowed or refused, so it's asked again; its other settings stay.
    func reset(origin: String) {
        guard var site = decisions[origin] else { return }
        for capability in SiteCapability.allCases where remembers && site[capability.rawValue] != nil {
            ChromiumEngine.setPermission(.ask, for: capability, origin: origin)
        }
        SiteCapability.allCases.forEach { site.removeValue(forKey: $0.rawValue) }
        decisions[origin] = site.isEmpty ? nil : site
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
        origin.flatMap { decisions[$0]?[capability.rawValue] } != nil
    }
    func automaticPictureInPicture(origin: String?) -> Bool {
        guard let origin else { return false }
        return decisions[origin]?["automaticPictureInPicture"] != "block"
    }
    func setAutomaticPictureInPicture(_ allowed: Bool, origin: String) {
        decisions[origin, default: [:]]["automaticPictureInPicture"] = allowed ? "allow" : "block"
        if remembers { preferences.set(decisions, forKey: Self.preferenceKey) }
    }
}
