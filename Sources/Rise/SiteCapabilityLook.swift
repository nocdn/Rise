import AppKit

extension SiteCapability {
    /// Its icon in the address bar and the prompt.
    var tablerIcon: String {
        switch self {
        case .notifications: return TablerIcon.bellWithClapper
        case .camera: return TablerIcon.camera
        case .microphone: return TablerIcon.microphone
        case .location: return TablerIcon.mapPin
        case .downloads: return TablerIcon.download
        case .clipboard: return TablerIcon.clipboard
        case .localNetwork: return TablerIcon.wifi
        case .thisMac: return TablerIcon.laptop
        }
    }
    /// Its colour in the prompt, deeper on light and brighter on dark: the camera green and the
    /// microphone orange, as macOS's own recording lights are, location blue, notifications red,
    /// downloads teal, the clipboard pink, and what's on the network or this Mac slate.
    func accent(_ theme: RiseTheme) -> NSColor {
        let dark = theme.isDark
        switch self {
        case .camera: return NSColor(hex: dark ? 0x4CD173 : 0x1A9E4B)
        case .microphone: return NSColor(hex: dark ? 0xFFA23A : 0xE07800)
        case .location: return NSColor(hex: dark ? 0x4DA3FF : 0x0A72E8)
        case .notifications: return NSColor(hex: dark ? 0xFF6B6B : 0xE5383B)
        case .downloads: return NSColor(hex: dark ? 0x4FCFD6 : 0x0E8F9C)
        case .clipboard: return NSColor(hex: dark ? 0xFF8DC3 : 0xD23F8B)
        case .localNetwork, .thisMac: return NSColor(hex: dark ? 0xA3B4CC : 0x5A6B85)
        }
    }
    /// Its colour on a permission's card, in the picture and on Allow. As above but for
    /// notifications, whose red would read as a warning there.
    func hue(_ theme: RiseTheme) -> NSColor {
        self == .notifications ? NSColor(hex: theme.isDark ? 0xA99BFF : 0x6A55E0) : accent(theme)
    }
}
