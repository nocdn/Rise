import UIKit

/// Definitions for the search panel's "… meaning" rows, offline, from WordNet 3.1 (Copyright 2011 by
/// Princeton University; scripts/wordnet-definitions.py builds the file). The file is unpacked in
/// the background the first time the panel opens, and let go if memory runs short.
@MainActor final class WordNetDefinitions {
    static let shared = WordNetDefinitions()
    private var index: Data?
    private var loading = false
    private var waiting: [() -> Void] = []
    private var memoryWarning: NSObjectProtocol?

    /// Unpacks the definitions, if they aren't already, and says when they're ready.
    func prepare(then ready: @escaping @MainActor () -> Void) {
        guard index == nil else { return }
        waiting.append(ready)
        guard !loading else { return }
        loading = true
        memoryWarning = memoryWarning ?? NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.index = nil }
        }
        Task.detached(priority: .utility) {
            let unpacked = Bundle.main.url(forResource: "WordNetDefinitions", withExtension: "deflate")
                .flatMap { try? Data(contentsOf: $0) }
                .flatMap { try? ($0 as NSData).decompressed(using: .zlib) as Data }
            await MainActor.run {
                let shared = WordNetDefinitions.shared
                shared.index = unpacked; shared.loading = false
                let ready = shared.waiting; shared.waiting = []
                if unpacked != nil { ready.forEach { $0() } }
            }
        }
    }

    /// The commonest sense of `term`, or of the word it's a form of: nil until they're unpacked.
    func definition(for term: String) -> String? {
        guard let index else { return nil }
        for form in Self.forms(of: term.lowercased()) {
            if let found = Self.lookup(form, in: index) { return found }
        }
        return nil
    }

    /// The word itself, then what it may be a regular form or British spelling of: "running" is
    /// "run", "colour" also "color".
    nonisolated static func forms(of term: String) -> [String] {
        var forms = [term]
        guard !term.contains(" "), term.count > 3 else { return forms }
        let rules = [("ies", "y"), ("ied", "y"), ("ves", "f"), ("es", ""), ("s", ""), ("ing", ""), ("ing", "e"),
                     ("ed", ""), ("ed", "e"), ("er", ""), ("est", "")]
        for (suffix, replacement) in rules where term.hasSuffix(suffix) && term.count > suffix.count+2 {
            let stem = String(term.dropLast(suffix.count))
            forms.append(stem+replacement)
            // "running", "stopped": the doubled consonant goes too.
            if replacement.isEmpty, ["ing", "ed", "er", "est"].contains(suffix), stem.count >= 3,
               let last = stem.last, stem.dropLast().last == last, !"aeiou".contains(last) {
                forms.append(String(stem.dropLast()))
            }
        }
        for (british, american) in [("our", "or"), ("ise", "ize"), ("yse", "yze"), ("tre", "ter")] {
            if let range = term.range(of: british, options: .backwards) {
                forms.append(term.replacingCharacters(in: range, with: american))
            }
        }
        var seen = Set<String>()
        return forms.filter { seen.insert($0).inserted }
    }

    /// A binary search of the sorted lines, without decoding the rest.
    nonisolated static func lookup(_ word: String, in index: Data) -> String? {
        index.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> String? in
            var lower = 0, upper = buffer.count
            while lower < upper {
                var start = (lower+upper)/2
                while start > lower, buffer[start-1] != 10 { start -= 1 }
                guard let end = buffer[start..<upper].firstIndex(of: 10),
                      let separator = buffer[start..<end].firstIndex(of: 9) else { return nil }
                let key = buffer[start..<separator]
                if key.elementsEqual(word.utf8) { return String(decoding: buffer[(separator+1)..<end], as: UTF8.self) }
                if key.lexicographicallyPrecedes(word.utf8) { lower = end+1 } else { upper = start }
            }
            return nil
        }
    }
}

/// How old people are, for "… age" searches, from Wikidata (`AddressQuickAnswer.ageInYears`). One
/// request per person, kept going as the search is typed on, so "sam altman ag" suggesting
/// "sam altman age" and then the "e" typed ask once.
@MainActor final class AgeLookups {
    enum State: Equatable { case loading, age(Int), unknown }
    private var results: [String: (age: Int?, at: Date)] = [:]
    private var running: [String: Task<Void, Never>] = [:]
    var onChange: ((String) -> Void)?
    var lookUp: @MainActor (String) async -> Int? = { try? await AddressQuickAnswer.ageInYears(of: $0) }

    /// An age holds for a few hours; finding none is asked again after a minute.
    private func fresh(_ name: String) -> (age: Int?, at: Date)? {
        guard let result = results[name], Date().timeIntervalSince(result.at) < (result.age == nil ? 60 : 4*3600) else { return nil }
        return result
    }
    func state(for name: String) -> State {
        guard let result = fresh(name) else { return .loading }
        return result.age.map(State.age) ?? .unknown
    }
    func start(_ name: String) {
        guard fresh(name) == nil, running[name] == nil else { return }
        running[name] = Task { [weak self, lookUp] in
            let age = await lookUp(name)
            guard let self else { return }
            running[name] = nil
            results[name] = (age, Date())
            onChange?(name)
        }
    }
}

/// A search's answer after its words: a mini spinner while it's asked, then the age, swapped in as
/// the bar's symbols are (`BlurCrossfade.Style.symbol`).
@MainActor final class AgeAccessory: UIView {
    private(set) var name: String?
    private var state: AgeLookups.State?
    private var content: UIView?
    static let spinnerSide: CGFloat = 18
    static let gap: CGFloat = 6
    var font: UIFont = SearchPanel.font { didSet { (content as? UILabel)?.font = font } }
    static let ink = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.5) : UIColor(white: 0, alpha: 0.4) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }

    /// How wide it is now: nothing when there's nothing to show.
    var width: CGFloat {
        switch state {
        case .loading: Self.spinnerSide
        case .age: ceil((content as? UILabel)?.intrinsicContentSize.width ?? 0)
        default: 0
        }
    }
    var accessibilityText: String? { if case .age(let years) = state { "\(years) years old" } else { nil } }

    /// Another person's comes in at once; the same person's answer arriving swaps in.
    func show(_ state: AgeLookups.State?, for name: String?) {
        let visible = state == .unknown ? nil : state
        guard name != self.name || visible != self.state else { return }
        let animated = name == self.name && name != nil && window != nil && !UIAccessibility.isReduceMotionEnabled
        self.name = name; self.state = visible
        let previous = content
        let next: UIView? = switch visible {
        case .loading:
            {
                let spinner = MiniSpinnerView()
                spinner.tintColor = Self.ink
                spinner.bounds = CGRect(x: 0, y: 0, width: Self.spinnerSide, height: Self.spinnerSide)
                return spinner
            }()
        case .age(let years):
            {
                let label = UILabel()
                label.text = "\(years)"; label.font = font; label.textColor = Self.ink
                label.adjustsFontForContentSizeCategory = true
                label.bounds = CGRect(origin: .zero, size: label.intrinsicContentSize)
                return label
            }()
        default: nil
        }
        content = next
        if let next { next.alpha = animated ? 0 : 1; addSubview(next) }
        layoutContent()
        if animated, previous != nil || next != nil {
            BlurCrossfade.swap(from: previous, to: next, style: .symbol) { previous?.removeFromSuperview() }
        } else {
            BlurCrossfade.stop(in: self)
            previous?.removeFromSuperview()
        }
    }
    override func layoutSubviews() { super.layoutSubviews(); layoutContent() }
    /// Each at its own size from the left, by bounds and center, so the swap can scale them.
    private func layoutContent() {
        for view in subviews {
            view.center = CGPoint(x: view.bounds.width/2, y: bounds.height/2)
        }
    }
}
