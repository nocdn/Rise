import AppKit
import RiseChromium

/// One step of a site asking for a passkey or a security key: what the card says, and what its
/// answers do. Chromium runs the request (engine patch 0067); `rise://debug` makes its own.
struct PasskeyStep {
    enum Kind: Equatable {
        case choose, confirm, touchKey, enterPIN, setPIN, changePIN, touchAgain, addFingerprint, retryFingerprint, chooseAccount
        case scanCode, connectPhone, usePhone, turnOnBluetooth, bluetoothOff, allowBluetooth, saveHere, saveOnKey, saveFromPrivate
        case problem(Problem)
    }
    enum Problem: CaseIterable { case other, timedOut, wrongKey, alreadySaved, noPasskeys, unsupported, keyFull, keyLocked, keyBlocked, keyRemoved, phone, notVerified }
    struct Option: Equatable {
        enum Kind { case other, passkey, password, thisMac, applePasswords, securityKey, phone }
        var name: String, detail: String? = nil, kind: Kind, onThisMac = false
    }
    enum Record { case no, maybe, yes }
    /// The same for one step, however often it's shown again as its details change.
    var number = 0
    var kind: Kind, site: String
    /// Saving a new passkey rather than signing in with one, for `account`.
    var saves = false, account: String?
    var options: [Option] = []
    /// What was wrong with the last try, in Chromium's words.
    var error: String?
    /// The text of the code a phone scans, and whether a security key does as well.
    var code: String?, takesSecurityKey = false
    var minimumPIN = 4, progress = 0.0
    /// Chromium is busy with the last answer.
    var waits = false
    var canAccept = false, hasOtherWays = false
    /// A key that was in already is asked for its PIN first, and `touchAgain` is its first touch.
    var isFirstTouch = false
    /// Whether the key keeps a record of the site, and whether the site sees its make and model.
    var record = Record.no, identifiesKey = false
    var accept: () -> Void = {}, acceptPIN: (String) -> Void = { _ in }, choose: (Int) -> Void = { _ in }, showOtherWays: () -> Void = {}, cancel: () -> Void = {}

    var takesPIN: Bool { [.enterPIN, .setPIN, .changePIN].contains(kind) }
    /// A new PIN is typed twice.
    var makesPIN: Bool { kind == .setPIN || kind == .changePIN }
    var isProblem: Bool { if case .problem = kind { return true } else { return false } }
    var isTouch: Bool { kind == .touchKey || kind == .touchAgain }
    /// How far on it is, to go forward or back between two.
    var place: Int {
        switch kind {
        case .choose: 0
        case .confirm, .touchKey, .scanCode, .turnOnBluetooth, .bluetoothOff, .allowBluetooth, .saveHere, .saveFromPrivate: 1
        case .enterPIN, .setPIN, .changePIN, .retryFingerprint, .connectPhone, .saveOnKey: 2
        case .touchAgain, .addFingerprint, .usePhone: 3
        case .chooseAccount: 4
        case .problem: 5
        }
    }
    var fingerprintAdded: Bool { kind == .addFingerprint && progress >= 1 }
    /// The only account the key has for the site, which is confirmed rather than chosen.
    var confirmsAccount: Bool { kind == .chooseAccount && options.count == 1 }

    // MARK: Words

    var title: String {
        switch kind {
        case .choose: return saves ? "Where should it be saved?" : "How do you want to sign in?"
        case .confirm: return saves ? "Save a passkey here?" : "Sign in with this passkey?"
        case .touchKey: return "Touch your security key"
        case .enterPIN: return "Enter your key’s PIN"
        case .setPIN: return "Give your key a PIN"
        case .changePIN: return "Your key needs a new PIN"
        case .touchAgain: return isFirstTouch ? "Touch your security key" : "Touch it once more"
        case .addFingerprint: return fingerprintAdded ? "Fingerprint added" : "Add your fingerprint"
        case .retryFingerprint: return "That didn’t match"
        case .chooseAccount: return confirmsAccount ? "Sign in with this account?" : "Which account?"
        case .scanCode: return "Scan it with your phone"
        case .connectPhone: return "Connecting to your phone"
        case .usePhone: return "Carry on with your phone"
        case .turnOnBluetooth: return "Turn on Bluetooth?"
        case .bluetoothOff: return "Bluetooth is off"
        case .allowBluetooth: return "Let Rise use Bluetooth?"
        case .saveHere: return "Save a passkey?"
        case .saveOnKey: return "Save it on your key?"
        case .saveFromPrivate: return "Keep it after this window?"
        case .problem(let problem):
            switch problem {
            case .other, .notVerified: return "That didn’t work"
            case .timedOut: return "That took too long"
            case .wrongKey: return "That’s not the right key"
            case .alreadySaved: return "You’ve already added this"
            case .noPasskeys: return "No passkey for this site"
            case .unsupported: return "That won’t work here"
            case .keyFull: return "Your key is full"
            case .keyLocked: return "Your key is locked"
            case .keyBlocked: return "Your key is blocked"
            case .keyRemoved: return "Your key was unplugged"
            case .phone: return "Couldn’t reach your phone"
            }
        }
    }
    var detail: String {
        let doing = saves ? "save a passkey for \(site)" : "sign in to \(site)"
        switch kind {
        case .choose: return saves ? "A passkey for \(site)" : site
        case .confirm, .enterPIN, .chooseAccount: return site
        case .touchKey: return "Plug it in, then touch it to \(doing)."
        case .setPIN: return "You’ll use it with this key everywhere, not just on \(site)."
        case .changePIN: return "It won’t work on \(site) until it has one."
        case .touchAgain: return "That’s the last step to \(doing)."
        case .addFingerprint: return fingerprintAdded ? "You can use it with this key from now on." : "Touch the key and lift your finger, over and over, until the ring is full."
        case .retryFingerprint: return "Touch the key again with a finger you’ve added to it."
        case .scanCode: return "Point its camera here\(takesSecurityKey ? ", or touch your security key," : "") to \(doing)."
        case .connectPhone: return "Keep it near this Mac, with Bluetooth on."
        case .usePhone: return "Follow the steps there to \(doing)."
        case .turnOnBluetooth: return "Rise finds your phone with it."
        case .bluetoothOff: return "Turn it on in Control Center, then try again."
        case .allowBluetooth: return "Rise finds your phone with it. Turn Rise on in System Settings."
        case .saveHere: return (account.map { "For \($0) on \(site)." } ?? "For \(site).")+" It stays on this Mac."
        case .saveOnKey: return "Your key will keep a record of \(site)."
        case .saveFromPrivate: return "This window is private, but a passkey for \(site) stays once it’s closed."
        case .problem(let problem):
            switch problem {
            case .other: return "Go back to \(site) and start again."
            case .timedOut: return "Go back to \(site) and start again."
            case .wrongKey: return "Use the security key you added to \(site)."
            case .alreadySaved: return "\(site) has it. Use a different key or device to add another."
            case .noPasskeys: return "This Mac hasn’t got one for \(site)."
            case .unsupported: return "\(site) wants something this key or Mac can’t do."
            case .keyFull: return "It has no room for another passkey. Use a different one."
            case .keyLocked: return "There were too many wrong PINs. Unplug it, plug it back in and try again."
            case .keyBlocked: return "There were too many wrong PINs. It has to be reset, which erases what’s on it."
            case .keyRemoved: return "Plug it back in and try again."
            case .phone: return "Check it’s nearby and online, then try again."
            case .notVerified: return "Your Mac couldn’t check that it’s you."
            }
        }
    }
    /// What the site or the key learns from this.
    var note: String? {
        guard saves, kind == .touchKey || kind == .touchAgain else { return nil }
        let lines = [record == .yes ? "Your key keeps a record of this site." : record == .maybe ? "Your key may keep a record of this site." : nil,
                     identifiesKey ? "The site sees your key’s make and model." : nil].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
    /// The way on, where there's one thing to press.
    var acceptTitle: String? {
        switch kind {
        case .confirm: return saves ? "Save" : "Sign In"
        case .enterPIN, .setPIN, .changePIN, .saveOnKey: return "Continue"
        case .chooseAccount: return confirmsAccount ? "Sign In" : nil
        case .addFingerprint: return fingerprintAdded ? "Continue" : nil
        case .turnOnBluetooth: return "Turn On"
        case .bluetoothOff: return "Try Again"
        case .allowBluetooth: return "Open Settings"
        case .saveHere: return "Save"
        case .saveFromPrivate: return "Keep It"
        case .problem: return canAccept ? "Try Again" : nil
        default: return nil
        }
    }
    var cancelTitle: String? {
        switch kind {
        case .problem: return "Close"
        case .addFingerprint: return fingerprintAdded ? nil : "Skip"
        case .saveFromPrivate: return "Don’t Keep"
        default: return "Cancel"
        }
    }
    static let otherWaysTitle = "Other Ways"
}

extension PasskeyStep {
    init(_ step: RCPasskeyStep) {
        self.init(kind: Kind(step), site: step.site)
        number = step.number; saves = step.saves; account = step.account
        options = step.options.map { Option(name: $0.name.isEmpty ? $0.detail ?? "" : $0.name, detail: $0.name.isEmpty || $0.detail == $0.name ? nil : $0.detail, kind: Option.Kind($0.kind), onThisMac: $0.onThisMac) }
        error = step.error; code = step.code; takesSecurityKey = step.takesSecurityKey
        minimumPIN = step.minimumPINLength; progress = step.progress; waits = step.waits
        canAccept = step.canAccept; hasOtherWays = step.hasOtherWays
        record = step.keepsRecord == .yes ? .yes : step.keepsRecord == .maybe ? .maybe : .no; identifiesKey = step.identifiesKey
        accept = { step.accept() }; acceptPIN = { step.accept(withPIN: $0) }; choose = { step.chooseOption(at: $0) }
        showOtherWays = { step.showOtherWays() }; cancel = { step.cancel() }
    }
}
extension PasskeyStep.Kind {
    init(_ step: RCPasskeyStep) {
        switch step.kind {
        case .choose: self = .choose
        case .confirm: self = .confirm
        case .touchKey: self = .touchKey
        case .enterPIN: self = .enterPIN
        case .setPIN: self = .setPIN
        case .changePIN: self = .changePIN
        case .touchKeyAgain: self = .touchAgain
        case .addFingerprint: self = .addFingerprint
        case .retryFingerprint: self = .retryFingerprint
        case .chooseAccount: self = .chooseAccount
        case .scanCode: self = .scanCode
        case .connectPhone: self = .connectPhone
        case .usePhone: self = .usePhone
        case .turnOnBluetooth: self = .turnOnBluetooth
        case .bluetoothIsOff: self = .bluetoothOff
        case .allowBluetooth: self = .allowBluetooth
        case .saveOnThisMac: self = .saveHere
        case .saveOnKey: self = .saveOnKey
        case .saveFromPrivate: self = .saveFromPrivate
        case .problem: self = .problem(PasskeyStep.Problem(step.problem))
        @unknown default: self = .problem(.other)
        }
    }
}
extension PasskeyStep.Problem {
    init(_ problem: RCPasskeyProblem) {
        switch problem {
        case .timedOut: self = .timedOut
        case .wrongKey: self = .wrongKey
        case .alreadySaved: self = .alreadySaved
        case .noPasskeys: self = .noPasskeys
        case .unsupported: self = .unsupported
        case .keyFull: self = .keyFull
        case .keyLocked: self = .keyLocked
        case .keyBlocked: self = .keyBlocked
        case .keyRemoved: self = .keyRemoved
        case .phone: self = .phone
        case .notVerified: self = .notVerified
        default: self = .other
        }
    }
}
extension PasskeyStep.Option.Kind {
    init(_ kind: RCPasskeyOptionKind) {
        switch kind {
        case .passkey: self = .passkey
        case .password: self = .password
        case .thisMac: self = .thisMac
        case .applePasswords: self = .applePasswords
        case .securityKey: self = .securityKey
        case .phone: self = .phone
        default: self = .other
        }
    }
    var tablerIcon: String {
        switch self {
        case .other, .passkey: return TablerIcon.fingerprint
        case .password: return TablerIcon.lockPassword
        case .thisMac: return TablerIcon.laptop
        case .applePasswords, .securityKey: return TablerIcon.key
        case .phone: return TablerIcon.phone
        }
    }
}
