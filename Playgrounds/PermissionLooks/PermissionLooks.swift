import AppKit
import RiseChromium
import RiseCore
@testable import Rise

// Six ways a site's permission request could look, as real views made of Rise's own parts, each
// photographed over a real page in a hidden Rise window, beside the one that's in the app now (the fourth,
// PermissionCard): python3 Playgrounds/PermissionLooks/shoot.py <folder>

// MARK: What's asked

@MainActor struct Ask {
    let host: String, capabilities: [SiteCapability], favicon: NSImage?
    var question: PermissionQuestion { PermissionQuestion(host: host, capabilities: capabilities) }
    var isCall: Bool { capabilities.count > 1 }
    private var things: String {
        if isCall { return "camera and microphone" }
        switch capabilities[0] { case .camera: return "camera"; case .microphone: return "microphone"; case .location: return "location"; case .notifications: return "notifications"; default: return "permission" }
    }
    var name: String { things.prefix(1).uppercased()+things.dropFirst() }
    var wants: String { capabilities == [.notifications] ? "Wants to send you notifications" : "Wants to use your \(things)" }
    var asks: String { capabilities == [.notifications] ? "Get notifications?" : "Use your \(things)?" }
}

// MARK: Shared parts

/// What every look is drawn with: one card colour, four text sizes, one button height.
@MainActor enum Paper {
    static func card(_ theme: RiseTheme) -> NSColor { theme.isDark ? NSColor(hex: 0x333333) : .white }
    static func quiet(_ theme: RiseTheme) -> NSColor { (theme.isDark ? NSColor.white : .black).withAlphaComponent(theme.isDark ? 0.08 : 0.05) }
    static func text(_ theme: RiseTheme) -> NSColor { theme.isDark ? NSColor(hex: 0xEDEDED) : NSColor(hex: 0x262626) }
    static func muted(_ theme: RiseTheme) -> NSColor { theme.isDark ? NSColor(hex: 0xA0A1A0) : NSColor(hex: 0x757575) }
    static func words(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor) -> NSTextField { label(text, size: size, weight: weight, color: color) }
    static func size(_ field: NSTextField) -> NSSize { let size = field.fittingSize; return NSSize(width: ceil(size.width)+1, height: ceil(size.height)) }
    static func glyph(_ capability: SiteCapability, _ size: CGFloat, _ color: NSColor) -> NSImageView {
        let view = NSImageView(image: TablerIcon.image(capability.tablerIcon, size: size)); view.contentTintColor = color; view.imageScaling = .scaleNone; return view
    }
    static func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSImageView {
        let view = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: size, weight: weight))!)
        view.contentTintColor = color; view.imageScaling = .scaleNone; return view
    }
}

final class PromptButton: ChromeButton {
    enum Style { case filled, accent(NSColor), quiet, plain }
    static let height: CGFloat = 28
    init(_ text: String, _ style: Style, theme: RiseTheme) {
        super.init(symbol: "", title: text, action: {})
        image = nil; imagePosition = .noImage; toolTip = nil; layer?.cornerCurve = .continuous; round(Corner.control(8))
        var ink = Paper.text(theme)
        switch style {
        case .filled: baseColor = Paper.text(theme); ink = theme.isDark ? NSColor(hex: 0x1A1A1A) : .white
        case .accent(let color): baseColor = theme.isDark ? color : color.blended(withFraction: 0.12, of: .black)!; ink = theme.isDark ? NSColor(hex: 0x141414) : .white
        case .quiet: baseColor = Paper.quiet(theme)
        case .plain: baseColor = .clear; ink = Paper.muted(theme)
        }
        hoverColor = baseColor; layer?.backgroundColor = baseColor.cgColor
        let middle = NSMutableParagraphStyle(); middle.alignment = .center
        attributedTitle = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: ink, .paragraphStyle: middle])
    }
    required init?(coder: NSCoder) { fatalError() }
    var wide: CGFloat { ceil(attributedTitle.size().width)+24 }
}

/// A circle with something in its middle.
@MainActor func disc(_ size: CGFloat, _ fill: NSColor, _ inside: NSView) -> Surface {
    let disc = Surface(color: fill, radius: size/2); disc.frame.size = NSSize(width: size, height: size)
    inside.frame = disc.bounds; disc.addSubview(inside); return disc
}
@MainActor func card(_ size: NSSize, _ theme: RiseTheme) -> CardPanel {
    let card = CardPanel(); card.frame.size = size; card.fill = Paper.card(theme); card.applyTheme(theme); return card
}
extension NSView {
    @MainActor func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat? = nil, _ height: CGFloat? = nil) {
        view.frame = NSRect(x: x, y: y, width: width ?? view.frame.width, height: height ?? view.frame.height); addSubview(view)
    }
    /// A line of text, `y` down to its middle.
    @MainActor func write(_ field: NSTextField, _ x: CGFloat, mid y: CGFloat, width: CGFloat? = nil) {
        let size = Paper.size(field); put(field, x, (y-size.height/2).rounded(), width ?? size.width, size.height)
    }
}

// MARK: The looks

enum Place { case corner, underIcon, centre, band }
@MainActor struct Look { let name: String, place: Place, make: (Ask, RiseTheme, CGFloat) -> NSView }

@MainActor enum Looks {
    static let all = [Look(name: "1-line", place: .corner, make: line), Look(name: "2-site", place: .corner, make: site), Look(name: "3-pill", place: .centre, make: pill),
                      Look(name: "4-picture", place: .corner, make: picture), Look(name: "5-choices", place: .underIcon, make: choices), Look(name: "6-band", place: .band, make: band)]

    /// 1. Today's line, with words for buttons.
    static func line(_ ask: Ask, _ theme: RiseTheme, _ room: CGFloat) -> NSView {
        let no = PromptButton("Don’t Allow", .plain, theme: theme), yes = PromptButton("Allow", .filled, theme: theme)
        let words = NSTextField(labelWithAttributedString: NSAttributedString(string: ask.question.message, attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        let bold = NSMutableAttributedString(attributedString: words.attributedStringValue)
        bold.addAttribute(.foregroundColor, value: Paper.text(theme), range: NSRange(location: 0, length: bold.length))
        bold.addAttribute(.font, value: NSFont.systemFont(ofSize: 13, weight: .medium), range: (bold.string as NSString).range(of: ask.host)); words.attributedStringValue = bold
        let text = Paper.size(words).width, card = card(NSSize(width: 14+16+9+text+12+no.wide+2+yes.wide+8, height: 44), theme)
        card.put(Paper.glyph(ask.capabilities[0], 16, ask.capabilities[0].hue(theme)), 14, 14, 16, 16)
        card.write(words, 39, mid: 22)
        card.put(yes, card.frame.width-8-yes.wide, 8, yes.wide, 28); card.put(no, yes.frame.minX-2-no.wide, 8, no.wide, 28)
        return card
    }

    /// 2. The site itself, wearing what it asks for, over two equal buttons.
    static func site(_ ask: Ask, _ theme: RiseTheme, _ room: CGFloat) -> NSView {
        let card = card(NSSize(width: 336, height: 112), theme)
        let tile = Surface(color: theme.isDark ? .white.withAlphaComponent(0.08) : NSColor(hex: 0xF7F7F7), radius: Corner.control.radius)
        tile.layer?.cornerCurve = .continuous; tile.layer?.borderWidth = 0.5; tile.layer?.borderColor = Hairline.quiet.color(dark: theme.isDark).cgColor
        card.put(tile, 14, 14, 40, 40)
        let icon = NSImageView(); icon.image = ask.favicon; icon.imageScaling = .scaleProportionallyUpOrDown; tile.put(icon, 9, 9, 22, 22)
        for (index, capability) in ask.capabilities.enumerated().reversed() {
            let badge = disc(20, capability.hue(theme), Paper.glyph(capability, 12, .white))
            badge.layer?.borderWidth = 2; badge.layer?.borderColor = Paper.card(theme).cgColor
            card.put(badge, 42-CGFloat(ask.capabilities.count-1-index)*14, 41)
        }
        card.write(Paper.words(ask.host, 13, .medium, Paper.text(theme)), 72, mid: 25); card.write(Paper.words(ask.wants, 12, .regular, Paper.muted(theme)), 72, mid: 43)
        let half = (card.frame.width-28-8)/2
        card.put(PromptButton("Don’t Allow", .quiet, theme: theme), 14, 70, half, 28); card.put(PromptButton("Allow", .filled, theme: theme), 14+half+8, 70, half, 28)
        return card
    }

    /// 3. A dark pill in the middle, dark over any page: round buttons, a tick and a cross.
    static func pill(_ ask: Ask, _ theme: RiseTheme, _ room: CGFloat) -> NSView {
        let title = Paper.words(ask.name, 13, .medium, .white), host = Paper.words(ask.host, 12, .regular, .white.withAlphaComponent(0.6))
        let icons = CGFloat(ask.capabilities.count-1)*24+34, words = max(Paper.size(title).width, Paper.size(host).width)
        let pill = Surface(color: NSColor(hex: theme.isDark ? 0x3A3A3C : 0x1C1C1E), radius: 26); pill.frame.size = NSSize(width: 9+icons+11+words+22+34+8+34+9, height: 52)
        pill.cast(Lift.floating.shadow(dark: theme.isDark))
        if theme.isDark { KeroLitEdge.apply(to: pill, theme: theme) }
        for (index, capability) in ask.capabilities.enumerated().reversed() {
            let round = disc(34, capability.hue(.dark), Paper.glyph(capability, 18, NSColor(hex: 0x141414)))
            if index > 0 || ask.isCall { round.layer?.borderWidth = 2; round.layer?.borderColor = pill.layer?.backgroundColor }
            pill.put(round, 9+CGFloat(index)*24, 9)
        }
        pill.write(title, 9+icons+11, mid: 18); pill.write(host, 9+icons+11, mid: 34)
        pill.put(disc(34, NSColor(hex: 0x4CD173), Paper.symbol("checkmark", 14, .bold, NSColor(hex: 0x0E2A17))), pill.frame.width-43, 9)
        pill.put(disc(34, .white.withAlphaComponent(0.14), Paper.symbol("xmark", 13, .semibold, .white)), pill.frame.width-43-42, 9)
        return pill
    }

    /// 4. A picture of what saying yes gives the site, then the question.
    static func picture(_ ask: Ask, _ theme: RiseTheme, _ room: CGFloat) -> NSView {
        let card = card(NSSize(width: 300, height: 252), theme), accent = ask.capabilities[0].hue(theme), dark = theme.isDark
        let art = FlippedView(frame: NSRect(x: 6, y: 6, width: 288, height: 128)); art.wantsLayer = true; art.layer?.masksToBounds = true
        art.layer?.cornerRadius = Corner.control.radius; art.layer?.cornerCurve = .continuous
        let wash = CAGradientLayer(); wash.frame = art.bounds
        wash.colors = [accent.withAlphaComponent(dark ? 0.26 : 0.2).cgColor, accent.withAlphaComponent(dark ? 0.1 : 0.07).cgColor]; art.layer?.addSublayer(wash); card.addSubview(art)
        if ask.capabilities[0] == .notifications {
            for (depth, inset) in [(1, CGFloat(18)), (0, CGFloat(0))] {
                let note = Surface(color: dark ? NSColor(hex: depth == 0 ? 0x4A4A4C : 0x3E3E40) : .white.withAlphaComponent(depth == 0 ? 1 : 0.6), radius: Corner.card.radius)
                note.layer?.cornerCurve = .continuous; if depth == 0 { note.cast(Lift.raised.shadow(dark: dark)) }
                art.put(note, 28+inset, depth == 0 ? 30 : 50, 232-2*inset, depth == 0 ? 56 : 54)
                guard depth == 0 else { continue }
                let icon = NSImageView(); icon.image = ask.favicon; icon.imageScaling = .scaleProportionallyUpOrDown; note.put(icon, 12, 14, 28, 28)
                note.write(Paper.words(ask.host, 12, .medium, Paper.text(theme)), 50, mid: 20)
                let now = Paper.words("now", 11, .regular, Paper.muted(theme)); note.write(now, 232-12-Paper.size(now).width, mid: 20)
                for (y, width) in [(CGFloat(33), CGFloat(150))] { note.put(Surface(color: Paper.quiet(theme), radius: 4), 52, y, width, 8) }
            }
        } else {
            // The tile a call shows you in, with the microphone's level.
            let tile = FlippedView(frame: NSRect(x: 64, y: 16, width: 160, height: 96)); tile.wantsLayer = true; tile.layer?.masksToBounds = true
            tile.layer?.cornerRadius = Corner.card.radius; tile.layer?.cornerCurve = .continuous
            let back = CAGradientLayer(); back.frame = tile.bounds; back.colors = [accent.blended(withFraction: 0.25, of: .white)!.cgColor, accent.blended(withFraction: 0.2, of: .black)!.cgColor]; tile.layer?.addSublayer(back)
            for frame in [NSRect(x: 62, y: 20, width: 36, height: 36), NSRect(x: 42, y: 62, width: 76, height: 76)] {
                let part = CALayer(); part.frame = frame; part.cornerRadius = frame.width/2; part.backgroundColor = NSColor.white.withAlphaComponent(0.92).cgColor; tile.layer?.addSublayer(part)
            }
            art.addSubview(tile)
            if ask.capabilities.contains(.microphone) {
                let level = Surface(color: .black.withAlphaComponent(0.45), radius: 10); tile.put(level, 8, 68, 34, 20)
                for (index, height) in [CGFloat(5), 11, 7, 12, 5].enumerated() { level.put(Surface(color: .white, radius: 1), 7+CGFloat(index)*4.5, (20-height)/2, 2.5, height) }
            }
        }
        let title = Paper.words(ask.asks, 15, .semibold, Paper.text(theme)), host = Paper.words(ask.host, 12, .regular, Paper.muted(theme))
        card.write(title, (300-Paper.size(title).width)/2, mid: 157); card.write(host, (300-Paper.size(host).width)/2, mid: 178)
        card.put(PromptButton("Don’t Allow", .quiet, theme: theme), 14, 208, 132, 30); card.put(PromptButton("Allow", .accent(accent), theme: theme), 154, 208, 132, 30)
        return card
    }

    /// 5. A menu under its icon in the bar: every answer a row, with its keys.
    static func choices(_ ask: Ask, _ theme: RiseTheme, _ room: CGFloat) -> NSView {
        let card = card(NSSize(width: 304, height: 170), theme)
        let icon = NSImageView(); icon.image = ask.favicon; icon.imageScaling = .scaleProportionallyUpOrDown; card.put(icon, 14, 15, 20, 20)
        card.write(Paper.words(ask.host, 13, .medium, Paper.text(theme)), 44, mid: 17); card.write(Paper.words(ask.wants, 12, .regular, Paper.muted(theme)), 44, mid: 34)
        card.put(Surface(color: Hairline.quiet.color(dark: theme.isDark)), 0, 53, 304, 0.5)
        for (index, row) in [("Allow", "checkmark", "⌥⌘↩"), ("Allow This Time", "clock", ""), ("Don’t Allow", "xmark", "⌥⌘⌫")].enumerated() {
            let line = Surface(color: index == 0 ? Paper.quiet(theme) : .clear, radius: Corner.control.radius); line.layer?.cornerCurve = .continuous
            card.put(line, 6, 60+CGFloat(index)*35, 292, 33)
            line.put(Paper.symbol(row.1, 12, .medium, index == 0 ? Paper.text(theme) : Paper.muted(theme)), 9, 8.5, 16, 16)
            line.write(Paper.words(row.0, 13, .regular, Paper.text(theme)), 38, mid: 16.5)
            let keys = Paper.words(row.2, 12, .regular, Paper.muted(theme)); line.write(keys, 292-10-Paper.size(keys).width, mid: 16.5)
        }
        return card
    }

    /// 6. Part of the window: a band under the page bar in the colour of what's asked for.
    static func band(_ ask: Ask, _ theme: RiseTheme, _ room: CGFloat) -> NSView {
        let accent = ask.capabilities[0].hue(theme), band = Surface(color: theme.page.blended(withFraction: theme.isDark ? 0.16 : 0.1, of: accent) ?? theme.page)
        band.frame.size = NSSize(width: room, height: 44)
        let no = PromptButton("Don’t Allow", .plain, theme: theme), yes = PromptButton("Allow", .accent(accent), theme: theme)
        band.put(Paper.glyph(ask.capabilities[0], 16, accent), 14, 14, 16, 16)
        let host = Paper.words(ask.host, 13, .medium, Paper.text(theme)); band.write(host, 39, mid: 22)
        band.write(Paper.words(ask.wants.prefix(1).lowercased()+ask.wants.dropFirst(), 13, .regular, Paper.text(theme)), 39+Paper.size(host).width+1, mid: 22)
        band.put(yes, room-8-yes.wide, 8, yes.wide, 28); band.put(no, yes.frame.minX-2-no.wide, 8, no.wide, 28)
        band.put(Surface(color: accent.withAlphaComponent(0.22)), 0, 43.5, room, 0.5)
        return band
    }
}

// MARK: Photographs

@main @MainActor struct PermissionLooksMain {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now()+80) { print("FAIL timed out"); exit(1) }
        let app = RCApplication.shared, folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RISE_PEEK_OUT"]!)
        guard RCEngine.start(withCachePath: folder.path+"/chromium", keychain: false) else { print("FAIL Chromium didn't start"); exit(1) }
        let run = Shoot(folder: folder); app.delegate = run; app.setActivationPolicy(.regular); app.run(); withExtendedLifetime(run) {}
    }
}
@MainActor final class Shoot: NSObject, NSApplicationDelegate {
    let folder: URL, defaults = UserDefaults(suiteName: "Rise.Looks.\(UUID())")!
    var browser: BrowserController!
    init(folder: URL) { self.folder = folder }
    func applicationDidFinishLaunching(_ notification: Notification) { Task { await run(); print("DONE"); exit(0) } }
    func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    static func icon(_ body: String) -> String { "data:image/svg+xml;base64,"+Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'>\(body)</svg>".utf8).base64EncodedString() }
    static let base = "<style>:root{color-scheme:light dark;--b:light-dark(#fff,#161617);--t:light-dark(#202124,#e8e8ea);--m:light-dark(#eef0f2,#2a2a2d);--s:light-dark(#6b7075,#9a9ba0)}*{box-sizing:border-box}body{margin:0;background:var(--b);color:var(--t);font:15px system-ui}i{display:block;background:var(--m);border-radius:8px}</style>"
    static let drawings = [meet, tube].map { NSImage(data: Data(base64Encoded: String($0.split(separator: ",")[1]))!) }
    static let meet = icon("<rect x='2' y='8' width='19' height='16' rx='4' fill='#1a9e4b'/><path d='M22.5 14l7.5-4.5v13l-7.5-4.5z' fill='#14803c'/>"), tube = icon("<rect x='1' y='6' width='30' height='20' rx='6' fill='#e5242a'/><path d='M13 11.5l8 4.5-8 4.5z' fill='#fff'/>")
    static let call = "<!doctype html><title>Weekly catch-up</title><link rel=icon href=\"\(meet)\">\(base)<div style='display:flex;gap:36px;padding:44px 40px;align-items:center'><div style='width:340px;height:200px;border-radius:14px;background:light-dark(#2c2f33,#232326);display:grid;place-items:center;color:#c9ccd1;flex:none'>Camera is off</div><div><div style='font-size:26px;margin-bottom:10px'>Ready to join?</div><div style='color:var(--s);margin-bottom:22px'>3 others are here</div><span style='background:#1a73e8;color:#fff;border-radius:20px;padding:11px 24px;font-weight:500'>Join now</span></div></div>"
    static let videos = "<!doctype html><title>Home</title><link rel=icon href=\"\(tube)\">\(base)<div style='padding:22px 26px;display:grid;grid-template-columns:repeat(3,1fr);gap:26px 18px'>"+(0..<6).map { "<div><i style='aspect-ratio:16/9;border-radius:12px;background:\(["light-dark(#d9e2ec,#27303a)", "light-dark(#ecdcd0,#3a2f28)", "light-dark(#d8e8dc,#26352b)", "light-dark(#e6dcef,#322a3b)", "light-dark(#ede5c8,#383220)", "light-dark(#d5e6e8,#243536)"][$0])'></i><i style='height:12px;margin-top:11px;width:88%'></i><i style='height:10px;margin-top:8px;width:56%'></i></div>" }.joined()+"</div>"
    func page(_ address: String, _ html: String) {
        let pages = folder.appendingPathComponent("pages"); try? FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        try? html.write(to: pages.appendingPathComponent(address.utf8.map { String(format: "%02x", $0) }.joined()), atomically: true, encoding: .utf8)
    }
    /// The page and its bar, down to `height`.
    func shot(_ name: String, height: CGFloat) {
        guard let window = browser.window, let whole = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { print("FAIL no picture"); return }
        let scale = CGFloat(whole.width)/window.frame.width, page = browser.pageShadow.convert(browser.pageShadow.bounds, to: nil)
        let crop = CGRect(x: page.minX*scale, y: (window.frame.height-page.maxY)*scale, width: page.width*scale, height: height*scale)
        guard let image = whole.cropping(to: crop) else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    }
    func run() async {
        StyleSet.turn(true)
        page("https://meet.google.com/", Self.call); page("https://youtube.com/", Self.videos)
        browser = BrowserController(sessionURL: folder.appendingPathComponent("session.json"), restore: false, preferences: defaults)
        browser.window?.setFrameAutosaveName(""); browser.window?.setContentSize(NSSize(width: 940, height: 620)); browser.window?.center(); browser.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        var tabs: [BrowserTab] = []
        for address in ["https://meet.google.com/", "https://youtube.com/"] { let tab = browser.addTab(url: URL(string: address)!); browser.select(tab.id); tabs.append(tab); await pause(1.6) }
        for theme in [RiseTheme.neutral, .dark] {
            browser.chooseTheme(theme)
            for (tab, capabilities) in [(tabs[0], [SiteCapability.camera, .microphone]), (tabs[1], [.notifications])] {
                browser.select(tab.id); await pause(0.8); let ask0 = capabilities.count > 1
                let ask = Ask(host: tab.url?.host ?? "", capabilities: capabilities, favicon: Self.drawings[ask0 ? 0 : 1]), bar = browser.selectedBar
                print("page", browser.pageShadow.frame, (try? await tab.page.evaluate("return document.body.innerText.length+' '+document.visibilityState+' '+innerWidth", arguments: [:], in: nil, world: .page)) ?? "no answer")
                bar.requestedPermission = (capabilities[0].tablerIcon, ask.question.heading); browser.layoutChrome(); await pause(0.6)
                // A window kept out of sight photographs without the page's own pixels, so the page draws itself.
                let behind = NSImageView(); behind.image = await tab.page.snapshot(width: nil); behind.imageScaling = .scaleAxesIndependently
                behind.frame = tab.page.view.convert(tab.page.view.bounds, to: browser.root); browser.root.addSubview(behind); defer { behind.removeFromSuperview() }
                let tag = (theme.isDark ? "dark" : "light")+(ask.isCall ? "-call" : "-notes")
                let page = browser.pageShadow.frame, top = page.minY+browser.pageHeaderHeight, root = browser.root
                let now = PermissionCard(); now.applyTheme(theme); now.frame = page; now.topInset = browser.pageHeaderHeight; now.ask(ask.question, offersThisTime: true) { _ in ask.favicon }; root.addSubview(now); now.present()
                await pause(1); shot("0-now-\(tag)", height: 312); now.removeFromSuperview()
                for look in Looks.all {
                    let view = look.make(ask, theme, page.width); var origin = NSPoint(x: page.maxX-8-view.frame.width, y: top+8)
                    switch look.place {
                    case .corner: break
                    case .centre: origin = NSPoint(x: (page.midX-view.frame.width/2).rounded(), y: top+12)
                    case .band: origin = NSPoint(x: page.minX, y: top)
                    case .underIcon:
                        let icon = bar.permissionButton.convert(bar.permissionButton.bounds, to: root)
                        origin.x = min(page.maxX-8, icon.maxX+4)-view.frame.width; origin.y = top+4
                    }
                    view.appearance = theme.appearance; view.setFrameOrigin(origin); root.addSubview(view)
                    await pause(0.25); shot("\(look.name)-\(tag)", height: 312); view.removeFromSuperview()
                }
                bar.requestedPermission = nil
            }
        }
        browser.saveWork?.cancel()
    }
}
