import AppKit
import QuartzCore

@MainActor enum TabListMotion {
    /// How a move goes: over a time on a curve, or on a spring, which takes as long as it takes to
    /// settle. Moves at the same pace started together keep in step, however far each goes.
    struct Pace {
        enum Motion { case curve(Double, Double, Double, Double), spring(stiffness: Double, damping: Double) }
        let motion: Motion
        let duration: Double
        init(_ motion: Motion, duration: Double? = nil) {
            self.motion = motion
            if case .spring(let stiffness, let damping) = motion {
                let spring = CASpringAnimation(); spring.mass = 1; spring.stiffness = stiffness; spring.damping = damping
                self.duration = spring.settlingDuration
            } else { self.duration = duration ?? 0 }
        }
        /// Its curve, or, on a spring, a quick ease out for what can't spring, such as a fade.
        var curve: CAMediaTimingFunction {
            guard case .curve(let x1, let y1, let x2, let y2) = motion else { return CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1) }
            return CAMediaTimingFunction(controlPoints: Float(x1), Float(y1), Float(x2), Float(y2))
        }
        /// How far along it is, `t` of the way through, for motion stepped frame by frame alongside
        /// rows moving on it; a spring's goes a little past the end and back.
        func ease(_ t: Double) -> Double {
            let t = min(max(t, 0), 1)
            switch motion {
            case .curve(let x1, let y1, let x2, let y2):
                func bezier(_ s: Double, _ a: Double, _ b: Double) -> Double { 3*(1-s)*(1-s)*s*a + 3*(1-s)*s*s*b + s*s*s }
                var low = 0.0, high = 1.0, s = t
                for _ in 0..<30 { s = (low+high)/2; if bezier(s, x1, x2) < t { low = s } else { high = s } }
                return bezier(s, y1, y2)
            case .spring(let stiffness, let damping):
                let time = t*duration, w = stiffness.squareRoot(), z = damping/(2*w), wd = w*(1-z*z).squareRoot()
                return t >= 1 ? 1 : 1-exp(-z*w*time)*(cos(wd*time)+z*w/wd*sin(wd*time))
            }
        }
        /// A move of its own: a spring, or a timed curve.
        func animation(_ path: String) -> CABasicAnimation {
            guard case .spring(let stiffness, let damping) = motion else {
                let animation = CABasicAnimation(keyPath: path)
                animation.duration = duration; animation.timingFunction = curve
                return animation
            }
            let spring = CASpringAnimation(keyPath: path)
            spring.mass = 1; spring.stiffness = stiffness; spring.damping = damping; spring.duration = duration
            return spring
        }
        static let list = Pace(.curve(0.2, 0.8, 0.2, 1), duration: 0.18)
        /// A group folding or opening, and the rows below it: a quick spring, nine tenths there in
        /// 100 ms, going about 1.5% past and back.
        static let fold = Pace(.spring(stiffness: 900, damping: 2*0.8*900.0.squareRoot()))
    }
    /// What the list moves at now: its own pace, or, as a group folds or opens, that motion's.
    static var pace = Pace.list
    /// A closed tab's row fades in about half the slide, gone before the rows below settle.
    static let fadeOutDuration = 0.1
    static let movementKey = "Rise.TabMovement"
    /// Slides `view` to `frame`. It starts when the frame it's in reaches the screen, so work done
    /// before then, such as showing the next tab's page after a close, can't eat into the slide;
    /// everything moved in the same frame still starts together.
    /// `shift` moves where it starts by that much, as the list scrolling under it by that much at
    /// once would, so it stays where it was on screen and slides from there.
    static func move(_ view: NSView, to frame: NSRect, animated: Bool, shift: CGFloat = 0) {
        guard view.frame != frame || shift != 0 else { return }
        let canAnimate = animated && view.frame.size == frame.size && view.frame.minX == frame.minX
        let layer = view.layer
        var old = layer?.presentation()?.position ?? layer?.position
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if shift != 0, let layer, let start = old {
            // The same offset in the layer's own terms, whichever way up its geometry is.
            let model = layer.position
            view.frame = view.frame.offsetBy(dx: 0, dy: shift)
            old = CGPoint(x: start.x+layer.position.x-model.x, y: start.y+layer.position.y-model.y)
        }
        view.frame = frame
        CATransaction.commit()
        guard canAnimate, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer, let old, old != layer.position else {
            layer?.removeAnimation(forKey: movementKey); return
        }
        layer.add(animation("position", from: old, to: layer.position), forKey: movementKey)
    }
    /// Slides `view` to `frame` from `start`, wherever it shows now.
    static func glide(_ view: NSView, from start: NSRect, to frame: NSRect) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        view.frame = start
        let old = view.layer?.position
        view.frame = frame
        CATransaction.commit()
        guard let layer = view.layer else { return }
        guard let old, old != layer.position else { layer.removeAnimation(forKey: movementKey); return }
        layer.add(animation("position", from: old, to: layer.position), forKey: movementKey)
    }
    /// A change at the list's pace. Those added together start together and stay in step.
    static func animation(_ path: String, from: Any, to: Any) -> CABasicAnimation {
        let animation = pace.animation(path)
        animation.fromValue = from; animation.toValue = to
        return animation
    }
    /// Where a view shows on screen, mid-animation included, in its superview's terms.
    static func shownFrame(of view: NSView) -> NSRect {
        guard let layer = view.layer, layer.animationKeys()?.isEmpty == false, let shown = layer.presentation() else { return view.frame }
        let anchor = layer.anchorPoint
        let dx = (shown.position.x-anchor.x*shown.bounds.width)-(layer.position.x-anchor.x*layer.bounds.width)
        let dy = (shown.position.y-anchor.y*shown.bounds.height)-(layer.position.y-anchor.y*layer.bounds.height)
        return NSRect(x: view.frame.minX+dx, y: view.frame.minY+dy, width: shown.bounds.width, height: shown.bounds.height)
    }
    static let slideKey = "Rise.TabSlide"
    /// The shared media/Peek accessory entry and exit: a quick fade, leaving their
    /// movement to `slide` so the row's controls can exchange places smoothly.
    static func fadeAccessory(_ view: NSView, visible: Bool, animated: Bool, completion: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? (visible ? 0.18 : 0.12) : 0
            view.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { MainActor.assumeIsolated { completion() } }
    }
    /// Moves a view sideways at once and animates its picture from where it
    /// was shown, so a resize never makes it jump.
    static func slide(_ view: NSView, to frame: NSRect) {
        guard view.frame != frame, let layer = view.layer else { view.frame = frame; return }
        let offset = layer.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat ?? 0
        let shownX = view.frame.minX + offset
        CATransaction.begin(); CATransaction.setDisableActions(true)
        view.frame = frame
        CATransaction.commit()
        layer.removeAnimation(forKey: slideKey)
        guard shownX != frame.minX else { return }
        let slide = CASpringAnimation(keyPath: "transform.translation.x")
        slide.mass = 1; slide.stiffness = 420; slide.damping = 2*0.9*sqrt(420)
        slide.fromValue = shownX-frame.minX; slide.toValue = 0; slide.duration = slide.settlingDuration
        layer.add(slide, forKey: slideKey)
    }

}

@MainActor final class SidebarDrag {
    let view: NSView
    let id: UUID
    var originalOrder: [UUID]
    let grabOffset: NSPoint
    let startPoint: NSPoint
    var isDetached = false
    var overlay: TabDragOverlay?
    var returnWork: DispatchWorkItem?
    var event: NSEvent
    /// Above New Tab: the grid slot it would be pinned in, and the tile it shows as meanwhile.
    var pinSlot: Int?
    /// The group its tab was in when the drag began, which a cancelled drag puts it back in.
    var startGroup: UUID?
    var ghost: PinnedTabTile?
    var grab = NSPoint.zero
    init(view: NSView, id: UUID, order: [UUID], startPoint: NSPoint, event: NSEvent) {
        self.view = view; self.id = id; originalOrder = order; self.startPoint = startPoint; self.event = event
        grabOffset = NSPoint(x: startPoint.x-view.frame.minX, y: startPoint.y-view.frame.minY)
    }
}
