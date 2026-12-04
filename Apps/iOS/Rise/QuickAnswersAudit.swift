#if DEBUG
import UIKit

/// Definitions under "… meaning" suggestions and ages after "… age" ones, in the real search panel
/// with Google's suggestions and Wikidata. Each stage leaves a file in the folder and holds still a
/// moment, so a screenshot can be taken of it.
@MainActor enum QuickAnswersAudit {
    static let argument = "-RiseQuickAnswersAudit"
    struct Failure: Error { let check: String }

    static func run(in browser: BrowserViewController) {
        Task {
            let folder = URL.cachesDirectory.appendingPathComponent("QuickAnswersAudit")
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                let checks = try await exercise(browser, folder: folder)
                try "Passed \(checks.count) checks\n".write(to: folder.appendingPathComponent("done.txt"), atomically: true, encoding: .utf8)
            } catch {
                try? String(describing: error).write(to: folder.appendingPathComponent("failure.txt"), atomically: true, encoding: .utf8)
            }
        }
    }

    static func exercise(_ browser: BrowserViewController, folder: URL) async throws -> [String: Bool] {
        var checks: [String: Bool] = [:]
        func check(_ name: String, _ condition: Bool) throws {
            checks[name] = condition
            try JSONSerialization.data(withJSONObject: checks, options: [.prettyPrinted, .sortedKeys])
                .write(to: folder.appendingPathComponent("checks.json"))
            if !condition { throw Failure(check: name) }
        }
        func wait(_ what: String, seconds: Double = 8, _ predicate: @MainActor () -> Bool) async throws {
            for _ in 0..<Int(seconds*50) {
                if predicate() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw Failure(check: "timed out: \(what)")
        }
        var stage = 0
        func pause(_ name: String) async throws {
            stage += 1
            try "".write(to: folder.appendingPathComponent("stage-\(stage)-\(name)"), atomically: true, encoding: .utf8)
            try await Task.sleep(for: .seconds(2.5))
        }
        browser.openPanel()
        try await Task.sleep(for: .milliseconds(700))
        let panel = browser.bottomBar.search, field = panel.field
        func type(_ text: String) {
            for character in text {
                let end = field.offset(from: field.beginningOfDocument, to: field.endOfDocument)
                if panel.textField(field, shouldChangeCharactersIn: NSRange(location: end, length: 0), replacementString: String(character)) {
                    field.insertText(String(character))
                }
            }
        }
        func clear() { field.text = ""; field.sendActions(for: .editingChanged) }
        func rows() -> [AddressSuggestionRow] { panel.resultRows.filter { !$0.isHidden && $0.superview != nil } }

        // Definitions: "infamous" brings Google's "infamous meaning", with WordNet's sense under it.
        type("infamous")
        try await wait("a definition row", seconds: 10) { rows().contains { $0.definitionLabel.text != nil } }
        panel.layoutIfNeeded()
        let defined = rows().first { $0.definitionLabel.text != nil }!
        defined.layoutIfNeeded()
        try check("meaning-row-shows-its-definition", defined.titleLabelView.text?.hasSuffix("meaning") == true
                  && defined.definitionLabel.text?.isEmpty == false)
        try check("meaning-row-keeps-its-height", defined.bounds.height == SearchPanel.rowHeight)
        let pair = defined.titleLabelView.frame.union(defined.definitionLabel.frame)
        try check("title-and-definition-are-centred-together", abs(pair.midY-defined.bounds.midY) <= 1)
        try check("definition-is-smaller-and-lighter", defined.definitionLabel.font.pointSize < defined.titleLabelView.font.pointSize)
        try check("meaning-row-keeps-its-search-icon", defined.icon.image === SearchPanel.searchIcon
                  && abs(defined.icon.frame.midY-defined.bounds.midY) < 0.5)
        let plain = rows().filter { $0.definitionLabel.text == nil }
        try check("other-rows-stay-centred", plain.allSatisfy { abs($0.titleLabelView.frame.midY-$0.bounds.midY) < 1 })
        try await pause("definition")

        // "infamous me" suggests "infamous meaning" and "infamous meaning in english", which share
        // a definition: only the shorter shows it.
        clear()
        type("infamous me")
        try await wait("both meaning rows", seconds: 10) {
            let titles = rows().compactMap(\.titleLabelView.text)
            return titles.contains("infamous meaning") && titles.contains("infamous meaning in english")
        }
        try await Task.sleep(for: .milliseconds(300))
        let withDefinitions = rows().filter { $0.definitionLabel.text != nil }
        try check("a-shared-definition-shows-once-under-the-shortest", withDefinitions.count == 1
                  && withDefinitions.first?.titleLabelView.text == "infamous meaning")
        try await pause("definition-once")

        // Ages: a slow lookup, so its spinner can be seen, counting the requests made.
        var requests: [String] = []
        panel.ages.lookUp = { name in
            requests.append(name)
            try? await Task.sleep(for: .seconds(4))
            return try? await AddressQuickAnswer.ageInYears(of: name)
        }
        clear()
        type("sam altman ag")
        try await wait("a suggested age row", seconds: 10) { rows().contains { $0.age.name == "sam altman" } }
        try await wait("sam altman's request", seconds: 2) { requests.contains("sam altman") }
        try check("age-suggestion-asks-once \(requests)", requests.filter { $0 == "sam altman" }.count == 1)
        try check("age-row-shows-a-spinner", rows().first { $0.age.name == "sam altman" }?.age.width == AgeAccessory.spinnerSide)
        try check("typed-words-show-nothing-while-a-row-does", field.age.name == nil)
        try await pause("age-row-spinner")
        type("e")
        try await wait("the field to take the age", seconds: 3) { field.age.name == "sam altman" || rows().contains { $0.age.name == "sam altman" } }
        let movedToField = field.age.name == "sam altman"
        try check("finishing-the-word-keeps-the-same-request", requests.filter { $0 == "sam altman" }.count == 1)
        try await pause(movedToField ? "age-field-spinner" : "age-row-still-suggested")
        try await wait("the age", seconds: 12) {
            panel.ages.state(for: "sam altman") != .loading
        }
        try await Task.sleep(for: .milliseconds(500))
        if case .age(let years) = panel.ages.state(for: "sam altman") {
            try check("age-is-a-plausible-number", (30...60).contains(years))
        } else {
            try check("wikidata-knows-sam-altmans-age", false)
        }
        try check("still-one-request", requests.filter { $0 == "sam altman" }.count == 1)
        try await pause(movedToField ? "age-field-answer" : "age-row-answer")

        // A suggested age answered in its row.
        panel.ages.lookUp = { try? await AddressQuickAnswer.ageInYears(of: $0) }
        clear()
        type("taylor swift ag")
        try await wait("taylor swift's age in its row", seconds: 12) {
            rows().contains { $0.age.name == "taylor swift" && $0.age.width > AgeAccessory.spinnerSide-6 && $0.age.accessibilityText != nil }
        }
        try await Task.sleep(for: .milliseconds(500))
        try await pause("age-row-answer")
        return checks
    }
}
#endif
