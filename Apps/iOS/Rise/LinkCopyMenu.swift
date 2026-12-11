import UIKit
import WebKit

/// A held link's Copy Link, for one that writes an email, rings or texts a number or shows a
/// place, becomes Copy Email Address, Copy Phone Number, Copy Coordinates or Copy Address, with
/// an icon of its own, copying that alone (`LinkCopy`), as the Mac's menu does.
@MainActor enum LinkCopyMenu {
    /// WebKit's Copy for a link, which is Copy Link; an image's own Copy is Rise's by now.
    static let copyIdentifier = UIAction.Identifier("WKElementActionTypeCopy")
    static let identifier = UIAction.Identifier("dev.bartosz.Rise.copyLinkTarget")

    /// Encode follows Copy Link, for the link itself, as the selection's menu has it for text.
    static func menu(_ menu: UIMenu, link: URL?, in page: WKWebView? = nil) -> UIMenu {
        guard let link else { return menu }
        let copy = LinkCopy(link), text = copy.text
        // A script run by the page isn't something to hand anyone.
        let encode = link.scheme?.lowercased() == "javascript" ? nil : SelectionBase64Menu.encodeMenu(for: link.absoluteString, in: page)
        guard text != nil || encode != nil else { return menu }
        var found = false
        func swap(_ elements: [UIMenuElement]) -> [UIMenuElement] {
            elements.flatMap { element -> [UIMenuElement] in
                if let menu = element as? UIMenu { return [menu.replacingChildren(swap(menu.children))] }
                guard let action = element as? UIAction, action.title == "Copy Link" || action.identifier == copyIdentifier else { return [element] }
                defer { found = true }
                let replacement: UIMenuElement = text.map { self.action(copy, text: $0) } ?? action
                return [replacement]+(found ? [] : [encode].compactMap { $0 })
            }
        }
        let children = swap(menu.children)
        if found { return menu.replacingChildren(children) }
        // Where WebKit offered no Copy at all, they go at the end in a section of their own.
        let section = (text.map { [action(copy, text: $0)] } ?? [])+[encode].compactMap { $0 }
        return menu.replacingChildren(children+[UIMenu(options: .displayInline, children: section)])
    }
    private static func action(_ copy: LinkCopy, text: String) -> UIAction {
        UIAction(title: copy.title, image: UIImage(systemName: copy.symbol), identifier: identifier) { _ in UIPasteboard.general.string = text }
    }
}
