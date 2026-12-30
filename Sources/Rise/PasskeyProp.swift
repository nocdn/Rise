import AppKit

/// How the passkey card's steps give way to each other. The words are a page being turned: a step's
/// leave to the left as the next's come from the right, and the other way going back. The picture
/// isn't: what both steps have in it stays, and turns and moves to its new place.
@MainActor enum PasskeyMotion {
    typealias Spring = (duration: Double, bounce: Double)
    static let words: Spring = (0.23, 0), key: Spring = (0.35, 0.12), props: Spring = (0.26, 0.03), finger: Spring = (0.33, 0.1), pop: Spring = (0.34, 0.34)
    /// How far aside the picture's things go, and how long a press of the key takes, over and over.
    static let aside: CGFloat = 250, press: CFTimeInterval = 2.3
    /// Something that won't do shakes its head.
    static var shake: CAKeyframeAnimation {
        let shake = CAKeyframeAnimation(keyPath: "transform.translation.x"); shake.values = [0, -7, 6, -4, 2, 0]; shake.duration = 0.34; return shake
    }
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static func spring(_ path: String, from: Any?, to: Any?, _ spring: Spring, delay: CFTimeInterval = 0, on layer: CALayer) -> CASpringAnimation {
        let move = CASpringAnimation(perceptualDuration: spring.duration, bounce: spring.bounce)
        move.keyPath = path; move.fromValue = from; move.toValue = to; move.duration = move.settlingDuration
        // Drawn before it's begun, a layer would show for a frame where it's going to.
        move.fillMode = .backwards
        if delay > 0 { move.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)+delay }
        return move
    }
}

/// One thing in the passkey card's picture, drawn about its own middle. It comes, goes and moves by
/// itself, and the light on it stays overhead as it turns.
@MainActor final class PasskeyProp {
    struct Pose: Equatable {
        var at: CGPoint, turn: CGFloat = 0, size: CGFloat = 1, alpha: Float = 1
        init(_ x: CGFloat, _ y: CGFloat, turn: CGFloat = 0, size: CGFloat = 1, alpha: Float = 1) { at = CGPoint(x: x, y: y); self.turn = turn; self.size = size; self.alpha = alpha }
        var radians: CGFloat { turn * .pi/180 }
    }
    /// Where it comes from and goes to: along with the words, up from below, or from nothing where it is.
    enum Entrance { case aside, below, place }
    let name: String, entrance: Entrance, travel: CGFloat
    /// Its place and its turn; and, in that, its size.
    let layer = CALayer(), body = CALayer()
    private(set) var pose: Pose
    private var lit: [CAGradientLayer] = [], shaded: [(layer: CALayer, drop: CGFloat)] = []
    init(_ name: String, _ pose: Pose, z: CGFloat, entrance: Entrance, travel: CGFloat) {
        self.name = name; self.pose = pose; self.entrance = entrance; self.travel = travel
        layer.addSublayer(body); layer.zPosition = z
        set(pose)
    }
    func add(_ part: CALayer) { body.addSublayer(part) }
    /// Lit from overhead, whichever way it's turned.
    func addLit(_ part: CAGradientLayer) { lit.append(part); add(part); set(pose) }
    /// Lit the same, though it's on another part.
    func lightToo(_ part: CAGradientLayer) { lit.append(part); set(pose) }
    /// Its shadow falls straight down, whichever way it's turned.
    func shade(_ part: CALayer, _ shadow: CastShadow) { part.cast(shadow); shaded.append((part, shadow.y)); set(pose) }
    private func light(_ turn: CGFloat) -> (from: CGPoint, to: CGPoint) {
        let up = CGPoint(x: -sin(turn)/2, y: -cos(turn)/2)
        return (CGPoint(x: 0.5+up.x, y: 0.5+up.y), CGPoint(x: 0.5-up.x, y: 0.5-up.y))
    }
    private func set(_ pose: Pose) {
        self.pose = pose
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        layer.position = pose.at; layer.opacity = pose.alpha; layer.transform = CATransform3DMakeRotation(pose.radians, 0, 0, 1); body.transform = CATransform3DMakeScale(pose.size, pose.size, 1)
        let light = light(pose.radians)
        for part in lit { part.startPoint = light.from; part.endPoint = light.to }
        for (part, drop) in shaded { part.shadowOffset = CGSize(width: drop*sin(pose.radians), height: drop*cos(pose.radians)) }
    }
    /// From wherever it's got to.
    func move(to pose: Pose, _ spring: PasskeyMotion.Spring, delay: CFTimeInterval = 0) {
        guard pose != self.pose else { return }
        func run(_ layer: CALayer, _ path: String, _ to: Any) {
            layer.add(PasskeyMotion.spring(path, from: (layer.presentation() ?? layer).value(forKeyPath: path), to: to, spring, delay: delay, on: layer), forKey: "Rise.Move.\(path)")
        }
        run(layer, "position", pose.at); run(layer, "opacity", pose.alpha); run(layer, "transform.rotation.z", pose.radians); run(body, "transform.scale", pose.size)
        let light = light(pose.radians)
        for part in lit { run(part, "startPoint", light.from); run(part, "endPoint", light.to) }
        for (part, drop) in shaded { run(part, "shadowOffset", CGSize(width: drop*sin(pose.radians), height: drop*cos(pose.radians))) }
        set(pose)
    }
    /// `side` is 1 as steps go on, and -1 going back.
    func enter(_ side: CGFloat, _ spring: PasskeyMotion.Spring, delay: CFTimeInterval = 0) {
        func appear(_ duration: Double) {
            let appear = CABasicAnimation(keyPath: "opacity"); appear.fromValue = 0; appear.duration = duration
            appear.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)+delay; appear.fillMode = .backwards; layer.add(appear, forKey: "Rise.Appear")
        }
        switch entrance {
        case .aside:
            layer.add(PasskeyMotion.spring("position.x", from: pose.at.x+side*travel*PasskeyMotion.aside, to: pose.at.x, spring, delay: delay, on: layer), forKey: "Rise.Enter"); appear(0.11)
        case .below: layer.add(PasskeyMotion.spring("position.y", from: pose.at.y+100, to: pose.at.y, spring, delay: delay, on: layer), forKey: "Rise.Enter")
        case .place: body.add(PasskeyMotion.spring("transform.scale", from: pose.size*0.4, to: pose.size, spring, delay: delay, on: body), forKey: "Rise.Enter"); appear(0.12)
        }
    }
    func leave(_ side: CGFloat, _ spring: PasskeyMotion.Spring, pressing: CGFloat = 0) {
        CATransaction.begin(); CATransaction.setDisableActions(true); CATransaction.setCompletionBlock { [layer] in MainActor.assumeIsolated { layer.removeFromSuperlayer() } }
        let now = layer.presentation() ?? layer
        if entrance == .below {
            // Its last press, if it was felt, and away.
            let y = now.position.y, inner = (body.presentation() ?? body).value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0
            body.removeAnimation(forKey: "Rise.Press.transform.translation.y")
            let go = CAKeyframeAnimation(keyPath: "position.y"), pressed = pressing != 0
            go.values = pressed ? [y+inner, y+pressing, y+pressing, y+110] : [y+inner, y+110]; go.keyTimes = pressed ? [0, 0.2, 0.32, 1] : [0, 1]; go.duration = pressed ? 0.24 : 0.13; go.fillMode = .backwards
            go.timingFunctions = (pressed ? [.easeOut, .linear, .easeIn] : [.easeIn]).map(CAMediaTimingFunction.init(name:))
            layer.position.y = y+110; layer.add(go, forKey: "Rise.Leave")
        } else {
            let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = now.opacity; fade.toValue = 0; fade.duration = entrance == .place ? 0.1 : 0.13; fade.fillMode = .backwards
            layer.opacity = 0; layer.add(fade, forKey: "Rise.Fade")
            if entrance == .aside {
                let x = now.position.x-side*travel*PasskeyMotion.aside
                let go = PasskeyMotion.spring("position.x", from: now.position.x, to: x, spring, on: layer)
                layer.position.x = x; layer.removeAnimation(forKey: "Rise.Enter"); layer.add(go, forKey: "Rise.Leave")
            }
        }
        CATransaction.commit()
    }
}
