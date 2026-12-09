// A page's snapshot, which Copy Text from Page Image, the tab switcher's pictures and Peek's
// cards take, in a real Rise window: it comes back, soon, with the page's pixels in it.
// Run: python3 scripts/test-chromium-live.py Tests/Live/ChromiumSnapshotChecks.swift
import AppKit
@testable import Rise
import RiseChromium

@main @MainActor struct SnapshotMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+90) { print("FAIL snapshots timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!
        guard RCEngine.start(withCachePath: folder+"/chromium", keychain: false) else { exit(1) }
        let run = SnapshotRun(folder: URL(fileURLWithPath: folder))
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

@MainActor final class SnapshotRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0
    init(folder: URL) { self.folder = folder }
    func check(_ value: Bool, _ name: String) { print(value ? "PASS" : "FAIL", name); if !value { failures += 1 } }
    func waitUntil(_ seconds: Double, _ ready: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if await ready() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        } while Date() < deadline
        return false
    }
    /// A snapshot, or nil if none came back in time, and how long it took.
    func timed(_ take: @escaping () async -> NSImage?) async -> (NSImage?, Double) {
        let start = Date()
        let image = await withTaskGroup(of: NSImage??.self) { group in
            group.addTask { await take() }
            group.addTask { try? await Task.sleep(for: .seconds(8)); return .some(nil) }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? nil
        }
        return (image, Date().timeIntervalSince(start))
    }
    /// The share of the image's pixels that are the page's red.
    func red(_ image: NSImage?) -> Double {
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        let rep = NSBitmapImageRep(cgImage: cg)
        var hits = 0, total = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh/40)) {
            for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide/40)) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                total += 1
                if color.redComponent > 0.8 && color.greenComponent < 0.3 && color.blueComponent < 0.3 { hits += 1 }
            }
        }
        return total == 0 ? 0 : Double(hits)/Double(total)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            let suite = "rise-snapshots-\(UUID())"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let port = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",")[0]
            try? "<!doctype html><meta charset=utf-8><title>Red</title><style>html,body{margin:0;height:100%;background:#e00}</style><h1 style='color:#fff'>Rise reads this picture</h1>"
                .write(to: folder.appendingPathComponent("red.html"), atomically: true, encoding: .utf8)
            let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: UserDefaults(suiteName: suite)!)
            browser.showWindow(nil); browser.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            let url = URL(string: "http://localhost:\(port)/red.html")!
            let tab = browser.addTab(url: url)
            check(await waitUntil(20) { tab.page.url == url && !tab.page.isLoading }, "The page loads")
            try? await Task.sleep(for: .milliseconds(800))

            let (whole, wholeTime) = await timed { await tab.page.snapshot(width: nil) }
            print("Whole page:", whole.map { "\($0.size)" } ?? "none", String(format: "%.2fs", wholeTime))
            check(whole != nil, "A snapshot of the whole page comes back (\(String(format: "%.2f", wholeTime))s)")
            check(wholeTime < 3, "soon")
            check(red(whole) > 0.8, "with the page in it: \(Int(red(whole)*100))% its red")

            let (again, againTime) = await timed { await tab.page.snapshot(width: 300) }
            check(again != nil && abs((again?.size.width ?? 0) - 300) < 1, "Again, at a width, as the tab switcher takes it (\(String(format: "%.2f", againTime))s)")

            let strip = await (tab.page as? ChromiumPage)?.topColor()
            print("Top colour:", strip.map { "\($0)" } ?? "none")
            check(strip.map { $0.redComponent > 0.8 && $0.greenComponent < 0.3 } == true, "The strip along its top edge reads the page's colour")

            // Behind another tab, as Copy Text from Page Image's page never is but a picture's may be.
            let other = browser.addTab(url: URL(string: "about:blank")!)
            _ = await waitUntil(5) { !other.page.isLoading }
            browser.select(tab.id)
            try? await Task.sleep(for: .milliseconds(500))
            let (back, backTime) = await timed { await tab.page.snapshot(width: nil) }
            check(back != nil && red(back) > 0.8, "Shown again, its snapshot still comes back with the page (\(String(format: "%.2f", backTime))s)")
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
        }
    }
}
