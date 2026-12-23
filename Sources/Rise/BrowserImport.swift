import AppKit
import Compression
import RiseCore
import SQLite3

/// Another browser whose bookmarks and history Rise can read. They're read where that browser keeps
/// them, from a copy, and nothing there is changed. macOS keeps some browsers' folders from other
/// apps until the person picks the folder themselves (`OnboardingSystem.allowFolder`): Safari's always,
/// and from macOS 27 Chrome's, Brave's, Edge's and Firefox's. Nothing of a browser's is touched until
/// it's chosen.
struct ImportSource: Equatable, Identifiable, Sendable {
    /// How it keeps its things: as Chrome does, as Firefox does, or as Safari does.
    enum Kind: Sendable { case chromium, firefox, safari }
    let id: String
    let name: String
    let kind: Kind
    /// In the Library folder.
    let folder: String

    static let all: [ImportSource] = [
        .init(id: "com.google.Chrome", name: "Google Chrome", kind: .chromium, folder: "Application Support/Google/Chrome"),
        .init(id: "company.thebrowser.Browser", name: "Arc", kind: .chromium, folder: "Application Support/Arc/User Data"),
        .init(id: "company.thebrowser.dia", name: "Dia", kind: .chromium, folder: "Application Support/Dia/User Data"),
        .init(id: "com.apple.Safari", name: "Safari", kind: .safari, folder: "Safari"),
        .init(id: "org.mozilla.firefox", name: "Firefox", kind: .firefox, folder: "Application Support/Firefox"),
        .init(id: "app.zen-browser.zen", name: "Zen", kind: .firefox, folder: "Application Support/zen"),
        .init(id: "com.brave.Browser", name: "Brave", kind: .chromium, folder: "Application Support/BraveSoftware/Brave-Browser"),
        .init(id: "com.microsoft.edgemac", name: "Microsoft Edge", kind: .chromium, folder: "Application Support/Microsoft Edge"),
        .init(id: "com.vivaldi.Vivaldi", name: "Vivaldi", kind: .chromium, folder: "Application Support/Vivaldi"),
        .init(id: "com.operasoftware.Opera", name: "Opera", kind: .chromium, folder: "Application Support/com.operasoftware.Opera"),
        .init(id: "net.imput.helium", name: "Helium", kind: .chromium, folder: "Application Support/net.imput.helium"),
        .init(id: "ai.perplexity.comet", name: "Comet", kind: .chromium, folder: "Application Support/Comet"),
        .init(id: "org.chromium.Chromium", name: "Chromium", kind: .chromium, folder: "Application Support/Chromium"),
    ]
    func place(in library: URL) -> URL { library.appendingPathComponent(folder, isDirectory: true) }
    /// Those on this Mac that have been opened, so have a folder, the default browser first. It only
    /// asks whether that's there, not what's in it.
    @MainActor static func installed() -> [ImportSource] {
        let main = URL(string: "https://example.com").flatMap(NSWorkspace.shared.urlForApplication(toOpen:)).flatMap(Bundle.init(url:))?.bundleIdentifier
        let library = BrowserImport().library
        let here = all.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) != nil && FileManager.default.fileExists(atPath: $0.place(in: library).path) }
        return here.filter { $0.id == main } + here.filter { $0.id != main }
    }
    @MainActor var icon: NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}

/// What one profile of another browser holds, as Rise would keep it.
struct ImportedProfile: Equatable, Sendable {
    struct Page: Equatable, Sendable { var url: URL, title: String, icon: Data? }
    var name: String
    /// Names the browser and the profile, for its visits (`BrowsingHistory.bringIn`).
    var source: String
    var bookmarks: [Page] = []
    var history: [BrowsingHistory.ImportedPage] = []
    var isEmpty: Bool { bookmarks.isEmpty && history.isEmpty }
}

enum ImportProblem: Error, Equatable {
    /// macOS keeps the folder from Rise until the person allows it. It says no at once, without asking them.
    case notAllowed
    /// The browser has nothing Rise can bring in.
    case nothing
    case unreadable
}

/// Reads another browser's files. Slow enough, with years of history, to be kept off the main thread.
struct BrowserImport: Sendable {
    var library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    /// More than Rise keeps, as some of a browser's rows are one page to Rise.
    static let historyRows = BrowsingHistory.maximumEntries*2

    /// Every profile with something in it, the one used last first.
    func profiles(of source: ImportSource) throws -> [ImportedProfile] {
        let folder = source.place(in: library)
        try Self.look(in: folder)
        var profiles: [ImportedProfile]
        switch source.kind {
        case .chromium: profiles = try chromiumProfiles(source, in: folder)
        case .firefox: profiles = try firefoxProfiles(source, in: folder)
        case .safari: profiles = [try safariProfile(source, in: folder)]
        }
        profiles.removeAll(where: \.isEmpty)
        guard !profiles.isEmpty else { throw ImportProblem.nothing }
        return profiles
    }
    /// Asks for the folder's contents, which macOS may refuse; a browser that's never been opened has
    /// no folder.
    private static func look(in folder: URL) throws {
        do { _ = try FileManager.default.contentsOfDirectory(atPath: folder.path) }
        catch { throw problem(error) }
    }
    static func problem(_ error: Error) -> ImportProblem {
        if let problem = error as? ImportProblem { return problem }
        var next: NSError? = error as NSError
        while let error = next {
            if error.domain == NSCocoaErrorDomain, [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(error.code) { return .notAllowed }
            if error.domain == NSPOSIXErrorDomain, [EPERM, EACCES].contains(Int32(error.code)) { return .notAllowed }
            if error.domain == NSCocoaErrorDomain, [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains(error.code) { return .nothing }
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return .unreadable
    }
    /// Each one that can be read: one that can't doesn't keep the others back, unless it's all there is.
    private static func each<Place>(_ places: [Place], _ read: (Place) throws -> ImportedProfile?) throws -> [ImportedProfile] {
        var profiles: [ImportedProfile] = [], problem: Error?
        for place in places {
            do { if let profile = try read(place) { profiles.append(profile) } } catch { problem = problem ?? error }
        }
        if let problem, profiles.allSatisfy(\.isEmpty) { throw problem }
        return profiles
    }
    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    static func isPage(_ url: URL?) -> Bool { ["http", "https"].contains(url?.scheme?.lowercased() ?? "") && url?.host?.isEmpty == false }
    private static func page(_ address: String?, _ title: String?) -> ImportedProfile.Page? {
        guard let address, let url = URL(string: address), isPage(url) else { return nil }
        return .init(url: url, title: (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines), icon: nil)
    }

    // MARK: Chrome, and the browsers made from it

    private func chromiumProfiles(_ source: ImportSource, in folder: URL) throws -> [ImportedProfile] {
        let state = (try? Data(contentsOf: folder.appendingPathComponent("Local State"))).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let known = state?["profile"] as? [String: Any], names = known?["info_cache"] as? [String: [String: Any]] ?? [:]
        let last = known?["last_used"] as? String
        // Opera keeps its one profile in the folder itself.
        let folders = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0 == "Default" || $0.hasPrefix("Profile ") }.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        let ordered = folders.filter { $0 == last }+folders.filter { $0 != last }
        return try Self.each(ordered.isEmpty ? [""] : ordered) { name in
            let place = name.isEmpty ? folder : folder.appendingPathComponent(name, isDirectory: true)
            var profile = ImportedProfile(name: names[name]?["name"] as? String ?? (name.isEmpty ? source.name : name), source: "\(source.id)/\(name)")
            // Chrome keeps the bookmarks of the Google account it's signed in to in a file of their own.
            for file in ["Bookmarks", "AccountBookmarks"] {
                let file = place.appendingPathComponent(file)
                if Self.exists(file) { profile.bookmarks += try Self.chromiumBookmarks(Data(contentsOf: file)) }
            }
            // Arc's pinned tabs and favourites stand in for the bookmarks it doesn't have.
            if source.id == "company.thebrowser.Browser", name == folders.first {
                let sidebar = folder.deletingLastPathComponent().appendingPathComponent("StorableSidebar.json")
                if let data = try? Data(contentsOf: sidebar) { profile.bookmarks += Self.arcPins(data) }
            }
            profile.bookmarks = Self.unique(profile.bookmarks)
            let history = place.appendingPathComponent("History")
            if Self.exists(history) { profile.history = try Self.chromiumHistory(history) }
            let icons = place.appendingPathComponent("Favicons")
            if !profile.bookmarks.isEmpty, Self.exists(icons), let database = try? ImportDatabase(copying: icons) {
                profile.bookmarks = database.withIcons(profile.bookmarks, sql: """
                    SELECT b.image_data FROM icon_mapping m JOIN favicon_bitmaps b ON b.icon_id = m.icon_id
                    WHERE m.page_url = ? AND length(b.image_data) > 0 ORDER BY abs(b.width-32) LIMIT 1
                    """)
            }
            return profile
        }
    }
    private static func unique(_ pages: [ImportedProfile.Page]) -> [ImportedProfile.Page] {
        var seen = Set<String>()
        return pages.filter { page in Bookmark.key(page.url).map { seen.insert($0).inserted } ?? false }
    }
    /// Chrome's file, its folders laid out one after another: the bar's first, as they show.
    static func chromiumBookmarks(_ data: Data) throws -> [ImportedProfile.Page] {
        guard let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let roots = file["roots"] as? [String: Any] else { throw ImportProblem.unreadable }
        var pages: [ImportedProfile.Page] = []
        func walk(_ node: Any?) {
            guard let node = node as? [String: Any] else { return }
            if node["type"] as? String == "url", let page = page(node["url"] as? String, node["name"] as? String) { pages.append(page) }
            (node["children"] as? [Any])?.forEach(walk)
        }
        ["bookmark_bar", "other", "synced"].forEach { walk(roots[$0]) }
        return pages
    }
    static func chromiumHistory(_ file: URL) throws -> [BrowsingHistory.ImportedPage] {
        // Microseconds since 1601.
        try ImportDatabase(copying: file).pages("""
            SELECT url, title, visit_count, typed_count, last_visit_time/1000000.0-11644473600 FROM urls
            WHERE hidden = 0 AND visit_count > 0 ORDER BY last_visit_time DESC LIMIT \(historyRows)
            """)
    }
    /// The favourites at the top of Arc's sidebar, then each space's pinned tabs, in their order.
    static func arcPins(_ data: Data) -> [ImportedProfile.Page] {
        guard let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let containers = (file["sidebar"] as? [String: Any])?["containers"] as? [[String: Any]] else { return [] }
        var pages: [ImportedProfile.Page] = []
        for container in containers {
            var items: [String: [String: Any]] = [:]
            // Lists of an identifier and what it names, one after the other.
            for case let item as [String: Any] in container["items"] as? [Any] ?? [] { if let id = item["id"] as? String { items[id] = item } }
            var seen = Set<String>()
            func walk(_ id: String) {
                guard seen.insert(id).inserted, let item = items[id] else { return }
                if let tab = (item["data"] as? [String: Any])?["tab"] as? [String: Any],
                   let page = page(tab["savedURL"] as? String, item["title"] as? String ?? tab["savedTitle"] as? String) { pages.append(page) }
                (item["childrenIds"] as? [String])?.forEach(walk)
            }
            (container["topAppsContainerIDs"] as? [Any])?.compactMap { $0 as? String }.forEach(walk)
            for case let space as [String: Any] in container["spaces"] as? [Any] ?? [] {
                let ids = space["containerIDs"] as? [String] ?? []
                if let pinned = ids.firstIndex(of: "pinned"), ids.indices.contains(pinned+1) { walk(ids[pinned+1]) }
            }
        }
        return pages
    }

    // MARK: Firefox, and Zen

    private func firefoxProfiles(_ source: ImportSource, in folder: URL) throws -> [ImportedProfile] {
        guard let list = try? String(contentsOf: folder.appendingPathComponent("profiles.ini"), encoding: .utf8) else { throw ImportProblem.nothing }
        return try Self.each(Self.firefoxFolders(list)) { name, path, isRelative in
            let place = isRelative ? folder.appendingPathComponent(path, isDirectory: true) : URL(fileURLWithPath: path, isDirectory: true)
            let file = place.appendingPathComponent("places.sqlite")
            guard Self.exists(file) else { return nil }
            let places = try ImportDatabase(copying: file)
            // Zen's pinned tabs come first, as Arc's do.
            let pins = (try? Data(contentsOf: place.appendingPathComponent("zen-sessions.jsonlz4"))).flatMap(Self.mozillaFile).map(Self.zenPins) ?? []
            var profile = ImportedProfile(name: name, source: "\(source.id)/\(path)", bookmarks: Self.unique(try pins+places.firefoxBookmarks()))
            profile.history = try places.pages("""
                SELECT url, title, visit_count, typed, last_visit_date/1000000.0 FROM moz_places
                WHERE hidden = 0 AND visit_count > 0 AND last_visit_date IS NOT NULL ORDER BY last_visit_date DESC LIMIT \(Self.historyRows)
                """)
            let icons = place.appendingPathComponent("favicons.sqlite")
            if !profile.bookmarks.isEmpty, Self.exists(icons), let database = try? ImportDatabase(copying: icons) {
                // A width of 65535 is a drawing, which Rise's bookmarks don't keep.
                profile.bookmarks = database.withIcons(profile.bookmarks, sql: """
                    SELECT i.data FROM moz_pages_w_icons p JOIN moz_icons_to_pages t ON t.page_id = p.id JOIN moz_icons i ON i.id = t.icon_id
                    WHERE p.page_url = ? AND i.width <= 256 AND length(i.data) > 0 ORDER BY abs(i.width-32) LIMIT 1
                    """)
            }
            return profile
        }
    }
    /// What's in a file Firefox squeezed: eight letters, how long it was, then one LZ4 block.
    static func mozillaFile(_ data: Data) -> Data? {
        let head = Array(data.prefix(12))
        guard head.count == 12, head.starts(with: Array("mozLz40\0".utf8)) else { return nil }
        let size = head[8...].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size <= 256 << 20 else { return nil }
        let block = Array(data.dropFirst(12))
        var plain = [UInt8](repeating: 0, count: size)
        guard compression_decode_buffer(&plain, size, block, block.count, nil, COMPRESSION_LZ4_RAW) == size else { return nil }
        return Data(plain)
    }
    /// Zen's Essentials, then the tabs pinned in its spaces, each at the page it was pinned at.
    static func zenPins(_ data: Data) -> [ImportedProfile.Page] {
        guard let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tabs = file["tabs"] as? [[String: Any]] else { return [] }
        let pinned = tabs.filter { $0["pinned"] as? Bool == true && $0["zenIsEmpty"] as? Bool != true }
        return (pinned.filter { $0["zenEssential"] as? Bool == true }+pinned.filter { $0["zenEssential"] as? Bool != true }).compactMap { tab in
            let entries = tab["entries"] as? [[String: Any]] ?? [], shown = (tab["index"] as? Int ?? entries.count)-1
            guard let entry = (tab["_zenPinnedInitialState"] as? [String: Any])?["entry"] as? [String: Any] ?? (entries.indices.contains(shown) ? entries[shown] : entries.last),
                  let page = page(entry["url"] as? String, tab["zenStaticLabel"] as? String ?? entry["title"] as? String), !isBrowsersOwn(page.url) else { return nil }
            return page
        }
    }
    /// The links Firefox and Zen come with, which nobody chose to keep.
    static func isBrowsersOwn(_ url: URL) -> Bool {
        switch url.host?.lowercased() {
        case "zen-browser.app": return true
        case "www.mozilla.org", "support.mozilla.org":
            let path = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
            return ["/contribute", "/about", "/products/firefox", "/kb/customize-firefox-controls-buttons-and-toolbars",
                    "/firefox/central", "/firefox/customize", "/firefox/help"].contains { path.hasSuffix($0) }
        default: return false
        }
    }
    static func firefoxFolders(_ list: String) -> [(name: String, path: String, isRelative: Bool)] {
        var found: [(String, String, Bool)] = [], values: [String: String] = [:], isProfile = false
        func finish() {
            if isProfile, let path = values["Path"] { found.append((values["Name"] ?? path, path, values["IsRelative"] != "0")) }
            values = [:]
        }
        for line in list.components(separatedBy: .newlines) {
            if line.hasPrefix("[") { finish(); isProfile = line.hasPrefix("[Profile") }
            else if let split = line.firstIndex(of: "=") { values[String(line[..<split])] = String(line[line.index(after: split)...]) }
        }
        finish()
        return found
    }

    // MARK: Safari

    private func safariProfile(_ source: ImportSource, in folder: URL) throws -> ImportedProfile {
        var profile = ImportedProfile(name: source.name, source: source.id)
        do {
            let file = folder.appendingPathComponent("Bookmarks.plist")
            if Self.exists(file) { profile.bookmarks = Self.unique(Self.safariBookmarks(try Data(contentsOf: file))) }
            let history = folder.appendingPathComponent("History.db")
            if Self.exists(history) {
                // Seconds since 2001.
                profile.history = try ImportDatabase(copying: history).pages("""
                    SELECT i.url, v.title, i.visit_count, 0, MAX(v.visit_time)+978307200 FROM history_items i JOIN history_visits v ON v.history_item = i.id
                    WHERE i.visit_count > 0 GROUP BY i.id ORDER BY MAX(v.visit_time) DESC LIMIT \(Self.historyRows)
                    """)
            }
        } catch { throw Self.problem(error) }
        return profile
    }
    static func safariBookmarks(_ data: Data) -> [ImportedProfile.Page] {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [] }
        var pages: [ImportedProfile.Page] = []
        func walk(_ node: [String: Any]) {
            if node["Title"] as? String == "com.apple.ReadingList" { return }
            if let page = page(node["URLString"] as? String, (node["URIDictionary"] as? [String: Any])?["title"] as? String) { pages.append(page) }
            (node["Children"] as? [[String: Any]])?.forEach(walk)
        }
        walk(root)
        return pages
    }

    // MARK: A bookmarks file

    /// The HTML file every browser can export its bookmarks to.
    static func bookmarksFile(_ html: String) -> [ImportedProfile.Page] {
        guard let link = try? NSRegularExpression(pattern: "<a\\s([^>]*)>(.*?)</a>", options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let value = try? NSRegularExpression(pattern: "(href|icon)\\s*=\\s*\"([^\"]*)\"", options: .caseInsensitive) else { return [] }
        let text = html as NSString
        return unique(link.matches(in: html, range: NSRange(location: 0, length: text.length)).compactMap { match in
            let tag = text.substring(with: match.range(at: 1)), inside = tag as NSString
            var values: [String: String] = [:]
            for found in value.matches(in: tag, range: NSRange(location: 0, length: inside.length)) {
                values[inside.substring(with: found.range(at: 1)).lowercased()] = inside.substring(with: found.range(at: 2))
            }
            let title = text.substring(with: match.range(at: 2)).replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            guard var page = page(values["href"].map(plain), plain(title)) else { return nil }
            if let icon = values["icon"], let comma = icon.range(of: ";base64,") { page.icon = Data(base64Encoded: String(icon[comma.upperBound...])) }
            return page
        })
    }
    /// HTML's entities, as bookmark files write them.
    private static func plain(_ text: String) -> String {
        var text = text
        if text.contains("&#"), let number = try? NSRegularExpression(pattern: "&#(x?)([0-9a-f]+);", options: .caseInsensitive) {
            for match in number.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                guard let whole = Range(match.range, in: text), let digits = Range(match.range(at: 2), in: text),
                      let code = UInt32(text[digits], radix: match.range(at: 1).length > 0 ? 16 : 10), let scalar = Unicode.Scalar(code) else { continue }
                text.replaceSubrange(whole, with: String(Character(scalar)))
            }
        }
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character, options: .caseInsensitive)
        }
        return text
    }
}

/// A copy of another browser's database, which that browser may have open and locked. The copy is
/// Rise's alone, in a folder only the person can open, and gone once it's been read.
final class ImportDatabase {
    private var database: OpaquePointer?
    private let folder: URL
    init(copying file: URL) throws {
        let files = FileManager.default
        folder = files.temporaryDirectory.appendingPathComponent("Rise Import \(UUID().uuidString)", isDirectory: true)
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let copy = folder.appendingPathComponent(file.lastPathComponent)
            try files.copyItem(at: file, to: copy)
            // What's been written since the file itself was, which SQLite puts in as it opens the copy.
            for ending in ["-wal", "-journal"] where files.fileExists(atPath: file.path+ending) {
                try? files.copyItem(atPath: file.path+ending, toPath: copy.path+ending)
            }
            guard sqlite3_open_v2(copy.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw ImportProblem.unreadable }
        } catch {
            sqlite3_close(database); try? files.removeItem(at: folder)
            throw BrowserImport.problem(error)
        }
    }
    deinit { sqlite3_close(database); try? FileManager.default.removeItem(at: folder) }

    private func rows(_ sql: String, _ row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw ImportProblem.unreadable }
        defer { sqlite3_finalize(statement) }
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW { row(statement); step = sqlite3_step(statement) }
        guard step == SQLITE_DONE else { throw ImportProblem.unreadable }
    }
    private static func text(_ statement: OpaquePointer, _ column: Int32) -> String? { sqlite3_column_text(statement, column).map { String(cString: $0) } }

    /// Rows of an address, a title, its visits, how many were typed, and the last one's time.
    func pages(_ sql: String) throws -> [BrowsingHistory.ImportedPage] {
        var pages: [BrowsingHistory.ImportedPage] = []
        try rows(sql) { row in
            guard let url = Self.text(row, 0).flatMap(URL.init(string:)), BrowserImport.isPage(url) else { return }
            pages.append(.init(url: url, title: Self.text(row, 1) ?? "", visits: Int(sqlite3_column_int64(row, 2)), typed: Int(sqlite3_column_int64(row, 3)),
                               lastVisited: Date(timeIntervalSince1970: sqlite3_column_double(row, 4))))
        }
        return pages
    }
    /// The toolbar's bookmarks, then the menu's and the rest, without the copies its tags keep.
    func firefoxBookmarks() throws -> [ImportedProfile.Page] {
        struct Node { let id: Int64, isFolder: Bool, guid: String, page: ImportedProfile.Page? }
        var children: [Int64: [Node]] = [:], roots: [String: Int64] = [:]
        try rows("SELECT b.id, b.type, b.parent, b.guid, b.title, p.url, p.title FROM moz_bookmarks b LEFT JOIN moz_places p ON p.id = b.fk ORDER BY b.parent, b.position") { row in
            let id = sqlite3_column_int64(row, 0), guid = Self.text(row, 3) ?? "", type = sqlite3_column_int(row, 1)
            var page: ImportedProfile.Page?
            if type == 1, let url = Self.text(row, 5).flatMap(URL.init(string:)), BrowserImport.isPage(url), !BrowserImport.isBrowsersOwn(url) {
                page = .init(url: url, title: Self.text(row, 4) ?? Self.text(row, 6) ?? "", icon: nil)
            }
            children[sqlite3_column_int64(row, 2), default: []].append(Node(id: id, isFolder: type == 2, guid: guid, page: page))
            if type == 2 { roots[guid] = id }
        }
        var pages: [ImportedProfile.Page] = []
        func walk(_ id: Int64, depth: Int) {
            guard depth < 64 else { return }
            for node in children[id] ?? [] {
                if let page = node.page { pages.append(page) }
                if node.isFolder { walk(node.id, depth: depth+1) }
            }
        }
        for root in ["toolbar_____", "menu________", "unfiled_____", "mobile______"] { if let id = roots[root] { walk(id, depth: 0) } }
        return pages
    }
    /// The pages with each one's icon, which `sql` finds by its address.
    func withIcons(_ pages: [ImportedProfile.Page], sql: String) -> [ImportedProfile.Page] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return pages }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        return pages.map { page in
            sqlite3_reset(statement); sqlite3_bind_text(statement, 1, page.url.absoluteString, -1, transient)
            guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { return page }
            var page = page
            page.icon = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            return page
        }
    }
}

@MainActor extension BrowserController {
    /// What an import added, to tell the person.
    struct Imported: Equatable { var bookmarks = 0, pages = 0 }
    /// Another browser's things among Rise's own: its bookmarks after the ones here, and its history
    /// where typing an address looks. A private window's are the main window's.
    @discardableResult func bringIn(_ profile: ImportedProfile, bookmarks bringsBookmarks: Bool = true, history bringsHistory: Bool = true) -> Imported {
        if isPrivate, let main = AppDelegate.shared?.browser { return main.bringIn(profile, bookmarks: bringsBookmarks, history: bringsHistory) }
        var imported = Imported()
        if bringsBookmarks {
            imported.bookmarks = bookmarks.add(profile.bookmarks.map { page in
                (page.url, page.title, FaviconSnapshot.encode(page.icon.flatMap(FaviconSnapshot.decode)))
            })
        }
        if bringsHistory {
            imported.pages = browsingHistory.bringIn(profile.history, from: profile.source)
            browsingHistory.saveInBackground()
        }
        return imported
    }
}
