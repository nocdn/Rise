import AppKit
import RiseCore

@MainActor extension BrowserController {
    /// Stars `repository` as the person signed in to GitHub in Rise, saying so in the page bar:
    /// a spinner while it's under way, then a star.
    func starGitHubRepository(_ repository: GitHubRepository) {
        // It stays while it's under way; what came of it holds a little longer than other notices.
        selectedBar.showNotice("Starring Repository", image: BarNotice.spinnerImage, hold: 90)
        Task { [weak self] in
            guard let self else { return }
            let bar = self.selectedBar
            switch await self.githubStarrer.star(repository) {
            case .starred:
                self.githubLinkStatus.record(true, for: repository)
                bar.showNotice("Starred Repository", image: BarNotice.starImage, hold: 2)
            case .alreadyStarred:
                self.githubLinkStatus.record(true, for: repository)
                bar.showNotice("Already Starred", image: BarNotice.starImage, hold: 2)
            case .signedOut:
                bar.showNotice("Sign in to GitHub to star repositories", image: BarNotice.warningImage,
                               link: .init(text: "Sign In") { [weak self] in self?.addTab(url: URL(string: "https://github.com/login")!) }, hold: 4)
            case .notFound: bar.showNotice("Couldn’t Find That Repository", image: BarNotice.warningImage, hold: 3)
            case .failed: bar.showNotice("Couldn’t Star Repository", image: BarNotice.warningImage, hold: 3)
            }
        }
    }
}

/// Stars repositories as the person signed in to GitHub in Rise, with github.com's own Star button:
/// the repository's page, kept offscreen with their session, says whether they're signed in and
/// whether it's starred, and its button is pressed once GitHub's code has taken it over. One at a
/// time, in order.
@MainActor final class GitHubStarrer {
    /// A private window's: its pages are private too, carrying nothing to or from Rise's profile.
    var isPrivate = false
    enum Outcome: Equatable { case starred, alreadyStarred, signedOut, notFound, failed }
    private var page: WebPage?
    private var queue: Task<Void, Never>?
    private var idle: Task<Void, Never>?
    /// Where the offscreen page lives: a window keeps it running.
    weak var host: NSView?
    /// Overridden only by local-page integration fixtures.
    var origin = URL(string: "https://github.com")!
    static let world = "Rise.GitHub"
    /// Each attempt and what came of it, for finding out why one didn't work.
    static let logURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Rise/github-star.log")
    static func log(_ line: String) {
        let text = "\(ISO8601DateFormatter().string(from: Date())) \(line)\n"
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Kept short: the last few hundred lines.
        if let size = try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? Int, size > 200_000 { try? FileManager.default.removeItem(at: logURL) }
        if let handle = try? FileHandle(forWritingTo: logURL) { handle.seekToEndOfFile(); handle.write(Data(text.utf8)); try? handle.close() }
        else { try? Data(text.utf8).write(to: logURL) }
    }

    func star(_ repository: GitHubRepository) async -> Outcome {
        let previous = queue
        let work = Task { @MainActor [weak self] () -> Outcome in
            await previous?.value
            guard let self else { return .failed }
            return await self.run(repository)
        }
        queue = Task { _ = await work.value }
        return await work.value
    }

    /// The actual authenticated repository page, using the same status detection
    /// as Star, but never running the press script. Serialized with mutations.
    func status(_ repository: GitHubRepository) async -> Bool? {
        let previous = queue
        let work = Task { @MainActor [weak self] () -> Bool? in
            await previous?.value
            guard let self, !Task.isCancelled else { return nil }
            idle?.cancel()
            defer { scheduleTearDown() }
            guard let page = await load(repository), !Task.isCancelled else { return nil }
            let result = await withTimeout(seconds: 15) { await page.evaluate(Self.findScript, arguments: [:], world: Self.world) }
            guard !Task.isCancelled else { return nil }
            let status = (result as? [String: Any])?["status"] as? String
            Self.log("hover \(repository.path): live page \(status ?? "no answer")")
            switch status {
            case "already": return true
            case "ready": return false
            default: return nil
            }
        }
        queue = Task { _ = await work.value }
        return await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
    }
    private func load(_ repository: GitHubRepository) async -> WebPage? {
        let path = "/\(repository.owner)/\(repository.name)"
        guard let page = hiddenPage(), let url = URL(string: origin.absoluteString + path) else { return nil }
        // A cached page at the same URL must not be mistaken for a completed new load.
        // Only the new navigation's completion makes its authentication and state current.
        var finished = false, failed = false
        let previousEvent = page.onEvent
        page.onEvent = { event in
            previousEvent?(event)
            switch event { case .finished: finished = true; case .failed, .crashed: failed = true; default: break }
        }
        defer { page.onEvent = previousEvent }
        page.load(url)
        let deadline = Date().addingTimeInterval(20)
        while !finished && !failed && Date() < deadline {
            do { try await Task.sleep(for: .milliseconds(100)) } catch {
                // Late cancellation callbacks must not belong to the next repository's load.
                page.stopLoading(); tearDown(); return nil
            }
        }
        guard finished, !failed, !page.isLoading, page.url?.host == origin.host else {
            Self.log("\(repository.path): the page didn't load (\(page.url?.absoluteString ?? "nothing"))"); tearDown(); return nil
        }
        return page
    }

    private func run(_ repository: GitHubRepository) async -> Outcome {
        idle?.cancel()
        defer { scheduleTearDown() }
        Self.log("start \(repository.path)")
        guard let page = await load(repository) else { return .failed }
        let found = await withTimeout(seconds: 15) { await page.evaluate(Self.findScript, arguments: [:], world: Self.world) }
        guard let ready = found as? [String: Any], ready["status"] as? String == "ready" else {
            let found = Self.outcome(found)
            Self.log("\(repository.path): \(found.status)\(found.detail.map { " (\($0))" } ?? "")")
            return found.outcome
        }
        // GitHub draws the button before its code takes it over: wait for that, or a press is lost.
        // A plain form's button works at once.
        if ready["form"] as? Bool != true {
            let start = Date()
            var wired = false
            while !wired, Date().timeIntervalSince(start) < 12 {
                wired = (try? await page.evaluate(Self.wiredScript, arguments: [:], in: nil, world: .page)) as? Bool == true
                if !wired { try? await Task.sleep(for: .milliseconds(200)) }
            }
            Self.log("\(repository.path): \(wired ? "wired" : "never seen wired") after \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
        }
        let pressed = Self.outcome(await withTimeout(seconds: 15) { await page.evaluate(Self.pressScript, arguments: [:], world: Self.world) })
        Self.log("\(repository.path): \(pressed.status)\(pressed.detail.map { " (\($0))" } ?? "")")
        return pressed.outcome
    }
    private static func outcome(_ value: Any?) -> (outcome: Outcome, status: String, detail: String?) {
        guard let result = value as? [String: Any], let status = result["status"] as? String else {
            return (.failed, value == nil ? "no answer (timed out or the script failed)" : "unexpected answer", value.map { String(describing: $0) })
        }
        let detail = result["detail"].map { String(describing: $0) }
        switch status {
        case "starred": return (.starred, status, detail)
        case "already": return (.alreadyStarred, status, detail)
        case "signedOut": return (.signedOut, status, detail)
        case "notFound": return (.notFound, status, detail)
        default: return (.failed, status, detail)
        }
    }

    /// A page kept offscreen, its requests carrying the person's session; a window keeps it running.
    private func hiddenPage() -> WebPage? {
        let page = self.page ?? {
            let web = BrowserTab.makePage(isPrivate: isPrivate)
            // Desktop-sized, so GitHub doesn't move the Star button into its narrow layout's menu.
            let container = HiddenAccessibilityView(frame: NSRect(x: -20000, y: 0, width: 1280, height: 900))
            web.view.frame = container.bounds; container.addSubview(web.view)
            host?.addSubview(container, positioned: .below, relativeTo: host?.subviews.first)
            self.page = web
            return web
        }()
        return page is ChromiumPage ? page : nil
    }

    private func withTimeout(seconds: Double, _ work: @escaping @MainActor () async -> Any?) async -> Any? {
        await withTaskGroup(of: Any?.self) { group in
            group.addTask { await work() }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
    private func scheduleTearDown() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.tearDown()
        }
    }
    func tearDown() {
        idle?.cancel(); idle = nil
        page?.view.superview?.removeFromSuperview()
        (page as? ChromiumPage)?.browserView.close()
        page = nil
    }

    static let findScript = GitHubStarScripts.find
    static let wiredScript = GitHubStarScripts.wired
    static let pressScript = GitHubStarScripts.press
}
