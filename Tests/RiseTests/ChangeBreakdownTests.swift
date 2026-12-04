import XCTest
import AppKit
@testable import Rise

/// GitHub's and GitLab's APIs, as far as the split needs them.
private final class ForgeProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let body: Any
        if url.path.hasSuffix("/pulls/7/files") {
            body = [["filename": "src/app.ts", "additions": 30, "deletions": 4], ["filename": "src/app.test.ts", "additions": 12, "deletions": 0]]
        } else if url.path.hasSuffix("/merge_requests/1") {
            body = ["title": "Add the banner", "state": "merged", "changes_count": "3"]
        } else if url.path.hasSuffix("/merge_requests/2") {
            body = ["title": "Add the importer", "state": "opened", "changes_count": "2"]
        } else if url.path.hasSuffix("/merge_requests/2/diffs") {
            // A long test's text is left out, as GitLab does for a file too large to show at once.
            body = [["new_path": "src/index.ts", "diff": "+a\n-b\n"], ["new_path": "src/index.test.ts", "diff": "", "collapsed": true]]
        } else if url.path.hasSuffix("/merge_requests/2/diffs_metadata.json") {
            body = ["diff_files": [["new_path": "src/index.ts", "added_lines": 206, "removed_lines": 50],
                                   ["new_path": "src/index.test.ts", "added_lines": 389, "removed_lines": 23]]]
        } else if url.path.hasSuffix("/merge_requests/1/diffs") {
            body = [["new_path": "Sources/Banner.swift", "diff": "+a\n+b\n-c\n"], ["new_path": "Tests/BannerTests.swift", "diff": "+t\n"],
                    ["new_path": "package-lock.json", "diff": "+x\n-y\n"]]
        } else { body = [:] }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// A request whose commits move on as `head` does: GitLab's merge request and its file list, and
/// GitHub's diff, tagged by its head so an unchanged one only gets a 304.
private final class PushProtocol: URLProtocol {
    nonisolated(unsafe) static var head = "a1", added = 4, paths: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.paths.append(url.path)
        var status = 200, headers = ["Content-Type": "application/json"], data = Data()
        if url.path.hasSuffix(".diff") {
            let tag = "W/\"\(Self.head)\""
            headers = ["Content-Type": "text/plain", "ETag": tag]
            if request.value(forHTTPHeaderField: "If-None-Match") == tag { status = 304 }
            else {
                data = Data(("diff --git a/src/app.ts b/src/app.ts\n--- a/src/app.ts\n+++ b/src/app.ts\n@@ -1 +1 @@\n"
                    + String(repeating: "+added\n", count: Self.added) + "-removed\n").utf8)
            }
        } else {
            let body: Any = url.path.hasSuffix("/merge_requests/3")
                ? ["title": "Push", "state": "opened", "sha": Self.head, "diff_refs": ["base_sha": "b0"]] as [String: Any]
                : url.path.hasSuffix("/diffs_metadata.json")
                ? ["diff_files": [["new_path": "src/app.ts", "added_lines": Self.added, "removed_lines": 1]]] : [:]
            data = try! JSONSerialization.data(withJSONObject: body)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class ChangeBreakdownTests: XCTestCase {
    @MainActor func testFilesAndLinesChangedAreCountedAgainOnlyOnceCommitsArePushed() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [PushProtocol.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        PushProtocol.head = "a1"; PushProtocol.added = 4; PushProtocol.paths = []

        let pull = try XCTUnwrap(PullRequest(url: URL(string: "https://github.com/rise/app/pull/7")))
        let first = try await GitHubAPI.counts(pull, etag: nil, session: session)
        XCTAssertEqual(first.counts, PullRequestCounts(files: 1, additions: 4, deletions: 1, breakdown: ChangeBreakdown(code: .init(additions: 4, deletions: 1))))
        let same = try await GitHubAPI.counts(pull, etag: first.etag, session: session)
        XCTAssertNil(same.counts, "An unchanged diff only gets GitHub's 304"); XCTAssertEqual(same.etag, first.etag)
        PushProtocol.head = "a2"; PushProtocol.added = 9
        let pushed = try await GitHubAPI.counts(pull, etag: first.etag, session: session)
        XCTAssertEqual(pushed.counts?.additions, 9, "A push is counted"); XCTAssertNotEqual(pushed.etag, first.etag)

        let merge = try XCTUnwrap(PullRequest(url: URL(string: "https://gitlab.com/rise/app/-/merge_requests/3")))
        let fetch = GitLabAPI.fetch(session)
        let read = try await GitLabAPI.refresh(merge, fetch: fetch, version: nil, counting: true)
        XCTAssertEqual(read.status.title, "Push"); XCTAssertEqual(read.counts?.additions, 9); XCTAssertEqual(read.version, "a2…b0")
        PushProtocol.paths = []
        let again = try await GitLabAPI.refresh(merge, fetch: fetch, version: read.version, counting: true)
        XCTAssertNil(again.counts); XCTAssertEqual(again.version, read.version)
        XCTAssertFalse(PushProtocol.paths.contains { $0.hasSuffix("diffs_metadata.json") }, "Nothing is counted while its head stays")
        PushProtocol.head = "a3"; PushProtocol.added = 12
        let moved = try await GitLabAPI.refresh(merge, fetch: fetch, version: read.version, counting: true)
        XCTAssertEqual(moved.counts?.additions, 12); XCTAssertEqual(moved.version, "a3…b0")
        let status = try await GitLabAPI.refresh(merge, fetch: fetch, version: nil, counting: false)
        XCTAssertNil(status.counts, "Only a card's own counts are kept up to date"); XCTAssertNil(status.version)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pr-counts-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var shown = PullRequestDetails(title: "Push", state: .open, commits: 1, changedFiles: 1, additions: 4, deletions: 1)
        shown.breakdown = ChangeBreakdown(code: .init(additions: 4, deletions: 1))
        let details = try JSONSerialization.jsonObject(with: JSONEncoder().encode(shown))
        try JSONSerialization.data(withJSONObject: [merge.key: ["details": details, "summary": "Pushes."]]).write(to: file)
        let summaries = PullRequestSummaries(storageURL: file)
        var changes = 0
        summaries.onChange = { _ in changes += 1 }
        summaries.apply(PullRequestCounts(files: 1, additions: 4, deletions: 1, breakdown: nil), to: merge.key)
        XCTAssertEqual(changes, 0, "The same counts change nothing")
        XCTAssertNotNil(summaries.entry(for: merge).details?.breakdown, "and keep a split that still adds up")
        summaries.apply(PullRequestCounts(files: 2, additions: 12, deletions: 3, breakdown: nil), to: merge.key)
        let now = try XCTUnwrap(summaries.entry(for: merge).details)
        XCTAssertEqual([now.changedFiles, now.additions, now.deletions], [2, 12, 3]); XCTAssertEqual(changes, 1)
        XCTAssertNil(now.breakdown, "A split that no longer adds up goes, to be read again")
        XCTAssertEqual(now.title, "Push")
    }

    func testFilesSortByTheirPathsAsT3CodeDoes() {
        let kinds: [(String, ChangeBreakdown.Kind)] = [
            ("src/app.ts", .code), ("Sources/Rise/Latest.swift", .code), ("src/app.test.ts", .tests), ("pkg/api_test.go", .tests),
            ("app/FooTest.java", .tests), ("tests/helpers.py", .tests), ("src/__mocks__/api.ts", .mocks), ("fixtures/user.json", .mocks),
            ("ui/__snapshots__/card.snap", .mocks), ("bun.lock", .generated), ("api/schema.generated.ts", .generated),
            ("convex/_generated/api.d.ts", .generated), ("src/agent.eval.ts", .tests), ("evals/summary.ts", .tests),
            ("README.md", .docs), ("docs/Motion.md", .docs), ("guide/intro.MDX", .docs), ("NOTES.txt", .docs), ("api/index.rst", .docs),
            ("requirements-dev.txt", .code), ("CMakeLists.txt", .code), ("public/robots.txt", .code), ("llms.txt", .code),
            ("tests/fixtures/sample.md", .mocks), ("tests/plan.md", .tests),
        ]
        for (path, kind) in kinds { XCTAssertEqual(ChangeBreakdown.kind(ofPath: path), kind, path) }
    }

    func testASplitSavedBeforeDocsIsDroppedWithTheDetailsKept() throws {
        let saved = #"{"title":"fix: it","state":"open","commits":1,"changedFiles":2,"additions":42,"deletions":4,"#
            + #""breakdown":{"code":{"additions":30,"deletions":4},"tests":{"additions":12,"deletions":0},"mocks":{"additions":0,"deletions":0},"generated":{"additions":0,"deletions":0}}}"#
        let old = try JSONDecoder().decode(PullRequestDetails.self, from: Data(saved.utf8))
        XCTAssertEqual(old.additions, 42); XCTAssertNil(old.breakdown, "Read again, so its docs are counted")
        var details = PullRequestDetails(title: "fix: it", state: .merged, commits: 1, changedFiles: 2, additions: 42, deletions: 4)
        details.breakdown = ChangeBreakdown(code: .init(additions: 30, deletions: 4), docs: .init(additions: 12, deletions: 0))
        XCTAssertEqual(try JSONDecoder().decode(PullRequestDetails.self, from: JSONEncoder().encode(details)), details)
    }

    func testGitLabAndGitHubSplitTheLinesAndGiveUpWhenNotEveryFileIsCounted() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ForgeProtocol.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        let request = try XCTUnwrap(PullRequest(url: URL(string: "https://gitlab.com/rise/app/-/merge_requests/1")!))
        let details = try await GitLabAPI.details(request, session: session)
        let split = try XCTUnwrap(details.breakdown)
        XCTAssertEqual(split.code, .init(additions: 2, deletions: 1)); XCTAssertEqual(split.tests, .init(additions: 1, deletions: 0))
        XCTAssertEqual(split.generated, .init(additions: 1, deletions: 1)); XCTAssertTrue(split.mocks.isEmpty)
        let long = try await GitLabAPI.details(try XCTUnwrap(PullRequest(url: URL(string: "https://gitlab.com/rise/app/-/merge_requests/2")!)), session: session)
        XCTAssertEqual(long.breakdown?.tests, .init(additions: 389, deletions: 23), "A test too long for the API's diff still counts")
        XCTAssertEqual(long.breakdown?.code, .init(additions: 206, deletions: 50))
        XCTAssertEqual([long.additions, long.deletions], [595, 73])

        let pull = try XCTUnwrap(PullRequest(url: URL(string: "https://github.com/rise/app/pull/7")!))
        let github = try await GitHubAPI.breakdown(pull, changedFiles: 2, session: session)
        XCTAssertEqual(github?.code, .init(additions: 30, deletions: 4)); XCTAssertEqual(github?.tests, .init(additions: 12, deletions: 0))
        let partial = try await GitHubAPI.breakdown(pull, changedFiles: 900, session: session)
        XCTAssertNil(partial, "A split that doesn't add up to the whole isn't shown")
    }

    @MainActor func testAMergedRequestIsSeenOnTheNextLookAndThenLeftAlone() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ForgeProtocol.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        let request = try XCTUnwrap(PullRequest(url: URL(string: "https://gitlab.com/rise/app/-/merge_requests/1")!))
        let status = try await GitLabAPI.status(request, session: session)
        XCTAssertEqual(status.state, .merged); XCTAssertEqual(status.title, "Add the banner")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pr-refresh-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let open = PullRequestDetails(title: "WIP banner", state: .open, commits: 1, changedFiles: 3, additions: 4, deletions: 2)
        let details = try JSONSerialization.jsonObject(with: JSONEncoder().encode(open))
        try JSONSerialization.data(withJSONObject: [request.key: ["details": details, "summary": "Adds a banner."]]).write(to: file)
        let summaries = PullRequestSummaries(storageURL: file)
        summaries.apply(status, to: request.key, checks: true)
        XCTAssertEqual(summaries.entry(for: request).details?.state, .merged, "Its page reloaded: the card is up to date before it shows")
        XCTAssertEqual(summaries.entry(for: request).details?.title, "Add the banner")
        XCTAssertNil(summaries.entries[request.key], "Its first showing still loads the rest")

        XCTAssertFalse(PullRequestSummaries.checksAgain(.merged, pageLoaded: true), "Merged won't change again")
        XCTAssertFalse(PullRequestSummaries.checksAgain(.closed, pageLoaded: false))
        XCTAssertTrue(PullRequestSummaries.checksAgain(.closed, pageLoaded: true), "A reload shows one reopened")
        XCTAssertTrue(PullRequestSummaries.checksAgain(.open, pageLoaded: false))
    }

    @MainActor func testATabsStateIsKeptWithoutItsCardAndSaysWhenItChanges() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pr-state-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let request = try XCTUnwrap(PullRequest(url: URL(string: "https://gitlab.example.com/team/app/-/merge_requests/9")))
        let summaries = PullRequestSummaries(storageURL: file)
        var changes: [String] = []
        summaries.onStateChange = { changes.append($0) }
        XCTAssertNil(summaries.state(of: request))
        summaries.apply(("Add the banner", .open, nil, nil), to: request.key, checks: true)
        XCTAssertEqual(summaries.state(of: request), .open)
        summaries.apply(("Add the banner", .open, nil, nil), to: request.key, checks: true)
        summaries.apply(("Add the banner", .merged, nil, nil), to: request.key, checks: true)
        XCTAssertEqual(changes, [request.key, request.key], "Once for each new state")
        XCTAssertNil(summaries.entries[request.key], "No card was opened for it")
        XCTAssertEqual(summaries.entry(for: request).phase, .idle, "Its card still writes a description")
        BackgroundFiles.flush()
        let reopened = PullRequestSummaries(storageURL: file)
        XCTAssertEqual(reopened.state(of: request), .merged, "Kept across launches")
        XCTAssertEqual(reopened.tabState(of: request), .merged)
    }

    func testADiffIsReadFileByFileWithoutCountingItsHeaders() {
        let diff = """
        diff --git a/Sources/App.swift b/Sources/App.swift
        index 1..2 100644
        --- a/Sources/App.swift
        +++ b/Sources/App.swift
        @@ -1,3 +1,3 @@
         unchanged
        --- a removed line that looks like a header
        +++ an added line that looks like one
        +added
        diff --git a/Tests/AppTests.swift b/Tests/AppTests.swift
        new file mode 100644
        --- /dev/null
        +++ b/Tests/AppTests.swift
        @@ -0,0 +1,2 @@
        +test one
        +test two
        \\ No newline at end of file
        """
        let read = ChangeBreakdown.read(diff: diff)
        XCTAssertEqual(read.breakdown.code, .init(additions: 2, deletions: 1))
        XCTAssertEqual(read.breakdown.tests, .init(additions: 2, deletions: 0))
        XCTAssertEqual(read.lines, .init(additions: 4, deletions: 1), "Matched against the pull request's own count before it's shown")
    }

    @MainActor func testALoneKindIsItsOwnTotalAndMoreKindsAddOne() {
        let card = ChangeBreakdownCard(), row = ChangeBreakdownCard.rowHeight, inset = ChangeBreakdownCard.inset.height
        let total = ChangeBreakdown.Lines(additions: 38, deletions: 3)
        func height(_ breakdown: ChangeBreakdown) -> CGFloat {
            card.show(breakdown, loading: false, total: total, below: NSRect(x: 10, y: 10, width: 80, height: 20), in: NSRect(x: 0, y: 0, width: 600, height: 400),
                      theme: .neutral, background: .white, text: .black)
            return card.frame.height
        }
        XCTAssertEqual(height(ChangeBreakdown(code: total)), row+2*inset, "Just code: one row, no total")
        XCTAssertEqual(height(ChangeBreakdown(code: .init(additions: 30, deletions: 3), tests: .init(additions: 8, deletions: 0))),
                       3*row+ChangeBreakdownCard.rowGap+2*ChangeBreakdownCard.dividerGap+1+2*inset, "Code and tests, then the total")
    }
    @MainActor func testHoveringTheFileCountShowsTheSplitUnderItAndLeavingHidesIt() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.animationBehavior = .none
        let host = FlippedView(frame: NSRect(x: 0, y: 0, width: 600, height: 500)); window.contentView = host; window.orderFrontRegardless()
        let card = PullRequestTooltip(); host.addSubview(card)
        defer { card.dismiss(immediately: true); window.orderOut(nil) }
        var details = PullRequestDetails(title: "fix: it", state: .open, commits: 1, changedFiles: 2, additions: 42, deletions: 4)
        details.breakdown = ChangeBreakdown(code: .init(additions: 30, deletions: 4), tests: .init(additions: 12, deletions: 0))
        card.present(key: "pr", content: .init(title: "fix: it", reference: "#7", details: details, summary: "Fixes it.", phase: .done),
                     left: 20, placement: .beside(top: 20, maxBottom: 480), theme: .neutral)
        // The row places its link as it draws.
        try await Task.sleep(for: .milliseconds(100))
        var wanted = false; card.onWantsBreakdown = { wanted = true }
        func move(to point: NSPoint) {
            card.meta.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: card.meta.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        let link = card.meta.linkRect
        move(to: NSPoint(x: link.midX, y: link.midY))
        try await Task.sleep(for: .milliseconds(Int(PullRequestTooltip.breakdownDelay*1000)+150))
        XCTAssertTrue(wanted); XCTAssertTrue(card.breakdownCard.isShown)
        let corner = host.convert(link, from: card.meta)
        XCTAssertEqual(card.breakdownCard.frame.origin.x, corner.maxX+ChangeBreakdownCard.gap.width, accuracy: 0.5, "Off the count's bottom right corner")
        XCTAssertEqual(card.breakdownCard.frame.origin.y, corner.maxY+ChangeBreakdownCard.gap.height, accuracy: 0.5)
        move(to: NSPoint(x: link.maxX+40, y: link.midY))
        XCTAssertFalse(card.breakdownCard.isShown)

        // The diff size shows the same split, mirrored: off its bottom left corner.
        let stats = card.meta.statsRect
        XCTAssertFalse(stats.isEmpty); XCTAssertGreaterThan(stats.minX, link.maxX)
        move(to: NSPoint(x: stats.midX, y: stats.midY))
        try await Task.sleep(for: .milliseconds(Int(PullRequestTooltip.breakdownDelay*1000)+150))
        XCTAssertTrue(card.breakdownCard.isShown)
        let left = host.convert(stats, from: card.meta)
        XCTAssertEqual(card.breakdownCard.frame.maxX, left.minX-ChangeBreakdownCard.gap.width, accuracy: 0.5, "Off the diff size's bottom left corner")
        XCTAssertEqual(card.breakdownCard.frame.origin.y, left.maxY+ChangeBreakdownCard.gap.height, accuracy: 0.5)
        move(to: NSPoint(x: stats.minX-10, y: stats.midY))
        XCTAssertFalse(card.breakdownCard.isShown)
    }

    /// With the API's hourly limit gone, a card's title, state and opening lines come from GitHub's own hover card.
    func testGitHubsHoverCardGivesTheTitleStateAndStartOfTheDescription() throws {
        let html = """
        <style>.markdown-body-short ul, .markdown-body-short ol { margin-left: 12px; }</style>
        <div class="d-flex flex-column f4 lh-condensed mt-2">
          <a href="/pingdotgg/t3code/pull/23766" class="no-underline Link--primary d-block">
            <h4 class="d-inline dashboard-break-word markdown-title"><bdi>fix(codex): warn when <code>notify</code> &amp; decode fail</bdi></h4>
            <span class="color-fg-muted">#23766</span>
          </a>
          <div class="mt-2 d-flex flex-wrap gap-2"><span title="Status: Merged" class="State State--merged State--small"></span></div>
        </div>
        <div class="lh-condensed color-fg-muted tmp-mt-3 mb-0 dashboard-break-word markdown-body-short"><p>Problem
        When Codex sends a notification the schema rejects, the app-se…</p></div>
        """
        let card = try XCTUnwrap(GitHubAPI.hovercard(html))
        XCTAssertEqual(card.title, "fix(codex): warn when notify & decode fail")
        XCTAssertEqual(card.state, .merged)
        XCTAssertTrue(card.body.hasPrefix("Problem\nWhen Codex sends"))
        XCTAssertNil(GitHubAPI.hovercard("<html>Sign in to GitHub</html>"), "Not a hover card")
    }
}
