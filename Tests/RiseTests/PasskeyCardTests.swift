import AppKit
import CoreImage
import XCTest
@testable import Rise

final class PasskeyCardTests: XCTestCase {
    @MainActor private func step(_ name: String, _ number: Int = 0, _ change: (inout PasskeyStep) -> Void = { _ in }) -> PasskeyStep {
        var step = PasskeyDemo.steps.first { $0.name == name }!.step; step.number = number; change(&step); return step
    }
    @MainActor private func card(_ step: PasskeyStep) -> (PasskeyCard, NSWindow) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 420, height: 480), styleMask: [.borderless], backing: .buffered, defer: false); window.isReleasedWhenClosed = false
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 420, height: 480)); root.wantsLayer = true; window.contentView = root
        let card = PasskeyCard(); card.applyTheme(.neutral); card.frame = root.bounds; root.addSubview(card); card.show(step); card.iconFrame = NSRect(x: 360, y: 0, width: 30, height: 8)
        window.orderFront(nil); card.present(animated: false); return (card, window)
    }
    @MainActor private func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    @MainActor private func across(_ view: NSView?) -> CGFloat? { (view?.layer?.animation(forKey: "Rise.StepAcross") as? CASpringAnimation)?.fromValue as? CGFloat }

    // MARK: From step to step

    /// On, a step comes from the right as the last goes left; back, the other way. The picture stays.
    @MainActor func testStepsSlide() throws {
        try XCTSkipIf(PasskeyMotion.isReduced, "Motion is reduced")
        let (card, window) = card(step("Ways to Sign In")); defer { window.orderOut(nil) }
        let picture = card.picture, first = try XCTUnwrap(card.stepView)
        card.show(step("Security Key", 1))
        XCTAssertEqual(across(card.stepView), card.panel.bounds.width); XCTAssertEqual((card.leaving?.layer?.animation(forKey: "Rise.StepAcross") as? CASpringAnimation)?.toValue as? CGFloat, -card.panel.bounds.width)
        XCTAssertNil(first.superview); XCTAssertNil(card.leaving?.hitTest(NSPoint(x: 150, y: 300)), "A step on its way out isn't pressed")
        wait(0.7); XCTAssertNil(card.leaving?.superview); XCTAssertTrue(card.picture === picture)
        card.show(step("Ways to Sign In", 2)); XCTAssertEqual(across(card.stepView), -card.panel.bounds.width)
    }
    /// A PIN asked for again, as when it was wrong, is where it was, with nothing in it.
    @MainActor func testAWrongPINStaysPut() throws {
        let (card, window) = card(step("PIN")); defer { window.orderOut(nil) }
        let view = try XCTUnwrap(card.stepView), field = try XCTUnwrap(view.fields.first); field.input.stringValue = "1234"
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)); XCTAssertEqual(card.picture.typed, 4)
        card.show(step("PIN", 1) { $0.error = "Incorrect PIN" })
        XCTAssertNil(across(card.stepView)); XCTAssertEqual(card.picture.typed, 0); XCTAssertEqual(card.stepView?.fields.first?.input.stringValue, "")
    }
    /// One step after another before the last has settled: only the newest is left.
    @MainActor func testStepsInAHurry() throws {
        let (card, window) = card(step("Ways to Sign In")); defer { window.orderOut(nil) }
        for (index, one) in PasskeyDemo.steps.enumerated() { card.show(step(one.name, index+1)); wait(0.05) }
        wait(0.8); XCTAssertEqual(card.content.subviews.filter { $0 is PasskeyStepView }.count, 1); XCTAssertNil(card.leaving?.superview); XCTAssertEqual(card.step?.number, PasskeyDemo.steps.count)
        XCTAssertEqual(card.panel.frame.height, card.cardSize.height, accuracy: 0.5)
    }
    /// The first step has no key: it comes in with the next one's words, and is the same one from then on.
    @MainActor func testTheKeyComesInAndStays() throws {
        try XCTSkipIf(PasskeyMotion.isReduced, "Motion is reduced")
        let (card, window) = card(step("Ways to Sign In")); defer { window.orderOut(nil) }
        func part(_ z: CGFloat) -> CALayer? { card.picture.stage.layer?.sublayers?.first { $0.zPosition == z } }
        XCTAssertNil(part(2)); let pattern = try XCTUnwrap(part(-2))
        card.show(step("Security Key", 1))
        let key = try XCTUnwrap(part(2)), enter = try XCTUnwrap(key.animation(forKey: "Rise.Enter") as? CASpringAnimation)
        XCTAssertGreaterThan(try XCTUnwrap(enter.fromValue as? CGFloat), CardPicture.size.width, "From out of sight, on the right"); XCTAssertEqual(enter.duration, (card.stepView?.layer?.animation(forKey: "Rise.StepAcross")?.duration)!, accuracy: 0.001)
        XCTAssertTrue(part(-2) === pattern, "On what the ways' picture was")
        func turn() -> CGFloat { (key.value(forKeyPath: "transform.rotation.z") as? CGFloat ?? .nan)*180 / .pi }
        XCTAssertEqual(turn(), 90, accuracy: 0.01, "Flat, to be touched")
        for (index, name) in ["PIN", "Touch Again"].enumerated() { card.show(step(name, index+2)); XCTAssertTrue(part(2) === key, name); XCTAssertEqual(turn(), name == "PIN" ? 0 : 90, accuracy: 0.01, name); XCTAssertEqual(part(4) != nil && card.step?.isTouch == true, name == "Touch Again", "The finger comes back"); wait(0.9); XCTAssertNil(part(-2), "The pattern's left behind: \(name)") }
    }

    /// The first step's pattern goes on under what its ways lead to, and nothing else.
    @MainActor func testWhatThePatternIsUnder() {
        let on = PasskeyDemo.steps.filter { one in
            let picture = PasskeyPicture(still: true); picture.show(one.step, theme: .neutral); return picture.stage.layer?.sublayers?.contains { $0.zPosition == -2 } == true
        }.map(\.name)
        XCTAssertEqual(on, ["Ways to Sign In", "Security Key", "Save on a Key", "Phone", "Connecting to a Phone", "On the Phone", "Save on This Mac", "One Passkey"])
    }
    /// The dots between a Mac and the phone it's reaching for move, and Bluetooth's waves, on a tile as on the card.
    @MainActor func testWhatPulsesDoesOnATile() throws {
        try XCTSkipIf(PasskeyMotion.isReduced, "Motion is reduced")
        _ = NSApplication.shared
        func all(_ layer: CALayer) -> [CALayer] { [layer]+(layer.sublayers ?? []).flatMap(all) }
        for (name, count) in [("Connecting to a Phone", 3), ("Bluetooth", 6)] {
            let tile = PasskeyTile(name, step(name)) { _ in }; tile.frame = NSRect(x: 0, y: 0, width: 300, height: 186)
            // Drawn before it's in a window, as on the page.
            tile.applyTheme(.neutral)
            let window = NSWindow(contentRect: tile.frame, styleMask: [.borderless], backing: .buffered, defer: false); window.isReleasedWhenClosed = false; window.contentView = tile; window.orderFront(nil); defer { window.orderOut(nil) }; wait(0.2)
            let parts = all(try XCTUnwrap(tile.layer)).filter { $0.animation(forKey: "Rise.Pulse.opacity") != nil }; XCTAssertEqual(parts.count, count, name); guard let first = parts.first else { continue }
            var seen = Set<Int>(); for _ in 0..<14 { wait(0.1); seen.insert(Int((first.presentation()?.opacity ?? 0)*50)) }
            XCTAssertGreaterThan(seen.count, 3, "\(name): \(seen)")
        }
    }

    // MARK: A new PIN

    @MainActor func testANewPINIsTypedTwice() throws {
        var typed: [String] = []
        let (card, window) = card(step("New PIN") { $0.minimumPIN = 4; $0.acceptPIN = { typed.append($0) } }); defer { window.orderOut(nil) }
        let view = try XCTUnwrap(card.stepView); wait(PageBarCard.deafFor+0.05)
        func type(_ one: String, _ two: String) { (view.fields[0].input.stringValue, view.fields[1].input.stringValue) = (one, two); view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)); view.accept() }
        type("12", "12"); XCTAssertEqual(typed, []); type("1234", "1243"); XCTAssertEqual(typed, []); type("1234", "1234"); XCTAssertEqual(typed, ["1234"])
    }

    // MARK: Words

    /// A key that was in already is asked for its PIN first: its one touch isn't "once more".
    @MainActor func testTheFirstTouchIsNotAgain() {
        XCTAssertEqual(step("Touch Again").title, "Touch it once more"); XCTAssertEqual(step("Touch Again") { $0.isFirstTouch = true }.title, "Touch your security key")
    }
    /// The code a phone scans says what it's for, dots, rounded corners and all.
    @MainActor func testTheCodeReads() throws {
        let words = "FIDO:/"+String(repeating: "0123456789", count: 16), side = 400, path = try XCTUnwrap(PasskeyPicture.codePath(words, side: 340))
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: side, height: side)); context.translateBy(x: 30, y: 370); context.scaleBy(x: 1, y: -1)
        context.addPath(path); context.setFillColor(.black); context.fillPath(using: .evenOdd)
        let found = CIDetector(ofType: CIDetectorTypeQRCode, context: nil)?.features(in: CIImage(cgImage: try XCTUnwrap(context.makeImage()))).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(found, [words])
    }

    /// SHEET_OUT=<folder> photographs every step in both themes, for looking at.
    @MainActor func testPictures() throws {
        guard let out = ProcessInfo.processInfo.environment["SHEET_OUT"] else { throw XCTSkip("SHEET_OUT=<folder> photographs it") }
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: out), across = 5
        for theme in [RiseTheme.neutral, .dark] {
            var cards: [PasskeyCard] = [], windows: [NSWindow] = []
            for part in stride(from: 0, to: PasskeyDemo.steps.count, by: across) {
                let some = PasskeyDemo.steps[part..<min(part+across, PasskeyDemo.steps.count)]
                let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: CGFloat(across)*320+20, height: 460), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.appearance = theme.appearance
                let root = Surface(color: theme.isDark ? NSColor(hex: 0x161617) : NSColor(hex: 0xF4F4F5)); window.contentView = root
                for (index, one) in some.enumerated() {
                    let card = PasskeyCard(); card.applyTheme(theme); card.frame = NSRect(x: 12+CGFloat(index)*320, y: 0, width: 316, height: 460); root.addSubview(card)
                    card.show(one.1); card.iconFrame = NSRect(x: 278, y: -8, width: 30, height: 20); card.present(); cards.append(card)
                    if one.0 == "PIN", let field = card.stepView?.fields.first { field.input.stringValue = "123"; card.stepView?.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)) }
                }
                window.orderFront(nil); windows.append(window)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(1.2))
            for (index, window) in windows.enumerated() {
                let image = try XCTUnwrap(CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]))
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("passkeys-\(theme.isDark ? "dark" : "light")-\(index+1).png"))
                window.orderOut(nil)
            }
        }
    }
}
