import AppKit

extension SiteCapability {
    /// Its icon in the address bar and the prompt.
    var tablerIcon: String {
        switch self {
        case .notifications: return TablerIcon.bellWithClapper
        case .camera: return TablerIcon.camera
        case .microphone: return TablerIcon.microphone
        case .location: return TablerIcon.mapPin
        }
    }
    /// Its colour in the prompt, deeper on light and brighter on dark: the camera green and the
    /// microphone orange, as macOS's own recording lights are, location blue and notifications red.
    func accent(_ theme: RiseTheme) -> NSColor {
        let dark = theme.isDark
        switch self {
        case .camera: return NSColor(hex: dark ? 0x4CD173 : 0x1A9E4B)
        case .microphone: return NSColor(hex: dark ? 0xFFA23A : 0xE07800)
        case .location: return NSColor(hex: dark ? 0x4DA3FF : 0x0A72E8)
        case .notifications: return NSColor(hex: dark ? 0xFF6B6B : 0xE5383B)
        }
    }
}
