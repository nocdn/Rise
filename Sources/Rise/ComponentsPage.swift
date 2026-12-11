import AppKit
import RiseCore

/// `rise://components`: every piece of Rise's interface on one page, for seeing them together. Rise
/// draws it itself, with no engine page, because what it shows are the app's own views, made as the
/// app makes them, rather than pictures or copies of them (`ComponentCatalog`).
@MainActor final class ComponentsPage: WebPage {
    let gallery = ComponentGallery()
    var view: NSView { gallery }
    private(set) var url: URL?
    var title: String? { "Components" }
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

    func load(_ url: URL) {
        onEvent?(.willNavigate(.newPage))
        self.url = url
        onChange?(.url); onChange?(.title)
        DispatchQueue.main.async { [weak self] in self?.onChange?(.loading); self?.onEvent?(.finished) }
    }
    func goBack() {}
    func goForward() {}
    /// Makes every component afresh.
    func reload() { gallery.rebuild() }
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
        gallery.appTheme = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .neutral
    }
    func setMediaSuspended(_ suspended: Bool) {}
}

@MainActor extension BrowserController {
    /// View ▸ Developer Tools ▸ Components: in the tab already showing them, or a new one.
    @objc func showComponents() {
        if let tab = tabs.first(where: { $0.url.map(RisePages.isNative) == true }) { select(tab.id); return }
        addTab(url: RisePages.components)
    }
}
