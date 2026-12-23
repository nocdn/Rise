import AppKit
import RiseCore

/// `rise://components`: every piece of Rise's interface on one page, for seeing them together. Rise
/// draws it itself, with no engine page, because what it shows are the app's own views, made as the
/// app makes them, rather than pictures or copies of them (`ComponentCatalog`).
@MainActor final class ComponentsPage: NativePage {
    let gallery = ComponentGallery()
    init() { super.init(RisePages.components, name: "Components", content: gallery) }
    override var theme: RiseTheme { gallery.theme }
    override func setTheme(_ theme: RiseTheme) { gallery.appTheme = theme }
    /// Makes every component afresh.
    override func reload() { gallery.rebuild() }
}

@MainActor extension BrowserController {
    /// View ▸ Developer Tools ▸ Components: in the tab already showing them, or a new one.
    @objc func showComponents() { showNativePage(RisePages.components) }
    /// The tab already showing one of the pages Rise draws, or a new one.
    func showNativePage(_ url: URL) {
        if let tab = tabs.first(where: { $0.url.map { RisePages.isSame($0, url) } == true }) { select(tab.id); return }
        addTab(url: url)
    }
}
