import UIKit

/// The keyboard's height as New Page's panel is sized by it: how tall it usually is, held while one
/// comes up. A keyboard can arrive in steps. Another maker's first reports the sliver iOS draws
/// while its extension loads, and its own height when that's done; Apple's can report 325 points,
/// and 301 a third of a second later. Followed all the way, the panel opened, dropped onto the
/// sliver and rose again. Once the keyboard has kept one height for a moment, the panel follows it
/// directly, as when the person switches to another.
@MainActor struct SearchKeyboard {
    /// Anything lower isn't a whole keyboard, but one on its way up or down, or the bar a hardware
    /// one leaves at the bottom. An iPhone's, on its side and without suggestions, is about 180.
    static let leastHeight: CGFloat = 160
    /// How long a keyboard keeps to one height before it's taken to be all the way up.
    static let patience: TimeInterval = 1
    private static let key = "searchKeyboardHeights"
    /// Where the heights are kept; checks, which make up keyboards, use somewhere of their own.
    static var preferences = UserDefaults.standard

    /// What the panel is sized by, or 0 until a keyboard has been seen in a window this wide.
    private(set) var height: CGFloat = 0
    private(set) var isHolding = false
    private(set) var width: CGFloat = 0

    /// The height a keyboard last settled at, each way round the phone is held.
    static func usualHeight(forWidth width: CGFloat) -> CGFloat {
        CGFloat((preferences.dictionary(forKey: key)?[name(width)] as? Double) ?? 0)
    }
    private static func name(_ width: CGFloat) -> String { String(Int(width.rounded())) }

    /// The panel opens, or its window turns: it's as tall as it will be with the usual keyboard.
    mutating func begin(width: CGFloat) {
        self.width = width
        height = Self.usualHeight(forWidth: width)
        isHolding = height > 0
    }

    /// The keyboard is moving to `keyboard` points. True if that could be a whole keyboard, to be
    /// settled at if it's still there after `patience`.
    mutating func change(to keyboard: CGFloat) -> Bool {
        guard keyboard >= Self.leastHeight else { isHolding = height > 0; return false }
        if !isHolding { height = keyboard }
        return true
    }

    /// The keyboard has stayed at `keyboard` points: that's its height, now and the next time.
    mutating func settle(at keyboard: CGFloat) {
        guard keyboard >= Self.leastHeight else { return }
        height = keyboard
        isHolding = false
        guard Self.usualHeight(forWidth: width) != keyboard else { return }
        var heights = Self.preferences.dictionary(forKey: Self.key) ?? [:]
        heights[Self.name(width)] = Double(keyboard)
        Self.preferences.set(heights, forKey: Self.key)
    }
}
