import AppKit
import RiseCore

/// Encode → QR Code: the selection opens, where it is, into a small card holding its code, on
/// Peek's springs, the page receding a little behind it, far less than behind a Peek. Escape or a
/// click anywhere outside the card shrinks it back into the selection.
@MainActor final class QRCodeCard {
    /// About as wide as the code is; exactly, whatever makes each module a whole number of pixels.
    static let codeSide: CGFloat = 184
    /// From the card's edge to the code. In Light the card itself is the light the code needs round it.
    static let padding: CGFloat = 18
    /// In Dark the code sits on white, this far in from the card's edge, for a camera to read it.
    static let platePadding: CGFloat = 6
    /// Everything in the card is concentric with it: the white by its padding, the code's corners by theirs.
    static var radius: CGFloat { Corner.panel(24) }
    static var plateRadius: CGFloat { Corner.card(radius-platePadding) }
    static var codeRadius: CGFloat { Corner.small(radius-padding) }
    /// The least between the card and its page's edges, for a selection near one.
    static let margin: CGFloat = 10
    /// The corners as it leaves and reaches the selection, rounded no more than a link's.
    static var selectionRadius: CGFloat { Corner.small(6) }
    /// A third of a Peek's recession: the page steps back a little for a card this small.
    static let pageScale: CGFloat = 0.994
    static let dimming: CGFloat = 0.4

    /// Spans the window, catching every click; one outside the card closes it.
    let overlay = ClickAwayOverlay()
    let ghost: PeekGhost
    let dim: Surface?
    weak var page: WebPage?
    var origin: PeekOrigin?
    /// Over the middle of the selection, once the page has said where that is.
    var frame: NSRect
    /// Whether the page behind steps back: not when it's a Peek's page, its own page already back.
    let recedes: Bool
    var opened = false

    init(content: NSImage, frame: NSRect, page: WebPage?, theme: RiseTheme, recedes: Bool) {
        ghost = PeekGhost(theme: theme)
        self.frame = frame; self.page = page; self.recedes = recedes
        dim = recedes ? Surface(color: theme.background.withAlphaComponent(Self.dimming)) : nil
        ghost.pageImage = content; ghost.pageAspect = frame.height/max(1, frame.width); ghost.opensInPlace = true
        overlay.card = ghost
        overlay.setAccessibilityElement(true); overlay.setAccessibilityRole(.group)
        overlay.setAccessibilityLabel("QR code: \(content.accessibilityDescription ?? "")")
    }

    func dismantle() {
        ghost.dismantle(); overlay.removeFromSuperview(); dim?.removeFromSuperview()
    }

    /// What the card shows, drawn once at the screen's scale: the code, each module a whole number
    /// of pixels, straight on the card in Light and on white in Dark.
    static func content(code: CGImage, payload: String, theme: RiseTheme, scale: CGFloat) -> NSImage? {
        let module = max(1, (codeSide*scale/CGFloat(code.width)).rounded())/scale
        let side = module*CGFloat(code.width)+2*padding, size = NSSize(width: side, height: side)
        let image = NSImage(size: size, flipped: true) { bounds in
            theme.page.setFill(); bounds.fill()
            if theme.isDark {
                NSColor.white.setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: platePadding, dy: platePadding), xRadius: plateRadius, yRadius: plateRadius).fill()
            }
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: padding, y: padding)
            context.addPath(SelectionQRCode.path(for: code, module: module, cornerRadius: codeRadius))
            context.setFillColor(.black); context.fillPath(using: .evenOdd)
            return true
        }
        // A bitmap at the screen's scale, so the layer showing it is sharp and draws nothing itself.
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width*scale).rounded()),
                                         pixelsHigh: Int((size.height*scale).rounded()), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        // In points before the context is made, or it draws in pixels, the card a quarter of itself.
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let bitmap = NSImage(size: size); bitmap.addRepresentation(rep)
        bitmap.accessibilityDescription = payload
        return bitmap
    }
}

/// The window-wide layer a card lives in, the QR code's or a group's icons': clicks on the card
/// stay with it; any other closes it.
final class ClickAwayOverlay: FlippedView {
    var dismiss: (() -> Void)?
    weak var card: NSView?
    /// Once closing, clicks reach whatever is under it again.
    override func hitTest(_ point: NSPoint) -> NSView? { dismiss == nil ? nil : super.hitTest(point) }
    private func outside(_ event: NSEvent) -> Bool {
        guard let card else { return true }
        return !card.frame.contains(convert(event.locationInWindow, from: nil))
    }
    /// A click away closes the card in a window in the background too, rather than only bringing it forward.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if outside(event) { dismiss?() } }
    override func rightMouseDown(with event: NSEvent) { if outside(event) { dismiss?() } }
    override func otherMouseDown(with event: NSEvent) { if outside(event) { dismiss?() } }
    override func accessibilityPerformCancel() -> Bool { dismiss?(); return dismiss != nil }
}

@MainActor extension BrowserController {
    static let qrCodeIcon: NSImage = {
        let image = NSImage(systemSymbolName: "qrcode", accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        return image
    }()

    /// Shows `payload`'s code in a card opened over the selection in `page`, or the link at `point`
    /// in it, where its menu opened; over `point` itself when the page can't say where that is, as
    /// for one in a frame.
    func showQRCode(_ payload: String, from page: WebPage?, at point: NSPoint? = nil, ofLink: Bool = false) {
        guard let window, let code = SelectionQRCode.image(for: payload) else { return }
        closeQRCode(animated: false)
        guard let content = QRCodeCard.content(code: code, payload: payload, theme: theme, scale: window.backingScaleFactor) else { return }
        let area = qrCodeArea(for: page), host = page?.view
        let middle = point.flatMap { point in host?.window === window ? host?.convert(point, to: root) : nil }
        let card = QRCodeCard(content: content, frame: Self.qrCodeFrame(content.size, over: middle ?? NSPoint(x: area.midX, y: area.midY), in: area),
                              page: page, theme: theme, recedes: peekTab == nil)
        qrCodeCard = card
        card.overlay.frame = root.bounds
        card.overlay.dismiss = { [weak self] in self?.closeQRCode() }
        root.addSubview(card.overlay, positioned: .below, relativeTo: dismissArea)
        if let dim = card.dim { dim.frame = pageClip.bounds; dim.alphaValue = 0; pageClip.addSubview(dim) }
        NSAccessibility.post(element: card.overlay, notification: .announcementRequested,
                             userInfo: [.announcement: "QR code", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        guard let page else { playQRCodeOpen(card, from: nil, animated: false); return }
        // A slow page mustn't hold the card back: it opens over the menu's point instead.
        var played = false
        func play(_ origin: PeekOrigin?) {
            guard !played, qrCodeCard === card else { return }
            played = true; playQRCodeOpen(card, from: origin, animated: peekMotionAllowed)
        }
        peekLink(in: page, locate: true, selection: !ofLink, only: !ofLink, at: point) { play($0) }
        DispatchQueue.main.asyncAfter(deadline: .now()+0.15) { play(nil) }
    }

    /// The page the selection is in, a Peek's as much as a tab's, which the card keeps within.
    private func qrCodeArea(for page: WebPage?) -> NSRect {
        guard let view = page?.view, view.window === window else { return pageShadow.frame }
        return root.convert(view.bounds, from: view)
    }
    /// A card this size with its middle at `middle`, moved no more than it takes to clear the edges of `area`.
    static func qrCodeFrame(_ size: NSSize, over middle: NSPoint, in area: NSRect) -> NSRect {
        func place(_ middle: CGFloat, _ length: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            let first = low+QRCodeCard.margin, last = high-QRCodeCard.margin-length
            return round(first > last ? (low+high-length)/2 : min(max(middle-length/2, first), last))
        }
        return NSRect(x: place(middle.x, size.width, area.minX, area.maxX), y: place(middle.y, size.height, area.minY, area.maxY),
                      width: size.width, height: size.height)
    }

    private func playQRCodeOpen(_ card: QRCodeCard, from origin: PeekOrigin?, animated: Bool) {
        let ghost = card.ghost, start = peekFrame(of: origin)
        card.origin = origin; card.opened = true
        if let start { card.frame = Self.qrCodeFrame(card.frame.size, over: NSPoint(x: start.midX, y: start.midY), in: qrCodeArea(for: card.page)) }
        // Added only now, as a Peek's is: a card already drawn once would spring from where it was
        // drawn rather than from the selection.
        card.overlay.addSubview(ghost)
        guard animated else {
            ghost.place(card.frame); Self.setQRCodeRadius(ghost, QRCodeCard.radius, along: nil)
            card.dim?.alphaValue = 1
            if card.recedes { recedePage(true, scale: QRCodeCard.pageScale, along: nil) }
            return
        }
        let spring = Self.peekOpenSpring
        showPeekLink(origin, in: ghost); ghost.linkSize = start?.size
        ghost.page.alphaValue = 0
        ghost.place(start ?? card.frame.insetBy(dx: card.frame.width*0.04, dy: card.frame.height*0.04))
        Self.setQRCodeRadius(ghost, start.map { min(QRCodeCard.selectionRadius, $0.height/2) } ?? QRCodeCard.radius, along: nil)
        if start == nil { ghost.alphaValue = 0; fadePeekView(ghost, to: 1, duration: 0.15) }
        // The selection hands over to the code early, while the card is still growing.
        fadePeekView(ghost.page, to: 1, duration: 0.1)
        fadePeekView(ghost.link, to: 0, delay: 0.01, duration: 0.09)
        ghost.layer?.shadowOpacity = 0; ghost.fadeShadow(to: ghost.shadowOpacity, duration: spring.perceptualDuration*0.6)
        ghost.place(card.frame, spring: spring)
        Self.setQRCodeRadius(ghost, QRCodeCard.radius, along: spring)
        if card.recedes { recedePage(true, scale: QRCodeCard.pageScale, along: spring) }
        if let dim = card.dim { fadePeekView(dim, to: 1, duration: spring.perceptualDuration*0.7) }
    }

    /// Shrinks the card back into the selection, found again in case the page has scrolled.
    func closeQRCode(animated: Bool = true) {
        guard let card = qrCodeCard else { return }
        qrCodeCard = nil
        card.overlay.dismiss = nil
        let motion = animated && peekMotionAllowed && card.opened
        // A Peek opened over the card has the page back for itself.
        if card.recedes, card.opened, peekTab == nil { recedePage(false, along: motion ? Self.peekPageReturnSpring : nil) }
        guard motion else { card.dismantle(); return }
        var shrunk = false
        func shrink(_ origin: PeekOrigin?) {
            guard !shrunk else { return }
            shrunk = true
            let ghost = card.ghost
            let end = peekFrame(of: origin)
            showPeekLink(origin, in: ghost); ghost.linkSize = end?.size
            Self.setQRCodeRadius(ghost, end.map { min(QRCodeCard.selectionRadius, $0.height/2) } ?? QRCodeCard.radius, along: Self.peekCloseSpring)
            ghost.companions.append(card.overlay)
            shrinkPeek(ghost, into: end, backdrop: card.dim)
        }
        // Closing should feel immediate; never wait long for the selection.
        if let page = card.page {
            peekLink(in: page, locate: false) { shrink($0 ?? card.origin) }
            DispatchQueue.main.asyncAfter(deadline: .now()+0.08) { shrink(card.origin) }
        } else { shrink(card.origin) }
    }

    /// Keeps the card's layer across the window, and the card within its page, as the window resizes.
    func layoutQRCode() {
        guard let card = qrCodeCard else { return }
        card.overlay.frame = root.bounds
        card.dim?.frame = pageClip.bounds
        if card.recedes, card.opened, let layer = pageShadow.layer, layer.animation(forKey: "peek.recede") == nil {
            recedePage(true, scale: QRCodeCard.pageScale, along: nil)
        }
        let frame = Self.qrCodeFrame(card.frame.size, over: NSPoint(x: card.frame.midX, y: card.frame.midY), in: qrCodeArea(for: card.page))
        if card.opened, frame != card.frame { card.frame = frame; card.ghost.place(frame) }
    }

    static func setQRCodeRadius(_ ghost: PeekGhost, _ radius: CGFloat, along spring: CASpringAnimation?) {
        for layer in [ghost.layer, ghost.clip.layer].compactMap({ $0 }) {
            let shown = layer.presentation()?.cornerRadius ?? layer.cornerRadius
            CATransaction.begin(); CATransaction.setDisableActions(true); layer.cornerRadius = radius; CATransaction.commit()
            guard let spring else { layer.removeAnimation(forKey: "qr.radius"); continue }
            let animation = spring.copy() as! CASpringAnimation
            animation.keyPath = "cornerRadius"; animation.fromValue = shown; animation.toValue = radius
            animation.duration = animation.settlingDuration
            layer.add(animation, forKey: "qr.radius")
        }
    }
}
