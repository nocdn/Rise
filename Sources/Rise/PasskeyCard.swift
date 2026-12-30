import AppKit

/// A site asking for a passkey or a security key, as a card under its icon in the page bar, where
/// permissions are asked: what to do as a picture, in words, and whatever the step needs, from a
/// list to a PIN. Its steps go by as a stepper's do, the words to the left and the next's in from
/// the right, or back, under one picture that goes from each into the next (`PasskeyMotion`).
@MainActor final class PasskeyCard: PageBarCard {
    static func hue(_ theme: RiseTheme) -> NSColor { NSColor(hex: theme.isDark ? 0x9CA6FF : 0x4B57C9) }
    static func red(_ theme: RiseTheme) -> NSColor { NSColor(hex: theme.isDark ? 0xFF7A7A : 0xD13438) }
    static let icon = TablerIcon.key, iconTitle = "Passkey request"
    let picture = PasskeyPicture()
    private(set) var stepView: PasskeyStepView?
    /// The last step, on its way out: a still of it, as AppKit wipes the words of what a shrinking card no longer reaches.
    private(set) weak var leaving: NSView?
    var step: PasskeyStep? { stepView?.step }
    override init() {
        super.init()
        picture.layer?.cornerRadius = PageBarCard.innerCorner; content.addSubview(picture)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func applyTheme(_ theme: RiseTheme) {
        super.applyTheme(theme); stepView?.applyTheme(theme)
        if let step { picture.show(step, theme: theme) }
    }
    func show(_ step: PasskeyStep) {
        if let stepView, stepView.step.number == step.number, stepView.step.kind == step.kind {
            stepView.update(step); if stepView.redraws { picture.show(step, theme: theme, .again) }; resize { render() }
            return
        }
        let old = stepView, new = PasskeyStepView(step); stepView = new
        let hadFocus = old.map { (window?.firstResponder as? NSView)?.isDescendant(of: $0) == true } == true
        new.onTyped = { [weak self] in self?.picture.typed = $0 }; new.onRefused = { [weak self] in self?.picture.refuse() }; new.onResized = { [weak self] in if let self { self.resize { self.render() } } }
        new.applyTheme(theme); content.addSubview(new, positioned: .below, relativeTo: picture)
        panel.setAccessibilityLabel("\(step.title) \(step.detail)")
        guard isPresented, window != nil, let old else {
            old?.removeFromSuperview(); picture.show(step, theme: theme); picture.typed = 0
            if isPresented { render() }; needsLayout = true
            if hadFocus { takeFocus() }
            return
        }
        // The same thing again, as a PIN that was wrong is asked for again, stays where it is.
        let change: PasskeyPicture.Change = old.step.kind == step.kind ? .again : step.place < old.step.place ? .back : .on
        let shown = old.layer?.presentation() ?? old.layer, across = "transform.translation.x"
        let at = shown?.value(forKeyPath: across) as? CGFloat ?? 0, seen = shown?.opacity ?? 1, still = PasskeyStill(old)
        old.removeFromSuperview(); content.addSubview(still, positioned: .below, relativeTo: new); leaving = still
        resize { render() }
        picture.show(step, theme: theme, change); picture.typed = 0
        if hadFocus { takeFocus() }
        if step.error != nil, step.takesPIN { new.refuse() }
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [.announcement: "\(step.title). \(step.detail)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        guard let going = still.layer, let coming = new.layer else { return }
        let slides = change != .again && !PasskeyMotion.isReduced, side: CGFloat = change == .back ? -1 : 1
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.duration = slides ? 0.13 : 0.2; fade.fillMode = .backwards; fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        coming.add(fade, forKey: "Rise.StepIn")
        let out = CABasicAnimation(keyPath: "opacity"); out.fromValue = seen; out.toValue = 0; out.duration = slides ? 0.12 : 0.14; out.fillMode = .backwards
        CATransaction.begin(); CATransaction.setCompletionBlock { MainActor.assumeIsolated { still.removeFromSuperview() } }
        going.opacity = 0; going.add(out, forKey: "Rise.StepOut"); CATransaction.commit()
        guard slides else { return }
        let leave = PasskeyMotion.spring(across, from: at, to: -side*panel.bounds.width, PasskeyMotion.words, on: going); leave.fillMode = .both; leave.isRemovedOnCompletion = false
        going.add(leave, forKey: "Rise.StepAcross")
        coming.add(PasskeyMotion.spring(across, from: side*panel.bounds.width, to: 0, PasskeyMotion.words, on: coming), forKey: "Rise.StepAcross")
        // What's further down the card comes from a little further off.
        for part in new.subviews where !part.isHidden {
            guard let layer = part.layer else { continue }
            layer.add(PasskeyMotion.spring(across, from: side*max(0, part.frame.minY-picture.frame.maxY)*0.3, to: 0, PasskeyMotion.words, on: layer), forKey: "Rise.StepAfter")
        }
    }
    /// Grows or shrinks to what `change` leaves it, from its top.
    private func resize(_ change: () -> Void) {
        let before = panel.layer?.presentation()?.bounds ?? panel.bounds, drawn = picture.layer?.presentation()?.bounds ?? picture.bounds
        change()
        guard isPresented, window != nil, before.height > 0, !PasskeyMotion.isReduced else { return }
        picture.resize(from: drawn, PasskeyMotion.words)
        guard abs(before.height-panel.bounds.height) > 0.5 else { return }
        for (layer, path, from, to) in [(panel.layer, "bounds", before as Any, panel.bounds as Any), (content.layer, "bounds", before, panel.bounds),
                                        (panel.layer, "shadowPath", PageOutline.path(in: before, radius: FindBar.radius, continuous: true), PageOutline.path(in: panel.bounds, radius: FindBar.radius, continuous: true))] {
            guard let layer else { continue }
            layer.add(PasskeyMotion.spring(path, from: from, to: to, PasskeyMotion.words, on: layer), forKey: "Rise.StepSize.\(path)")
        }
    }
    override func height(for width: CGFloat) -> CGFloat { stepView?.arrange(width, moves: false) ?? 0 }
    override func layoutContent(_ size: NSSize) {
        guard let stepView else { return }
        picture.frame = NSRect(x: Self.inset, y: Self.inset, width: max(0, size.width-2*Self.inset), height: PasskeyPicture.height(for: stepView.step))
        stepView.frame = NSRect(origin: .zero, size: size); stepView.arrange(size.width, moves: true)
    }
    /// The keyboard, for the PIN, or for Return and Escape.
    func takeFocus() { if let stepView { window?.makeFirstResponder(stepView.fields.first?.input ?? stepView) } }
    var hasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true || stepView?.fields.contains { $0.input.currentEditor() != nil } == true }
    func accept() { stepView?.accept() }
    func cancel() { stepView?.cancel() }
}

/// A picture of a step as it was, which isn't pressed.
@MainActor private final class PasskeyStill: FlippedView {
    init(_ view: NSView) {
        super.init(frame: view.frame)
        wantsLayer = true; layerContentsRedrawPolicy = .never; setAccessibilityElement(false)
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image); layer?.contents = image.cgImage
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// What one step says and asks for, under the card's picture.
@MainActor final class PasskeyStepView: FlippedView, NSTextFieldDelegate {
    private(set) var step: PasskeyStep
    /// How much of the PIN is typed; what's typed not doing; and the card being the wrong height for this.
    var onTyped: (Int) -> Void = { _ in }, onRefused: () -> Void = {}, onResized: () -> Void = {}
    /// The last update changed the picture too.
    private(set) var redraws = false
    private let title = NSTextField(labelWithString: ""), detail = NSTextField(wrappingLabelWithString: ""), note = NSTextField(wrappingLabelWithString: ""), problem = NSTextField(wrappingLabelWithString: "")
    private let list = NSScrollView(), listed = FlippedView()
    private(set) var rows: [PasskeyRow] = [], fields: [PasskeyField] = []
    private(set) lazy var cancelButton = PermissionButton("Cancel") { [weak self] in self?.cancel() }
    private(set) lazy var acceptButton = PermissionButton("Continue") { [weak self] in self?.accept() }
    /// Back to every way there is: in the place of the way on, or, with one, over the buttons.
    private(set) lazy var otherWaysButton = PermissionButton(PasskeyStep.otherWaysTitle) { [weak self] in self?.showOtherWays() }
    /// Answered, and waiting for the next step.
    private(set) var hasAnswered = false
    /// What's typed doesn't do, said before the key's asked.
    private var complaint: String?
    private var theme = RiseTheme.neutral
    /// A press as the step comes up was meant for the one before.
    private let shownAt = CACurrentMediaTime()
    private var isDeaf: Bool { CACurrentMediaTime()-shownAt < PageBarCard.deafFor }
    init(_ step: PasskeyStep) {
        self.step = step
        super.init(frame: .zero)
        wantsLayer = true
        title.font = .systemFont(ofSize: 15, weight: .semibold); detail.font = .systemFont(ofSize: 12); note.font = .systemFont(ofSize: 11); problem.font = .systemFont(ofSize: 12)
        for field in [title, detail, note, problem] { field.alignment = .center; field.isSelectable = false }
        title.lineBreakMode = .byTruncatingTail; title.cell?.usesSingleLineMode = true
        // The end of a long address is what says whose it is.
        if step.detail == step.site { detail.lineBreakMode = .byTruncatingHead; detail.cell?.usesSingleLineMode = true }
        let corner = PageBarCard.innerCorner
        rows = step.kind == .choose || step.kind == .confirm || step.kind == .chooseAccount ? step.options.enumerated().map { index, option in
            PasskeyRow(option, account: step.kind == .chooseAccount, corner: corner) { [weak self] in self?.choose(index) }
        } : []
        // Confirmed below rather than chosen here.
        if step.kind == .confirm || step.confirmsAccount { rows.first?.isChoice = false }
        if step.takesPIN {
            fields = (step.makesPIN ? ["New PIN", "New PIN, again"] : ["PIN"]).map { PasskeyField($0, corner: corner) }
            fields.forEach { $0.input.delegate = self }
            if fields.count == 2 { fields[0].input.nextKeyView = fields[1].input; fields[1].input.nextKeyView = fields[0].input }
        }
        list.drawsBackground = false; list.scrollerStyle = .overlay; list.autohidesScrollers = true; list.hasVerticalScroller = rows.count > Self.mostRows; list.verticalScrollElasticity = rows.count > Self.mostRows ? .allowed : .none
        list.documentView = listed; rows.forEach(listed.addSubview)
        ([title, detail, note, list]+fields+[problem, cancelButton, acceptButton, otherWaysButton] as [NSView]).forEach(addSubview)
        for button in [cancelButton, acceptButton, otherWaysButton] { button.round(corner) }
        applyWords()
    }
    required init?(coder: NSCoder) { fatalError() }
    /// The same step, its details changed.
    func update(_ step: PasskeyStep) {
        // Its last answer's taken back, as when a PIN and its copy differ.
        if step.error != self.step.error || (self.step.waits && !step.waits) { hasAnswered = false }
        redraws = step.progress != self.step.progress
        self.step = step; applyWords()
        needsLayout = true
    }
    private var waits: Bool { hasAnswered || step.waits }
    private func applyWords() {
        title.stringValue = step.title; detail.stringValue = step.detail; note.stringValue = step.note ?? ""
        problem.stringValue = complaint ?? step.error ?? ""
        title.setAccessibilityRole(.staticText)
        if let name = step.cancelTitle { cancelButton.setText(name) }
        if let name = step.acceptTitle { acceptButton.setText(hasAnswered && step.takesPIN ? "Checking…" : name) }
        // Faint until it does something. Disabled, AppKit would hide its words.
        acceptButton.alphaValue = canAccept ? 1 : 0.45; acceptButton.setAccessibilityEnabled(canAccept)
        for row in rows { row.isEnabled = !waits }
        otherWaysButton.isEnabled = !waits
    }
    private var canAccept: Bool {
        guard !waits, step.canAccept else { return false }
        return !step.takesPIN || fields.allSatisfy { !$0.input.stringValue.isEmpty }
    }

    // MARK: Looks

    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        let hue = PasskeyCard.hue(theme)
        title.textColor = PageBarCard.ink(theme); detail.textColor = PageBarCard.muted(theme); note.textColor = PageBarCard.muted(theme); problem.textColor = PasskeyCard.red(theme)
        acceptButton.style(.filled(hue), theme)
        // Under a list to choose from, only the word, so that the list stands out, till it's pointed at.
        if rows.contains(where: \.isChoice) { cancelButton.applyColors(fill: .clear, hover: PageBarCard.quiet(theme, 0.45), ink: PageBarCard.ink(theme)) } else { cancelButton.style(.quiet, theme) }
        if step.acceptTitle == nil { otherWaysButton.style(.quiet, theme) }
        else { otherWaysButton.applyColors(fill: .clear, hover: PageBarCard.quiet(theme), ink: PageBarCard.muted(theme)) }
        rows.forEach { $0.applyTheme(theme) }; fields.forEach { $0.applyTheme(theme) }
    }

    // MARK: Layout

    static let rowHeight: CGFloat = 44, mostRows = 5
    /// How tall it is `width` across, putting everything in its place if it `moves` things.
    @discardableResult func arrange(_ width: CGFloat, moves: Bool) -> CGFloat {
        let inset = PageBarCard.inset, room = max(0, width-2*inset), text = max(0, width-2*16)
        func place(_ view: NSView, _ frame: NSRect) { if moves { view.isHidden = false; if view.frame != frame { view.frame = frame } } }
        func skip(_ view: NSView) { if moves { view.isHidden = true } }
        let top = PasskeyPicture.height(for: step)
        // As far apart as on a permission's card.
        let middle = inset+top+23, titleHeight = ceil(title.intrinsicContentSize.height)
        place(title, NSRect(x: PageBarCard.textInset, y: (middle-titleHeight/2).rounded(), width: max(0, width-2*PageBarCard.textInset), height: titleHeight))
        var y = middle+13
        for (field, gap) in [(detail, CGFloat(0)), (note, 6)] {
            guard !field.stringValue.isEmpty else { skip(field); continue }
            let height = field.cell?.usesSingleLineMode == true ? ceil(field.intrinsicContentSize.height) : field.height(within: text)
            place(field, NSRect(x: 16, y: y+gap, width: text, height: height)); y += gap+height
        }
        if rows.isEmpty { skip(list) } else {
            y += 14
            let step = Self.rowHeight+inset, whole = CGFloat(rows.count)*step-inset, shown = min(whole, (CGFloat(Self.mostRows)+0.5)*step)
            place(list, NSRect(x: inset, y: y, width: room, height: shown))
            if moves {
                listed.frame = NSRect(x: 0, y: 0, width: room, height: whole)
                for (index, row) in rows.enumerated() { row.frame = NSRect(x: 0, y: CGFloat(index)*step, width: room, height: Self.rowHeight) }
            }
            y += shown
        }
        if !fields.isEmpty { y += 14 }
        for (index, field) in fields.enumerated() {
            if index > 0 { y += inset }
            place(field, NSRect(x: inset, y: y, width: room, height: PasskeyField.height)); y += PasskeyField.height
        }
        if problem.stringValue.isEmpty { skip(problem) } else {
            let height = problem.height(within: text)
            place(problem, NSRect(x: 16, y: y+8, width: text, height: height)); y += 8+height
        }
        let hasOther = step.hasOtherWays, hasAccept = step.acceptTitle != nil, hasCancel = step.cancelTitle != nil
        // Straight on from a list or a field, the buttons are as near as its parts are.
        y += (!rows.isEmpty || !fields.isEmpty) && problem.stringValue.isEmpty ? inset : 16
        if hasOther, hasAccept {
            place(otherWaysButton, NSRect(x: inset, y: y, width: room, height: PermissionButton.height)); y += PermissionButton.height+inset
        }
        var row: [PermissionButton] = []
        if hasCancel { row.append(cancelButton) } else { skip(cancelButton) }
        if hasAccept { row.append(acceptButton) } else { skip(acceptButton); if hasOther { row.append(otherWaysButton) } }
        if !hasOther { skip(otherWaysButton) }
        let each = max(0, (room-CGFloat(max(0, row.count-1))*inset)/CGFloat(max(1, row.count)))
        for (index, button) in row.enumerated() { place(button, NSRect(x: inset+CGFloat(index)*(each+inset), y: y, width: each, height: PermissionButton.height)) }
        if moves { for button in row+rows as [ChromeButton] { button.refreshHoverState() } }
        return y+PermissionButton.height+inset
    }

    // MARK: Answers

    func choose(_ index: Int) {
        guard !waits, !isDeaf else { return }
        hasAnswered = true; applyWords(); step.choose(index)
    }
    func accept() {
        guard !isDeaf, canAccept, step.acceptTitle != nil else { return }
        if step.takesPIN {
            let pin = fields[0].input.stringValue
            if step.makesPIN {
                // Said here, so that the key isn't asked for nothing.
                complaint = pin.count < step.minimumPIN ? "Use at least \(step.minimumPIN) characters." : pin != fields[1].input.stringValue ? "Those two don’t match." : nil
                if complaint != nil { applyWords(); refuse(); onResized(); return }
            }
            hasAnswered = true; applyWords(); step.acceptPIN(pin); return
        }
        hasAnswered = true; applyWords()
        if step.confirmsAccount { step.choose(0) } else { step.accept() }
        // These stay as they are until Bluetooth or its settings change, and can be pressed again.
        if [.allowBluetooth, .bluetoothOff].contains(step.kind) { hasAnswered = false; applyWords() }
    }
    func showOtherWays() { guard !waits, !isDeaf else { return }; hasAnswered = true; applyWords(); step.showOtherWays() }
    /// Always there, however busy the rest is.
    func cancel() { guard !isDeaf else { return }; step.cancel() }
    /// A PIN that won't do: what holds it shakes its head.
    func refuse() {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        fields.forEach { $0.layer?.add(PasskeyMotion.shake, forKey: "Rise.Refuse") }; onRefused()
    }

    // MARK: Keys

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: accept()
        case 53: cancel()
        default: super.keyDown(with: event)
        }
    }
    func controlTextDidChange(_ notification: Notification) {
        if complaint != nil { complaint = nil; applyWords(); onResized() }
        // The one being typed.
        onTyped((fields.first { $0.input.currentEditor() != nil } ?? fields.first)?.input.stringValue.count ?? 0)
        applyWords()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)):
            if let next = fields.first(where: { $0.input.stringValue.isEmpty }), next.input !== control { window?.makeFirstResponder(next.input) } else { accept() }
            return true
        case #selector(NSResponder.cancelOperation(_:)): cancel(); return true
        default: return false
        }
    }
}

/// Where a passkey could be, or an account, as a row of the card.
@MainActor final class PasskeyRow: ChromeButton {
    private let tile = Surface(radius: Corner.control(8)), glyph = NSImageView(), name: NSTextField, detail: NSTextField, chevron = NSImageView()
    let option: PasskeyStep.Option
    /// A row that's only there to say what the buttons below are about isn't pressed.
    var isChoice = true { didSet { chevron.isHidden = !isChoice; if !isChoice { hoverColor = baseColor } } }
    init(_ option: PasskeyStep.Option, account: Bool, corner: CGFloat, action: @escaping () -> Void) {
        self.option = option
        name = label(option.name, size: 13, weight: .medium); detail = label(option.detail ?? "", size: 12)
        super.init(symbol: "", title: option.name, action: action)
        actionBlock = { [weak self] in if self?.isChoice == true { action() } }
        image = nil; imagePosition = .noImage; title = ""; toolTip = nil; layer?.cornerCurve = .continuous; round(corner)
        glyph.image = TablerIcon.image(account ? TablerIcon.user : option.kind.tablerIcon, size: 18); glyph.imageScaling = .scaleNone
        chevron.image = TablerIcon.image(TablerIcon.chevronRight, size: 16); chevron.imageScaling = .scaleNone
        for field in [name, detail] { field.lineBreakMode = .byTruncatingTail; field.cell?.usesSingleLineMode = true }
        tile.addSubview(glyph)
        ([tile, name, detail, chevron] as [NSView]).forEach { addSubview($0); $0.setAccessibilityElement(false) }
        setAccessibilityLabel([option.name, option.detail].compactMap { $0 }.joined(separator: ", "))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    func applyTheme(_ theme: RiseTheme, hue: NSColor? = nil) {
        let hue = hue ?? PasskeyCard.hue(theme)
        baseColor = PageBarCard.quiet(theme); hoverColor = isChoice ? PageBarCard.quiet(theme, 1.6) : baseColor
        tile.fill = hue.withAlphaComponent(theme.isDark ? 0.22 : 0.16); glyph.contentTintColor = hue
        name.textColor = PageBarCard.ink(theme); detail.textColor = PageBarCard.muted(theme); chevron.contentTintColor = PageBarCard.muted(theme).withAlphaComponent(0.7)
        refreshHoverState()
    }
    override func layout() {
        super.layout()
        tile.frame = NSRect(x: 8, y: 8, width: 28, height: 28); glyph.frame = tile.bounds
        chevron.frame = NSRect(x: bounds.width-26, y: bounds.midY-8, width: 16, height: 16)
        let right = isChoice ? chevron.frame.minX-4 : bounds.width-10, hasDetail = !detail.stringValue.isEmpty
        detail.isHidden = !hasDetail
        for (field, middle) in [(name, hasDetail ? CGFloat(15) : 22), (detail, 30)] {
            let height = ceil(field.intrinsicContentSize.height)
            field.frame = NSRect(x: 44, y: (middle-height/2).rounded(), width: max(0, right-44), height: height)
        }
    }
}

/// Somewhere to type a security key's PIN, which is never shown.
@MainActor final class PasskeyField: Surface {
    static let height: CGFloat = 32
    let input = NSSecureTextField()
    private var theme = RiseTheme.neutral
    init(_ placeholder: String, corner: CGFloat) {
        super.init(radius: corner)
        layer?.cornerCurve = .continuous
        input.isBordered = false; input.drawsBackground = false; input.focusRingType = .none; input.font = .systemFont(ofSize: 13); input.alignment = .center
        input.placeholderString = placeholder; input.setAccessibilityLabel(placeholder); input.contentType = nil
        (input.cell as? NSTextFieldCell)?.usesSingleLineMode = true
        addSubview(input)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// Anywhere on it is the field.
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(input) }
    func applyTheme(_ theme: RiseTheme) {
        self.theme = theme
        fill = PageBarCard.quiet(theme); input.textColor = PageBarCard.ink(theme)
        if let words = input.placeholderString {
            let centred = NSMutableParagraphStyle(); centred.alignment = .center
            input.placeholderAttributedString = NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: PageBarCard.muted(theme), .paragraphStyle: centred])
        }
    }
    override func layout() {
        super.layout()
        let height = ceil(input.intrinsicContentSize.height)
        input.frame = NSRect(x: 10, y: ((bounds.height-height)/2).rounded(), width: max(0, bounds.width-20), height: height)
    }
}
