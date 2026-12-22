import UIKit

/// A tap on a card while the deck is still moving. A scroll view keeps the touch that stops it, so
/// the card under the finger never hears of it, and one still springing into place is touched where
/// it's going rather than where it's seen. Either way the tab took a second or third tap to open.
/// This goes by the card as it's drawn when the finger lands, and leaves the rest to the card itself.
@MainActor final class TabDeckTap: UIGestureRecognizer {
    /// How far a finger can stray, and how long it can rest, and still have tapped. A deck stopped
    /// and held is being looked at instead.
    static let slop: CGFloat = 10
    static let limit: TimeInterval = 0.4
    /// Let go faster than this, having gone further than a finger wobbles as it taps, it was
    /// flicking the deck on.
    static let flick: CGFloat = 200, wobble: CGFloat = 6
    /// Resting this long, the card shows it's pressed; a swipe has moved on by then.
    private static let pressDelay: TimeInterval = 0.07

    /// The card to open for a touch the deck's cards won't handle themselves.
    var card: (UITouch) -> TabCell? = { _ in nil }
    var pressed: (TabCell, Bool) -> Void = { _, _ in }
    private(set) weak var cell: TabCell?
    private weak var finger: UITouch?
    private var start = CGPoint.zero, began: TimeInterval = 0
    /// Where the finger's been in the last moment, for how fast it's going as it lifts: often it's
    /// reported still at the very end.
    private var trail: [(at: TimeInterval, point: CGPoint)] = []
    private static let trailLength: TimeInterval = 0.06
    private var speed: CGFloat {
        guard let first = trail.first, let last = trail.last else { return 0 }
        // A quick one can be reported all at once: that's fast, not still.
        return hypot(last.point.x-first.point.x, last.point.y-first.point.y)/max(1.0/240, last.at-first.at)
    }
    private var press: DispatchWorkItem?
    private var showsPress = false

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard finger == nil, let touch = touches.first, event.allTouches?.count == 1, let found = card(touch) else { state = .failed; return }
        finger = touch; cell = found
        start = touch.location(in: nil); began = touch.timestamp; trail = [(began, start)]
        let press = DispatchWorkItem { [weak self] in
            guard let self, let cell, state == .possible else { return }
            showsPress = true; pressed(cell, true)
        }
        self.press = press
        DispatchQueue.main.asyncAfter(deadline: .now()+Self.pressDelay, execute: press)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        follow(finger)
        if strayed(finger) { state = .failed }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        follow(finger)
        release()
        let isFlick = distance(finger) > Self.wobble && speed > Self.flick
        state = strayed(finger) || finger.timestamp-began > Self.limit || isFlick ? .failed : .recognized
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    private func distance(_ touch: UITouch) -> CGFloat {
        let point = touch.location(in: nil)
        return hypot(point.x-start.x, point.y-start.y)
    }
    private func strayed(_ touch: UITouch) -> Bool { distance(touch) > Self.slop }
    private func follow(_ touch: UITouch) {
        trail.append((touch.timestamp, touch.location(in: nil)))
        trail.removeAll { touch.timestamp-$0.at > Self.trailLength }
    }
    private func release() {
        press?.cancel(); press = nil
        if showsPress, let cell { pressed(cell, false) }
        showsPress = false
    }
    override func reset() {
        super.reset()
        release()
        finger = nil; cell = nil; trail = []
    }
    // The deck's own drag begins the moment a finger stops it, and goes on alongside.
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
}
