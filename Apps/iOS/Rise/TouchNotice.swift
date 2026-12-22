import UIKit

/// Tells of a touch as it lands on a view or anything in it, and leaves the touch to them.
final class TouchNotice: UIGestureRecognizer {
    private let onTouch: () -> Void
    init(_ onTouch: @escaping () -> Void) {
        self.onTouch = onTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch()
        state = .failed
    }
}
