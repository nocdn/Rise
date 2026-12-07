import UIKit

/// Keep the system's translation command, responder routing and localized title;
/// only its image changes to Rise's translation glyph at native-menu weight. Where Rise's own
/// Translate is in the menu (`SelectionTranslationMenu`), the system's goes, so there's one.
@MainActor enum SelectionMenuIcons {
    static let translation = UIImage(named: "SelectionTranslate")

    static func build(_ builder: UIMenuBuilder) {
        guard builder.system == .context else { return }
        builder.replaceChildren(ofMenu: .root) { children in
            let replaced = children.map(replacingTranslationIcon)
            return replaced.contains(where: hasRiseTranslation) ? replaced.compactMap(removingSystemTranslation) : replaced
        }
    }

    static func applying(to menu: UIMenu) -> UIMenu {
        let replaced = replacingTranslationIcon(menu) as! UIMenu
        return hasRiseTranslation(replaced) ? removingSystemTranslation(replaced) as? UIMenu ?? replaced : replaced
    }

    private static func isSystemTranslation(_ element: UIMenuElement) -> Bool {
        // WebKit supports both spellings, including on non-English systems.
        guard let command = element as? UICommand else { return false }
        return ["translate:", "_translate:"].contains(NSStringFromSelector(command.action))
    }

    private static func hasRiseTranslation(_ element: UIMenuElement) -> Bool {
        if let action = element as? UIAction { return action.identifier == SelectionTranslationMenu.identifier }
        return (element as? UIMenu)?.children.contains(where: hasRiseTranslation) ?? false
    }

    /// Without the system's Translate; a section it leaves empty goes too.
    private static func removingSystemTranslation(_ element: UIMenuElement) -> UIMenuElement? {
        if isSystemTranslation(element) { return nil }
        guard let menu = element as? UIMenu else { return element }
        let children = menu.children.compactMap(removingSystemTranslation)
        if children.count == menu.children.count, zip(children, menu.children).allSatisfy({ $0 === $1 }) { return menu }
        return children.isEmpty ? nil : menu.replacingChildren(children)
    }

    private static func replacingTranslationIcon(_ element: UIMenuElement) -> UIMenuElement {
        if let menu = element as? UIMenu {
            let children = menu.children.map(replacingTranslationIcon)
            return zip(children, menu.children).allSatisfy { $0 === $1 } ? menu : menu.replacingChildren(children)
        }
        guard isSystemTranslation(element), let command = element as? UICommand,
              let translation, command.image !== translation else { return element }
        let result = command.copy() as! UICommand
        result.image = translation
        return result
    }
}
