import AppKit
import RiseCore

/// A picture on `rise://onboarding`, drawn rather than photographed, that may move. It plays round
/// and round while it's on screen, stands still where macOS is asked to reduce motion, and takes no
/// clicks.
@MainActor class OnboardingArt: FlippedView {
    var theme = RiseTheme.neutral
    private var playing: Task<Void, Never>?
    init(height: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: 0, height: height))
        wantsLayer = true; clipsToBounds = false
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func applyTheme(_ theme: RiseTheme) { self.theme = theme }
    /// Once round. It leaves off as soon as `Task.isCancelled`, which `wait` says.
    func play() async {}
    /// As it stands where nothing moves: at its most telling.
    func settle() {}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        playing?.cancel(); playing = nil
        guard window != nil else { return }
        layoutSubtreeIfNeeded()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { settle(); return }
        playing = Task { [weak self] in
            while !Task.isCancelled, let art = self {
                await art.play()
                // Art with nothing to play is done.
                guard await Self.wait(0.02) else { return }
                if !art.repeats { return }
            }
        }
    }
    var repeats: Bool { true }
    /// False once it's been told to stop.
    @discardableResult static func wait(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
    /// Sets a layer's values with no animation of its own.
    static func still(_ body: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit() }
    /// Springs a layer's value from where it shows to `value`. `bounce` as SwiftUI's springs have it.
    static func spring(_ layer: CALayer, _ key: String, to value: Any, duration: Double = 0.45, bounce: CGFloat = 0.12) {
        let from = (layer.presentation() ?? layer).value(forKeyPath: key)
        still { layer.setValue(value, forKeyPath: key) }
        let spring = CASpringAnimation(keyPath: key)
        let frequency = 2*CGFloat.pi/duration
        spring.mass = 1; spring.stiffness = frequency*frequency; spring.damping = 2*(1-bounce)*frequency
        spring.fromValue = from; spring.toValue = value; spring.duration = spring.settlingDuration
        layer.add(spring, forKey: key)
    }
    static func ease(_ layer: CALayer, _ key: String, to value: Any, duration: Double = 0.2) {
        let from = (layer.presentation() ?? layer).value(forKeyPath: key)
        still { layer.setValue(value, forKeyPath: key) }
        let ease = CABasicAnimation(keyPath: key)
        ease.fromValue = from; ease.toValue = value; ease.duration = duration; ease.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(ease, forKey: key)
    }
    static func bar(_ color: NSColor, _ frame: CGRect) -> CALayer {
        let bar = CALayer(); bar.backgroundColor = color.cgColor; bar.frame = frame; bar.cornerRadius = frame.height/2; return bar
    }
    var pixels: CGFloat { window?.backingScaleFactor ?? 2 }
}

/// The app's icon, which comes up as the page opens.
@MainActor final class OnboardingIconArt: OnboardingArt {
    private let icon = CALayer(), side: CGFloat
    init(side: CGFloat) {
        self.side = side
        super.init(height: side)
        layer?.addSublayer(icon)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var repeats: Bool { false }
    override func layout() {
        super.layout()
        Self.still {
            icon.bounds = CGRect(x: 0, y: 0, width: side, height: side); icon.position = CGPoint(x: bounds.midX, y: side/2)
            icon.contentsGravity = .resizeAspect; icon.contentsScale = pixels
            if icon.contents == nil { icon.contents = OnboardingSample.appIcon.layerContents(forContentsScale: pixels) }
        }
    }
    override func play() async {
        icon.removeAllAnimations()
        Self.still { icon.setValue(0.8, forKeyPath: "transform.scale"); icon.opacity = 0 }
        guard await Self.wait(0.08) else { return settle() }
        Self.spring(icon, "transform.scale", to: 1, duration: 0.6, bounce: 0.3)
        Self.ease(icon, "opacity", to: 1, duration: 0.25)
    }
    override func settle() { Self.still { icon.setValue(1, forKeyPath: "transform.scale"); icon.opacity = 1 } }
}

/// Made-up pages for the pictures: a weekend away.
@MainActor enum OnboardingSample {
    struct Site { let title: String, host: String, symbol: String, color: UInt32 }
    static let sites = [
        Site(title: "Flights to Lisbon", host: "flights.example.com", symbol: "airplane", color: 0x3D7BF0),
        Site(title: "Lisbon tram map", host: "trams.example.com", symbol: "tram.fill", color: 0xE0A02B),
        Site(title: "Where to eat in Alfama", host: "food.example.com", symbol: "fork.knife", color: 0xE0533D),
        Site(title: "Inbox", host: "mail.example.com", symbol: "envelope.fill", color: 0x2F9E6E),
    ]
    static let icons: [NSImage] = sites.map { icon($0.symbol, $0.color) }
    static func icon(_ symbol: String, _ color: UInt32) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { bounds in
            NSColor(hex: color).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
            guard let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold).applying(.init(paletteColors: [.white]))) else { return true }
            glyph.draw(in: NSRect(x: (32-glyph.size.width)/2, y: (32-glyph.size.height)/2, width: glyph.size.width, height: glyph.size.height))
            return true
        }
    }
    static var appIcon: NSImage { NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage() }
}

/// Links in other apps on their way to Rise.
@MainActor final class OnboardingLinksArt: OnboardingArt {
    private let apps = ["com.apple.mail", "com.apple.MobileSMS", "com.apple.Notes"]
    private var icons: [CALayer] = [], paths: [CAShapeLayer] = []
    private let rise = CALayer()
    private static let small: CGFloat = 44, large: CGFloat = 76
    init() {
        super.init(height: 156)
        for id in apps {
            let path = CAShapeLayer(); path.fillColor = nil; path.lineWidth = 1.5; path.lineCap = .round; path.lineDashPattern = [1, 6]
            paths.append(path); layer?.addSublayer(path)
            let icon = CALayer(); icon.contentsGravity = .resizeAspect; icons.append(icon); layer?.addSublayer(icon)
            icon.contents = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                .map { NSWorkspace.shared.icon(forFile: $0.path) }?.layerContents(forContentsScale: 2)
        }
        rise.contentsGravity = .resizeAspect; rise.contents = OnboardingSample.appIcon.layerContents(forContentsScale: 2)
        layer?.addSublayer(rise)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func applyTheme(_ theme: RiseTheme) {
        super.applyTheme(theme)
        Self.still { paths.forEach { $0.strokeColor = OnboardingColors(theme).muted.withAlphaComponent(0.7).cgColor } }
    }
    override func layout() {
        super.layout()
        Self.still {
            let left = bounds.midX-132, end = CGPoint(x: bounds.midX+94, y: bounds.midY)
            rise.frame = CGRect(x: end.x-Self.large/2, y: end.y-Self.large/2, width: Self.large, height: Self.large)
            for (index, icon) in icons.enumerated() {
                let y = Self.small/2+CGFloat(index)*(bounds.height-Self.small)/2
                // The middle one stands out a little, on the curve the other two start.
                let x = left+(index == 1 ? 18 : 0)
                icon.frame = CGRect(x: x-Self.small/2, y: y-Self.small/2, width: Self.small, height: Self.small)
                let start = CGPoint(x: x+Self.small/2+10, y: y), stop = CGPoint(x: end.x-Self.large/2-12, y: end.y+(y-end.y)*0.18)
                let path = CGMutablePath(); path.move(to: start)
                path.addCurve(to: stop, control1: CGPoint(x: start.x+62, y: start.y), control2: CGPoint(x: stop.x-62, y: stop.y))
                paths[index].path = path; paths[index].frame = bounds
            }
        }
    }
    override var repeats: Bool { false }
    /// The dots run along towards Rise.
    override func play() async {
        for path in paths {
            let run = CABasicAnimation(keyPath: "lineDashPhase")
            run.fromValue = 0; run.toValue = -7; run.duration = 0.7; run.repeatCount = .infinity
            path.add(run, forKey: "run")
        }
    }
}

/// The same tabs on a Mac and an iPhone: one opened on the Mac turns up on the phone.
@MainActor final class OnboardingDevicesArt: OnboardingArt {
    private let mac = CALayer(), phone = CALayer(), page = CALayer(), island = CALayer(), stand = CALayer()
    private var macRows: [CALayer] = [], phoneRows: [CALayer] = [], words: [CALayer] = []
    private static let macSize = CGSize(width: 272, height: 168), phoneSize = CGSize(width: 84, height: 156)
    init() {
        super.init(height: 184)
        for device in [mac, phone] { device.cornerCurve = .continuous; device.borderWidth = 0.5; layer?.addSublayer(device) }
        mac.cornerRadius = 13; phone.cornerRadius = 18; page.cornerRadius = 8; page.cornerCurve = .continuous; page.borderWidth = 0.5
        mac.addSublayer(page); phone.addSublayer(island)
        for (index, color) in [NSColor(hex: 0xFF5F57), NSColor(hex: 0xFEBC2E), NSColor(hex: 0x28C840)].enumerated() {
            mac.addSublayer(Self.bar(color, CGRect(x: 11+CGFloat(index)*10, y: 11, width: 6, height: 6)))
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    /// A tab: its icon, and a line for its title.
    private func row(_ index: Int, size: CGSize, icon side: CGFloat, chosen: Bool) -> CALayer {
        let row = CALayer(), icon = CALayer(), dark = theme.isDark
        row.bounds = CGRect(origin: .zero, size: size); row.cornerRadius = 6; row.cornerCurve = .continuous
        if chosen { row.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.12) : .white).cgColor }
        icon.contents = OnboardingSample.icons[index].layerContents(forContentsScale: 2); icon.contentsGravity = .resizeAspect
        icon.frame = CGRect(x: 6, y: (size.height-side)/2, width: side, height: side); row.addSublayer(icon)
        let ink = (dark ? NSColor.white : .black).withAlphaComponent(chosen ? 0.4 : 0.22)
        row.addSublayer(Self.bar(ink, CGRect(x: 12+side, y: size.height/2-2, width: (size.width-side-22)*[0.9, 0.65, 0.8, 0.5][index], height: 4)))
        return row
    }
    override func applyTheme(_ theme: RiseTheme) {
        super.applyTheme(theme)
        let colors = OnboardingColors(theme), dark = theme.isDark
        Self.still {
            for device in [mac, phone] {
                device.backgroundColor = (dark ? NSColor(hex: 0x26262B) : NSColor(hex: 0xEDEDF0)).cgColor
                device.borderColor = (dark ? NSColor.white.withAlphaComponent(0.16) : .black.withAlphaComponent(0.16)).cgColor
                device.cast(CastShadow(dark ? 0.4 : 0.12, blur: 24, y: 8))
            }
            page.backgroundColor = theme.page.cgColor; page.borderColor = colors.line.cgColor
            island.backgroundColor = (dark ? NSColor.black : NSColor(hex: 0x1B1B1E)).cgColor
            (macRows+phoneRows+words).forEach { $0.removeFromSuperlayer() }
            macRows = (0..<4).map { row($0, size: CGSize(width: 82, height: 20), icon: 11, chosen: $0 == 0) }; macRows.forEach(mac.addSublayer)
            phoneRows = (0..<4).map { row($0, size: CGSize(width: 68, height: 22), icon: 12, chosen: $0 == 0) }; phoneRows.forEach(phone.addSublayer)
            let ink = dark ? NSColor.white : .black
            words = [(0.45, 7.0, 0.3), (0.9, 4, 0.12), (0.82, 4, 0.12), (0.9, 4, 0.12), (0.5, 4, 0.12), (0.9, 4, 0.12), (0.7, 4, 0.12)].enumerated().map { index, line in
                Self.bar(ink.withAlphaComponent(line.2), CGRect(x: 14, y: index == 0 ? 16 : 26+CGFloat(index)*13, width: 134*line.0, height: line.1))
            }
            words.forEach(page.addSublayer)
        }
        place(opened: true)
    }
    override func layout() {
        super.layout()
        Self.still {
            let width = Self.macSize.width+46
            mac.frame = CGRect(x: bounds.midX-width/2, y: 0, width: Self.macSize.width, height: Self.macSize.height)
            phone.frame = CGRect(x: mac.frame.maxX-Self.phoneSize.width+46, y: bounds.height-Self.phoneSize.height, width: Self.phoneSize.width, height: Self.phoneSize.height)
            page.frame = CGRect(x: 98, y: 7, width: Self.macSize.width-105, height: Self.macSize.height-14)
            island.frame = CGRect(x: 30, y: 7, width: 24, height: 7); island.cornerRadius = 3.5
        }
        place(opened: true)
    }
    /// Where each tab goes, the first one there or not yet.
    private func spots(_ opened: Bool) -> (mac: [CGPoint], phone: [CGPoint]) {
        ((0..<4).map { CGPoint(x: 49, y: 38+CGFloat(opened ? $0 : $0-1)*24) }, (0..<4).map { CGPoint(x: 42, y: 38+CGFloat(opened ? $0 : $0-1)*27) })
    }
    private func place(opened: Bool) {
        let spots = spots(opened)
        Self.still {
            for (rows, places) in [(macRows, spots.mac), (phoneRows, spots.phone)] {
                for (index, row) in rows.enumerated() { row.position = index == 0 && !opened ? places[1] : places[index]; row.opacity = index == 0 && !opened ? 0 : 1 }
            }
        }
    }
    private func open(_ rows: [CALayer], _ places: [CGPoint]) {
        for (row, place) in zip(rows, places) { Self.spring(row, "position", to: NSValue(point: place), duration: 0.42, bounce: 0.1) }
        guard let first = rows.first else { return }
        Self.ease(first, "opacity", to: 1, duration: 0.25)
    }
    override func play() async {
        guard await Self.wait(3.2) else { return settle() }
        for rows in [macRows, phoneRows] { rows.first.map { Self.ease($0, "opacity", to: 0, duration: 0.3) } }
        guard await Self.wait(0.35) else { return settle() }
        let closed = spots(false)
        for (rows, places) in [(macRows, closed.mac), (phoneRows, closed.phone)] {
            for index in 1..<rows.count { Self.spring(rows[index], "position", to: NSValue(point: places[index])) }
            Self.still { rows[0].position = places[1] }
        }
        guard await Self.wait(0.9) else { return settle() }
        open(macRows, spots(true).mac)
        guard await Self.wait(0.55) else { return settle() }
        open(phoneRows, spots(true).phone)
    }
    override func settle() { (macRows+phoneRows).forEach { $0.removeAllAnimations() }; place(opened: true) }
}

/// A little Rise window in one of its themes, or half in each for Automatic.
@MainActor final class OnboardingThemePicture: FlippedView {
    /// Nil for Automatic.
    let shown: RiseTheme?
    init(_ theme: RiseTheme?) { shown = theme; super.init(frame: .zero); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard shown == nil else { drawWindow(shown!); return }
        drawWindow(.neutral)
        NSGraphicsContext.saveGraphicsState()
        let half = NSBezierPath()
        half.move(to: NSPoint(x: bounds.width*0.62, y: 0)); half.line(to: NSPoint(x: bounds.width, y: 0))
        half.line(to: NSPoint(x: bounds.width, y: bounds.height)); half.line(to: NSPoint(x: bounds.width*0.42, y: bounds.height)); half.close(); half.addClip()
        drawWindow(.dark)
        NSGraphicsContext.restoreGraphicsState()
    }
    private func drawWindow(_ theme: RiseTheme) {
        let dark = theme.isDark, ink = dark ? NSColor.white : .black
        theme.background.setFill(); bounds.fill()
        func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: NSColor, radius: CGFloat? = nil) {
            color.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: radius ?? height/2, yRadius: radius ?? height/2).fill()
        }
        let side = bounds.width*0.33
        for (index, color) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() { bar(9+CGFloat(index)*8, 9, 5, 5, NSColor(hex: UInt32(color))) }
        bar(6, 21, side-10, 15, dark ? .white.withAlphaComponent(0.13) : .white, radius: 4.5)
        for index in 0..<4 {
            let y = 21+CGFloat(index)*17
            bar(10.5, y+4, 7, 7, NSColor(hex: OnboardingSample.sites[index].color), radius: 2)
            bar(21, y+6, (side-32)*[0.95, 0.65, 0.85, 0.5][index], 3.5, ink.withAlphaComponent(index == 0 ? 0.45 : 0.22))
        }
        let page = NSRect(x: side, y: 6, width: bounds.width-side-6, height: bounds.height-12)
        bar(page.minX, page.minY, page.width, page.height, theme.page, radius: 7)
        bar(page.minX+12, page.minY+14, page.width*0.4, 6, ink.withAlphaComponent(0.4))
        for index in 0..<5 where page.minY+38+CGFloat(index)*11 < page.maxY { bar(page.minX+12, page.minY+30+CGFloat(index)*11, (page.width-24)*[1, 0.9, 1, 0.75, 0.55][index], 3.5, ink.withAlphaComponent(0.13)) }
    }
}
