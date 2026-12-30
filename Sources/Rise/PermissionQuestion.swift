import AppKit

/// What a site asks to use, in as few words as say it: a question ending in "?", and a shorter one
/// for over the site's name.
struct PermissionQuestion {
    let heading: String, message: String, asks: String, host: String
    let capabilities: [SiteCapability]
    /// A site's name on its card.
    static func host(of origin: String) -> String { URL(string: origin)?.host ?? origin }
    init(host: String, capabilities: [SiteCapability]) {
        let (subject, use): (String, String)
        if Set(capabilities) == [.camera, .microphone] { (subject, use) = ("Camera and microphone", "use your camera and mic") }
        else {
            switch capabilities.first ?? .camera {
            case .notifications: (subject, use) = ("Notification", "send notifications")
            case .location: (subject, use) = ("Location", "use your location")
            case .camera: (subject, use) = ("Camera", "use your camera")
            case .microphone: (subject, use) = ("Microphone", "use your microphone")
            case .downloads: (subject, use) = ("Download", "download several files")
            case .clipboard: (subject, use) = ("Clipboard", "read your clipboard")
            case .localNetwork: (subject, use) = ("Local network", "connect to devices on your network")
            case .thisMac: (subject, use) = ("Local app", "connect to apps on your Mac")
            }
        }
        switch capabilities.first {
        case .notifications: asks = "Get notifications?"
        case .downloads, .clipboard, .localNetwork, .thisMac: asks = use.prefix(1).uppercased()+use.dropFirst()+"?"
        default: asks = "Use your \(subject.lowercased())?"
        }
        heading = "\(subject) permissions"; message = "Let \(host) \(use)?"; self.host = host
        self.capabilities = capabilities
    }
}
