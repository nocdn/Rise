import CoreServices
import Foundation
import RiseCore

/// The Mac's definitions, from its own dictionary (Dictionary Services).
extension AddressQuickAnswer {
    static func definition(for term: String) -> String? { dictionaryEntry(for: term)?.answer }

    /// The Mac dictionary's entry for `term`, as `entry(_:for:)` reads it.
    static func dictionaryEntry(for term: String) -> DictionaryEntry? {
        func lookup(_ word: String) -> DictionaryEntry? {
            let text = word as CFString
            guard let raw = DCSCopyTextDefinition(nil, text, CFRange(location: 0, length: CFStringGetLength(text)))?.takeRetainedValue() else { return nil }
            return entry(raw as String, for: word)
        }
        if let found = lookup(term) { return found }
        // The Mac's dictionary is American: "colour" finds "unicolor", which is turned away, and
        // "color" is the word meant.
        guard !term.contains(" ") else { return nil }
        for (british, american) in [("our", "or"), ("ise", "ize"), ("yse", "yze"), ("tre", "ter")] {
            guard let range = term.range(of: british, options: .backwards) else { continue }
            if let found = lookup(term.replacingCharacters(in: range, with: american)) { return found }
        }
        return nil
    }

    /// Word classes, as entries name them: "noun", "modal verb", "possessive determiner".
    private static let wordClass = #"(?:(?:possessive|interrogative|relative|personal|reflexive|demonstrative|modal|auxiliary|phrasal|plural|proper|mass|cardinal|ordinal) )?(?:noun|verb|adjective|adverb|pronoun|preposition|conjunction|determiner|predeterminer|interjection|exclamation|article|abbreviation|symbol|prefix|suffix|combining form|contraction|number)(?=[ ,]|$)"#
    /// Labels on a sense rather than part of it: "informal exclamation", "noun British English".
    private static let label = #"(?:or )?(?:informal|formal|dated|archaic|literary|humorous|derogatory|offensive|vulgar slang|slang|non-standard|nonstandard|technical|historical|trademark|British English|US English|North American|(?:chiefly|mainly) (?:British English|North American|US))(?=[ ,])"#
    /// A subject a sense belongs to, after its class: "noun Biology an organelle…".
    private static let subject = #"[A-Z][a-z]+ (?=[a-z(])"#

    /// The first sense of a Dictionary Services entry, as plain text:
    /// "child | CHīld | noun (plural children | ˈCHildr(ə)n |) a young human being below the age of
    /// puberty…: she'd been playing…". The headword comes first, its pronunciation between bars,
    /// then its class, forms and labels, in brackets that can hold bars and brackets of their own,
    /// and then the sense, up to its examples. With `term`, an entry for another word, as
    /// "unicolor" for "colour", is turned away; one for the word's root, as "child" for
    /// "children", or that lists it among its forms, as "go" for "went", is kept.
    static func definitionText(_ entry: String, for term: String? = nil) -> String? {
        Self.entry(entry, for: term)?.answer
    }

    /// A dictionary entry's parts, as `definitionText` reads them, for showing it as the
    /// dictionary does.
    static func entry(_ entry: String, for term: String? = nil) -> DictionaryEntry? {
        let text = entry.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // The pronunciation's bars, not those of a form's in brackets before it:
        // "mouse noun (plural mice | mīs |) | mous | 1 a small rodent…".
        var depth = 0, bars: [String.Index] = []
        for index in text.indices where bars.count < 2 {
            switch text[index] {
            case "(", "[": depth += 1
            case ")", "]": depth = max(0, depth-1)
            case "|" where depth == 0: bars.append(index)
            default: break
            }
        }
        guard bars.count == 2 else { return nil }
        let open = bars[0]
        var rest = text[text.index(after: bars[1])...], classified = false, classes: [String] = [], labels: [String] = []
        while true {
            rest = rest.drop { $0 == " " || $0 == "," }
            guard let first = rest.first else { return nil }
            if first == "(" || first == "[" {
                guard let end = closing(rest) else { return nil }
                rest = rest[end...]; continue
            }
            // A second pronunciation: "| həˈlō, heˈlō |".
            if first == "|", let end = rest.dropFirst().firstIndex(of: "|") {
                rest = rest[rest.index(after: end)...]; continue
            }
            if first.isNumber, let space = rest.firstIndex(of: " "), rest[..<space].allSatisfy(\.isNumber) {
                rest = rest[space...]; continue
            }
            if let match = rest.range(of: wordClass, options: [.regularExpression, .anchored]) {
                if classes.isEmpty { classes.append(String(rest[match])) }
                rest = rest[match.upperBound...]; classified = true; continue
            }
            if let match = rest.range(of: label, options: [.regularExpression, .anchored])
                ?? (classified ? rest.range(of: subject, options: [.regularExpression, .anchored]) : nil) {
                labels.append(rest[match].trimmingCharacters(in: .whitespaces))
                rest = rest[match.upperBound...]; continue
            }
            break
        }
        if let term = term?.lowercased(), !matches(term, head: String(text[..<open]), header: String(text[..<rest.startIndex])) { return nil }
        // The sense ends where its examples or the next sense begin, or at the end of its sentence.
        var sense = rest.prefix { !":•|".contains($0) }
        if let stop = sense.range(of: #"\. (?!\d)"#, options: .regularExpression),
           sense[..<stop.lowerBound].range(of: #"\b(?:e\.g|i\.e|etc|esp|U\.S|St|Mr|Mrs|Dr|vs)$"#, options: .regularExpression) == nil {
            sense = sense[..<stop.lowerBound]
        }
        let answer = sense.trimmingCharacters(in: CharacterSet(charactersIn: " ;,."))
        guard let initial = answer.first, initial.isLetter else { return nil }
        let pronunciation = text[open...bars[1]]
        return DictionaryEntry(headword: headword(String(text[..<open])), pronunciation: String(pronunciation),
                               wordClass: classes.first, labels: labels, sense: answer)
    }

    /// The headword as the dictionary shows it, split into syllables when the entry gives them:
    /// "whiteboard white·board" is "white·board".
    private static func headword(_ head: String) -> String {
        let words = head.split(separator: " ").map(String.init)
        guard words.count >= 2, words.count.isMultiple(of: 2) else { return words.joined(separator: " ") }
        let half = words.count/2, plain = Array(words[..<half]), split = Array(words[half...])
        return split.map { $0.replacingOccurrences(of: "·", with: "") } == plain ? split.joined(separator: " ") : words.joined(separator: " ")
    }

    /// Past the bracket `text` starts with, counting the brackets inside it.
    private static func closing(_ text: Substring) -> Substring.Index? {
        var depth = 0
        for index in text.indices {
            switch text[index] {
            case "(", "[": depth += 1
            case ")", "]":
                depth -= 1
                if depth == 0 { return text.index(after: index) }
            default: break
            }
        }
        return nil
    }

    /// Whether an entry is for `term`: its headword, the word's root ("analyze" for "analyses"),
    /// or a word listing it among its forms ("go", whose past is "went").
    private static func matches(_ term: String, head: String, header: String) -> Bool {
        let head = head.replacingOccurrences(of: "·", with: "").lowercased()
        if head.contains(term) { return true }
        let headword = head.split(separator: " ").first.map(String.init) ?? ""
        let shared = zip(term, headword).prefix { $0 == $1 }.count
        if shared >= min(headword.count, max(3, headword.count-2)) { return true }
        // Among its forms, though not as a part of another word: "-colour".
        let escaped = NSRegularExpression.escapedPattern(for: term)
        return header.lowercased().range(of: #"(?<![\w-])"# + escaped + #"(?!\w)"#, options: .regularExpression) != nil
    }
}

/// A dictionary entry's first sense, with what the dictionary says before it.
struct DictionaryEntry: Equatable {
    /// As the dictionary shows it, in syllables where it gives them: "white·board".
    let headword: String
    /// Between its bars: "| ˈ(h)wītˌbôrd |".
    let pronunciation: String
    /// "noun", "adjective"; nil where the entry names none.
    let wordClass: String?
    /// Its register and subject: "informal", "Mathematics".
    let labels: [String]
    /// As the dictionary writes it, in lower case: "a wipeable board with a white surface…".
    let sense: String
    /// The sense on its own, as an answer: capitalised.
    var answer: String { sense.prefix(1).uppercased()+sense.dropFirst() }
}
