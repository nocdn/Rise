import AppKit
import RiseCore

/// A page Rise draws itself, with no engine page behind it: `rise://components` and
/// `rise://onboarding`. Each has its own `content`, and answers for the rest of what a page does,
/// most of which only an engine's page has.
@MainActor class NativePage: WebPage {
    /// Which of Rise's own pages it is (`RisePages`).
    let address: URL
    let name: String
    let content: NSView
    init(_ address: URL, name: String, content: NSView) { self.address = address; self.name = name; self.content = content }
    var view: NSView { content }
    private(set) var url: URL?
    var title: String? { name }
    var isLoading: Bool { false }
    var estimatedProgress: Double { 1 }
    var canGoBack: Bool { false }
    var canGoForward: Bool { false }
    var isInNativeFullscreen: Bool { false }
    var isPlayingAudio: Bool { false }
    var zoom: CGFloat = 1
    var isMagnified: Bool { false }
    var isCovered = false
    var onChange: ((WebPageChange) -> Void)?
    var onEvent: ((PageEvent) -> Void)?
    var onHoverLink: ((URL?) -> Void)?
    var onOpenElsewhere: ((URL, _ background: Bool) -> Bool)?
    var onOpenInPeek: ((URL) -> Void)?

    /// What the page's own colours are drawn in, which the page bar over it takes too.
    var theme: RiseTheme { .neutral }
    /// Rise's theme has changed, or the page has just opened in it.
    func setTheme(_ theme: RiseTheme) {}

    func load(_ url: URL) {
        onEvent?(.willNavigate(.newPage))
        self.url = url
        onChange?(.url); onChange?(.title)
        DispatchQueue.main.async { [weak self] in self?.onChange?(.loading); self?.onEvent?(.finished) }
    }
    func goBack() {}
    func goForward() {}
    func reload() {}
    func reloadIgnoringCache() { reload() }
    func stopLoading() {}
    @discardableResult func setAudioMuted(_ muted: Bool) -> Bool { true }
    var sessionState: Data? { nil }
    func restoreSession(_ data: Data, fallback url: URL) -> Bool { false }
    func snapshot(width: CGFloat?) async -> NSImage? {
        guard let image = picture(of: view.bounds) else { return nil }
        guard let width, image.size.width > 0 else { return image }
        return NSImage(size: NSSize(width: width, height: image.size.height*width/image.size.width), flipped: false) { bounds in
            image.draw(in: bounds); return true
        }
    }
    var showsLiveLayers: Bool { false }
    func liveLayer(showing rect: NSRect?) -> CALayer? { nil }
    func snapshot(rect: NSRect) async -> NSImage? { picture(of: rect) }
    func capture(_ format: PageCaptureFormat) async -> Data? { nil }
    private func picture(of rect: NSRect) -> NSImage? {
        guard rect.width > 0, rect.height > 0, let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size); image.addRepresentation(rep); return image
    }
    func evaluate(_ body: String, arguments: [String: Any], world: String?) async -> Any? { nil }
    func addScriptToEveryDocument(_ source: String, world: String) {}
    func addMessageHandler(_ name: String, world: ScriptWorld, receive: @escaping (PageMessage) -> Void) {}
    func addMessageHandler(_ name: String, world: ScriptWorld, replying: @escaping (PageMessage, @escaping (Any?, String?) -> Void) -> Void) {}
    func addUserScript(_ source: String, world: ScriptWorld, mainFrameOnly: Bool, handlers: [String]) {}
    func evaluate(_ body: String, arguments: [String: Any], in frame: PageFrame?, world: ScriptWorld,
                  completion: @escaping (Result<Any?, Error>) -> Void) { completion(.success(nil)) }
    func setTheme(_ appearance: NSAppearance, background: NSColor) {
        setTheme(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .neutral)
    }
    func setMediaSuspended(_ suspended: Bool) {}
}
