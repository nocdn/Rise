import XCTest
import AppKit
@testable import Rise

/// Photographs the picture ideas on real cards, a sheet for each permission. A test, so its windows
/// stay under the desktop picture: copy this and PictureIdeas.swift into Tests/RiseTests, then
/// SHEET_OUT=<folder> scripts/test.sh --filter PictureIdeasSheetTests, and take them out again.
final class PictureIdeasSheetTests: XCTestCase {
    @MainActor func testSheet() throws {
        guard let out = ProcessInfo.processInfo.environment["SHEET_OUT"] else { throw XCTSkip("SHEET_OUT names the folder the pictures go in") }
        _ = NSApplication.shared
        let sheets: [(String, String, SiteCapability)] = [("clipboard", "docs.example", .clipboard), ("network", "home.example", .localNetwork), ("mac", "tools.example", .thisMac)]
        for theme in [RiseTheme.neutral, .dark] {
            for (name, host, capability) in sheets {
                let mouse = NSEvent.mouseLocation, screen = NSScreen.main!.frame, size = NSSize(width: 980, height: 604)
                let window = NSWindow(contentRect: NSRect(x: mouse.x > screen.midX ? mouse.x-size.width-60 : mouse.x+60, y: 40, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.appearance = theme.appearance
                let root = Surface(color: theme.isDark ? NSColor(hex: 0x161617) : NSColor(hex: 0xF4F4F5)); window.contentView = root
                for (index, idea) in PictureIdea.all(capability).enumerated() {
                    let place = NSPoint(x: 12+CGFloat(index%3)*320, y: 10+CGFloat(index/3)*296), title = label("\(index+1)", size: 15, weight: .semibold, color: PermissionCard.ink(theme)), what = label(idea.name, size: 13, color: PermissionCard.muted(theme))
                    title.frame.origin = NSPoint(x: place.x+10, y: place.y+4); title.sizeToFit(); root.addSubview(title)
                    what.sizeToFit(); what.frame.origin = NSPoint(x: title.frame.maxX+3, y: place.y+5.5); root.addSubview(what)
                    let card = PermissionCard(); card.applyTheme(theme); card.frame = NSRect(x: place.x, y: place.y+28, width: 316, height: 262); root.addSubview(card)
                    card.ask(PermissionQuestion(host: host, capabilities: [capability]), offersThisTime: true) { _ in nil }
                    card.iconFrame = NSRect(x: 278, y: -20, width: 30, height: 20); card.present()
                    // The new picture in place of the card's own, on the same wash.
                    card.picture.subviews.forEach { $0.isHidden = true }
                    let sketch = Sketch(capability, theme: theme), over = FlippedView(); idea.draw(sketch)
                    over.frame = NSRect(origin: .zero, size: PermissionPicture.size); over.wantsLayer = true; over.layer?.addSublayer(sketch.stage); card.picture.addSubview(over)
                }
                window.orderFront(nil); RunLoop.main.run(until: Date().addingTimeInterval(1))
                let image = try XCTUnwrap(CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]))
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name)-\(theme.isDark ? "dark" : "light").png"))
                window.orderOut(nil)
            }
        }
    }
}
