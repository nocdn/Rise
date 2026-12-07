import UIKit
import WebKit

/// Translate: the selection menu's item, just after Copy, that rewrites the selected text on the page
/// in English (`SelectionTranslation`), in place of the system's Translate, which only shows it.
@MainActor enum SelectionTranslationMenu {
    static let identifier = UIAction.Identifier("dev.bartosz.Rise.translateSelection")
    static let menuIdentifier = UIMenu.Identifier("dev.bartosz.Rise.translateSelectionSection")

    static func build(_ builder: UIMenuBuilder, in page: WKWebView) {
        guard builder.system == .context, SelectionTranslation.offers(SelectionTimeMenu.rawSelection(in: page)) else { return }
        let action = UIAction(title: "Translate", image: SelectionMenuIcons.translation ?? UIImage(systemName: "translate"),
                              identifier: identifier) { [weak page] _ in
            if let page { translate(in: page) }
        }
        let menu = UIMenu(identifier: menuIdentifier, options: .displayInline, children: [action])
        if builder.menu(for: .standardEdit) != nil { builder.insertSibling(menu, afterMenu: .standardEdit) }
        else { builder.insertChild(menu, atStartOfMenu: .root) }
    }

    static func translate(in page: WKWebView) {
        guard #available(iOS 18.0, *) else { return }
        let frame = SelectionTimeMenu.selectionFrame(in: page)
        Task { [weak page] in
            do {
                let count = try await SelectionTranslation.translateSelection(run: { body, arguments in
                    guard let page else { throw CancellationError() }
                    return try await page.callAsyncJavaScript(body, arguments: arguments, in: frame, contentWorld: SelectionTimeMenu.world)
                }, translate: { texts, language in
                    guard let presenter = page.flatMap(presenter) else { throw CancellationError() }
                    return try await ApplePageTranslator.translate(texts, from: language, in: presenter)
                })
                if count > 0 { UISelectionFeedbackGenerator().selectionChanged() }
            } catch is CancellationError {
            } catch {
                guard let presenter = page.flatMap(presenter) else { return }
                let alert = UIAlertController(title: "Couldn’t translate the selection", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                presenter.present(alert, animated: true)
            }
        }
    }

    private static func presenter(of page: WKWebView) -> UIViewController? {
        guard var controller = page.window?.rootViewController else { return nil }
        while let presented = controller.presentedViewController, !presented.isBeingDismissed { controller = presented }
        return controller
    }
}
