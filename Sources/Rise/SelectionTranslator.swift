import AppKit
import RiseCore
import SwiftUI
@preconcurrency import Translation

/// Translate on Page: the selection, translated on the Mac by Apple's Translation, which handles
/// its languages' downloads and asks before them. The text stays on the Mac.
@MainActor extension BrowserController {
    static let selectionTranslationWorld = ScriptWorld.named("Rise.SelectionTranslation")

    func translateSelection(in page: ChromiumPage) {
        guard #available(macOS 15.0, *) else {
            showMessage("Couldn’t translate the selection", "Translation needs macOS 15 or later.")
            return
        }
        Task { [weak self, weak page] in
            do {
                _ = try await SelectionTranslation.translateSelection(run: { body, arguments in
                    guard let page else { throw CancellationError() }
                    return try await withCheckedThrowingContinuation { continuation in
                        page.evaluate(body, arguments: arguments, in: nil, world: Self.selectionTranslationWorld, userGesture: false) { continuation.resume(with: $0) }
                    }
                }, translate: { texts, language in
                    guard let host = page?.view else { throw CancellationError() }
                    return try await AppleSelectionTranslator.translate(texts, from: language, in: host)
                })
            } catch is CancellationError {
            } catch {
                self?.showMessage("Couldn’t translate the selection", error.localizedDescription)
            }
        }
    }
}

@available(macOS 15.0, *)
@MainActor enum AppleSelectionTranslator {
    static func translate(_ texts: [String], from language: String?, in view: NSView) async throws -> [String] {
        let source = language.map { Locale.Language(identifier: $0) }, target = Locale.Language(identifier: SelectionTranslation.target)
        if #available(macOS 26.0, *), let source, await LanguageAvailability().status(from: source, to: target) == .installed {
            return try await results(texts, using: TranslationSession(installedSource: source, target: target))
        }
        // Otherwise a session only SwiftUI can give, which may first ask to download the languages.
        guard let content = view.window?.contentView else { throw CancellationError() }
        let operation = Operation(texts: texts, configuration: .init(source: source, target: target))
        let host = NSHostingView(rootView: Anchor(operation: operation))
        host.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
        host.setAccessibilityElement(false)
        content.addSubview(host)
        defer { host.removeFromSuperview() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { operation.wait($0) }
        } onCancel: { Task { @MainActor in operation.finish(.failure(CancellationError())) } }
    }

    nonisolated private static func results(_ texts: [String], using session: TranslationSession) async throws -> [String] {
        let responses = try await session.translations(from: texts.enumerated().map {
            TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
        })
        guard responses.count == texts.count else { throw SelectionTranslation.Failure.incomplete }
        // In the order asked, whatever order they come back in.
        var ordered = texts
        for response in responses {
            if let index = response.clientIdentifier.flatMap(Int.init), ordered.indices.contains(index) { ordered[index] = response.targetText }
        }
        return ordered
    }

    @MainActor private final class Operation {
        let texts: [String]
        let configuration: TranslationSession.Configuration
        private var continuation: CheckedContinuation<[String], Error>?
        private var result: Result<[String], Error>?
        init(texts: [String], configuration: TranslationSession.Configuration) { self.texts = texts; self.configuration = configuration }
        func wait(_ continuation: CheckedContinuation<[String], Error>) {
            if let result { continuation.resume(with: result) } else { self.continuation = continuation }
        }
        func run(_ session: TranslationSession) async {
            guard result == nil else { return }
            do { finish(.success(try await AppleSelectionTranslator.results(texts, using: session))) }
            catch { finish(.failure(error)) }
        }
        func finish(_ result: Result<[String], Error>) {
            guard self.result == nil else { return }
            self.result = result
            continuation?.resume(with: result); continuation = nil
        }
    }
    private struct Anchor: View {
        let operation: Operation
        var body: some View {
            Color.clear.translationTask(operation.configuration) { session in await operation.run(session) }
        }
    }
}
