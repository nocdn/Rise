import CryptoKit
import Foundation

public struct HistoryEntry: Codable, Equatable {
    public var url: String
    public var title: String
    public var visits: Int
    public var lastVisited: Date
}
extension HistoryEntry {
    init(_ record: SharedHistoryRecord) {
        self.init(url: record.url, title: record.title, visits: record.visits, lastVisited: record.lastVisited)
    }
    /// The order History keeps its pages in: the latest visited first.
    static func isBefore(_ a: Self, _ b: Self) -> Bool {
        a.lastVisited == b.lastVisited ? a.url < b.url : a.lastVisited > b.lastVisited
    }
}

/// Bounded frecency ranking: literal URL prefixes outrank text matches;
/// within a match tier, frequently and recently visited pages rise to the top.
public final class BrowsingHistory {
    public static let maximumEntries = 2000
    public let storageURL: URL
    public private(set) var entries: [HistoryEntry] = [] { didSet { searchable = nil; destinationPages = nil } }
    /// What typing matches each entry against, lowered once rather than at every keystroke.
    private struct Searchable { let source: String, title: String, text: [UInt8], forms: [String], shortForm: String }
    private var searchable: [Searchable]?
    /// Kept by address across changes, so a visit only lowers what's new or retitled.
    private var searchableByAddress: [String: Searchable] = [:]
    private static func searchable(_ entry: HistoryEntry) -> Searchable {
        let title = entry.title.lowercased(), address = entry.url.lowercased()
        return Searchable(source: entry.title, title: title, text: Array((title + " " + address).precomposedStringWithCanonicalMapping.utf8),
                          forms: forms(address, for: "ab"), shortForm: forms(address, for: "a")[0])
    }
    private var searchableEntries: [Searchable] {
        if let searchable { return searchable }
        var kept: [String: Searchable] = [:]
        let made = entries.map { entry -> Searchable in
            if let known = searchableByAddress[entry.url], known.source == entry.title { kept[entry.url] = known; return known }
            let value = Self.searchable(entry)
            kept[entry.url] = value
            return value
        }
        searchableByAddress = kept; searchable = made
        return made
    }
    /// Gets what typing matches against ready, so the first keystroke doesn't wait for it.
    public func prepareForTyping() { _ = searchableEntries; _ = weighedPages }
    /// An address's parts that finding where typing leads needs, parsed once for each address.
    private struct ParsedAddress {
        let url: URL?, site: URL?, forms: [String], shortForm: String
        /// The site it stands for in an empty address field, if it may (`startPageSuggestions`).
        let startSite: String?
        init(_ address: String) {
            let key = BrowsingHistory.key(URL(string: address))
            url = URL(string: address)
            site = url.flatMap(BrowsingHistory.site(of:))
            forms = key.map { BrowsingHistory.forms($0, for: "ab").map { $0.lowercased() } } ?? []
            shortForm = key.map { BrowsingHistory.forms($0, for: "a")[0].lowercased() } ?? ""
            startSite = url.flatMap { BrowsingHistory.isStartPageDestination($0) ? BrowsingHistory.suggestionSite($0) : nil }
        }
    }
    private var parsedAddresses: [String: ParsedAddress] = [:]
    /// Each page's weight for `destination`, its visits and typings, with its address parsed:
    /// the same for every keystroke until the history changes.
    private typealias WeighedPage = (entry: HistoryEntry, weight: Int, address: ParsedAddress)
    private var destinationPages: [WeighedPage]?
    private var weighedPages: [WeighedPage] {
        if let known = destinationPages { return known }
        var weighed: [String: (entry: HistoryEntry, weight: Int)] = [:]
        for entry in entries { weighed[entry.url] = (entry, entry.visits) }
        for (key, typed) in storage.typed ?? [:] {
            let extra = Self.typedWeight*typed.count
            if var page = weighed[key] {
                page.weight += extra; page.entry.lastVisited = max(page.entry.lastVisited, typed.last); weighed[key] = page
            } else {
                weighed[key] = (HistoryEntry(url: key, title: URL(string: key)?.host ?? key, visits: 0, lastVisited: typed.last), extra)
            }
        }
        let pages = weighed.values.map { ($0.entry, $0.weight, parsed($0.entry.url)) }
        destinationPages = pages
        return pages
    }
    private func parsed(_ address: String) -> ParsedAddress {
        if let known = parsedAddresses[address] { return known }
        let value = ParsedAddress(address)
        if parsedAddresses.count > 20_000 { parsedAddresses.removeAll(keepingCapacity: true) }
        parsedAddresses[address] = value
        return value
    }
    /// Local mutations only. Receiving a remote snapshot never counts as a visit.
    public var onChange: (() -> Void)?
    fileprivate struct Storage: Codable {
        var deviceID = UUID()
        var clock: Int64 = 0
        var snapshot = SharedHistorySnapshot()
        /// Addresses typed or picked in the address field, by history key: kept on this device only.
        var typed: [String: Typed]?
    }
    struct Typed: Codable, Equatable { var count: Int; var last: Date }
    /// A typed visit is a stronger wish to go somewhere than following a link: it counts as this many.
    static let typedWeight = 4
    private var storage = Storage() { didSet { destinationPages = nil } }
    var snapshot: SharedHistorySnapshot { storage.snapshot }
    private var dirty = false

    /// The saved history, read and decoded on another thread while the browser builds its window;
    /// the history made from it waits for it, if it must.
    public final class Preload: @unchecked Sendable {
        public let storageURL: URL
        private let ready = DispatchSemaphore(value: 0)
        fileprivate var decoded: (storage: Storage, entries: [HistoryEntry])?
        /// The history made from this, which takes what typing needs of its pages once that's
        /// worked out here too. Only touched on the main thread.
        fileprivate weak var history: BrowsingHistory?
        public init(storageURL: URL) {
            self.storageURL = storageURL
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                if let data = try? Data(contentsOf: storageURL), data.count <= 64_000_000, var saved = try? JSONDecoder().decode(Storage.self, from: data) {
                    saved.snapshot = .init().merging(saved.snapshot)
                    saved.clock = max(saved.clock, saved.snapshot.maximumClock)
                    decoded = (saved, saved.snapshot.entries)
                }
                let entries = decoded?.entries ?? []
                ready.signal()
                nonisolated(unsafe) var addresses: [String: ParsedAddress] = [:]
                nonisolated(unsafe) var searchable: [String: Searchable] = [:]
                for entry in entries { addresses[entry.url] = ParsedAddress(entry.url); searchable[entry.url] = BrowsingHistory.searchable(entry) }
                DispatchQueue.main.async { [self] in
                    history?.parsedAddresses.merge(addresses) { mine, _ in mine }
                    history?.searchableByAddress.merge(searchable) { mine, _ in mine }
                }
            }
        }
        fileprivate func wait() -> (storage: Storage, entries: [HistoryEntry])? { ready.wait(); ready.signal(); return decoded }
    }
    /// As `init(storageURL:)`, with what `preload` read; an older file it couldn't read is read here.
    public convenience init(preloaded preload: Preload) {
        if let decoded = preload.wait() {
            self.init(storageURL: preload.storageURL, decoded: decoded)
        } else {
            self.init(storageURL: preload.storageURL)
        }
        preload.history = self
    }
    private init(storageURL: URL, decoded: (storage: Storage, entries: [HistoryEntry])) {
        self.storageURL = storageURL
        storage = decoded.storage
        entries = decoded.entries
    }
    public init(storageURL: URL) {
        self.storageURL = storageURL
        if let data = try? Data(contentsOf: storageURL), data.count <= 64_000_000 {
            if let saved = try? JSONDecoder().decode(Storage.self, from: data) {
                storage = saved; storage.snapshot = .init().merging(saved.snapshot)
                storage.clock = max(storage.clock, storage.snapshot.maximumClock)
            } else if let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
                var seen = Set<String>()
                for entry in saved.sorted(by: { $0.lastVisited > $1.lastVisited }).prefix(Self.maximumEntries)
                where Self.key(URL(string: entry.url)) == entry.url && entry.visits > 0 && seen.insert(entry.url).inserted {
                    let record = SharedHistoryRecord(url: entry.url, title: String(entry.title.prefix(512)), titleVersion: nextVersion(),
                        generation: SharedHistorySnapshot.initial,
                        counts: [storage.deviceID: min(1_000_000, entry.visits)], lastVisited: entry.lastVisited)
                    if record.isValid { storage.snapshot.records[record.id] = record }
                }
                // Persist the installation ID with the migrated counters before they can sync.
                dirty = true; try? save()
            }
            entries = storage.snapshot.entries
        }
    }

    /// How many times an address has been visited, on every device.
    public func visits(to url: URL?) -> Int {
        guard let key = Self.key(url) else { return 0 }
        return entries.first { $0.url == key }?.visits ?? 0
    }
    public static func key(_ url: URL?) -> String? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        parts.scheme = scheme; parts.host = host; parts.user = nil; parts.password = nil; parts.fragment = nil
        if parts.path.isEmpty { parts.path = "/" }
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        return parts.url?.absoluteString
    }

    public func record(_ url: URL, title: String, at date: Date = Date()) {
        guard let key = Self.key(url), key.utf8.count <= 16_384, date.timeIntervalSince1970.isFinite else { return }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = SharedHistoryRecord.id(for: key), version = nextVersion()
        var record = storage.snapshot.records[id] ?? SharedHistoryRecord(url: key, title: String((title.isEmpty ? url.host ?? key : title).prefix(512)),
            titleVersion: version, generation: storage.snapshot.clearedAt, counts: [:], lastVisited: date)
        record.lastVisited = record.counts.isEmpty ? date : max(date, record.lastVisited)
        record.counts[storage.deviceID] = min(1_000_000, (record.counts[storage.deviceID] ?? 0)+1)
        if !title.isEmpty { record.title = String(title.prefix(512)); record.titleVersion = version }
        storage.snapshot.records[id] = record
        // Every page visited is among the entries, so those this pushes out are all there is to forget.
        for dropped in place(record) { storage.snapshot.records[SharedHistoryRecord.id(for: dropped.url)] = nil }
        dirty = true; onChange?()
    }

    public func updateTitle(_ title: String, for url: URL) {
        guard !title.isEmpty, let key = Self.key(url) else { return }
        let id = SharedHistoryRecord.id(for: key), title = String(title.prefix(512))
        guard var record = storage.snapshot.records[id], record.visits > 0, record.title != title else { return }
        record.title = title; record.titleVersion = nextVersion(); storage.snapshot.records[id] = record
        place(record); dirty = true; onChange?()
    }
    /// Puts one page where it now goes among the entries, as sorting them all again would, and
    /// gives those there's no longer room for.
    @discardableResult private func place(_ record: SharedHistoryRecord) -> [HistoryEntry] {
        let entry = HistoryEntry(record)
        var next = entries
        if let old = next.firstIndex(where: { $0.url == entry.url }) { next.remove(at: old) }
        var low = 0, high = next.count
        while low < high {
            let middle = (low+high)/2
            if HistoryEntry.isBefore(next[middle], entry) { low = middle+1 } else { high = middle }
        }
        next.insert(entry, at: low)
        let dropped = Array(next.dropFirst(Self.maximumEntries))
        next.removeLast(dropped.count)
        entries = next
        return dropped
    }

    /// Removes the visit record and its suggestion ranking on every synced device.
    @discardableResult public func remove(_ url: URL) -> Bool {
        guard let key = Self.key(url) else { return false }
        let id = SharedHistoryRecord.id(for: key)
        guard var record = storage.snapshot.records[id], record.visits > 0 else { return false }
        record.generation = nextVersion(); record.counts = [:]; storage.snapshot.records[id] = record
        if storage.typed?[key] != nil { storage.typed?[key] = nil }
        entries = storage.snapshot.entries; dirty = true; onChange?()
        return true
    }
    /// An address typed that didn't load, such as a mistyped site: typing no longer suggests it,
    /// unless it has loaded before and only failed this time.
    public func forgetFailedTyping(_ url: URL) {
        guard let key = Self.key(url), storage.typed?[key] != nil else { return }
        if let record = storage.snapshot.records[SharedHistoryRecord.id(for: key)], record.visits > 0 { return }
        storage.typed?[key] = nil; dirty = true; onChange?()
    }

    private func nextVersion() -> TabSyncVersion {
        storage.clock = max(storage.clock+1, Int64(Date().timeIntervalSince1970*1000))
        return TabSyncVersion(clock: storage.clock, device: storage.deviceID)
    }
    @discardableResult func merge(_ incoming: SharedHistorySnapshot) -> Bool {
        let merged = snapshot.merging(incoming)
        guard merged != snapshot else { return false }
        storage.snapshot = merged; storage.clock = max(storage.clock, merged.maximumClock)
        entries = merged.entries; dirty = true
        return true
    }

    public func ranked(for query: String, limit: Int = 5, at date: Date = Date()) -> [HistoryEntry] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let oneWord = !query.isEmpty && !query.contains(where: { $0.isWhitespace })
        // Addresses run long, with their queries: a byte search, of text in one Unicode form,
        // finds what String's search does in a thirtieth of the time.
        let needles = words.map { Array($0.precomposedStringWithCanonicalMapping.utf8) }
        let scored = zip(entries, searchableEntries).compactMap { entry, lowered -> (HistoryEntry, Double)? in
            guard needles.allSatisfy({ Self.bytes(lowered.text, contain: $0) }) else { return nil }
            let forms = query.count == 1 ? [lowered.shortForm] : lowered.forms
            let prefix = oneWord && forms.contains { $0.hasPrefix(query) && $0 != query }
            let match: Double = prefix ? 1000 : !query.isEmpty && lowered.title.hasPrefix(query) ? 500 : 0
            return (entry, match+Self.frecency(visits: entry.visits, lastVisited: entry.lastVisited, at: date))
        }
        return scored.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            if $0.0.lastVisited != $1.0.lastVisited { return $0.0.lastVisited > $1.0.lastVisited }
            return $0.0.url < $1.0.url
        }.prefix(max(0, limit)).map(\.0)
    }

    static func bytes(_ haystack: [UInt8], contain needle: [UInt8]) -> Bool {
        guard let first = needle.first else { return true }
        guard needle.count <= haystack.count else { return false }
        return haystack.withUnsafeBufferPointer { text in
            needle.withUnsafeBufferPointer { word in
                var index = 0
                let last = text.count-word.count
                while index <= last {
                    if text[index] == first {
                        var matched = 1
                        while matched < word.count && text[index+matched] == word[matched] { matched += 1 }
                        if matched == word.count { return true }
                    }
                    index += 1
                }
                return false
            }
        }
    }
    /// How often and how lately: more visits count for less each, and a visit's weight halves over about a week.
    static func frecency(visits: Int, lastVisited: Date, at date: Date) -> Double {
        let age = max(0, date.timeIntervalSince(lastVisited)/86400)
        return 12*log2(Double(visits)+1) + 30/(1+age/7)
    }

    /// The blank panel's useful destinations, one per site. Unlike a typed match, an old
    /// favourite must lose its frequency advantage when it stops being part of a routine.
    func startPageSuggestions(limit: Int, at date: Date) -> [HistoryEntry] {
        guard limit > 0 else { return [] }
        var sites: [String: (entry: HistoryEntry, score: Double, lastUsed: Date)] = [:]
        for entry in entries {
            guard let site = parsed(entry.url).startSite else { continue }
            let chosen = storage.typed?[entry.url]
            let lastUsed = max(entry.lastVisited, chosen?.last ?? .distantPast)
            let age = max(0, date.timeIntervalSince(lastUsed)/86400)
            // A familiar page matters, but 10,000 historical visits shouldn't keep it pinned
            // forever. Chosen open tabs count too, without inventing extra history visits.
            let uses = min(100, entry.visits + 2*max(0, min(20, chosen?.count ?? 0)))
            let score = log2(Double(uses)+1)*pow(0.5, age/7) + 3*pow(0.5, age/2)
            if let previous = sites[site] {
                if previous.score > score { continue }
                if previous.score == score && (previous.lastUsed > lastUsed || previous.lastUsed == lastUsed && previous.entry.url < entry.url) { continue }
            }
            // Pick the best actual page, not a guessed homepage: this keeps habitual /account
            // and inbox destinations, without filling the panel with several pages of one site.
            sites[site] = (entry, score, lastUsed)
        }
        return sites.values.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
            return $0.entry.url < $1.entry.url
        }.prefix(limit).map(\.entry)
    }

    /// Keep distinct apps/subdomains and ports, but group HTTP/HTTPS and www variants together.
    static func suggestionSite(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
        let port = url.port.flatMap { $0 == (scheme == "https" ? 443 : 80) ? nil : $0 }
        return host + (port.map { ":\($0)" } ?? "")
    }

    private static let authenticationParts: Set<String> = ["login", "logout", "signin", "signout", "sign-in", "sign-out", "oauth", "authorize", "callback", "sso"]
    private static let handoffParameters: Set<String> = ["code", "token", "access_token", "id_token", "session", "sessionid", "samlrequest", "samlresponse"]
    private static let searchParameters: Set<String> = ["q", "query", "search", "search_query", "term", "keywords", "_nkw", "k", "p"]
    private static let searchPaths: Set<String> = ["search", "results", "find", "sch", "s"]

    /// Blank-panel shortcuts should reopen useful pages, rather than expired authentication
    /// handoffs or a one-off web search. Typed searches still find all of these in history.
    static func isStartPageDestination(_ url: URL) -> Bool {
        guard url.user == nil, url.password == nil, let host = suggestionSite(url),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        if host.split(separator: ".").first.map({ authenticationParts.contains(String($0)) }) == true { return false }
        let path = parts.path.lowercased().split(separator: "/").map(String.init)
        if path.contains(where: authenticationParts.contains) { return false }
        let parameters = Set((parts.queryItems ?? []).map { $0.name.lowercased() })
        if !parameters.isDisjoint(with: handoffParameters) { return false }
        let searchPath = path.contains(where: searchPaths.contains)
        let searchHost = host.hasPrefix("google.") || ["bing.com", "duckduckgo.com", "kagi.com", "search.yahoo.com"].contains(host)
        if (searchPath || searchHost) && !parameters.isDisjoint(with: searchParameters) { return false }
        return true
    }

    /// Where typing `query` leads: of the sites whose address it starts, the one visited most across
    /// all its pages, so many pages of one site outweigh one page of another; and one of its pages
    /// only as the site's usual stable destination (repeated visits, at least half the site's
    /// query-free weight), a repeatedly typed address even past that share, or once the address
    /// typed reaches past the site.
    public func destination(for query: String, at date: Date = Date()) -> (site: URL, page: HistoryEntry?)? {
        // Each page's weight: its visits, and each time its address was typed counting for more. An
        // address typed but never kept, as one that sent the browser elsewhere, still counts.
        var sites: [String: (site: URL, pages: [(entry: HistoryEntry, weight: Int)])] = [:]
        let lowered = query.lowercased(), oneWord = !query.isEmpty && !query.contains(where: { $0.isWhitespace })
        for page in weighedPages {
            guard oneWord else { break }
            let address = page.address
            guard address.url != nil, (query.count == 1 ? [address.shortForm] : address.forms).contains(where: { $0.hasPrefix(lowered) }),
                  let site = address.site else { continue }
            sites[site.absoluteString, default: (site, [])].pages.append((page.entry, page.weight))
        }
        func score(_ page: (entry: HistoryEntry, weight: Int)) -> Double { Self.frecency(visits: page.weight, lastVisited: page.entry.lastVisited, at: date) }
        func score(_ pages: [(entry: HistoryEntry, weight: Int)]) -> Double {
            Self.frecency(visits: pages.reduce(0) { $0+$1.weight }, lastVisited: pages.map(\.entry.lastVisited).max() ?? .distantPast, at: date)
        }
        guard let best = sites.values.max(by: { a, b in
            let (x, y) = (score(a.pages), score(b.pages))
            return x != y ? x < y : a.site.absoluteString > b.site.absoluteString
        }) else { return nil }
        let pages = best.pages.sorted { score($0) != score($1) ? score($0) > score($1) : $0.entry.url < $1.entry.url }
        guard let top = pages.first else { return (best.site, nil) }
        let siteForms = Self.forms(best.site.absoluteString, for: query).map { $0.lowercased() }
        let atSite = siteForms.contains(query.lowercased())
        let atPathStart = siteForms.contains { query.lowercased() == $0+"/" }
        if Self.completion(for: query, url: best.site) == nil, !atSite, !atPathStart { return (best.site, top.entry) }
        // Login redirects and search-result URLs still help choose the site, but are not
        // competing destinations for a bare host prefix. Otherwise a login on every visit
        // can keep a well-learned account page just below the site's majority forever.
        let stable = pages.filter { URL(string: $0.entry.url)?.query == nil }
        // Typing the slash explicitly can complete even a one-off path. A learned
        // usual page still comes first there, rather than a busier sign-in URL.
        let fallback = atPathStart ? top.entry : nil
        guard let usual = stable.first, let usualURL = URL(string: usual.entry.url) else { return (best.site, fallback) }
        let weight = stable.reduce(0) { $0+$1.weight }
        let typed = storage.typed?[usual.entry.url]?.count ?? 0
        let repeated = usual.entry.visits > 1 || typed > 1
        // Typing the same address is an explicit destination, not a path invented from
        // visits spread over a site: it can stand even when many pages share the weight.
        let preferred = repeated && (typed > 1 || usual.weight*2 >= weight) && Self.site(of: usualURL) != usualURL
        return (best.site, preferred ? usual.entry : fallback)
    }

    /// Only complete a literal URL prefix, never a title/search substring.
    /// A single character can complete an address already learned from history.
    /// Keep the user's prefix/casing and select only the appended suffix in UI.
    /// A one-off page fills only its site until a path is typed. The ranking engine
    /// can include a repeatedly visited page's path when it is the preferred destination.
    public static func completion(for query: String, url: URL, includePath: Bool = false) -> String? {
        guard !query.isEmpty, !query.contains(where: { $0.isWhitespace }),
              let key = key(url) else { return nil }
        for var candidate in forms(key, for: query) where candidate.lowercased().hasPrefix(query.lowercased()) {
            let site = siteEnd(candidate)
            if !includePath && query.utf16.count <= site { candidate = (candidate as NSString).substring(to: site) }
            guard candidate.utf16.count > query.utf16.count else { return nil }
            let suffix = (candidate as NSString).substring(from: query.utf16.count)
            return query + suffix
        }
        return nil
    }
    /// The address starts with what's typed, including when both are the same:
    /// a page typed in full is still the destination, with nothing left to fill in.
    /// The site a page is on: its address with only "/" for a path.
    public static func site(of url: URL) -> URL? {
        guard let key = key(url), var parts = URLComponents(string: key) else { return nil }
        parts.percentEncodedPath = "/"; parts.percentEncodedQuery = nil
        return parts.url
    }
    /// Where an address's site ends: the first "/" after its scheme, or its end.
    private static func siteEnd(_ address: String) -> Int {
        let text = address as NSString
        let scheme = text.range(of: "://"), start = scheme.location == NSNotFound ? 0 : NSMaxRange(scheme)
        let slash = text.range(of: "/", range: NSRange(location: start, length: text.length-start))
        return slash.location == NSNotFound ? text.length : slash.location
    }
    private static func forms(_ address: String, for query: String) -> [String] {
        guard let separator = address.range(of: "://") else { return [address] }
        var withoutScheme = String(address[separator.upperBound...]), full = address
        if withoutScheme.hasSuffix("/"), !withoutScheme.dropLast().contains("/"), !withoutScheme.contains("?") {
            withoutScheme.removeLast(); full.removeLast()
        }
        let withoutWWW = withoutScheme.hasPrefix("www.") ? String(withoutScheme.dropFirst(4)) : withoutScheme
        // One letter matches the site's name, not the "h" in HTTPS or "w" in www.
        if query.count == 1 { return [withoutWWW] }
        return [full, withoutScheme, withoutWWW]
    }

    /// A page as another browser's history has it.
    public struct ImportedPage: Equatable, Sendable {
        public var url: URL, title: String, visits: Int, typed: Int, lastVisited: Date
        public init(url: URL, title: String, visits: Int, typed: Int = 0, lastVisited: Date) {
            self.url = url; self.title = title; self.visits = visits; self.typed = typed; self.lastVisited = lastVisited
        }
    }
    /// Another browser's history, among this one's: the latest visited of both, up to
    /// `maximumEntries`. `source` names the browser and profile. Its visits are counted as those of a
    /// device of its own, always the same one, so bringing the same history in again, here or on
    /// another Mac, doesn't count them twice. Returns how many of its pages are new among the entries.
    @discardableResult public func bringIn(_ pages: [ImportedPage], from source: String) -> Int {
        let device = Self.device(for: source)
        var added = SharedHistorySnapshot(clearedAt: storage.snapshot.clearedAt), typed = storage.typed ?? [:]
        for page in pages {
            guard page.visits > 0, let key = Self.key(page.url), key.utf8.count <= 16_384, page.lastVisited.timeIntervalSince1970.isFinite else { continue }
            let id = SharedHistoryRecord.id(for: key), title = String(page.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(512))
            let known = storage.snapshot.records[id]
            // Taken out of the history here, which an import doesn't undo.
            if let known, known.visits == 0 { continue }
            // A title from here is the newer one.
            var record = added.records[id] ?? SharedHistoryRecord(url: key, title: known?.title ?? (title.isEmpty ? page.url.host ?? key : title),
                titleVersion: known?.titleVersion ?? SharedHistorySnapshot.initial, generation: known?.generation ?? storage.snapshot.clearedAt,
                counts: [:], lastVisited: page.lastVisited)
            // Addresses that differ only after the # are one page here.
            record.counts[device] = min(1_000_000, (record.counts[device] ?? 0)+min(1_000_000, page.visits))
            record.lastVisited = max(record.lastVisited, page.lastVisited)
            added.records[id] = record
            if page.typed > 0 {
                let old = typed[key]
                typed[key] = Typed(count: max(old?.count ?? 0, min(1_000_000, page.typed)), last: max(old?.last ?? page.lastVisited, page.lastVisited))
            }
        }
        guard !added.records.isEmpty else { return 0 }
        if typed.count > Self.maximumEntries {
            typed = Dictionary(uniqueKeysWithValues: typed.sorted { $0.value.last > $1.value.last }.prefix(Self.maximumEntries).map { ($0.key, $0.value) })
        }
        let before = Set(entries.map(\.url))
        storage.snapshot = storage.snapshot.merging(added); storage.typed = typed
        entries = storage.snapshot.entries
        dirty = true; onChange?()
        return entries.count { !before.contains($0.url) }
    }
    static func device(for source: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("rise-import:\(source)".utf8)).prefix(16))
        // A name-based UUID (version 8, as its hash is Rise's own choice).
        bytes[6] = bytes[6] & 0x0F | 0x80; bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// `url` was typed or picked in the address field, to go to.
    public func recordTyped(_ url: URL, at date: Date = Date()) {
        guard let key = Self.key(url), key.utf8.count <= 16_384 else { return }
        var typed = storage.typed ?? [:]
        let old = typed[key]
        typed[key] = Typed(count: min(1_000_000, (old?.count ?? 0)+1), last: max(date, old?.last ?? date))
        if typed.count > Self.maximumEntries, let oldest = typed.min(by: { $0.value.last < $1.value.last })?.key { typed[oldest] = nil }
        storage.typed = typed; dirty = true
    }

    public func clear() throws {
        let previous = storage
        storage.snapshot = SharedHistorySnapshot(clearedAt: nextVersion()); storage.typed = nil
        entries = []; dirty = true
        do { try save() }
        catch { storage = previous; entries = previous.snapshot.entries; dirty = true; throw error }
        onChange?()
    }
    /// Every write goes through one queue, in order, so a save in the background can't land after
    /// a later one, such as clearing the history.
    private let writer = DispatchQueue(label: "dev.bartosz.Rise.history-writer", qos: .utility)
    public func save() throws {
        guard dirty else { writer.sync {}; return }
        nonisolated(unsafe) let copy = storage
        let url = storageURL
        try writer.sync { try Self.write(copy, to: url) }
        dirty = false
    }
    /// As `save()`, but encoded and written in the background: a megabyte or two of JSON. A write
    /// that fails is saved again next time.
    public func saveInBackground() {
        guard dirty else { return }
        dirty = false
        nonisolated(unsafe) let copy = storage
        let url = storageURL
        // Only ever touched on the main thread, where the failure is handed back.
        nonisolated(unsafe) weak let history = self
        writer.async {
            do { try Self.write(copy, to: url) }
            catch { DispatchQueue.main.async { history?.dirty = true } }
        }
    }
    private static func write(_ storage: Storage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(storage).write(to: url, options: .atomic)
    }
}
