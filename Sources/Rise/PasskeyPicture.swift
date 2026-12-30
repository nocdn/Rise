import AppKit
import CoreImage.CIFilterBuiltins

/// What a passkey's step has you do, as a small picture at the top of its card: a security key and
/// where to touch it, its PIN as it's typed, a code to scan, a phone, a finger. One picture for the
/// whole request: a step's things leave as the next's come, and what both have stays: the key lies flat to be touched, and turns upright for its PIN.
@MainActor final class PasskeyPicture: CardPicture {
    /// How the next step comes: at once, on from the last, back from it, or as the same one again.
    enum Change { case none, on, back, again }
    /// The PIN's length so far.
    var typed = 0 { didSet { if typed != oldValue { fillPIN(animated: true) } } }
    private(set) var step: PasskeyStep?
    /// On a tile, it's a picture of the step, and little on it moves.
    private let isStill: Bool
    private var props: [PasskeyProp] = []
    /// The key's contact, and the ring that goes out from it as it's pressed.
    private var contact: CALayer?, pulse: CALayer?
    private var pin: CALayer?, dots: [CALayer] = [], places = 0
    private var ring: CAShapeLayer?
    init(still: Bool = false) { isStill = still; super.init() }
    required init?(coder: NSCoder) { fatalError() }
    private var moves: Bool { !isStill && window != nil && !PasskeyMotion.isReduced }

    /// Tall enough for a code to scan, or the picture alone.
    static func height(for step: PasskeyStep) -> CGFloat { step.kind == .scanCode ? 200 : size.height }
    func show(_ step: PasskeyStep, theme: RiseTheme, _ change: Change = .none) {
        let last = self.step, hue = PasskeyCard.hue(theme), scene = pattern(step)+scene(step)
        self.step = step
        if !step.takesPIN { typed = 0 }
        guard change != .none, moves, last != nil, theme == self.theme, accent == hue else {
            (props, contact, pulse, pin, dots, places, ring) = ([], nil, nil, nil, [], 0, nil)
            redraw(hue, theme) { for thing in scene { props.append(place(thing)) } }
            if step.takesPIN { fillPIN(animated: false) }
            if moves, step.isTouch { press(after: 0.7) }
            return
        }
        // The key's touched as its next step comes, and let go of before it turns.
        let side: CGFloat = change == .back ? -1 : 1, wasTouched = change == .on && last?.isTouch == true && !step.isProblem
        if last?.isTouch == true, !step.isTouch { stopPressing(); if wasTouched { ripple() } }
        for prop in props where !scene.contains(where: { $0.name == prop.name }) {
            prop.leave(side, PasskeyMotion.props, pressing: wasTouched ? Self.pressed : 0)
            if prop.name == "pin" { (pin, dots, places) = (nil, [], 0) } else if prop.name == "ring" { ring = nil } else if prop.name == "key" { (contact, pulse) = (nil, nil) }
        }
        props = scene.map { thing in
            if let prop = props.first(where: { $0.name == thing.name }) {
                prop.move(to: thing.pose, prop.name == "key" ? PasskeyMotion.key : PasskeyMotion.props, delay: wasTouched ? 0.06 : 0); return prop
            }
            let prop = place(thing)
            switch thing.entrance {
            // The key comes as the words do.
            case .aside: prop.enter(side, prop.name == "key" ? PasskeyMotion.words : PasskeyMotion.props, delay: wasTouched ? 0.07 : 0)
            // Once the key's nearly there.
            case .below: prop.enter(side, PasskeyMotion.finger, delay: 0.14)
            case .place: prop.enter(side, PasskeyMotion.pop, delay: change == .again ? 0 : 0.12)
            }
            return prop
        }
        if step.takesPIN { fillPIN(animated: true) }
        if step.isTouch, last?.isTouch != true { press(after: 0.56) }
        if let ring, step.kind == .addFingerprint {
            let was = (ring.presentation() ?? ring).strokeEnd; still { ring.strokeEnd = step.progress }
            ring.add(PasskeyMotion.spring("strokeEnd", from: was, to: step.progress, PasskeyMotion.props, on: ring), forKey: "Rise.Progress")
        }
    }
    private func still(_ change: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit() }
    /// Taller or shorter, from `old`, as the card is.
    func resize(from old: NSRect, _ spring: PasskeyMotion.Spring) {
        guard moves, let layer, old.height != bounds.height else { return }
        for one in [layer, wash] { one.add(PasskeyMotion.spring("bounds", from: old, to: bounds, spring, on: one), forKey: "Rise.StepSize") }
    }

    // MARK: Each step's things

    private struct Thing {
        var name: String, pose: PasskeyProp.Pose, z: CGFloat = 0, entrance = PasskeyProp.Entrance.aside
        /// How far it goes for the words' one: what's nearer goes further.
        var travel: CGFloat = 1
        var draw: (PasskeyProp) -> Void
    }
    private func place(_ thing: Thing) -> PasskeyProp {
        let prop = PasskeyProp(thing.name, thing.pose, z: thing.z, entrance: thing.entrance, travel: thing.travel)
        still { thing.draw(prop); stage.layer?.addSublayer(prop.layer) }
        return prop
    }
    private func scene(_ step: PasskeyStep) -> [Thing] {
        let corner = PasskeyProp.Pose(196, 94)
        switch step.kind {
        case .choose: return []
        case .touchKey, .touchAgain: return [key(.init(144, 50, turn: 90, size: 1.25)), finger(.init(144, 59))]
        case .enterPIN, .setPIN, .changePIN: return [key(.init(144, 62, size: 1.04)), Thing(name: "pin", pose: .init(144, 101), z: 3, travel: 1.1) { [self] in drawPIN($0) }]
        case .confirm, .saveHere: return [laptop(.init(144, 62))]
        case .addFingerprint: return [hero(step.fingerprintAdded ? TablerIcon.check : TablerIcon.fingerprint), Thing(name: "ring", pose: .init(144, 64)) { [self] in drawRing($0, step.progress) }]
        case .retryFingerprint: return [hero(TablerIcon.fingerprint), badge(TablerIcon.cross, .init(175, 95), .bad)]
        case .chooseAccount: return people()
        case .scanCode: return [Thing(name: "code", pose: .init(144, 100)) { [self] in drawCode($0, step.code ?? "") }]
        case .connectPhone: return reach()
        case .usePhone: return [Thing(name: "phone", pose: .init(144, 81), z: 1) { [self] in drawPhone($0, wide: 70, tall: 122, icon: TablerIcon.fingerprint) }]
        case .turnOnBluetooth, .allowBluetooth: return [Thing(name: "waves", pose: .init(144, 64), travel: 0.8) { [self] in drawWaves($0) }, hero(TablerIcon.bluetooth)]
        case .bluetoothOff: return [hero(TablerIcon.bluetooth), badge(TablerIcon.cross, .init(172, 92), .bad)]
        case .saveOnKey: return [lyingKey, badge(TablerIcon.plus, corner, .good)]
        case .saveFromPrivate: return [hero(TablerIcon.spy)]
        case .problem(let problem):
            switch problem {
            case .timedOut: return [hero(TablerIcon.clock)]
            case .phone: return reach(failed: true)
            case .noPasskeys, .notVerified: return [hero(TablerIcon.fingerprint), badge(TablerIcon.cross, .init(172, 92), .bad)]
            case .alreadySaved: return [lyingKey, badge(TablerIcon.check, corner, .good)]
            case .keyLocked, .keyBlocked: return [lyingKey, badge(TablerIcon.lock, corner, .bad)]
            case .keyRemoved: return [Thing(name: "port", pose: .init(20, 64), z: 1) { [self] in drawPort($0) }, key(.init(178, 64, turn: 90, size: 1.25))]
            case .wrongKey, .keyFull, .unsupported, .other: return [lyingKey, badge(TablerIcon.cross, corner, .bad)]
            }
        }
    }
    private func key(_ pose: PasskeyProp.Pose) -> Thing { Thing(name: "key", pose: pose, z: 2, travel: 1.2) { [self] in drawKey($0) } }
    private var lyingKey: Thing { key(.init(150, 60, turn: 90, size: 1.25)) }

    // MARK: Shapes

    func box(_ x: CGFloat, _ y: CGFloat, _ wide: CGFloat, _ tall: CGFloat) -> NSRect { NSRect(x: x-wide/2, y: y-tall/2, width: wide, height: tall) }
    func disc(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ color: NSColor) -> CALayer { block(box(x, y, side, side), color, radius: side/2) }
    func ball(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, from top: NSColor? = nil, to bottom: NSColor? = nil) -> CAGradientLayer {
        let ball = solid(box(x, y, side, side), radius: side/2, from: top, to: bottom); ball.cornerCurve = .circular; return ball
    }
    func hoop(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ color: NSColor, _ width: CGFloat) -> CALayer {
        let hoop = disc(x, y, side, .clear); hoop.borderWidth = width; hoop.borderColor = color.cgColor; return hoop
    }
    /// An icon that turns with what it's on.
    func icon(_ icon: String, _ side: CGFloat, _ x: CGFloat, _ y: CGFloat, _ color: NSColor) -> CAShapeLayer {
        var place = CGAffineTransform(translationX: x-side/2, y: y-side/2).scaledBy(x: side/24, y: side/24)
        let line = CAShapeLayer(); line.path = TablerIcon.path(icon).copy(using: &place); line.contentsScale = 3; line.fillColor = nil
        line.strokeColor = color.cgColor; line.lineWidth = side/12; line.lineCap = .round; line.lineJoin = .round; return line
    }
    /// A device's case: near black, a little lighter in Dark to stand off the card.
    var casing: (NSColor, NSColor) { (NSColor(hex: dark ? 0x5B5F67 : 0x4A4E56), NSColor(hex: dark ? 0x33363C : 0x212329)) }
    var metal: (NSColor, NSColor) { (NSColor(white: dark ? 0.8 : 0.96, alpha: 1), NSColor(white: dark ? 0.58 : 0.76, alpha: 1)) }
    var lifted: CastShadow { Lift.raised.shadow(dark: dark) }

    // MARK: The key

    /// A security key standing on its plug, its gold contact in the middle.
    private func drawKey(_ prop: PasskeyProp) {
        let plug = solid(box(0, 53, 24, 28), radius: 4, from: metal.0, to: metal.1)
        for x in [CGFloat(7), 17] { plug.addSublayer(block(box(x, 18, 4, 7), .black.withAlphaComponent(0.24), radius: 2)) }
        prop.addLit(plug)
        let body = solid(box(0, 0, 50, 90), radius: 12); prop.shade(body, lifted); prop.addLit(body)
        let contact = CALayer(), halo = CALayer(), pulse = hoop(0, 0, 40, NSColor(hex: dark ? 0xF7DA7C : 0xE3AE2B), 2.5); pulse.opacity = 0; halo.addSublayer(pulse)
        let face = ball(0, 0, 32, from: NSColor(hex: 0xF7DA7C), to: NSColor(hex: 0xC8951C))
        contact.addSublayer(disc(0, 0, 37, .black.withAlphaComponent(0.22))); contact.addSublayer(face); prop.lightToo(face); contact.addSublayer(hoop(0, 0, 21, .white.withAlphaComponent(0.55), 1.5))
        prop.add(halo); prop.add(contact); (self.contact, self.pulse) = (contact, pulse)
    }

    // MARK: The finger

    /// How much further up it is as it presses.
    private static let pressed: CGFloat = -11
    private func finger(_ pose: PasskeyProp.Pose) -> Thing {
        Thing(name: "finger", pose: pose, z: 4, entrance: .below) { [self] prop in
            drawFinger(prop)
            if !moves { prop.body.transform = CATransform3DMakeTranslation(0, Self.pressed+3, 0) }
        }
    }
    /// A finger pointing up, from its tip.
    private func drawFinger(_ prop: PasskeyProp, nail: Bool = true) {
        let wide: CGFloat = 46, tip = solid(NSRect(x: -wide/2, y: 0, width: wide, height: 280), radius: wide/2, from: NSColor(hex: dark ? 0xE2B899 : 0xF3C9A8), to: NSColor(hex: dark ? 0xB98664 : 0xDB9F78))
        tip.cornerCurve = .circular; prop.shade(tip, lifted); prop.add(tip)
        guard nail else { return }
        let nail = block(NSRect(x: wide*0.2, y: wide*0.17, width: wide*0.6, height: wide*0.66), .white.withAlphaComponent(0.6), radius: 12); nail.cornerCurve = .continuous; tip.addSublayer(nail)
    }
    /// The finger presses the contact, again and again, which gives a little and sends out a ring.
    private func press(after delay: CFTimeInterval) {
        guard let finger = props.first(where: { $0.name == "finger" }), let contact, let pulse else { return }
        func over(_ layer: CALayer, _ path: String, _ values: [CGFloat], _ times: [Double]) {
            let press = CAKeyframeAnimation(keyPath: path); press.values = values; press.keyTimes = times.map { NSNumber(value: $0) }
            press.timingFunctions = values.dropFirst().map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
            press.duration = PasskeyMotion.press; press.repeatCount = .infinity; press.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)+delay
            layer.add(press, forKey: "Rise.Press.\(path)")
        }
        over(finger.body, "transform.translation.y", [0, Self.pressed, Self.pressed, 0, 0], [0, 0.13, 0.27, 0.45, 1])
        over(contact, "transform.scale", [1, 1, 0.88, 0.88, 1, 1], [0, 0.07, 0.13, 0.27, 0.4, 1])
        over(pulse, "transform.scale", [0.8, 0.8, 2.1, 2.1], [0, 0.12, 0.62, 1])
        over(pulse, "opacity", [0, 0, 0.75, 0, 0], [0, 0.12, 0.18, 0.62, 1])
    }
    private func stopPressing() {
        for (layer, path) in [(contact, "transform.scale"), (pulse, "transform.scale"), (pulse, "opacity")] {
            guard let layer else { continue }
            let was = (layer.presentation() ?? layer).value(forKeyPath: path) as? CGFloat ?? 1
            layer.removeAnimation(forKey: "Rise.Press.\(path)")
            if layer === contact { layer.add(PasskeyMotion.spring(path, from: was, to: 1, PasskeyMotion.pop, on: layer), forKey: "Rise.LetGo") }
        }
    }
    /// It's felt it.
    private func ripple() {
        guard let pulse else { return }
        let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 0.8; grow.toValue = 2.6
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 0.9, 0]; fade.keyTimes = [0, 0.15, 1]
        let ripple = CAAnimationGroup(); ripple.animations = [grow, fade]; ripple.duration = 0.6; ripple.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ripple.beginTime = pulse.convertTime(CACurrentMediaTime(), from: nil)+0.08; pulse.add(ripple, forKey: "Rise.Ripple")
    }

    // MARK: Its PIN

    private static let dotGap: CGFloat = 23, fewest = 6, most = 8
    private func pinWidth(_ places: Int) -> CGFloat { 26+CGFloat(places)*Self.dotGap }
    private func drawPIN(_ prop: PasskeyProp) {
        let pill = paper(box(0, 0, pinWidth(Self.fewest), 34), radius: 17); prop.add(pill)
        pin = pill; places = Self.fewest
        dots = (0..<Self.most).map { index in let dot = disc(dotX(index, Self.fewest), 0, 10, dotColor(false)); prop.add(dot); dot.opacity = index < Self.fewest ? 1 : 0; return dot }
    }
    private func dotColor(_ on: Bool) -> NSColor { on ? accent : accent.withAlphaComponent(dark ? 0.32 : 0.24) }
    private func dotX(_ index: Int, _ places: Int) -> CGFloat { (CGFloat(index)-CGFloat(places-1)/2)*Self.dotGap }
    /// A dot for each character, the pill growing for a long one.
    private func fillPIN(animated: Bool) {
        guard let pin else { return }
        let places = min(Self.most, max(Self.fewest, typed)), animated = animated && moves
        still {
            for (index, dot) in dots.enumerated() {
                let color = dotColor(index < typed).cgColor, x = dotX(index, places), shown: Float = index < places ? 1 : 0
                if dot.backgroundColor != color {
                    if animated {
                        let on = index < typed, tint = CABasicAnimation(keyPath: "backgroundColor"); tint.fromValue = (dot.presentation() ?? dot).backgroundColor; tint.duration = 0.12; tint.fillMode = .backwards; dot.add(tint, forKey: "Rise.Tint")
                        dot.add(PasskeyMotion.spring("transform.scale", from: on ? 0.3 : 1.35, to: 1, PasskeyMotion.pop, on: dot), forKey: "Rise.Pop")
                    }
                    dot.backgroundColor = color
                }
                if animated, dot.position.x != x { dot.add(PasskeyMotion.spring("position.x", from: (dot.presentation() ?? dot).position.x, to: x, PasskeyMotion.props, on: dot), forKey: "Rise.Spread") }
                dot.position.x = x; dot.opacity = shown
            }
            if places != self.places {
                let frame = box(0, 0, pinWidth(places), 34)
                if animated { pin.add(PasskeyMotion.spring("bounds", from: (pin.presentation() ?? pin).bounds, to: NSRect(origin: .zero, size: frame.size), PasskeyMotion.props, on: pin), forKey: "Rise.Spread") }
                pin.frame = frame; self.places = places
            }
        }
    }
    /// A PIN that won't do.
    func refuse() {
        guard moves, let prop = props.first(where: { $0.name == "pin" }) else { return }
        prop.body.add(PasskeyMotion.shake, forKey: "Rise.Refuse")
    }

    // MARK: The ways to sign in

    /// Everything that signs you in, over and over, as on wrapping paper: the ways' picture. It
    /// stays, fainter and a little further on each time, under what each of them leads to: a key to
    /// touch, this Mac, or a phone all the way.
    private func pattern(_ step: PasskeyStep) -> [Thing] {
        guard [.choose, .touchKey, .scanCode, .connectPhone, .usePhone, .confirm, .saveHere].contains(step.kind) else { return [] }
        // Its rows either side of the dots to a phone.
        let first = step.kind == .choose, middle: CGFloat = step.kind == .connectPhone ? 73 : 64
        return [Thing(name: "pattern", pose: .init(144-46*CGFloat(step.place), middle, turn: -14, alpha: first ? 1 : 0.42), z: -2) { [self] prop in
            let icons = [TablerIcon.phone, TablerIcon.fingerprint, TablerIcon.lockPassword, TablerIcon.key, TablerIcon.laptop, TablerIcon.shield, TablerIcon.user], tilt = 14 * CGFloat.pi/180
            for row in -4...6 { for column in -5...14 {
                let x = CGFloat(column)*46+(row%2 == 0 ? 0 : 23), y = CGFloat(row)*40, across = x*cos(tilt)+y*sin(tilt), down = y*cos(tilt)-x*sin(tilt)
                // As far as is ever seen: to its right, what comes in as it goes.
                guard abs(down) < 160, across > -170, across < 520 else { continue }
                prop.add(icon(icons[((column+2*row)%icons.count+icons.count)%icons.count], 24, x, y, accent.withAlphaComponent(dark ? 0.6 : 0.42)))
            } }
        }]
    }

    // MARK: The rest

    private func drawPhone(_ prop: PasskeyProp, wide: CGFloat, tall: CGFloat, icon name: String?) {
        let phone = solid(box(0, 0, wide, tall), radius: 12, from: casing.0, to: casing.1); prop.shade(phone, lifted); prop.addLit(phone)
        let screen = solid(phone.frame.insetBy(dx: 4, dy: 4), radius: 8); prop.addLit(screen)
        prop.add(block(box(0, -tall/2+11, 14, 4), .black.withAlphaComponent(0.4), radius: 2))
        if let name { prop.add(icon(name, wide*0.5, 0, 3, onHue)) }
    }
    private func laptop(_ pose: PasskeyProp.Pose) -> Thing { Thing(name: "laptop", pose: pose) { [self] in drawMac($0, showing: TablerIcon.fingerprint) } }
    /// This Mac, with something on its screen.
    private func drawMac(_ prop: PasskeyProp, showing name: String?) {
        let lid = solid(box(0, -5, 146, 88), radius: 12, from: casing.0, to: casing.1); prop.shade(lid, lifted); prop.add(lid)
        prop.add(solid(box(0, -5, 136, 78), radius: 8)); if let name { prop.add(icon(name, 42, 0, -5, onHue)) }
        prop.add(solid(box(0, 43, 184, 9), radius: 4, from: metal.0, to: metal.1)); prop.add(block(box(0, 40, 28, 3), .black.withAlphaComponent(0.18), radius: 0))
    }
    /// The side of a Mac a key's been pulled out of.
    private func drawPort(_ prop: PasskeyProp) {
        let side = solid(box(0, 0, 80, 72), radius: 12, from: metal.0, to: metal.1); prop.shade(side, lifted); prop.add(side)
        prop.add(block(box(37, 0, 4, 26), .black.withAlphaComponent(dark ? 0.55 : 0.4), radius: 2))
    }
    /// The accounts it could be, one in front.
    private func people() -> [Thing] {
        [(40, 44, 0.5), (248, 44, 0.5), (88, 58, 0.8), (200, 58, 0.8), (144, 82, 1)].enumerated().map { index, place in
            let (x, side, alpha) = (CGFloat(place.0), CGFloat(place.1), CGFloat(place.2)), front = place.2 == 1
            return Thing(name: "person.\(index)", pose: .init(x, 64), z: front ? 1 : 0, travel: 0.8+0.1*CGFloat(index)) { [self] prop in
                if front { let rim = disc(0, 0, side+8, dark ? NSColor(hex: 0x4A4A4C) : .white); rim.cast(lifted); prop.add(rim) }
                let face: CALayer = front ? ball(0, 0, side) : disc(0, 0, side, dark ? .white.withAlphaComponent(0.2*alpha) : .white.withAlphaComponent(alpha))
                let person = CALayer(); person.frame = face.bounds; person.cornerRadius = side/2; person.masksToBounds = true
                let ink = front ? onHue.withAlphaComponent(0.95) : accent.withAlphaComponent(0.55*alpha)
                person.addSublayer(block(box(side/2, side*0.36, side*0.32, side*0.32), ink, radius: side*0.16)); person.addSublayer(block(box(side/2, side*0.93, side*0.66, side*0.66), ink, radius: side*0.33))
                face.addSublayer(person); prop.add(face)
            }
        }
    }
    /// Something in a disc of the card's colour.
    private func hero(_ name: String) -> Thing {
        Thing(name: "hero.\(name)", pose: .init(144, 64), z: 1, entrance: name == TablerIcon.check ? .place : .aside) { [self] prop in
            let face = ball(0, 0, 72); prop.add(face); prop.shade(face, lifted); prop.add(icon(name, 36, 0, 0, onHue))
        }
    }
    /// Round a finger, filling as the key learns it.
    private func drawRing(_ prop: PasskeyProp, _ progress: Double) {
        let round = CGMutablePath(); round.addArc(center: .zero, radius: 48, startAngle: -.pi/2, endAngle: 1.5 * .pi, clockwise: false)
        prop.add(stroke(round, accent.withAlphaComponent(dark ? 0.25 : 0.2), width: 6))
        let full = stroke(round, accent, width: 6); full.strokeEnd = progress; prop.add(full); ring = full
    }
    /// The code a phone scans: dark on white in both themes, as cameras want it.
    private func drawCode(_ prop: PasskeyProp, _ text: String) {
        let side: CGFloat = 176, tile = block(box(0, 0, side, side), .white, radius: 12); tile.cornerCurve = .continuous; tile.cast(lifted); prop.add(tile)
        guard let path = Self.codePath(text, side: side-24) else { return }
        let ink = CAShapeLayer(); ink.frame = tile.bounds.insetBy(dx: 12, dy: 12); ink.path = path; ink.fillRule = .evenOdd; ink.contentsScale = 2; ink.fillColor = NSColor(hex: 0x1D1E22).cgColor
        tile.addSublayer(ink)
    }
    /// `text` as a QR code `side` wide, of dots, with its three corners rounded.
    static func codePath(_ text: String, side: CGFloat) -> CGPath? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(text.utf8); filter.correctionLevel = "M"
        guard let image = filter.outputImage, let drawn = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(image, from: image.extent) else { return nil }
        let across = drawn.width; var pixels = [UInt8](repeating: 255, count: across*across)
        guard let context = CGContext(data: &pixels, width: across, height: across, bitsPerComponent: 8, bytesPerRow: across, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
        context.interpolationQuality = .none; context.draw(drawn, in: CGRect(x: 0, y: 0, width: across, height: across))
        func dark(_ x: Int, _ y: Int) -> Bool { pixels[y*across+x] < 128 }
        // The generator leaves a light edge round it.
        guard let first = (0..<across).first(where: { index in (0..<across).contains { dark(index, $0) } }) else { return nil }
        let count = across-2*first, step = side/CGFloat(count), path = CGMutablePath()
        let corners = [(0, 0), (count-7, 0), (0, count-7)]
        for y in 0..<count { for x in 0..<count where dark(first+x, first+y) {
            if corners.contains(where: { x >= $0.0 && x < $0.0+7 && y >= $0.1 && y < $0.1+7 }) { continue }
            path.addEllipse(in: CGRect(x: CGFloat(x)*step, y: CGFloat(y)*step, width: step, height: step).insetBy(dx: step*0.04, dy: step*0.04))
        } }
        for (x, y) in corners {
            let whole = CGRect(x: CGFloat(x)*step, y: CGFloat(y)*step, width: 7*step, height: 7*step)
            for (inset, radius) in [(CGFloat(0), CGFloat(2.1)), (1, 1.3), (2, 0.9)] { path.addRoundedRect(in: whole.insetBy(dx: inset*step, dy: inset*step), cornerWidth: radius*step, cornerHeight: radius*step) }
        }
        return path
    }
    /// A phone this Mac is reaching for.
    private func reach(failed: Bool = false) -> [Thing] {
        let things = [
            Thing(name: "reach.mac", pose: .init(93, 66, size: 0.59), travel: 0.9) { [self] in drawMac($0, showing: nil) },
            Thing(name: "reach.phone", pose: .init(228, 64), travel: 1.1) { [self] in drawPhone($0, wide: 40, tall: 72, icon: nil) },
            // Halfway between their screens, one after another from the Mac to the phone, on a tile too.
            Thing(name: "reach.dots", pose: .init(172, 64)) { [self] prop in
                for index in 0..<3 {
                    let dot = disc(CGFloat(index-1)*15, 0, 7, accent.withAlphaComponent(failed ? 0.3 : 1)); prop.add(dot)
                    guard !failed else { continue }
                    pulse(dot, "opacity", [0.5, 0.9, 0.5, 0.5], [0, 0.25, 0.6, 1], 1.8, after: Double(index)*0.24); pulse(dot, "transform.scale", [1, 1.12, 1, 1], [0, 0.25, 0.6, 1], 1.8, after: Double(index)*0.24)
                }
            },
        ]
        return failed ? things+[badge(TablerIcon.cross, .init(172, 64), .bad)] : things
    }
    /// Over and over, each `after` the one before it; on a tile too.
    private func pulse(_ layer: CALayer, _ path: String, _ values: [Double], _ times: [Double], _ seconds: Double, after: Double) {
        guard !PasskeyMotion.isReduced else { return }
        let pulse = CAKeyframeAnimation(keyPath: path); pulse.values = values; pulse.keyTimes = times.map { NSNumber(value: $0) }; pulse.timingFunctions = values.dropFirst().map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        pulse.duration = seconds; pulse.repeatCount = .infinity; pulse.timeOffset = seconds-after; pulse.isRemovedOnCompletion = false; layer.add(pulse, forKey: "Rise.Pulse.\(path)")
    }
    /// How far Bluetooth reaches: a gentle pulse goes out through it.
    private func drawWaves(_ prop: PasskeyProp) {
        for index in 0..<3 { for angle in [CGFloat(0), .pi] {
            let arc = CGMutablePath(), spread = CGFloat.pi*0.15
            arc.addArc(center: .zero, radius: 52+CGFloat(index)*18, startAngle: angle-spread, endAngle: angle+spread, clockwise: false)
            // About the middle, which is where it's drawn from.
            let wave = stroke(arc, accent.withAlphaComponent(0.72-0.2*CGFloat(index)), width: 4.5); wave.frame = .zero; prop.add(wave)
            pulse(wave, "opacity", [0.62, 1, 0.62, 0.62], [0, 0.25, 0.65, 1], 2.4, after: Double(index)*0.26); pulse(wave, "transform.scale", [1, 1.035, 1, 1], [0, 0.25, 0.65, 1], 2.4, after: Double(index)*0.26)
        } }
    }
    private enum Mark { case good, bad }
    /// What's happened to it, in a small disc on its corner.
    private func badge(_ name: String, _ pose: PasskeyProp.Pose, _ mark: Mark) -> Thing {
        Thing(name: "badge.\(name)", pose: pose, z: 5, entrance: .place) { [self] prop in
            let rim = disc(0, 0, 34, .white), red = PasskeyCard.red(theme); rim.cast(Lift.raised.shadow(dark: false)); prop.add(rim)
            prop.add(mark == .bad ? ball(0, 0, 28, from: red.blended(withFraction: 0.2, of: .white), to: red.blended(withFraction: 0.15, of: .black)) : ball(0, 0, 28))
            prop.add(icon(name, 17, 0, 0, mark == .bad ? .white : onHue))
        }
    }
}
