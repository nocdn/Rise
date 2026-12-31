// What's on the screen as a video floats and goes back, display frame by display frame: the video never stops for
// long enough to see, never shows an old picture, and its page never turns black or blank on the way. Rise's own
// windows are recorded as they're composited, out of sight, while a clip whose every frame shows its own number
// plays. Needs screen recording for what runs it; it stops without asking where that isn't allowed.
// Run with scripts/test-chromium-live.py floatfilm.
import AppKit
import ScreenCaptureKit
@testable import Rise
import RiseChromium

@main @MainActor struct ChromiumFloatingVideoFilmMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+110) { print("FAIL timeout"); exit(1) }
        let app = RCApplication.shared
        let folder = ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!
        _ = RCEngine.start(withCachePath: folder + "/chromium", keychain: false)
        let run = ChromiumFloatingVideoFilmRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

/// Reads each recorded frame as it comes: which picture of the clip shows in the page and in the floating window, and
/// what colour the page is beside its video.
final class FloatingVideoFilm: NSObject, SCStreamOutput, @unchecked Sendable {
    /// `clip` is a frame of the clip, nil where none can be read; `contrast` is how clearly it shows.
    struct Picture { var clip: Int?; var contrast: Int }
    struct Frame { var time: Double; var page: Picture; var floating: Picture; var beside: (red: Int, green: Int, blue: Int) }
    private let lock = NSLock()
    private var frames: [Frame] = [], page = CGRect.zero, floating = CGRect.zero, beside = CGPoint.zero
    private var stream: SCStream?
    private let second: Double = { var i = mach_timebase_info_data_t(); mach_timebase_info(&i); return Double(i.numer)/Double(i.denom)/1e9 }()

    /// In points from the screen's top left.
    func watch(page: CGRect, beside: CGPoint) { lock.withLock { self.page = page; self.beside = beside } }
    func watch(floating: CGRect) { lock.withLock { self.floating = floating } }
    var readsPage: Bool { lock.withLock { frames.last?.page.clip != nil } }
    func take() -> [Frame] { lock.withLock { defer { frames = [] }; return frames } }

    @MainActor func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let me = ProcessInfo.processInfo.processIdentifier
        let screen = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        guard let display = content.displays.first(where: { $0.displayID == screen }) ?? content.displays.first,
              let app = content.applications.first(where: { $0.processID == me }) else { throw CocoaError(.featureUnsupported) }
        let settings = SCStreamConfiguration()
        settings.width = display.width; settings.height = display.height; settings.pixelFormat = kCVPixelFormatType_32BGRA
        settings.minimumFrameInterval = CMTime(value: 1, timescale: 240); settings.queueDepth = 8; settings.showsCursor = false
        let stream = SCStream(filter: SCContentFilter(display: display, including: [app], exceptingWindows: []), configuration: settings, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "film", qos: .userInteractive))
        try await stream.startCapture(); self.stream = stream
    }
    @MainActor func stop() async { try? await stream?.stopCapture(); stream = nil }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue, let shown = info[.displayTime] as? UInt64,
              let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels)?.assumingMemoryBound(to: UInt8.self) else { return }
        let row = CVPixelBufferGetBytesPerRow(pixels), width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        func pixel(_ point: CGPoint) -> (red: Int, green: Int, blue: Int) {
            let x = Int(point.x), y = Int(point.y)
            guard x >= 0, y >= 0, x < width, y < height else { return (0, 0, 0) }
            let at = base+y*row+x*4
            return (Int(at[2]), Int(at[1]), Int(at[0]))
        }
        /// White, black, twelve bits and two to check them by, in two rows of eight.
        func read(_ area: CGRect) -> Picture {
            var contrast = 0
            // The window grows in from 0.9, and shrinks a touch as it goes.
            for scale in [1, 0.97, 0.94, 0.91, 1.02] as [CGFloat] {
                let r = CGRect(x: area.midX-area.width*scale/2, y: area.midY-area.height*scale/2, width: area.width*scale, height: area.height*scale)
                let blocks = (0..<16).map { pixel(CGPoint(x: r.minX+r.width*(CGFloat($0%8)+0.5)/8, y: r.minY+r.height*(CGFloat($0/8)+0.5)/2)).green }
                if scale == 1 { contrast = blocks[0]-blocks[1] }
                guard blocks[0]-blocks[1] > 12 else { continue }
                let bits = blocks.map { $0 > (blocks[0]+blocks[1])/2 }
                let number = (0..<12).reduce(0) { $0 | (bits[$1+2] ? 1<<$1 : 0) }
                if bits[14] != (number & 1 == 1), bits[15] != (number>>5 & 1 == 1) { return Picture(clip: number, contrast: blocks[0]-blocks[1]) }
            }
            return Picture(clip: nil, contrast: contrast)
        }
        let areas = lock.withLock { (page, floating, beside) }
        let frame = Frame(time: Double(shown)*second, page: read(areas.0), floating: read(areas.1), beside: pixel(areas.2))
        lock.withLock { frames.append(frame) }
    }
}

@MainActor final class ChromiumFloatingVideoFilmRun: NSObject, NSApplicationDelegate {
    let folder: URL; var browser: BrowserController!
    let film = FloatingVideoFilm()
    var failures = 0
    init(folder: String) { self.folder = URL(fileURLWithPath: folder) }
    func check(_ ok: Bool, _ message: String) { print("\(ok ? "PASS" : "FAIL") \(message)"); if !ok { failures += 1 } }
    func value(_ script: String, in page: WebPage) async -> Any? { (try? await page.evaluate(script, arguments: [:], in: nil, world: .page)) ?? nil }
    func waitUntil(_ seconds: Double, _ condition: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if await condition() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return await condition()
    }
    func applicationDidFinishLaunching(_ notification: Notification) { Task { await run() } }
    func fromTop(_ rect: NSRect) -> CGRect { CGRect(x: rect.minX, y: NSScreen.screens[0].frame.maxY-rect.maxY, width: rect.width, height: rect.height) }

    func run() async {
        guard CGPreflightScreenCaptureAccess() else { print("SKIPPED: what runs this isn't allowed to record the screen"); exit(0) }
        let port = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",")[0]
        // Blue beside its video, and green in the other tab: black there is the floating canvas, and anything else a blank page.
        try? "<!doctype html><title>Video</title><body style='margin:0;background:#2040c0'><video width=640 height=360 loop playsinline></video><script>fetch('numbered.mp4').then(r=>r.blob()).then(b=>document.querySelector('video').src=URL.createObjectURL(b))</script>"
            .write(to: folder.appendingPathComponent("video.html"), atomically: true, encoding: .utf8)
        try? "<!doctype html><title>Other</title><body style='background:#40c040'><h1>Other</h1>".write(to: folder.appendingPathComponent("other.html"), atomically: true, encoding: .utf8)
        let suite = "Rise.FloatingVideoFilm.\(UUID())"
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: UserDefaults(suiteName: suite)!)
        browser.window?.setFrameAutosaveName(""); browser.window?.setContentSize(NSSize(width: 1300, height: 820)); browser.window?.center(); browser.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        let other = browser.addTab(url: URL(string: "http://localhost:\(port)/other.html")!)
        let video = browser.addTab(url: URL(string: "http://localhost:\(port)/video.html")!)
        // A usual sidebar's worth, so changing tabs is as much work as it usually is.
        for index in 0..<60 { browser.addTab(url: URL(string: "http://localhost:\(port)/other.html?\(index)")!, background: true) }
        _ = await waitUntil(20) { await self.value("return document.querySelector('video').readyState >= 3", in: video.page) as? Bool == true }
        _ = await value("const v = document.querySelector('video'); v.muted = false; v.volume = 1; await v.play(); return true", in: video.page)
        check(await waitUntil(8) { await self.value("const v = document.querySelector('video'); return !v.paused && v.currentTime > 1.5", in: video.page) as? Bool == true }, "The clip plays")
        _ = await waitUntil(20) { !self.browser.tabs.contains { $0.page.isLoading } }
        try? await Task.sleep(for: .seconds(1))
        let view = video.page.view, body = fromTop(browser.window!.convertToScreen(view.convert(view.bounds, to: nil)))
        film.watch(page: CGRect(x: body.minX, y: body.minY, width: 640, height: 360), beside: CGPoint(x: body.minX+60, y: body.maxY-60))
        // A recording can be of nothing at all until the app next shows a window.
        var recorded = false, nudges: [NSWindow] = []
        for _ in 0..<4 where !recorded {
            do { try await film.start() } catch { print("FAIL recording: \(error)"); exit(1) }
            let nudge = NSPanel(contentRect: NSRect(x: 4, y: 4, width: 8, height: 8), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            nudge.isReleasedWhenClosed = false; nudge.orderFrontRegardless(); nudges.append(nudge)
            recorded = await waitUntil(3) { self.film.readsPage }
            if !recorded { await film.stop() }
        }
        check(recorded, "Rise's windows are recorded")
        guard recorded else { exit(1) }
        for (name, tab, resized) in [("Changing tabs", true, false), ("Changing tabs, resized", true, true), ("Leaving Rise", false, false), ("Leaving Rise, resized", false, true)] {
            await film(name, video: video, other: other, byTab: tab, resized: resized)
        }
        UserDefaults.standard.removePersistentDomain(forName: suite)
        print(failures == 0 ? "DONE" : "DONE with \(failures) failures"); exit(failures == 0 ? 0 : 1)
    }

    func film(_ name: String, video: BrowserTab, other: BrowserTab, byTab: Bool, resized: Bool) async {
        let floats = browser.pictureInPicture
        _ = film.take()
        try? await Task.sleep(for: .milliseconds(600))
        let left = CACurrentMediaTime()
        if byTab { browser.select(other.id) } else { floats.applicationDidLeave() }
        guard await waitUntil(5, { floats.panel?.hasVideoFrame == true }), let panel = floats.panel else { check(false, "\(name): it floats"); return }
        film.watch(floating: fromTop(panel.videoFrame))
        try? await Task.sleep(for: .milliseconds(1000))
        await judge("\(name): floating", from: left, returned: nil, video: video)
        if !resized {
            // Rise too busy to do anything, as it can be for a moment while it changes tabs or loads them.
            _ = film.take()
            Thread.sleep(forTimeInterval: 0.25)
            try? await Task.sleep(for: .milliseconds(100))
            var newest = -1, seen: [Double] = []
            for frame in film.take() { if let clip = frame.floating.clip, clip != newest { newest = clip; seen.append(frame.time) } }
            let longest = zip(seen, seen.dropFirst()).map { $1-$0 }.max() ?? .infinity
            check(longest < 0.1, "\(name): the video plays on while Rise is busy (\(Int(min(9, longest)*1000)) ms at most without a new picture)")
        }
        if resized {
            // A pinch: the page then draws the picture somewhere else in its canvas.
            panel.handleMagnification(0, phase: .began); panel.handleMagnification(0.3, phase: .changed); panel.handleMagnification(0, phase: .ended)
            _ = await waitUntil(3) { panel.canvasSize == panel.videoFrame.size && panel.canvasOrigin != .zero }
            check(panel.canvasOrigin != .zero, "\(name): the page draws it elsewhere")
            film.watch(floating: fromTop(panel.videoFrame))
        }
        try? await Task.sleep(for: .milliseconds(800))
        _ = film.take()
        try? await Task.sleep(for: .milliseconds(400))
        let returned = CACurrentMediaTime()
        // Out of sight, every window is at one level; in front, the floating one stays over the browser's.
        if byTab { floats.panel?.overlay.returnAction?(); panel.orderFrontRegardless() } else { floats.applicationDidReturn() }
        check(await waitUntil(5) { floats.panel == nil }, "\(name): it goes back")
        try? await Task.sleep(for: .milliseconds(700))
        await judge("\(name): going back", from: returned, returned: returned, video: video)
    }

    /// What showed around a change at `start`.
    func judge(_ name: String, from start: Double, returned: Double?, video: BrowserTab) async {
        let frames = film.take().filter { $0.time > start-0.3 && $0.time < start+0.9 }
        // Where the clip is, by its own clock, to tell an old picture from the current one.
        let before = CACurrentMediaTime()
        guard frames.count > 40, let position = await value("return document.querySelector('video').currentTime", in: video.page) as? Double else {
            check(false, "\(name): recorded (\(frames.count) frames)"); return
        }
        let clock = (before+CACurrentMediaTime())/2
        func age(_ clip: Int, at time: Double) -> Double {
            let behind = (position+time-clock-Double(clip)/60).truncatingRemainder(dividingBy: 30)
            return behind > 15 ? behind-30 : behind < -15 ? behind+30 : behind
        }
        let read = (page: frames.filter { $0.page.clip != nil }.count, floating: frames.filter { $0.floating.clip != nil }.count)
        check(read.page > 20 && read.floating > 20, "\(name): both pictures are read (\(read.page) in the page, \(read.floating) in the window)")
        let black = frames.filter { $0.beside.red < 12 && $0.beside.green < 12 && $0.beside.blue < 12 }
        check(black.isEmpty, "\(name): its page never turns black (\(black.count) of \(frames.count) frames)")
        let blank = frames.filter { frame in
            let c = frame.beside
            // Neither page, nor the canvas, nor one page's colour behind the other's.
            return !(c.blue > 120 && c.red < 80) && !(c.green > 120 && c.red < 110 && c.blue < 110) && !(c.red < 12 && c.green < 12 && c.blue < 12)
        }
        check(blank.isEmpty, "\(name): the window is never blank (\(blank.count) frames)")
        if returned != nil {
            let old = frames.compactMap { frame in frame.floating.clip.flatMap { frame.floating.contrast > 60 ? age($0, at: frame.time) : nil } }.filter { $0 > 0.4 }
            check(old.isEmpty, "\(name): the picture that fades is the last one (\(old.count) frames up to \(Int((old.max() ?? 0)*1000)) ms old)")
        }
        // The longest without a new picture of the clip, in the page or the window. Fading in, the
        // window takes a few frames to be seen at all.
        var newest = -1, seen: [Double] = []
        for frame in frames {
            let live = [frame.page, frame.floating].compactMap { p in p.clip.flatMap { p.contrast > 25 && abs(age($0, at: frame.time)) < 0.15 ? $0 : nil } }
            if let clip = live.max(), clip != newest { newest = clip; seen.append(frame.time) }
        }
        seen.append(frames[frames.count-1].time)
        let longest = zip(seen, seen.dropFirst()).map { $1-$0 }.max() ?? .infinity, allowed = returned == nil ? 0.25 : 0.1
        check(longest < allowed, "\(name): the video doesn't stop (\(Int(min(9, longest)*1000)) ms at most without a new picture)")
    }
}
