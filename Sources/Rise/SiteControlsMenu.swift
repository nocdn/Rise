import AppKit

/// The site controls: the menu under the page bar's settings button, and under the same button in
/// developer mode's bar, with what Rise can do with the page and its site.
@MainActor extension BrowserController {
    /// The button the site controls open from: developer mode's while its bar shows, or the page bar's.
    var siteControlsButton: ChromeButton {
        !showsPeekBar && selectedTab?.developer == true ? developerSiteControls : selectedBar.settingsButton
    }
    /// Opens the menu from the selected page's bar, which stays as if hovered while it shows.
    func siteMenu() {
        guard commandTab != nil else { return }
        permissionCoordinator.cancel(); siteInfoPopover.close(); historySwipe.cancel()
        let bar = selectedBar, button = siteControlsButton
        // The button shows only once the page has an address, and may not be laid out yet.
        bar.layoutSubtreeIfNeeded()
        bar.holdsHover = true; button.holdsHover = true; siteControlsBar = bar
        // 4 pt clear of the button: macOS puts the menu's edge 5 pt above the point it's given.
        presentContextMenu(makeSiteControlsMenu(), NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY+9 : -9), button)
        bar.holdsHover = false; button.holdsHover = false; siteControlsBar = nil
    }

    func makeSiteControlsMenu() -> NSMenu {
        let menu = NSMenu(), url = commandTab?.url, site = AdBlocker.site(of: url)
        menu.autoenablesItems = false
        // These have their icons, as in every menu, so a divider goes between them and the rest.
        if let url, url.absoluteString != "about:blank" {
            let picker = NSSharingServicePicker(items: [url])
            sharingPicker = picker
            menu.addItem(picker.standardShareMenuItem)
            if let airDrop = AirDropMenuItem.make(for: [url], in: { [weak self] in self?.window }) { menu.addItem(airDrop) }
        }
        let capture = submenuItem("Capture Whole Page", [("JPEG", PageCaptureFormat.jpeg), ("PDF", .pdf)].map { title, format in
            menuItem(title) { [weak self] in self?.captureWholePage(format) }
        })
        capture.isEnabled = url != nil
        menu.addItem(capture)
        menu.addItem(.separator())

        let blocking = menuItem("Block Ads and Trackers", checked: adBlocker.isBlocking(on: url)) { [weak self] in self?.toggleAdBlockingHere() }
        // Only a web page has a site to turn it off for, unless it's off everywhere.
        blocking.isEnabled = !adBlocker.enabled || site != nil
        menu.addItem(blocking)
        menu.addItem(.separator())

        if ChromiumEngine.isRunning, let id = Self.webStoreExtensionID(url), !isExtensionInstalled(id) {
            menu.addItem(menuItem("Add to Rise") { [weak self] in self?.addFromWebStore(id) })
        }
        menu.addItem(makeExtensionsItem())
        if let origin = SitePermissions.origin(url) {
            for capability in Self.siteControlCapabilities where sitePermissions.hasDecision(capability, origin: origin) {
                menu.addItem(makePermissionItem(capability, origin: origin))
            }
        }
        let keyFirst = menuItem("Use Security Key First", checked: securityKeyFirst.isOn(for: url)) { [weak self] in self?.toggleSecurityKeyFirst() }
        let settings = submenuItem("Site Settings", [keyFirst, .separator()] + SiteData.allCases.map { data in
            menuItem(data.title) { [weak self] in self?.clearSiteData(data) }
        })
        settings.isEnabled = site != nil
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(menuItem("More Site Controls…") { [weak self] in self?.moreSiteControls() })
        return menu
    }

    /// What a site can be let use from its controls, shown there once it has been answered.
    static let siteControlCapabilities: [SiteCapability] = [.camera, .microphone, .location, .downloads, .clipboard, .localNetwork, .thisMac]

    private func submenuItem(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: ""), submenu = NSMenu(title: title)
        items.forEach(submenu.addItem)
        item.submenu = submenu
        return item
    }

    /// Every extension, to run; which are pinned to the page bar; and getting and managing them.
    private func makeExtensionsItem() -> NSMenuItem {
        let actions = extensionActions, pinned = pinnedExtensions
        var items = actions.map { action in
            let id = action.extensionID
            let item = menuItem(action.name) { [weak self] in self?.runExtension(id) }
            let icon = action.icon(forTab: commandChromiumView)?.copy() as? NSImage
            icon?.size = NSSize(width: 16, height: 16)
            item.showIcon(icon ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil))
            return item
        }
        if !actions.isEmpty {
            items.append(.separator())
            items.append(submenuItem("Pinned", actions.map { action in
                let id = action.extensionID, isPinned = pinned.contains(id)
                return menuItem(action.name, checked: isPinned) { [weak self] in self?.setExtension(id, pinned: !isPinned) }
            }))
        }
        items.append(menuItem("Get Extensions…") { [weak self] in
            self?.addTab(url: URL(string: "https://chromewebstore.google.com/category/extensions")!)
        })
        if ChromiumEngine.isRunning { items.append(menuItem("Manage Extensions…") { [weak self] in self?.showExtensions() }) }
        return submenuItem("Extensions", items)
    }

    /// Whether a site may use `capability`: asking each time, allowed or blocked.
    func makePermissionItem(_ capability: SiteCapability, origin: String) -> NSMenuItem {
        let thisTime = sitePermissions.isThisTime(capability, origin: origin), current = sitePermissions.permission(capability, origin: origin)
        var items = SitePermission.allCases.map { permission in
            menuItem(permission == .ask ? "Ask Every Time" : permission == .allow ? "Allow" : "Block", checked: !thisTime && current == permission) { [weak self] in
                self?.setSitePermission(permission, for: capability, origin: origin)
            }
        }
        // As the prompt let it, until the site's closed.
        if thisTime { items.insert(menuItem("Allow This Time", checked: true) {}, at: 1) }
        return submenuItem(capability.title, items)
    }
}
