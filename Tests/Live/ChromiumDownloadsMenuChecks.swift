// The Downloads menu in a real Rise window: how long it takes to open over a long list (the
// developer's own list when there is one, else 60 made-up files), and a download still going that's
// asked to open when done, its third line and the file opening as it finishes.
// Pictures are kept in RISE_CHECK_PICTURES when it's set.
// Run: python3 scripts/test-chromium-live.py Tests/Live/ChromiumDownloadsMenuChecks.swift
import AppKit
@testable import Rise
import RiseChromium

@main @MainActor struct ChromiumDownloadsMenuMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+120) { print("FAIL Downloads menu checks timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.appendingPathComponent("chromium").path, keychain: false) else { exit(1) }
        let run = ChromiumDownloadsMenuRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class ChromiumDownloadsMenuRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0
    init(folder: URL) { self.folder = folder }
    func check(_ condition: Bool, _ description: String) {
        print(condition ? "PASS" : "FAIL", description); if !condition { failures += 1 }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await run()
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }
    func wait(_ seconds: TimeInterval, _ condition: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !(await condition()) {
            if Date() > end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
    /// The popover's window as on screen.
    func picture(_ name: String, of window: NSWindow?) {
        guard let window, let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { print("No picture of", name); return }
        let kept = ProcessInfo.processInfo.environment["RISE_CHECK_PICTURES"].map { URL(fileURLWithPath: $0) } ?? folder
        try? png.write(to: kept.appendingPathComponent(name)); print("Picture:", kept.appendingPathComponent(name).path)
    }

    func run() async {
        let session = folder.appendingPathComponent("menu-session", isDirectory: true)
        try? FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        let own = URL(fileURLWithPath: NSHomeDirectory()+"/Library/Application Support/Rise/downloads.json")
        if FileManager.default.fileExists(atPath: own.path) {
            try? FileManager.default.copyItem(at: own, to: session.appendingPathComponent("downloads.json"))
        } else {
            let records = (0..<60).map { index -> DownloadRecord in
                let file = session.appendingPathComponent("File \(index).txt")
                try? Data("x".utf8).write(to: file)
                return DownloadRecord(path: file.path)
            }
            try? JSONEncoder().encode(records).write(to: session.appendingPathComponent("downloads.json"))
        }
        let browser = BrowserController(sessionURL: session.appendingPathComponent("session.json"), restore: false, preferences: UserDefaults(suiteName: "rise-downloads-menu-\(UUID())")!)
        browser.window?.setContentSize(NSSize(width: 1200, height: 800)); browser.window?.center(); browser.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        _ = await wait(5) { browser.window?.isVisible == true }
        // Past the moment the window makes its list, after it settles in.
        try? await Task.sleep(for: .milliseconds(2500))
        let listed = browser.downloads.visible.count
        print("Downloads listed:", listed)

        // Opening: the click's own work on the main thread, then until the popover's window shows.
        var calls: [Double] = [], shown: [Double] = []
        for _ in 0..<5 {
            let start = CACurrentMediaTime()
            browser.showDownloads()
            calls.append((CACurrentMediaTime()-start)*1000)
            _ = await wait(2) { browser.downloadsPopover.isShown && browser.downloadsPopover.contentViewController?.view.window?.isVisible == true }
            shown.append((CACurrentMediaTime()-start)*1000)
            let made = (browser.downloadsPopover.contentViewController as? DownloadsController)?.rows.count ?? 0
            print(String(format: "Open: %.1f ms in the click, shown after %.1f ms, %d of %d rows made", calls.last!, shown.last!, made, listed))
            try? await Task.sleep(for: .milliseconds(400))
            browser.downloadsPopover.performClose(nil)
            _ = await wait(2) { !browser.downloadsPopover.isShown }
            try? await Task.sleep(for: .milliseconds(300))
        }
        let median = calls.sorted()[calls.count/2]
        check(median < 16, String(format: "Opening takes %.1f ms of the click (median of 5), within a frame", median))
        // The first opens the popover's window for the first time, which AppKit takes 25 to 50 ms over.
        check(calls[0] < 60, String(format: "The first opening takes %.1f ms, its list made beforehand", calls[0]))
        if let controller = browser.downloadsPopover.contentViewController as? DownloadsController {
            check(controller.rows.count < min(listed, 12) || listed <= 8, "Only the rows in view are made (\(controller.rows.count) of \(listed))")
        }

        // A download still going, asked to open when done.
        let file = session.appendingPathComponent("Report.pdf")
        let progress = Progress(totalUnitCount: 1000); progress.completedUnitCount = 420
        let id = browser.downloads.begin(file, progress: progress)
        var opened: [URL] = []
        browser.downloads.openFinished = { opened.append($0) }
        browser.showDownloads()
        _ = await wait(2) { browser.downloadsPopover.isShown }
        try? await Task.sleep(for: .milliseconds(400))
        guard let controller = browser.downloadsPopover.contentViewController as? DownloadsController,
              let row = controller.rows.first(where: { $0.item.record.id == id }) else { check(false, "The download going is listed"); return }
        let below = controller.rows.first { $0.frame.minY > row.frame.minY }
        let belowTop = below?.frame.minY ?? 0
        /// The next row's top every few milliseconds for half a second.
        func follow() async -> [CGFloat] {
            var tops: [CGFloat] = []
            let end = CACurrentMediaTime()+0.5
            while CACurrentMediaTime() < end { tops.append(below?.frame.minY ?? 0); try? await Task.sleep(for: .milliseconds(4)) }
            return tops
        }
        row.performOpen()
        check(row.item.opensWhenDone && row.showsWhenDone, "A click on a download still going has it open when done")
        let growing = await follow()
        let grown = belowTop+DownloadRow.whenDoneHeight
        check(row.frame.height == DownloadRow.height+DownloadRow.whenDoneHeight, "Its row grows for the third line")
        check(growing.contains { $0 > belowTop+1 && $0 < grown-1 }, "The next row moves down on the way, not at once")
        check((growing.max() ?? 0) > grown+0.3 && growing.last == grown,
              String(format: "On the Find bar's spring in, with its bounce: past by %.1f pt, then back", (growing.max() ?? 0)-grown))
        picture("downloads-opening-when-done.png", of: row.window)
        row.performOpen()
        let closing = await follow()
        check(!row.item.opensWhenDone && row.frame.height == DownloadRow.height, "A second click takes it back, and the row closes up")
        check(closing.contains { $0 > belowTop+1 && $0 < grown-1 } && (closing.min() ?? 0) > belowTop-0.3 && closing.last == belowTop,
              "On the Find bar's spring out: on the way, without a bounce")
        row.performOpen()
        progress.completedUnitCount = 1000
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("%PDF".utf8).write(to: file)
        browser.downloadsPopover.performClose(nil)
        _ = await wait(2) { !browser.downloadsPopover.isShown }
        browser.downloads.finish(id)
        check(opened == [file], "Once done, its file opens, with the menu closed")
        check(browser.downloads.items.first { $0.record.id == id }?.opensWhenDone == false, "And it won't open again")

        // A real download from a page: the downloads icon's track turns faint where it can be seen,
        // once the download's flight has landed, not under it.
        let port = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",")[0]
        browser.downloadsFolder = session.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: browser.downloadsFolder, withIntermediateDirectories: true)
        try? Data(count: 4_000_000).write(to: folder.appendingPathComponent("big.bin"))
        try? "<!doctype html><title>Files</title><a id=get href=big.bin download>Get</a>".write(to: folder.appendingPathComponent("files.html"), atomically: true, encoding: .utf8)
        browser.downloads.items.filter { !$0.isFinished }.forEach { browser.downloads.fail($0.record.id) }
        browser.updateDownloadsButton()
        let glyph = browser.sidebar.archiveButton.glyph
        _ = await wait(2) { glyph.state == .idle }
        let tab = browser.addTab(url: URL(string: "http://127.0.0.1:\(port)/files.html")!)
        _ = await wait(15) { tab.page.title == "Files" }
        try? await Task.sleep(for: .milliseconds(500))
        _ = try? await tab.page.evaluate("document.getElementById('get').click(); return true", arguments: [:], in: nil, world: .page)
        var samples: [(hidden: Bool, faint: Double, time: CFTimeInterval)] = []
        var iconPictures: [Int: CGImage] = [:]
        let end = CACurrentMediaTime()+3
        while CACurrentMediaTime() < end {
            samples.append((glyph.isHidden, glyph.trackFaintness, CACurrentMediaTime()))
            let faintness = samples.last!.faint, stage = faintness == 0 ? 0 : faintness < 0.7 && faintness > 0.3 ? 1 : faintness >= 1 ? 2 : -1
            if glyph.isHidden, stage >= 0, !iconPictures.keys.contains(stage), let window = browser.window,
               let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) {
                iconPictures[stage] = image
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
        let hid = samples.contains { $0.hidden }
        let fading = samples.first { $0.faint > 0.01 }, faint = samples.first { $0.faint >= 1 }
        let landed = samples.drop { !$0.hidden }.first { !$0.hidden }
        print(String(format: "Hidden at %.2f s, fade from %.2f s to %.2f s, flight over at %.2f s", (samples.first { $0.hidden }?.time ?? 0)-samples[0].time,
                     (fading?.time ?? 0)-samples[0].time, (faint?.time ?? 0)-samples[0].time, (landed?.time ?? 0)-samples[0].time))
        // The stand-in's icon before, midway through and after its fade, side by side.
        let button = browser.sidebar.archiveButton
        if let window = browser.window, iconPictures.count == 3 {
            let frame = button.convert(button.bounds, to: nil), scale = window.backingScaleFactor
            let crop = CGRect(x: frame.minX*scale, y: (window.frame.height-frame.maxY)*scale, width: frame.width*scale, height: frame.height*scale)
            let strip = NSImage(size: NSSize(width: frame.width*3*4, height: frame.height*4), flipped: false) { _ in
                for stage in 0..<3 { if let part = iconPictures[stage]?.cropping(to: crop) {
                    NSGraphicsContext.current?.imageInterpolation = .none
                    NSImage(cgImage: part, size: .zero).draw(in: NSRect(x: CGFloat(stage)*frame.width*4, y: 0, width: frame.width*4, height: frame.height*4))
                } }
                return true
            }
            if let tiff = strip.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                let kept = ProcessInfo.processInfo.environment["RISE_CHECK_PICTURES"].map { URL(fileURLWithPath: $0) } ?? folder
                try? png.write(to: kept.appendingPathComponent("download-icon-fade.png")); print("Picture:", kept.appendingPathComponent("download-icon-fade.png").path)
            }
        }
        check(hid, "The download's flight hides the icon under its stand-in")
        check(fading?.hidden == true && (landed?.time ?? 0)-(fading?.time ?? 0) > 0.3,
              "The track starts turning faint as the card hits the icon, well before the flight's jolt is over")
        let length = (faint?.time ?? 0)-(fading?.time ?? 0)
        check(length > 0.25 && length < 0.45, String(format: "Over about a third of a second (%.2f s)", length))
    }
}
