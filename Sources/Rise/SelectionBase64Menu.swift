import AppKit
import RiseCore

@MainActor extension BrowserController {
    static let base64Icon: NSImage = {
        let image = Bundle.module.url(forResource: "SelectionBase64", withExtension: "svg")
            .flatMap(NSImage.init(contentsOf:)) ?? NSImage(systemSymbolName: "qrcode", accessibilityDescription: nil)!
        image.size = NSSize(width: 16, height: 16); image.isTemplate = true
        return image
    }()

    func base64DecodeItem(for selection: String) -> NSMenuItem? {
        guard let decoded = SelectionBase64.decode(selection) else { return nil }
        let item = NSMenuItem(title: "Decode Base64", action: nil, keyEquivalent: "")
        item.image = Self.base64Icon
        let submenu = NSMenu(); submenu.autoenablesItems = false
        let copy = menuItem("Copy Decoded Value") { [weak self] in self?.copyBase64Value(decoded.value, message: SelectionBase64.decodedMessage) }
        copy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        submenu.addItem(copy)
        let preview = NSMenuItem(title: decoded.preview, action: nil, keyEquivalent: "")
        preview.isEnabled = false; submenu.addItem(preview)
        item.submenu = submenu
        return item
    }

    /// Encode: the selection as Base64, copied, or as a QR code in a card grown out of it, or out
    /// of `point` in the page, where its menu opened, if the page can't say where it is.
    func base64EncodeItem(for selection: String, in page: WebPage? = nil, at point: NSPoint? = nil) -> NSMenuItem? {
        let encoded = SelectionBase64.encode(selection), payload = SelectionQRCode.payload(selection)
        guard encoded != nil || payload != nil else { return nil }
        let item = NSMenuItem(title: "Encode", action: nil, keyEquivalent: "")
        item.image = Self.base64Icon
        let submenu = NSMenu(); submenu.autoenablesItems = false
        if let encoded {
            submenu.addItem(menuItem("Base64") { [weak self] in self?.copyBase64Value(encoded, message: SelectionBase64.encodedMessage) })
        }
        if let payload {
            let qr = menuItem(SelectionQRCode.title) { [weak self, weak page] in self?.showQRCode(payload, from: page, at: point) }
            qr.image = Self.qrCodeIcon
            submenu.addItem(qr)
        }
        item.submenu = submenu
        return item
    }

    private func copyBase64Value(_ text: String, message: String) {
        linkPasteboard.clearContents()
        guard linkPasteboard.setString(text, forType: .string) else { return }
        selectedBar.showNotice(message, image: Self.base64Icon)
    }
}
