import Foundation

/// The durable part of a browser session. Live pages, Peeks and transient panels stay in memory.
struct MobileBrowserSession: Codable, Equatable, Sendable {
    struct Tab: Codable, Equatable, Sendable {
        let id: UUID
        var url: URL?
        var title: String?
        var isSyncPlaceholder: Bool?
        var navigationHistory: TabNavigationHistory?
        var interactionState: Data?
        /// `interactionState` is the page's as it is, rather than yet to be asked for. Not saved.
        var hasState = false

        static func == (a: Self, b: Self) -> Bool {
            a.id == b.id && a.url == b.url && a.title == b.title && a.isSyncPlaceholder == b.isSyncPlaceholder
                && a.navigationHistory == b.navigationHistory && a.interactionState == b.interactionState
        }

        init(id: UUID = UUID(), url: URL?, title: String? = nil, isSyncPlaceholder: Bool? = nil,
             navigationHistory: TabNavigationHistory? = nil, interactionState: Data? = nil) {
            self.id = id
            self.url = url
            self.title = title
            self.isSyncPlaceholder = isSyncPlaceholder
            self.navigationHistory = navigationHistory?.validated(for: url?.absoluteString)
            self.interactionState = interactionState.flatMap { $0.count <= MobileTabHistory.maximumStateBytes ? $0 : nil }
        }

        private enum CodingKeys: String, CodingKey { case id, url, title, isSyncPlaceholder, navigationHistory, interactionState }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.init(id: try values.decode(UUID.self, forKey: .id), url: try values.decodeIfPresent(URL.self, forKey: .url),
                title: try values.decodeIfPresent(String.self, forKey: .title),
                isSyncPlaceholder: try values.decodeIfPresent(Bool.self, forKey: .isSyncPlaceholder),
                navigationHistory: try? values.decodeIfPresent(TabNavigationHistory.self, forKey: .navigationHistory),
                interactionState: try? values.decodeIfPresent(Data.self, forKey: .interactionState))
        }
    }

    let version: Int
    let tabs: [Tab]
    let selectedTabID: UUID
    /// Tabs' order in the switcher's deck, least recently used first. Absent in older sessions.
    let recentTabIDs: [UUID]?

    init(tabs: [Tab], selectedTabID: UUID, recentTabIDs: [UUID]? = nil) {
        version = 1
        self.tabs = tabs
        self.selectedTabID = selectedTabID
        self.recentTabIDs = recentTabIDs
    }

    static func canRestore(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil
    }

    /// Preserve valid tabs if one entry is unusable, and choose a surviving tab if necessary.
    var validated: MobileBrowserSession? {
        guard version == 1 else { return nil }
        var seen = Set<UUID>()
        let usable = tabs.filter {
            ($0.url.map(Self.canRestore) ?? true) && seen.insert($0.id).inserted
        }.map {
            Tab(id: $0.id, url: $0.url, title: $0.title, isSyncPlaceholder: $0.isSyncPlaceholder,
                navigationHistory: $0.navigationHistory, interactionState: $0.interactionState)
        }
        guard let first = usable.first else { return nil }
        let selected = usable.contains { $0.id == selectedTabID } ? selectedTabID : first.id
        let kept = Set(usable.map(\.id))
        return MobileBrowserSession(tabs: usable, selectedTabID: selected,
                                    recentTabIDs: recentTabIDs?.filter { kept.contains($0) })
    }
}

/// Lives in Application Support, so installing a new build retains the session. Ordered atomic
/// writes run off the main thread; the scene flushes them before it is suspended or disconnected.
@MainActor final class MobileBrowserSessionStore {
    static let shared = MobileBrowserSessionStore(fileURL:
        URL.applicationSupportDirectory.appending(path: "BrowserSession.json"))

    let fileURL: URL
    private let writer = DispatchQueue(label: "Rise.iOS.BrowserSession", qos: .utility)

    /// What's on disk, known only to the writer's own queue.
    private final class Written: @unchecked Sendable { var session: MobileBrowserSession? }
    private let written = Written()

    init(fileURL: URL) { self.fileURL = fileURL }

    func load() -> MobileBrowserSession? {
        let file = fileURL
        return writer.sync {
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            do { return try JSONDecoder().decode(MobileBrowserSession.self, from: Data(contentsOf: file)).validated }
            catch {
                RiseLog.note(.session, "couldn't restore", ["why": "\(error)"])
                print("Rise iOS: couldn't restore tabs: \(error.localizedDescription)"); return nil
            }
        }
    }

    /// Writes the session unless it's what was written last; `always` writes it regardless. Comparing
    /// and encoding megabytes of pages' states is the writer's work, not the main thread's.
    func save(_ session: MobileBrowserSession, always: Bool = false) {
        let file = fileURL, written = written
        writer.async {
            guard always || session != written.session, let data = try? JSONEncoder().encode(session) else { return }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                written.session = session
            } catch {
                RiseLog.note(.session, "couldn't save", ["why": "\(error)"])
                print("Rise iOS: couldn't save tabs: \(error.localizedDescription)")
            }
        }
    }

    func flush() { writer.sync {} }
}
