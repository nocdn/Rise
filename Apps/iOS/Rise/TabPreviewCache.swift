import UIKit

/// Local, disposable previews. URLs are checked before reuse; pictures never enter CloudKit.
final class TabPreviewCache: Sendable {
    private static let formatVersion = 3
    struct Entry: Codable, Sendable {
        let version: Int
        let url: URL
        var picture: Data?
        var favicon: Data?
        var darkFavicon: Data?
        /// When the page last turned out not to load, so it isn't tried again at every launch.
        var failedAt: Date?

        var faviconImage: UIImage? {
            guard let light = favicon.flatMap(MobileFavicon.decode) else { return nil }
            return MobileFavicon.adaptive(light: light, dark: darkFavicon.flatMap(MobileFavicon.decode))
        }
    }
    /// What a tab had saved, read and decoded away from the main thread.
    struct Restored: @unchecked Sendable {
        /// Still a JPEG inside: its card has it decoded as it comes near (`BrowserTab.readyPicture`).
        let picture: UIImage?
        let icon: UIImage?, darkIcon: UIImage?
        let failedAt: Date?
        var hasDarkIcon: Bool { darkIcon != nil }
        var favicon: UIImage? { icon.map { MobileFavicon.adaptive(light: $0, dark: darkIcon) } }
    }
    private let folder: URL
    private let writer = DispatchQueue(label: "Rise.iOS.TabPreviews", qos: .utility)
    init(folder: URL) { self.folder = folder }

    /// Where the pictures are kept. Until 22 December 2026 that was Caches, which iOS empties when
    /// it wants the space; Rise then loaded every tab's page again to draw its picture. They're
    /// left out of backups instead.
    static func defaultFolder() -> URL {
        let manager = FileManager.default, old = URL.cachesDirectory.appendingPathComponent("TabPreviews")
        var folder = URL.applicationSupportDirectory.appendingPathComponent("TabPreviews")
        if !manager.fileExists(atPath: folder.path) {
            try? manager.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            do { try manager.moveItem(at: old, to: folder) }
            catch { try? manager.createDirectory(at: folder, withIntermediateDirectories: true) }
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        }
        return folder
    }

    private static func file(_ id: UUID, in folder: URL) -> URL { folder.appendingPathComponent(id.uuidString+".json") }
    private static func read(_ file: URL, url: URL) -> Entry? {
        guard let entry = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(Entry.self, from: $0) }),
              entry.version == formatVersion, entry.url == url else { return nil }
        return entry
    }
    private static func write(_ entry: Entry, to file: URL) {
        do {
            let data = try JSONEncoder().encode(entry)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { NSLog("Rise couldn't save a tab preview: %@", error.localizedDescription) }
    }

    func load(id: UUID, url: URL) async -> Entry? {
        let file = Self.file(id, in: folder)
        return await withCheckedContinuation { continuation in
            writer.async { continuation.resume(returning: Self.read(file, url: url)) }
        }
    }

    /// Reads a tab's picture and icon. A picture found blank below its top strip, `top` of its
    /// height, is forgotten, so the page is drawn again. `soon` is for cards about to be seen.
    func restore(id: UUID, url: URL, top: CGFloat, soon: Bool) async -> Restored? {
        let file = Self.file(id, in: folder)
        return await withCheckedContinuation { continuation in
            writer.async(qos: soon ? .userInitiated : .utility, flags: .enforceQoS) {
                guard var entry = Self.read(file, url: url) else { continuation.resume(returning: nil); return }
                if let picture = entry.picture, TabPreviewRenderer.isBlank(picture, top: top) {
                    entry.picture = nil
                    Self.write(entry, to: file)
                }
                continuation.resume(returning: Restored(picture: entry.picture.flatMap(UIImage.init(data:)),
                    icon: entry.favicon.flatMap(MobileFavicon.decode), darkIcon: entry.darkFavicon.flatMap(MobileFavicon.decode),
                    failedAt: entry.picture == nil ? entry.failedAt : nil))
            }
        }
    }

    /// Saves what's given, keeping whatever isn't that was saved for the same address: an icon can
    /// arrive before a tab's own picture has been read back, and must not cost it. `packed` gets
    /// the picture as it was saved, to hold in place of the bitmap.
    func save(id: UUID, url: URL, picture: UIImage?, favicon: UIImage?, packed: (@MainActor @Sendable (UIImage) -> Void)? = nil) {
        guard picture != nil || favicon != nil else { return }
        let file = Self.file(id, in: folder)
        writer.async {
            let data = picture?.jpegData(compressionQuality: 0.82)
            let icon = favicon.flatMap(MobileFavicon.Saved.init)
            var entry = Entry(version: Self.formatVersion, url: url, picture: data, favicon: icon?.light, darkFavicon: icon?.dark)
            if data == nil || icon == nil, let saved = Self.read(file, url: url) {
                entry.picture = data ?? saved.picture
                if icon == nil { entry.favicon = saved.favicon; entry.darkFavicon = saved.darkFavicon }
                if entry.picture == nil { entry.failedAt = saved.failedAt }
            }
            Self.write(entry, to: file)
            if let packed, let data, let image = UIImage(data: data) { DispatchQueue.main.async { packed(image) } }
        }
    }

    /// The page couldn't be drawn because it doesn't load, rather than for want of a network.
    func noteFailure(id: UUID, url: URL, at date: Date = Date()) {
        let file = Self.file(id, in: folder)
        writer.async {
            var entry = Self.read(file, url: url) ?? Entry(version: Self.formatVersion, url: url)
            guard entry.picture == nil else { return }
            entry.failedAt = date
            Self.write(entry, to: file)
        }
    }

    func prune(keeping ids: Set<UUID>) {
        let folder = folder
        writer.async {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "json" {
                if let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !ids.contains(id) {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }

    func flush() { writer.sync {} }
}
