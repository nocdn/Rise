import XCTest
@testable import RiseCore

final class BrowsingHistoryTests: XCTestCase {
    private func storage() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("history.json") }
    func testVisitsSurviveRelaunchCanonicalizeFragmentsAndClearPermanently() throws {
        let file = storage(); defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let history = BrowsingHistory(storageURL: file)
        history.record(URL(string: "https://user:password@EXAMPLE.com:443/docs#first")!, title: "Docs")
        history.record(URL(string: "https://example.com/docs#second")!, title: "Updated docs")
        history.record(URL(string: "about:blank")!, title: "Blank")
        history.record(URL(fileURLWithPath: "/private/file"), title: "File")
        try history.save()
        let restored = BrowsingHistory(storageURL: file)
        XCTAssertEqual(restored.entries.count, 1)
        XCTAssertEqual(restored.entries.first?.url, "https://example.com/docs")
        XCTAssertEqual(restored.entries.first?.visits, 2)
        XCTAssertEqual(restored.entries.first?.title, "Updated docs")
        try restored.clear()
        XCTAssertTrue(BrowsingHistory(storageURL: file).entries.isEmpty)
    }
    func testAnotherBrowsersHistoryJoinsItsOwnOnceHoweverOftenItsBroughtIn() throws {
        let file = storage(); defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let history = BrowsingHistory(storageURL: file), now = Date(), mine = URL(string: "https://example.com/mine")!, gone = URL(string: "https://example.com/gone")!
        history.record(mine, title: "Mine", at: now.addingTimeInterval(-100)); history.record(gone, title: "Gone"); history.remove(gone)
        var changes = 0; history.onChange = { changes += 1 }
        let pages: [BrowsingHistory.ImportedPage] = [
            .init(url: mine, title: "Theirs", visits: 4, lastVisited: now.addingTimeInterval(-500)), .init(url: gone, title: "Gone", visits: 9, lastVisited: now),
            .init(url: URL(string: "https://example.org/a#one")!, title: "A", visits: 2, typed: 3, lastVisited: now.addingTimeInterval(-50)),
            .init(url: URL(string: "https://example.org/a#two")!, title: "A", visits: 3, lastVisited: now.addingTimeInterval(-20)),
            .init(url: URL(string: "about:blank")!, title: "Blank", visits: 1, lastVisited: now),
        ]
        XCTAssertEqual(history.bringIn(pages, from: "chrome/Default"), 1, "The one that was here already isn't new")
        XCTAssertEqual(history.bringIn(pages, from: "chrome/Default"), 0, "Nor is anything the second time")
        XCTAssertEqual(changes, 2, "One change each time, however many pages")
        XCTAssertEqual(history.entries.map(\.url), ["https://example.org/a", mine.absoluteString], "By when they were visited; one taken out here stays out")
        XCTAssertEqual(history.entries.map(\.visits), [5, 5]); XCTAssertEqual(history.entries[1].title, "Mine")
        try history.save(); XCTAssertEqual(BrowsingHistory(storageURL: file).entries, history.entries)
        // Far more than it keeps: the latest stay.
        let many = (0..<3000).map { BrowsingHistory.ImportedPage(url: URL(string: "https://many.example.com/\($0)")!, title: "", visits: 1, typed: 1, lastVisited: now.addingTimeInterval(-1000-Double($0))) }
        XCTAssertEqual(history.bringIn(many, from: "arc/Default"), BrowsingHistory.maximumEntries-2)
        XCTAssertEqual(history.entries.count, BrowsingHistory.maximumEntries); XCTAssertEqual(history.entries.first?.url, "https://example.org/a")
    }
    func testHistoryReadAheadOnAnotherThreadIsTheSameAndKeepsCounting() throws {
        let file = storage(); defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let history = BrowsingHistory(storageURL: file)
        history.record(URL(string: "https://example.com/a")!, title: "A")
        history.record(URL(string: "https://example.com/a")!, title: "A")
        history.record(URL(string: "https://example.org/b")!, title: "B")
        try history.save()
        let preloaded = BrowsingHistory(preloaded: .init(storageURL: file))
        XCTAssertEqual(preloaded.entries, BrowsingHistory(storageURL: file).entries)
        preloaded.record(URL(string: "https://example.com/a")!, title: "A"); try preloaded.save()
        XCTAssertEqual(BrowsingHistory(storageURL: file).visits(to: URL(string: "https://example.com/a")), 3)
        XCTAssertTrue(BrowsingHistory(preloaded: .init(storageURL: storage())).entries.isEmpty, "No file is no history")
    }
    /// Each change puts one page in its place; sorting everything again must come to the same, with
    /// visits at the same moment, pages removed, and more of them than are kept.
    func testEntriesStayInOrderAndBoundedWithoutBeingSortedAgain() {
        let file = URL.temporaryDirectory.appendingPathComponent("RiseHistoryOrder-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let history = BrowsingHistory(storageURL: file)
        var random = SystemRandomNumberGenerator()
        func page(_ number: Int) -> URL { URL(string: "https://example.com/\(number)")! }
        for step in 0..<(BrowsingHistory.maximumEntries+400) {
            // A page each time, often two at the same second, and now and then one visited long ago.
            history.record(page(step), title: "Page \(step)", at: Date(timeIntervalSince1970: Double(1_000_000+step/2-(step % 50 == 0 ? 5_000 : 0))))
            let earlier = page(Int.random(in: 0...step, using: &random))
            switch step % 97 {
            case 3: history.updateTitle("Renamed at \(step)", for: earlier)
            case 11: history.remove(earlier)
            case 40: history.record(earlier, title: "", at: Date(timeIntervalSince1970: Double(1_000_000+step)))
            default: break
            }
            if step % 101 == 0 || step > BrowsingHistory.maximumEntries+380 {
                XCTAssertEqual(history.entries, history.snapshot.entries, "after \(step)")
            }
        }
        XCTAssertLessThanOrEqual(history.entries.count, BrowsingHistory.maximumEntries)
        XCTAssertEqual(Set(history.snapshot.records.values.filter { $0.visits > 0 }.map(\.url)), Set(history.entries.map(\.url)),
                       "Pages pushed out of the list are forgotten, not kept unseen")
        XCTAssertEqual(history.snapshot.merging(history.snapshot), history.snapshot)
    }

    func testAMistypedAddressThatNeverLoadedStopsBeingSuggested() {
        let file = storage(); defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let history = BrowsingHistory(storageURL: file)
        let typo = URL(string: "https://remotedesktop.google.come/access")!, real = URL(string: "https://remotedesktop.google.com/access")!
        history.recordTyped(typo); history.recordTyped(real); history.record(real, title: "Remote Access")
        XCTAssertEqual(history.destination(for: "remotedesktop.google.come")?.site.host, "remotedesktop.google.come")
        history.forgetFailedTyping(typo)
        history.forgetFailedTyping(real)
        XCTAssertNil(history.destination(for: "remotedesktop.google.come"), "The typo no longer fills in")
        XCTAssertEqual(history.destination(for: "remotedesktop.google.com/a")?.page?.url, real.absoluteString,
                       "A page that has loaded before stays through a failure, such as being offline")
    }
    func testIndividualRemovalCanonicalizesAndPersistsWithoutRemovingOtherVisits() throws {
        let file = storage(); defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let history = BrowsingHistory(storageURL: file)
        let removed = URL(string: "https://example.com/article")!, kept = URL(string: "https://example.com/other")!
        history.record(removed, title: "Remove this visit")
        history.record(removed, title: "Remove this visit")
        history.record(kept, title: "Keep this visit")
        try history.save()
        XCTAssertTrue(history.remove(URL(string: "https://user:secret@EXAMPLE.com:443/article#section")!))
        XCTAssertTrue(history.ranked(for: "Remove this").isEmpty)
        XCTAssertEqual(history.entries.map(\.url), [kept.absoluteString])
        try history.save()
        XCTAssertEqual(BrowsingHistory(storageURL: file).entries, history.entries)
        XCTAssertFalse(history.remove(removed))
        XCTAssertFalse(history.remove(URL(fileURLWithPath: "/tmp/history")))
        XCTAssertEqual(history.entries.count, 1)
        history.record(removed, title: "New visit")
        XCTAssertEqual(history.entries.first { $0.url == removed.absoluteString }?.visits, 1)
    }
    func testFrecencyRewardsRepeatedVisitsAndRecencyWithinTheSameMatchTier() {
        let history = BrowsingHistory(storageURL: storage()), now = Date(timeIntervalSince1970: 1_000_000)
        let frequent = URL(string: "https://frequent.example/docs")!, recent = URL(string: "https://recent.example/docs")!
        for _ in 0..<20 { history.record(frequent, title: "Docs", at: now.addingTimeInterval(-86400)) }
        history.record(recent, title: "Docs", at: now)
        XCTAssertEqual(history.ranked(for: "docs", at: now).first?.url, frequent.absoluteString)
        history.record(URL(string: "https://old.example")!, title: "Old", at: now.addingTimeInterval(-86400*60))
        XCTAssertLessThan(history.ranked(for: "", at: now).firstIndex { $0.url == BrowsingHistory.key(recent) }!, history.ranked(for: "", at: now).firstIndex { $0.url == "https://old.example/" }!)
    }
    func testLiteralPrefixesOutrankPopularSubstringMatchesAndMultipleWordsMustMatch() {
        let history = BrowsingHistory(storageURL: storage())
        let prefix = URL(string: "https://github.com/nocdn/Rise")!, other = URL(string: "https://example.com/github")!
        for _ in 0..<100 { history.record(other, title: "GitHub notes") }
        history.record(prefix, title: "Rise source")
        XCTAssertEqual(history.ranked(for: "git").first?.url, prefix.absoluteString)
        XCTAssertEqual(history.ranked(for: "RISE source").count, 1)
        XCTAssertTrue(history.ranked(for: "Rise unrelated").isEmpty)
    }
    func testCompletionIsALiteralPrefixAndRetainsSchemePortPathQueryAndUserCasing() {
        let url = URL(string: "https://www.example.com:8443/docs?section=swift")!
        XCTAssertEqual(BrowsingHistory.completion(for: "EXam", url: url), "EXample.com:8443", "A site's name fills in only the site")
        XCTAssertEqual(BrowsingHistory.completion(for: "https://www.ex", url: url), "https://www.example.com:8443")
        XCTAssertNil(BrowsingHistory.completion(for: "example.com:8443", url: url), "The whole site typed has nothing to fill in")
        XCTAssertEqual(BrowsingHistory.completion(for: "example.com:8443/", url: url), "example.com:8443/docs?section=swift")
        XCTAssertEqual(BrowsingHistory.completion(for: "https://www.example.com:8443/d", url: url), url.absoluteString)
        XCTAssertEqual(BrowsingHistory.site(of: url), URL(string: "https://www.example.com:8443/"))
        XCTAssertNil(BrowsingHistory.completion(for: "docs", url: url))
        XCTAssertNil(BrowsingHistory.completion(for: "example swift", url: url))
        XCTAssertEqual(BrowsingHistory.completion(for: "e", url: url), "example.com:8443")
        XCTAssertNil(BrowsingHistory.completion(for: "", url: url))
        XCTAssertEqual(BrowsingHistory.completion(for: "exam", url: URL(string: "https://example.com/")!), "example.com")
    }
    func testBoundedHistoryTitleUpdatesDoNotCountAsVisitsAndInvalidStorageIsIgnored() throws {
        let file = storage(); defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let history = BrowsingHistory(storageURL: file)
        for index in 0...BrowsingHistory.maximumEntries {
            history.record(URL(string: "https://example.com/\(index)")!, title: "Page \(index)", at: Date(timeIntervalSince1970: Double(index)))
        }
        XCTAssertEqual(history.entries.count, BrowsingHistory.maximumEntries)
        XCTAssertFalse(history.entries.contains { $0.url == "https://example.com/0" })
        history.updateTitle("New title", for: URL(string: "https://example.com/2000")!)
        XCTAssertEqual(history.entries.first { $0.url.hasSuffix("/2000") }?.visits, 1)
        try history.save()
        try Data("broken JSON".utf8).write(to: file)
        XCTAssertTrue(BrowsingHistory(storageURL: file).entries.isEmpty)
    }
}
