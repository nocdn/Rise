import AppKit

/// A made-up site's request for a passkey, to see each step's card on `rise://debug`: nothing is
/// signed in to or saved. Where a key would be touched or a phone would answer, it goes on by itself.
@MainActor final class PasskeyDemo {
    static let site = "login.example.com"
    private static let mac = PasskeyStep.Option(name: "sam@example.com", detail: "On this Mac", kind: .passkey, onThisMac: true)
    /// Every step there is, as a site might bring it up.
    static let steps: [(name: String, step: PasskeyStep)] = {
        func step(_ kind: PasskeyStep.Kind, _ change: (inout PasskeyStep) -> Void = { _ in }) -> PasskeyStep {
            var step = PasskeyStep(kind: kind, site: site); step.canAccept = true; change(&step); return step
        }
        return [
            ("Ways to Sign In", step(.choose) { $0.options = [mac, .init(name: "Security key", kind: .securityKey), .init(name: "Phone or tablet", kind: .phone)] }),
            ("Security Key", step(.touchKey) { $0.hasOtherWays = true }),
            ("PIN", step(.enterPIN) { $0.hasOtherWays = true }),
            ("Touch Again", step(.touchAgain)),
            ("Accounts", step(.chooseAccount) { $0.options = [.init(name: "sam@example.com", detail: "Sam", kind: .passkey), .init(name: "admin@example.com", detail: "Admin", kind: .passkey)] }),
            ("Save on a Key", step(.touchKey) { $0.saves = true; $0.hasOtherWays = true; $0.record = .yes; $0.identifiesKey = true }),
            ("New PIN", step(.setPIN) { $0.saves = true }),
            ("Phone", step(.scanCode) { $0.code = "FIDO:/"+String(repeating: "0123456789", count: 16); $0.hasOtherWays = true; $0.takesSecurityKey = true }),
            ("Connecting to a Phone", step(.connectPhone)),
            ("On the Phone", step(.usePhone)),
            ("Bluetooth", step(.turnOnBluetooth) { $0.hasOtherWays = true }),
            ("Save on This Mac", step(.saveHere) { $0.saves = true; $0.account = "sam@example.com"; $0.hasOtherWays = true }),
            ("One Passkey", step(.confirm) { $0.options = [mac]; $0.hasOtherWays = true }),
            ("Fingerprint", step(.addFingerprint) { $0.progress = 0.4 }),
            ("Wrong Finger", step(.retryFingerprint) { $0.error = "You have 2 attempts remaining."; $0.hasOtherWays = true }),
            ("Wrong Key", step(.problem(.wrongKey))),
            ("Locked Key", step(.problem(.keyLocked))),
            ("Timed Out", step(.problem(.timedOut)) { $0.canAccept = false }),
        ]
    }()
    private static func step(_ name: String) -> PasskeyStep { steps.first { $0.name == name }!.step }
    private let show: (PasskeyStep) -> Void, end: () -> Void
    private var number = 0, wrongPINs = 0
    init(show: @escaping (PasskeyStep) -> Void, end: @escaping () -> Void) { self.show = show; self.end = end }
    /// Which `step` it's at, so that one that goes on by itself doesn't once it's been left.
    private func after(_ seconds: Double, _ next: @escaping () -> Void) {
        let turn = number
        DispatchQueue.main.asyncAfter(deadline: .now()+seconds) { [weak self] in if self?.number == turn { next() } }
    }
    private func finish() { number += 1; end() }
    func begin(_ step: PasskeyStep) {
        number += 1
        var step = step; step.number = number
        let turn = number, go: (@escaping () -> Void) -> () -> Void = { [weak self] next in { if self?.number == turn { next() } } }
        step.cancel = { [weak self] in self?.finish() }
        step.showOtherWays = go { [weak self] in self?.begin(Self.step("Ways to Sign In")) }
        step.accept = go { [weak self] in self?.finish() }
        step.choose = { [weak self] index in
            guard self?.number == turn else { return }
            guard step.kind == .choose else { self?.finish(); return }
            self?.begin(Self.step(["One Passkey", "Security Key", "Phone"][min(index, 2)]))
        }
        step.acceptPIN = { [weak self] pin in
            guard let self, self.number == turn else { return }
            // As a key would: 0000 is wrong, and anything else is right.
            guard pin == "0000" else { begin(Self.step("Touch Again")); return }
            wrongPINs += 1
            let left = max(1, 8-wrongPINs)
            var again = step; again.error = left > 3 ? "Incorrect PIN" : "Incorrect PIN. You have \(left) attempts remaining."
            begin(again)
        }
        show(step)
        switch step.kind {
        case .touchKey: after(3.5) { [weak self] in self?.begin(Self.step(step.saves ? "New PIN" : "PIN")) }
        case .touchAgain: after(3.5) { [weak self] in self?.finish() }
        case .scanCode: after(5) { [weak self] in self?.begin(Self.step("Connecting to a Phone")) }
        case .connectPhone: after(2.5) { [weak self] in self?.begin(Self.step("On the Phone")) }
        case .addFingerprint where step.progress < 1:
            after(1.4) { [weak self] in
                var more = step; more.progress = min(1, step.progress+0.2); self?.begin(more)
            }
        default: break
        }
    }
}

/// One step on `rise://debug`: its card's picture, and showing the card.
@MainActor final class PasskeyTile: Surface {
    let step: PasskeyStep
    private let picture = PasskeyPicture(still: true), name: NSTextField
    private(set) var showButton: OnboardingButton!
    init(_ name: String, _ step: PasskeyStep, show: @escaping (PasskeyStep) -> Void) {
        self.step = step; self.name = label(name, size: 13, weight: .medium)
        super.init(radius: FindBar.radius)
        showButton = OnboardingButton("Show", style: .outlined, small: true) { show(step) }
        showButton.setAccessibilityLabel("Show: \(name)")
        layer?.cornerCurve = .continuous; layer?.borderWidth = 0.5
        picture.layer?.cornerRadius = PageBarCard.innerCorner
        ([picture, self.name, showButton] as [NSView]).forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    func applyTheme(_ theme: RiseTheme) {
        fill = theme.isDark ? theme.popup : .white; layer?.borderColor = OnboardingColors(theme).edge.cgColor
        name.textColor = PageBarCard.ink(theme); showButton.applyTheme(theme); picture.show(step, theme: theme)
    }
    override func layout() {
        super.layout()
        let inset = PageBarCard.inset, top = inset+CardPicture.size.height, height = ceil(name.intrinsicContentSize.height)
        picture.frame = NSRect(x: inset, y: inset, width: bounds.width-2*inset, height: CardPicture.size.height)
        showButton.frame = NSRect(x: bounds.width-12-showButton.fittingWidth, y: top+12, width: showButton.fittingWidth, height: OnboardingButton.smallHeight)
        name.frame = NSRect(x: 12, y: (showButton.frame.midY-height/2).rounded(), width: max(0, showButton.frame.minX-18), height: height)
    }
}
