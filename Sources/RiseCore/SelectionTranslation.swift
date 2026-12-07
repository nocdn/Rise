import Foundation
import NaturalLanguage

/// Translate on Page (Mac) and Translate (iPhone): the selected text, rewritten where it stands
/// in English. Each selected run of a text node is translated on its own, as the iPhone's whole-page
/// translation does, so links, emphasis and the page's own elements stay as they were; only the
/// selected part of a node at either end is replaced. Nothing is kept once the page is gone.
public enum SelectionTranslation {
    public static let target = "en"

    /// The selection's language, as far as it can be told, or nil when it can't be. English is
    /// returned too, so a caller can leave out an item that would translate it into itself.
    public static func language(of text: String) -> String? {
        let sample = String(text.prefix(4000))
        guard sample.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              language != .undetermined, confidence >= 0.5 else { return nil }
        // Characters both scripts share read as either; text Simplified would leave as it is, is
        // Simplified, the more widely installed of the two.
        if language == .traditionalChinese,
           sample.applyingTransform(StringTransform("Hant-Hans"), reverse: false) == sample { return NLLanguage.simplifiedChinese.rawValue }
        return language.rawValue
    }

    /// Whether the selection is worth offering to translate: some letters, not already in English.
    public static func offers(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else { return false }
        guard let language = language(of: trimmed) else { return true }
        return Locale.Language(identifier: language).languageCode?.identifier != target
    }

    /// Defines `riseSelectionTranslation` in the world it runs in, once: `take()` returns the
    /// selection's runs as `{token, texts}` (or null), `apply(token, texts)` writes their
    /// translations back, keeping each run's own leading and trailing space, and returns how many it
    /// wrote. A run the page changed meanwhile is left alone.
    public static let script = #"""
    if (!globalThis.riseSelectionTranslation) {
      const skip = 'script,style,noscript,textarea,input,select,option,svg,math,[contenteditable]:not([contenteditable="false"])';
      let pending = null;
      globalThis.riseSelectionTranslation = {
        take() {
          const selection = getSelection();
          if (!selection || !selection.rangeCount || selection.isCollapsed) return null;
          const runs = [];
          for (let i = 0; i < selection.rangeCount; i++) {
            const range = selection.getRangeAt(i);
            let root = range.commonAncestorContainer;
            if (root.nodeType === Node.TEXT_NODE) root = root.parentNode;
            if (!root) continue;
            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
              acceptNode(node) {
                if (!range.intersectsNode(node)) return NodeFilter.FILTER_REJECT;
                const parent = node.parentElement;
                return !parent || parent.closest(skip) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
              }
            });
            while (walker.nextNode()) {
              const node = walker.currentNode;
              const start = node === range.startContainer ? range.startOffset : 0;
              const end = node === range.endContainer ? range.endOffset : node.data.length;
              const original = node.data.slice(start, end);
              if (!/\p{L}/u.test(original)) continue;
              runs.push({node, start, end, original});
              if (runs.length >= 2000) break;
            }
          }
          if (!runs.length) return null;
          const token = String(Date.now()) + Math.random().toString(36).slice(2);
          pending = {token, runs};
          return {token, texts: runs.map(run => run.original.trim())};
        },
        apply(token, texts) {
          if (!pending || pending.token !== token || texts.length !== pending.runs.length) return 0;
          const runs = pending.runs; pending = null;
          let written = 0;
          // From the last, so an earlier run in the same node keeps its offsets.
          for (let i = runs.length - 1; i >= 0; i--) {
            const run = runs[i], text = texts[i];
            if (!run.node.isConnected || typeof text !== 'string' || !text.trim()) continue;
            if (run.node.data.slice(run.start, run.end) !== run.original) continue;
            const leading = run.original.match(/^\s*/)[0], trailing = run.original.match(/\s*$/)[0];
            run.node.data = run.node.data.slice(0, run.start) + leading + text.trim() + trailing + run.node.data.slice(run.end);
            written++;
          }
          if (written) getSelection()?.removeAllRanges();
          return written;
        }
      };
    }
    """#

    public static let takeBody = script + "\nreturn globalThis.riseSelectionTranslation.take();"
    public static let applyBody = script + "\nreturn globalThis.riseSelectionTranslation.apply(token, texts);"

    /// The selection's runs, as `take()` gave them.
    public struct Runs {
        public let token: String
        public let texts: [String]
        public init?(_ value: Any?) {
            guard let body = value as? [String: Any], let token = body["token"] as? String,
                  let texts = body["texts"] as? [String], !texts.isEmpty else { return nil }
            self.token = token; self.texts = texts
        }
        /// The language to translate from: the whole selection's, as one text tells it better than its runs.
        public var language: String? { SelectionTranslation.language(of: texts.joined(separator: " ")) }
    }

    public enum Failure: LocalizedError {
        case nothingSelected, incomplete
        public var errorDescription: String? {
            switch self {
            case .nothingSelected: "Select some text on the page to translate it."
            case .incomplete: "The translation was incomplete. Please try again."
            }
        }
    }

    /// Takes the selection, translates its runs with `translate` and writes them back, by `run`
    /// (a page's evaluation of a function body with its arguments). Returns how many runs changed.
    @MainActor public static func translateSelection(
        run: @MainActor (String, [String: Any]) async throws -> Any?,
        translate: @MainActor ([String], String?) async throws -> [String]
    ) async throws -> Int {
        guard let runs = Runs(try await run(takeBody, [:])) else { throw Failure.nothingSelected }
        let results = try await translate(runs.texts, runs.language)
        guard results.count == runs.texts.count else { throw Failure.incomplete }
        return (try await run(applyBody, ["token": runs.token, "texts": results]) as? NSNumber)?.intValue ?? 0
    }
}
