// Run: python3 scripts/test-chromium-live.py Tests/Live/ChromiumVideoPipChecks.swift
import AppKit
import RiseChromium
import RiseCore
@testable import Rise

@main @MainActor struct ChromiumVideoPipMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+120) { print("FAIL video pip checks timed out"); exit(1) }
        let app = RCApplication.shared
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.path+"/chromium", keychain: false) else { exit(1) }
        let run = VideoPipRun(folder: folder)
        app.delegate = run; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(run) {}
    }
}

/// Checks Chromium's Video Picture-in-Picture window (used by RealtimeKit calls and DRM video):
/// rounded corners, two-finger drag from anywhere on the video, tucking, pinch resize, double-click
/// reset, top-right sound button sync, bottom call pill buttons, and compositor-captured close.
@MainActor final class VideoPipRun: NSObject, NSApplicationDelegate {
    let folder: URL
    var failures = 0
    init(folder: URL) { self.folder = folder }
    func check(_ value: Bool, _ name: String) {
        print(value ? "PASS" : "FAIL", name)
        if !value { failures += 1 }
    }
    func waitUntil(_ seconds: Double, poll: Int = 50, _ ready: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !(await ready()), Date() < deadline { try? await Task.sleep(for: .milliseconds(poll)) }
        return await ready()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        FloatingPageGestures.shared.install()
        Task { await run() }
    }

    func run() async {
        let defaults = UserDefaults(suiteName: "Rise.VideoPip.\(UUID())")!
        let browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        let port = ProcessInfo.processInfo.environment["RISE_CHECK_PORTS"]!.split(separator: ",")[0]
        let html = """
        <!doctype html>
        <title>RealtimeKit Call</title>
        <body style="margin:0;background:#111;color:#fff;font:16px system-ui">
        <canvas id="c" width="640" height="360"></canvas>
        <video id="v" autoplay muted playsinline></video>
        <script>
        const c = document.getElementById('c'), ctx = c.getContext('2d');
        let frame = 0;
        function paint() {
          frame++;
          ctx.fillStyle = '#18181b'; ctx.fillRect(0, 0, 640, 360);
          ctx.fillStyle = '#f8fafc'; ctx.fillRect(140, 12, 360, 210);
          ctx.fillStyle = '#0f172a'; ctx.font = 'bold 28px system-ui'; ctx.fillText('Shared Screen', 220, 115);
          ctx.fillStyle = '#f97316'; ctx.font = '600 18px system-ui'; ctx.fillText('Frame ' + frame, 275, 155);
          const names = ['AB','BG','OS','MR','AC','DK'];
          for (let i = 0; i < 6; i++) {
            const x = 16 + i * 102;
            ctx.fillStyle = '#0b0b0d'; ctx.fillRect(x, 236, 94, 52);
            ctx.fillStyle = '#7c2d12'; ctx.beginPath(); ctx.arc(x + 47, 262, 16, 0, Math.PI*2); ctx.fill();
            ctx.fillStyle = '#fed7aa'; ctx.font = '600 12px system-ui'; ctx.fillText(names[i], x + 39, 266);
          }
          requestAnimationFrame(paint);
        }
        paint();
        const v = document.getElementById('v');
        v.srcObject = c.captureStream(30);
        window.pipEvents = { mic: 0, cam: 0, hangup: 0 };
        window.micActive = false; window.camActive = false;
        window.startCallPip = async () => {
          await v.play();
          navigator.mediaSession.setActionHandler('togglemicrophone', () => {
            window.pipEvents.mic++; window.micActive = !window.micActive;
            navigator.mediaSession.setMicrophoneActive(window.micActive);
          });
          navigator.mediaSession.setActionHandler('togglecamera', () => {
            window.pipEvents.cam++; window.camActive = !window.camActive;
            navigator.mediaSession.setCameraActive(window.camActive);
          });
          navigator.mediaSession.setActionHandler('hangup', () => { window.pipEvents.hangup++; });
          navigator.mediaSession.setMicrophoneActive(false);
          navigator.mediaSession.setCameraActive(false);
          await v.requestPictureInPicture();
          return true;
        };
        window.startPlaybackPip = async () => {
          navigator.mediaSession.setActionHandler('togglemicrophone', null);
          navigator.mediaSession.setActionHandler('togglecamera', null);
          navigator.mediaSession.setActionHandler('hangup', null);
          navigator.mediaSession.setActionHandler('play', () => { v.play(); });
          navigator.mediaSession.setActionHandler('pause', () => { v.pause(); });
          await v.play();
          await v.requestPictureInPicture();
          return true;
        };
        </script>
        </body>
        """
        try? html.write(to: folder.appendingPathComponent("video-pip.html"), atomically: true, encoding: .utf8)
        let tab = browser.addTab(url: URL(string: "http://localhost:\(port)/video-pip.html")!)
        _ = await waitUntil(10) { (try? await tab.page.evaluate("return location.pathname + ' ' + document.readyState", arguments: [:], in: nil, world: .page)) as? String == "/video-pip.html complete" }

        // 1) Call-mode Video PiP (RealtimeKit style)
        let openedCall = try? await tab.page.evaluate("return await window.startCallPip()", arguments: [:], in: nil, world: .page)
        check(openedCall as? Bool == true, "Opens call-mode Video PiP (\(openedCall ?? "nil"))")
        var found: NSWindow?
        check(await waitUntil(8) {
            found = NSApp.windows.first { $0.isVisible && FloatingPageGestures.isFloatingVideo($0) }
            return found != nil
        }, "Recognized as Chrome's floating video window")
        guard let window = found, let engine = (tab.page as? ChromiumPage)?.browserView else { finish(); return }
        try? await Task.sleep(for: .milliseconds(700))

        check(window.styleMask.contains(.resizable), "Video PiP window is resizable")
        let radius = FloatingPageExit.cornerRadius(of: window)
        check(radius > 0, "Video PiP window has macOS rounded corners (radius \(Int(radius)))")

        // Two-finger drag from the middle of the video (below the 36pt top bar).
        let gestures = FloatingPageGestures.shared
        let middle = NSPoint(x: window.frame.width/2, y: window.frame.height/2)
        check(FloatingPageGestures.startsMove(at: middle, in: window), "Two fingers start a move from the middle of the video")
        let startOrigin = window.frame.origin
        let t0 = ProcessInfo.processInfo.systemUptime
        check(gestures.route(FloatingVideoScrollInput(phase: .began, translation: .zero, timestamp: t0), in: window, at: middle), "Drag begins on video body")
        _ = gestures.route(FloatingVideoScrollInput(phase: .changed, translation: CGVector(dx: -80, dy: 40), timestamp: t0+0.02), in: window, at: middle)
        try? await Task.sleep(for: .milliseconds(80))
        _ = gestures.route(FloatingVideoScrollInput(phase: .ended, translation: .zero, timestamp: t0+0.12), in: window, at: middle)
        try? await Task.sleep(for: .milliseconds(300))
        check(hypot(window.frame.minX-startOrigin.x, window.frame.minY-startOrigin.y) > 20, "Two-finger drag moves the video window")

        // Flick off an open screen edge (respecting neighboring displays) to tuck, verify blur veil, then untuck.
        let screen = window.screen ?? NSScreen.main!
        let area = FloatingVideoMotion.placementArea(visibleFrame: screen.visibleFrame, browserFrame: browser.window?.frame)
        let tuckable = FloatingTuckLook.tuckableEdges(of: screen)
        let edge: FloatingVideoMotion.Edge = tuckable.contains(.right) ? .right : .left
        let stepX: CGFloat = edge == .right ? (area.maxX - window.frame.maxX)/4 + 24 : -((window.frame.minX - area.minX)/4 + 24)
        let t1 = ProcessInfo.processInfo.systemUptime
        _ = gestures.route(FloatingVideoScrollInput(phase: .began, translation: .zero, timestamp: t1), in: window, at: middle)
        for step in 1...4 {
            _ = gestures.route(FloatingVideoScrollInput(phase: .changed, translation: CGVector(dx: stepX, dy: 0), timestamp: t1 + Double(step)/120), in: window, at: middle)
        }
        _ = gestures.route(FloatingVideoScrollInput(phase: .ended, translation: .zero, timestamp: t1 + 4.0/120), in: window, at: middle)
        check(await waitUntil(3, poll: 16) {
            FloatingPageTuck.shared.edge(of: window) == edge
                && FloatingVideoMotion.tuckProgress(content: window.frame, visibleFrame: area) > 0.999
        }, "Quick flick tucks the video window off the \(edge) edge")
        check(await waitUntil(1) { FloatingPageTuck.shared.veil(of: window)?.pageIsBlurred == true }, "Tucked video window blurs cleanly")
        gestures.untuck(window)
        check(await waitUntil(3, poll: 16) {
            FloatingPageTuck.shared.edge(of: window) == nil && area.contains(window.frame)
        }, "Untuck brings the video window back")
        try? await Task.sleep(for: .milliseconds(350))

        // Pinch-to-resize and reset area checks.
        let resize = FloatingPageResize.shared
        let beforeWidth = window.frame.width
        check(resize.magnify(0.25, phase: .began, in: window), "Pinch begins on the video window")
        _ = resize.magnify(0.25, phase: .changed, in: window)
        _ = resize.magnify(0, phase: .ended, in: window)
        check(await waitUntil(2) { window.frame.width > beforeWidth + 20 }, "Pinch grows the video window (\(Int(beforeWidth)) -> \(Int(window.frame.width)))")
        try? await Task.sleep(for: .milliseconds(350))

        // Hover to reveal controls and verify button clicks (Sound, Mic, Camera) + double-click reset area.
        let soundPt = NSPoint(x: window.frame.width-4-28-2-28-2-14, y: window.frame.height-18)
        let micPt = NSPoint(x: window.frame.width/2 - 40, y: 12 + 21)
        let camPt = NSPoint(x: window.frame.width/2 - 4, y: 12 + 21)

        await hoverAndClick(window, at: soundPt)
        check(await waitUntil(2) { tab.isAudioMuted && engine.isAudioMuted }, "Top-right sound button mutes the opener tab")
        await hoverAndClick(window, at: soundPt)
        check(await waitUntil(2) { !tab.isAudioMuted && !engine.isAudioMuted }, "Top-right sound button unmutes the opener tab")

        check(!FloatingPageResize.isResetArea(soundPt, in: window), "Double-clicking top-right buttons doesn't reset size")
        check(FloatingPageResize.isResetArea(NSPoint(x: window.frame.width/2, y: window.frame.height-18), in: window), "Double-clicking the top bar caption resets size")

        await hoverAndClick(window, at: micPt)
        check(await waitUntil(2) {
            ((try? await tab.page.evaluate("return window.pipEvents.mic", arguments: [:], in: nil, world: .page)) as? Int ?? 0) >= 1
        }, "Bottom call pill microphone button toggles microphone")

        await hoverAndClick(window, at: camPt)
        check(await waitUntil(2) {
            ((try? await tab.page.evaluate("return window.pipEvents.cam", arguments: [:], in: nil, world: .page)) as? Int ?? 0) >= 1
        }, "Bottom call pill camera button toggles camera")

        // Leave mic muted again for screenshot contrast (one active, one muted, plus red hang up).
        await hoverAndClick(window, at: micPt)
        try? await Task.sleep(for: .milliseconds(250))

        let callPicture = await closeWithPicture(window, hoverAt: NSPoint(x: window.frame.width/2, y: window.frame.height/2))
        check(callPicture != nil, "Closing call-mode Video PiP captures a compositor picture for Rise's close animation")
        save(callPicture, named: "video-pip-call.png")
        check(await waitUntil(3) { !window.isVisible }, "Call-mode Video PiP window closes cleanly")
        try? await Task.sleep(for: .milliseconds(500))

        // 2) Playback-mode Video PiP (normal/DRM video style)
        let openedPlayback = try? await tab.page.evaluate("return await window.startPlaybackPip()", arguments: [:], in: nil, world: .page)
        check(openedPlayback as? Bool == true, "Opens playback-mode Video PiP (\(openedPlayback ?? "nil"))")
        var playbackWindow: NSWindow?
        check(await waitUntil(8) {
            playbackWindow = NSApp.windows.first { $0.isVisible && FloatingPageGestures.isFloatingVideo($0) }
            return playbackWindow != nil
        }, "Playback Video PiP opens cleanly")
        if let playbackWindow {
            try? await Task.sleep(for: .milliseconds(600))
            let playbackPicture = await closeWithPicture(playbackWindow, hoverAt: NSPoint(x: playbackWindow.frame.width/2, y: playbackWindow.frame.height/2))
            check(playbackPicture != nil, "Closing playback-mode Video PiP captures a compositor picture")
            save(playbackPicture, named: "video-pip-playback.png")
        }

        finish()
    }

    func sendMouse(_ window: NSWindow, type: NSEvent.EventType, at point: NSPoint, pressure: Float = 0) {
        if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: pressure) {
            if type == .mouseMoved {
                window.contentView?.mouseMoved(with: event)
            } else {
                window.sendEvent(event)
            }
        }
    }

    func hoverAndClick(_ window: NSWindow, at point: NSPoint) async {
        sendMouse(window, type: .mouseMoved, at: point)
        try? await Task.sleep(for: .milliseconds(250))
        sendMouse(window, type: .leftMouseDown, at: point, pressure: 1)
        try? await Task.sleep(for: .milliseconds(40))
        sendMouse(window, type: .leftMouseUp, at: point, pressure: 0)
        try? await Task.sleep(for: .milliseconds(80))
    }

    func closeWithPicture(_ window: NSWindow, hoverAt point: NSPoint) async -> CGImage? {
        var picture: CGImage?, announced = false
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name("RisePictureInPictureWillClose"), object: window, queue: nil) { note in
            announced = true
            picture = note.userInfo?["picture"].flatMap { CFGetTypeID($0 as CFTypeRef) == CGImage.typeID ? ($0 as! CGImage) : nil }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        sendMouse(window, type: .mouseMoved, at: point)
        try? await Task.sleep(for: .milliseconds(450))
        let cross = NSPoint(x: window.frame.width-18, y: window.frame.height-18)
        sendMouse(window, type: .mouseMoved, at: cross)
        try? await Task.sleep(for: .milliseconds(100))
        sendMouse(window, type: .leftMouseDown, at: cross, pressure: 1)
        try? await Task.sleep(for: .milliseconds(40))
        sendMouse(window, type: .leftMouseUp, at: cross, pressure: 0)
        _ = await waitUntil(2, poll: 10) { announced }
        return picture
    }

    func save(_ picture: CGImage?, named file: String) {
        guard let picture, let png = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) else { return }
        let kept = ProcessInfo.processInfo.environment["RISE_CHECK_PICTURES"].map { URL(fileURLWithPath: $0) } ?? folder
        let url = kept.appendingPathComponent(file)
        try? png.write(to: url)
        print("Picture:", url.path)
    }

    func finish() {
        print(failures == 0 ? "PASS video pip checks" : "FAIL \(failures) video pip checks")
        exit(failures == 0 ? 0 : 1)
    }
}
