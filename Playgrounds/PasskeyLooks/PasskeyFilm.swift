import AppKit
import XCTest
@testable import Rise

/// Films the passkey card's steps going by, in Light and Dark. A test, so
/// its windows stay under the desktop picture: copy this into Tests/RiseTests, run it with
/// SHEET_OUT=<folder> scripts/test.sh --filter PasskeyFilmTests, and take it out again.
final class PasskeyFilmTests: XCTestCase {
    private var out: URL?
    override func setUpWithError() throws {
        guard let folder = ProcessInfo.processInfo.environment["SHEET_OUT"] else { throw XCTSkip("SHEET_OUT names the folder the pictures go in") }
        out = URL(fileURLWithPath: folder); setvbuf(stdout, nil, _IONBF, 0)
    }
    /// The set's switch is kept from one run to the next.
    override func tearDown() async throws { await MainActor.run { StyleSet.turn(false) } }
    @MainActor private func step(_ name: String) -> PasskeyStep { PasskeyDemo.steps.first { $0.name == name }!.step }
    @MainActor private func window(_ size: NSSize, _ theme: RiseTheme) -> (NSWindow, Surface) {
        _ = NSApplication.shared; StyleSet.turn(true)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = theme.appearance
        let root = Surface(color: theme.isDark ? NSColor(hex: 0x161617) : NSColor(hex: 0xF4F4F5)); window.contentView = root; return (window, root)
    }
    @MainActor private func shoot(_ window: NSWindow) throws -> CGImage {
        try XCTUnwrap(CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]))
    }
    /// Films a card in each of `themes`, side by side, through `script`, drawn `slow` times slower than it's played.
    @MainActor private func film(_ name: String, _ themes: [RiseTheme], seconds: Double, slow: Double, height: CGFloat, _ script: [(Double, (PasskeyCard) -> Void)]) throws {
        let (window, root) = window(NSSize(width: CGFloat(themes.count)*340, height: height), themes[0])
        let cards = themes.enumerated().map { index, theme in
            let side = Surface(color: theme.isDark ? NSColor(hex: 0x161617) : NSColor(hex: 0xF4F4F5)); side.frame = NSRect(x: CGFloat(index)*340, y: 0, width: 340, height: height); side.appearance = theme.appearance; root.addSubview(side)
            let card = PasskeyCard(); card.applyTheme(theme); card.frame = NSRect(x: 12, y: 0, width: 316, height: height); side.addSubview(card)
            card.show(step("Ways to Sign In")); card.iconFrame = NSRect(x: 278, y: 0, width: 30, height: 8); card.present(animated: false); return card
        }
        window.orderFront(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        root.layer?.speed = Float(1/slow); RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let first = try shoot(window), (wide, tall) = (first.width, first.height), movie = Process(), pipe = Pipe()
        movie.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        movie.arguments = ["-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(wide)x\(tall)", "-r", "60", "-i", "-", "-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2", "-c:v", "libx264", "-crf", "16", "-preset", "fast", "-pix_fmt", "yuv420p", "-movflags", "+faststart", out!.appendingPathComponent("\(name).mp4").path]
        movie.standardInput = pipe; try movie.run()
        let context = CGContext(data: nil, width: wide, height: tall, bitsPerComponent: 8, bytesPerRow: wide*4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        var left = script[...], late = 0; let start = Date()
        for frame in 0..<Int(seconds*60) {
            let now = Double(frame)/60, due = start.addingTimeInterval(now*slow)
            while let next = left.first, next.0 <= now { left.removeFirst(); cards.forEach(next.1) }
            if due > Date() { RunLoop.main.run(until: due) } else { late += 1; RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
            context.draw(try shoot(window), in: CGRect(x: 0, y: 0, width: wide, height: tall))
            pipe.fileHandleForWriting.write(Data(bytes: context.data!, count: wide*tall*4))
        }
        try pipe.fileHandleForWriting.close(); movie.waitUntilExit(); window.orderOut(nil)
        print("FILM \(name) \(wide)x\(tall), \(late) frames late, took \(Int(Date().timeIntervalSince(start))) s")
    }
    @MainActor private func type(_ count: Int) -> (PasskeyCard) -> Void {
        { card in guard let view = card.stepView, let field = view.fields.first else { return }
            field.input.stringValue = String(repeating: "1", count: count); view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)); field.input.currentEditor()?.selectedRange = NSRange(location: count, length: 0) }
    }
    @MainActor private func go(_ name: String, _ number: Int, _ change: @escaping (inout PasskeyStep) -> Void = { _ in }) -> (PasskeyCard) -> Void {
        { card in var step = self.step(name); step.number = number; change(&step); card.show(step) }
    }
    /// How long the main thread's held up as each step comes: a frame is 8 ms at 120 Hz.
    @MainActor func testTimes() throws {
        let (window, root) = window(NSSize(width: 340, height: 420), .neutral), card = PasskeyCard(); card.applyTheme(.neutral); card.frame = NSRect(x: 12, y: 0, width: 316, height: 420); root.addSubview(card)
        card.show(step("Ways to Sign In")); card.iconFrame = NSRect(x: 278, y: 0, width: 30, height: 8); card.present(animated: false); window.orderFront(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        for (index, name) in ["Security Key", "PIN", "Touch Again", "Ways to Sign In", "Security Key", "PIN", "Accounts"].enumerated() {
            let start = CACurrentMediaTime(); go(name, index+1)(card); let shown = CACurrentMediaTime(); CATransaction.flush()
            print(String(format: "TIME %@ %.1f ms, then %.1f ms", name, (shown-start)*1000, (CACurrentMediaTime()-shown)*1000)); RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        }
        window.orderOut(nil)
    }
    @MainActor func testFilm() throws {
        var script: [(Double, (PasskeyCard) -> Void)] = [(0.9, go("Security Key", 1)), (2.9, go("PIN", 2))]
        for count in 1...6 { script.append((3.3+Double(count)*0.14, type(count))) }
        for (index, one) in [(4.7, "Touch Again"), (6.2, "Ways to Sign In"), (7.2, "Phone"), (8.4, "Connecting to a Phone"), (9.9, "On the Phone")].enumerated() { script.append((one.0, go(one.1, index+3))) }
        try film("steps", [.neutral, .dark], seconds: 11, slow: 5, height: 440, script)
    }
}
