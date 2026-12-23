import AppKit
import Compression
import SQLite3
import XCTest
import RiseCore
@testable import Rise

/// Other browsers' files, made here as each keeps them, read by `BrowserImport`.
@MainActor final class BrowserImportTests: XCTestCase {
    private var library: URL!
    override func setUp() async throws {
        library = FileManager.default.temporaryDirectory.appendingPathComponent("Rise Import Tests \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: library) }
    private func source(_ id: String) -> ImportSource { ImportSource.all.first { $0.id == id }! }
    private func folder(_ path: String) throws -> URL {
        let url = library.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    private func database(_ file: URL, _ sql: String) {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &database), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(database)))
        sqlite3_close(database)
    }
    private func write(_ value: Any, _ file: URL) throws { try JSONSerialization.data(withJSONObject: value).write(to: file) }
    private func link(_ name: String, _ url: String) -> [String: Any] { ["type": "url", "name": name, "url": url] }
    private static let chromeHistory = "CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, last_visit_time INTEGER, hidden INTEGER);"
    private var png: Data {
        FaviconSnapshot.encode(NSImage(size: NSSize(width: 32, height: 32), flipped: false) { NSColor.red.setFill(); $0.fill(); return true })!
    }

    func testChromesProfilesComeWithTheLastUsedFirst() throws {
        let chrome = try folder("Application Support/Google/Chrome"), home = try folder("Application Support/Google/Chrome/Default"), work = try folder("Application Support/Google/Chrome/Profile 1")
        _ = try folder("Application Support/Google/Chrome/Profile 2")
        try write(["profile": ["last_used": "Profile 1", "info_cache": ["Default": ["name": "Home"], "Profile 1": ["name": "Work"]]]], chrome.appendingPathComponent("Local State"))
        let bar: [String: Any] = ["type": "folder", "name": "Bar", "children": [
            link("First", "https://first.example.com/"),
            ["type": "folder", "name": "Trips", "children": [link("Second", "https://second.example.com/a"), link("Again", "https://first.example.com")]],
            link("Script", "javascript:alert(1)"), link("Settings", "chrome://settings"),
        ]]
        try write(["roots": ["other": ["type": "folder", "children": [link("Third", "https://third.example.com/")]], "bookmark_bar": bar, "sync_transaction_version": "1"]], work.appendingPathComponent("Bookmarks"))
        try write(["roots": ["bookmark_bar": ["type": "folder", "children": [link("Home", "https://home.example.com/")]]]], home.appendingPathComponent("Bookmarks"))
        // 2026-01-01 00:00 UTC, in Chrome's microseconds since 1601.
        let time = (1_767_225_600+11_644_473_600)*1_000_000
        database(work.appendingPathComponent("History"), Self.chromeHistory+"""
            INSERT INTO urls VALUES(1,'https://first.example.com/','First',7,2,\(time),0),(2,'https://hidden.example.com/','Hidden',7,2,\(time),1),
            (3,'https://never.example.com/','Never',0,0,\(time),0),(4,'file:///etc/hosts','File',3,0,\(time),0),(5,'https://later.example.com/','Later',1,0,\(time+1_000_000),0);
            """)
        let hex = png.map { String(format: "%02x", $0) }.joined()
        database(work.appendingPathComponent("Favicons"), """
            CREATE TABLE icon_mapping(id INTEGER, page_url TEXT, icon_id INTEGER); CREATE TABLE favicon_bitmaps(id INTEGER, icon_id INTEGER, image_data BLOB, width INTEGER);
            INSERT INTO icon_mapping VALUES(1,'https://first.example.com/',9); INSERT INTO favicon_bitmaps VALUES(1,9,x'00',16),(2,9,x'\(hex)',32);
            """)
        let profiles = try BrowserImport(library: library).profiles(of: source("com.google.Chrome"))
        XCTAssertEqual(profiles.map(\.name), ["Work", "Home"], "The one used last, then the other; one with nothing in it isn't offered")
        XCTAssertEqual(profiles[0].bookmarks.map(\.title), ["First", "Second", "Third"], "The bar first, folders laid out, each page once, and only web pages")
        XCTAssertEqual(profiles[0].bookmarks[0].icon, png); XCTAssertNil(profiles[0].bookmarks[1].icon)
        XCTAssertEqual(profiles[0].history.map(\.title), ["Later", "First"], "The latest first, without hidden, unvisited or local pages")
        XCTAssertEqual(profiles[0].history[1], .init(url: URL(string: "https://first.example.com/")!, title: "First", visits: 7, typed: 2, lastVisited: Date(timeIntervalSince1970: 1_767_225_600)))
    }

    func testArcsPinnedTabsStandInForBookmarks() throws {
        _ = try folder("Application Support/Arc/User Data/Default")
        func tab(_ id: String, _ url: String, _ saved: String, title: String? = nil) -> [String: Any] {
            ["id": id, "title": title ?? NSNull(), "childrenIds": [], "data": ["tab": ["savedURL": url, "savedTitle": saved]]]
        }
        func list(_ id: String, _ children: [String]) -> [String: Any] { ["id": id, "childrenIds": children, "data": ["itemContainer": [:]]] }
        let items: [Any] = ["top", list("top", ["a"]), "pins", list("pins", ["folder", "b"]), "folder", list("folder", ["c"]), "loose", list("loose", ["d"]),
                            "a", tab("a", "https://a.example.com/", "A"), "b", tab("b", "https://b.example.com/", "B", title: "Renamed"),
                            "c", tab("c", "https://c.example.com/", "C"), "d", tab("d", "https://d.example.com/", "D")]
        try write(["sidebar": ["containers": [["global": [:]], ["topAppsContainerIDs": [["default": true], "top"], "items": items,
                                                               "spaces": ["s", ["id": "s", "containerIDs": ["unpinned", "loose", "pinned", "pins"]]]]]]],
                  library.appendingPathComponent("Application Support/Arc/StorableSidebar.json"))
        let profile = try XCTUnwrap(BrowserImport(library: library).profiles(of: source("company.thebrowser.Browser")).first)
        XCTAssertEqual(profile.bookmarks.map(\.title), ["A", "C", "Renamed"], "Favourites, then pinned tabs in order, and none that are only open")
    }

    func testFirefoxsBookmarksLeaveOutItsTags() throws {
        let profile = try folder("Application Support/zen/Profiles/abc.default")
        try """
            [Profile1]
            Name=Everyday
            IsRelative=1
            Path=Profiles/abc.default

            [Profile0]
            Name=Gone
            IsRelative=1
            Path=Profiles/gone

            [General]
            StartWithLastProfile=1
            """.write(to: library.appendingPathComponent("Application Support/zen/profiles.ini"), atomically: true, encoding: .utf8)
        database(profile.appendingPathComponent("places.sqlite"), """
            PRAGMA journal_mode=WAL;
            CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed INTEGER, last_visit_date INTEGER, hidden INTEGER);
            CREATE TABLE moz_bookmarks(id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, guid TEXT);
            INSERT INTO moz_places VALUES(1,'https://one.example.com/','One',4,1,1767225600000000,0),(2,'https://two.example.com/','Two',0,0,NULL,0),(3,'https://redirect.example.com/','R',4,0,1767225600000000,1);
            INSERT INTO moz_bookmarks VALUES(1,2,NULL,0,0,'','root________'),(2,2,NULL,1,0,'menu','menu________'),(3,2,NULL,1,1,'toolbar','toolbar_____'),(4,2,NULL,1,2,'tags','tags________'),
            (5,1,1,3,0,NULL,'aaaaaaaaaaaa'),(6,2,NULL,2,0,'Folder','bbbbbbbbbbbb'),(7,1,2,6,0,'Mine','cccccccccccc'),(8,2,NULL,4,0,'tag','dddddddddddd'),(9,1,2,8,0,'Tagged','eeeeeeeeeeee');
            """)
        let read = try BrowserImport(library: library).profiles(of: source("app.zen-browser.zen"))
        XCTAssertEqual(read.map(\.name), ["Everyday"])
        XCTAssertEqual(read[0].bookmarks.map(\.title), ["One", "Mine"], "The toolbar's, called what the page is where they've no name, then the menu's")
        XCTAssertEqual(read[0].history.map(\.title), ["One"])
        XCTAssertEqual(read[0].history[0].lastVisited, Date(timeIntervalSince1970: 1_767_225_600))
    }

    /// As Firefox writes them: eight letters, how long it is unpacked, and one LZ4 block.
    private func squeezed(_ value: Any) throws -> Data {
        let plain = Array(try JSONSerialization.data(withJSONObject: value))
        var block = [UInt8](repeating: 0, count: plain.count+1024)
        let size = compression_encode_buffer(&block, block.count, plain, plain.count, nil, COMPRESSION_LZ4_RAW)
        return Data("mozLz40\0".utf8)+withUnsafeBytes(of: UInt32(plain.count).littleEndian) { Data($0) }+Data(block.prefix(size))
    }
    func testZensPinnedTabsComeAndMozillasOwnLinksStay() throws {
        let zen = try folder("Application Support/zen"), place = try folder("Application Support/zen/Profiles/abc.default")
        try "[Profile0]\nName=Default\nIsRelative=1\nPath=Profiles/abc.default\n".write(to: zen.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)
        database(place.appendingPathComponent("places.sqlite"), """
            CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed INTEGER, last_visit_date INTEGER, hidden INTEGER);
            CREATE TABLE moz_bookmarks(id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, guid TEXT);
            INSERT INTO moz_places VALUES(1,'https://support.mozilla.org/products/firefox','',0,0,NULL,0),(2,'https://www.mozilla.org/about/','',0,0,NULL,0),(3,'https://www.mozilla.org/en-US/firefox/new/','',0,0,NULL,0),
            (4,'https://support.mozilla.org/kb/customize-firefox-controls-buttons-and-toolbars?utm_source=firefox-browser','',0,0,NULL,0);
            INSERT INTO moz_bookmarks VALUES(2,2,NULL,1,0,'menu','menu________'),(5,1,1,2,0,'Get Help','a'),(6,1,2,2,1,'About Us','b'),(7,1,3,2,2,'Chosen','c'),(8,1,4,2,3,'Customize','d');
            """)
        func tab(_ title: String, _ url: String, pinnedAt: String? = nil, pinned: Bool = true, essential: Bool = false, empty: Bool = false, label: String? = nil) -> [String: Any] {
            var tab: [String: Any] = ["entries": [["url": "https://before.example.com/", "title": "Before"], ["url": url, "title": title]], "index": 2, "pinned": pinned, "zenEssential": essential, "zenIsEmpty": empty]
            if let pinnedAt { tab["_zenPinnedInitialState"] = ["entry": ["url": pinnedAt, "title": title]] }
            tab["zenStaticLabel"] = label ?? NSNull()
            return tab
        }
        let tabs = [tab("Folder", "about:blank", empty: true), tab("Wandered", "https://far.example.com/", pinnedAt: "https://pinned.example.com/"), tab("Named", "https://named.example.com/", label: "Mine"),
                    tab("Open", "https://open.example.com/", pinned: false), tab("Mail", "https://mail.example.com/", essential: true), tab("Zen", "https://zen-browser.app/welcome")]
        try squeezed(["tabs": tabs]).write(to: place.appendingPathComponent("zen-sessions.jsonlz4"))
        let profile = try XCTUnwrap(BrowserImport(library: library).profiles(of: source("app.zen-browser.zen")).first)
        XCTAssertEqual(profile.bookmarks.map(\.title), ["Mail", "Wandered", "Mine", "Chosen"], "Essentials, pinned tabs, then bookmarks, without the ones Firefox and Zen come with")
        XCTAssertEqual(profile.bookmarks[1].url.host, "pinned.example.com", "Where it was pinned, not where it's got to")
        XCTAssertNil(BrowserImport.mozillaFile(Data("mozLz40\0".utf8)+Data([255, 255, 255, 255, 1]))); XCTAssertNil(BrowserImport.mozillaFile(Data("{}".utf8)))
    }

    func testAProfileThatCantBeReadDoesntKeepTheOthersBack() throws {
        let good = try folder("Application Support/Google/Chrome/Default"), bad = try folder("Application Support/Google/Chrome/Profile 1")
        try write(["roots": ["bookmark_bar": ["type": "folder", "children": [link("Home", "https://home.example.com/")]]]], good.appendingPathComponent("Bookmarks"))
        try Data("not a database".utf8).write(to: bad.appendingPathComponent("History"))
        XCTAssertEqual(try BrowserImport(library: library).profiles(of: source("com.google.Chrome")).map(\.name), ["Default"])
    }

    func testSafarisReadingListStaysBehind() throws {
        let safari = try folder("Safari")
        func leaf(_ title: String, _ url: String) -> [String: Any] { ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": url, "URIDictionary": ["title": title]] }
        let root: [String: Any] = ["Children": [
            ["Title": "BookmarksBar", "Children": [leaf("One", "https://one.example.com/"), ["Title": "Folder", "Children": [leaf("Two", "https://two.example.com/")]]]],
            ["Title": "com.apple.ReadingList", "Children": [leaf("Later", "https://later.example.com/")]],
        ]]
        try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0).write(to: safari.appendingPathComponent("Bookmarks.plist"))
        database(safari.appendingPathComponent("History.db"), """
            CREATE TABLE history_items(id INTEGER PRIMARY KEY, url TEXT, visit_count INTEGER); CREATE TABLE history_visits(id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL, title TEXT);
            INSERT INTO history_items VALUES(1,'https://one.example.com/',2); INSERT INTO history_visits VALUES(1,1,100,'Old'),(2,1,788918400,'New');
            """)
        let profile = try XCTUnwrap(BrowserImport(library: library).profiles(of: source("com.apple.Safari")).first)
        XCTAssertEqual(profile.bookmarks.map(\.title), ["One", "Two"])
        XCTAssertEqual(profile.history, [.init(url: URL(string: "https://one.example.com/")!, title: "New", visits: 2, lastVisited: Date(timeIntervalSince1970: 1_767_225_600))])
    }

    func testWhatGoesWrongIsSaidPlainly() throws {
        let reader = BrowserImport(library: library)
        XCTAssertThrowsError(try reader.profiles(of: source("com.google.Chrome"))) { XCTAssertEqual($0 as? ImportProblem, .nothing) }
        let safari = try folder("Safari")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: safari.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: safari.path) }
        XCTAssertThrowsError(try reader.profiles(of: source("com.apple.Safari"))) { XCTAssertEqual($0 as? ImportProblem, .notAllowed) }
        let dia = try folder("Application Support/Dia/User Data/Default")
        try Data("not a database".utf8).write(to: dia.appendingPathComponent("History"))
        XCTAssertThrowsError(try reader.profiles(of: source("company.thebrowser.dia"))) { XCTAssertEqual($0 as? ImportProblem, .unreadable) }
        let left = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("Rise Import ") && !$0.hasPrefix("Rise Import Tests") }
        XCTAssertEqual(left, [], "No copy of anyone's history is left behind")
    }

    func testABookmarksFileFromAnyBrowser() {
        let pages = BrowserImport.bookmarksFile("""
            <!DOCTYPE NETSCAPE-Bookmark-file-1><DL><p><DT><H3>Bar</H3><DL><p>
            <DT><A HREF="https://one.example.com/?a=1&amp;b=2" ADD_DATE="1" ICON="data:image/png;base64,\(png.base64EncodedString())">Q&amp;A &#8211; &quot;One&quot;</A>
            <DT><a href="https://two.example.com/">Two</a><DT><A HREF="place:sort=8">Recent</A><DT><A HREF="https://two.example.com">Twice</A></DL></DL>
            """)
        XCTAssertEqual(pages.map(\.title), ["Q&A – \"One\"", "Two"])
        XCTAssertEqual(pages.first?.url.absoluteString, "https://one.example.com/?a=1&b=2"); XCTAssertEqual(pages.first?.icon, png)
    }

    func testBroughtInTwiceNothingIsDoubled() {
        _ = NSApplication.shared
        let preferences = UserDefaults(suiteName: "Rise.Import.\(UUID())")!
        let browser = BrowserController(sessionURL: library.appendingPathComponent("session.json"), restore: false, preferences: preferences)
        defer { browser.saveWork?.cancel(); browser.suggestionFavicons.cancel(); browser.window?.close() }
        browser.bookmarks.add(url: URL(string: "https://mine.example.com/")!, title: "Mine", icon: nil, darkIcon: nil)
        let profile = ImportedProfile(name: "Home", source: "test/Default",
            bookmarks: [.init(url: URL(string: "https://one.example.com/")!, title: "One", icon: png), .init(url: URL(string: "https://mine.example.com")!, title: "Theirs", icon: Data([1]))],
            history: [.init(url: URL(string: "https://one.example.com/")!, title: "One", visits: 5, lastVisited: Date())])
        XCTAssertEqual(browser.bringIn(profile), .init(bookmarks: 1, pages: 1))
        XCTAssertEqual(browser.bookmarks.items.map(\.title), ["Mine", "One"]); XCTAssertNotNil(browser.bookmarks.items[1].icon)
        XCTAssertEqual(browser.bringIn(profile), .init(), "Nothing's new the second time, and it says so")
        XCTAssertEqual(browser.browsingHistory.visits(to: URL(string: "https://one.example.com/")), 5)
        XCTAssertEqual(browser.bringIn(.init(name: "", source: "", bookmarks: profile.bookmarks), bookmarks: false, history: false), .init())
    }
}
