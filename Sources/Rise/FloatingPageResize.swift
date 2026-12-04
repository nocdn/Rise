import AppKit

/// Resizes Chromium's Document Picture-in-Picture window through its native
/// frame, so the page gets the new viewport and its usual edge resize stays free.
@MainActor final class FloatingPageResize {
    static let shared = FloatingPageResize()
    private let openingSizes = NSMapTable<NSWindow, NSValue>.weakToStrongObjects()
    private var observers: [NSObjectProtocol] = []
    private var clickMonitor: Any?
    private weak var window: NSWindow?
    private var swallowMouseUp = false
    private var magnifyEvents = FloatingMagnifyDeduplicator()
    private var pinch: FloatingVideoResizeMotion?
    private var pinchWatchdog: DispatchWorkItem?
    private var reset: (from: NSRect, to: NSRect, started: CFTimeInterval)?
    private var displayLink: CADisplayLink?
    private static let resetDuration = 0.27
    private static let resetSpring = ClosedSpring(response: 0.28, damping: 1)

    func install() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: nil) { [weak self] note in
            MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow, window.occlusionState.contains(.visible),
                      FloatingPageGestures.isFloatingChromeWindow(window), window.styleMask.contains(.resizable) else { return }
                self?.rememberOpeningSize(of: window)
            }
        })
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: nil) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow, self.openingSizes.object(forKey: window) != nil else { return }
                self.stop(window); self.openingSizes.removeObject(forKey: window)
                if self.openingSizes.count == 0 { FloatingPinchEvents.shared.unwatch(self) }
            }
        })
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            self?.routeClick(event) == true ? nil : event
        }
    }

    private func rememberOpeningSize(of window: NSWindow) {
        guard openingSizes.object(forKey: window) == nil else { return }
        openingSizes.setObject(NSValue(size: window.frame.size), forKey: window)
        FloatingPinchEvents.shared.watch(self) { [weak self] event, _, _ in self?.routePinch(event) == true }
    }

    private func canResize(_ window: NSWindow) -> Bool {
        window.isVisible && window.contentView?.inLiveResize != true && window.styleMask.contains(.resizable) && !window.styleMask.contains(.fullScreen)
            && FloatingPageGestures.isFloatingPage(window) && FloatingPageTuck.shared.veil(of: window) == nil
    }

    private func routePinch(_ event: NSEvent) -> Bool {
        if event.type == .endGesture { if pinch != nil { endPinch() }; return false }
        guard event.type == .magnify else { return false }
        let target: NSWindow?
        if pinch != nil { target = window }
        else {
            // The event can be addressed to the key window even when the pointer
            // is over a different window. Also respect any dialog covering it.
            let pointer = NSEvent.mouseLocation
            target = NSApp.orderedWindows.first { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(pointer) }
            guard let target, canResize(target), !event.phase.isDisjoint(with: [.began, .changed]) else { return false }
        }
        guard let target else { return false }
        if magnifyEvents.accepts(event) { return magnify(event.magnification, phase: event.phase, in: target) }
        return true
    }

    @discardableResult func magnify(_ delta: CGFloat, phase: NSEvent.Phase, in window: NSWindow) -> Bool {
        guard delta.isFinite, canResize(window) else { stop(window); return false }
        if !phase.isDisjoint(with: [.ended, .cancelled]) {
            guard isPinching(window) else { return false }
            endPinch(); return true
        }
        if !isPinching(window) || phase.contains(.began) {
            guard let screen = window.screen ?? NSScreen.main else { return false }
            take(window)
            pinch = FloatingVideoResizeMotion(windowFrame: window.frame, visibleFrame: screen.visibleFrame,
                                               minimumSize: window.minSize, maximumSize: window.maxSize)
            pinch?.begin()
        }
        pinch?.magnify(by: delta)
        if let frame = pinch?.videoFrame { apply(frame, to: window) }
        // Some drivers omit the final magnify or endGesture event.
        pinchWatchdog?.cancel()
        let watchdog = DispatchWorkItem { [weak self] in self?.endPinch() }
        pinchWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now()+1.2, execute: watchdog)
        return true
    }

    func isPinching(_ window: NSWindow) -> Bool { self.window === window && pinch != nil }

    private func endPinch() {
        pinchWatchdog?.cancel(); pinchWatchdog = nil; pinch = nil
    }

    func routeClick(_ event: NSEvent) -> Bool {
        if event.type == .leftMouseUp {
            defer { swallowMouseUp = false }
            return swallowMouseUp
        }
        guard event.type == .leftMouseDown else { return false }
        swallowMouseUp = false
        guard let window = event.window else { return false }
        stop(window)
        guard event.clickCount == 2, canResize(window),
              Self.isResetArea(event.locationInWindow, in: window),
              let original = openingSizes.object(forKey: window)?.sizeValue else { return false }
        resetSize(of: window, to: original)
        swallowMouseUp = true
        return true
    }

    /// The bar's draggable background, as Chromium classifies it: not its site-info, camera,
    /// sound, back to tab or close buttons, wherever they sit and however many show.
    static func isResetArea(_ point: NSPoint, in window: NSWindow) -> Bool {
        guard let content = window.contentView else { return false }
        // Chromium's content view hit-tests to nothing over the caption, and to itself over a
        // button, the page or the window's resize border.
        return isResetArea(point, size: window.frame.size) { content.hitTest(content.superview?.convert($0, from: nil) ?? $0) == nil }
    }

    /// Whether `point` is on the bar where `isCaption` says so. Over the resize border the
    /// point is asked about just inside it, so the bar's top and side edges count as what they border.
    static func isResetArea(_ point: NSPoint, size: NSSize, isCaption: (NSPoint) -> Bool) -> Bool {
        guard point.y >= size.height-FloatingPageGestures.barHeight, point.y < size.height else { return false }
        return isCaption(NSPoint(x: min(max(point.x, resizeBorder), size.width-resizeBorder-1),
                                 y: min(point.y, size.height-resizeBorder-1)))
    }

    /// Chromium's resize border inside the floating window (`kResizeBorder`).
    private static let resizeBorder: CGFloat = 10

    static func resetFrame(size: NSSize, from current: NSRect, within area: NSRect) -> NSRect {
        let x = min(max(current.minX, area.minX), max(area.minX, area.maxX-size.width))
        let y = min(max(current.maxY-size.height, area.minY), max(area.minY, area.maxY-size.height))
        return NSRect(origin: NSPoint(x: x, y: y), size: size)
    }

    private func resetSize(of window: NSWindow, to size: NSSize) {
        guard window.frame.size != size, let screen = window.screen ?? NSScreen.main else { return }
        take(window)
        let target = Self.resetFrame(size: size, from: window.frame, within: screen.visibleFrame)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { apply(target, to: window); return }
        reset = (window.frame, target, CACurrentMediaTime())
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common); displayLink = link
    }

    private func take(_ window: NSWindow) {
        if let current = self.window { stop(current) }
        FloatingPageEntrance.shared.finish(window)
        FloatingPageGestures.shared.stopMoving(window)
        self.window = window
    }

    func stop(_ window: NSWindow) {
        guard self.window === window else { return }
        endPinch(); reset = nil; displayLink?.invalidate(); displayLink = nil; self.window = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let window, let reset, canResize(window) else {
            displayLink?.invalidate(); displayLink = nil; reset = nil; return
        }
        let time = link.targetTimestamp-reset.started
        if time >= Self.resetDuration {
            stop(window); apply(reset.to, to: window)
        } else {
            let progress = Self.resetSpring(time)/Self.resetSpring(Self.resetDuration)
            apply(reset.from.interpolated(to: reset.to, by: progress), to: window)
        }
    }

    private func apply(_ frame: NSRect, to window: NSWindow) {
        // Whole points, so the size Chromium is asked to draw is the size the window takes.
        let frame = NSRect(x: frame.minX.rounded(), y: frame.minY.rounded(), width: frame.width.rounded(), height: frame.height.rounded())
        guard window.frame != frame else { return }
        FloatingPageLog.riseIsMoving = true
        defer { FloatingPageLog.riseIsMoving = false }
        // `setFrame` grows the window before the page has drawn at its new size, and
        // Chromium fills the difference with black beside the old picture until the page
        // catches up, which a pinch never lets it do. The engine's resize (patch 0057)
        // takes the frame with the first frame drawn at that size, as an edge drag does,
        // keeping only the latest request while one is pending.
        if window.frame.size != frame.size, let resize = Self.resizeWhenDrawn(of: window) {
            resize(window, Self.resizeWhenDrawnSelector, frame)
        } else {
            window.setFrame(frame, display: true)
        }
    }

    private typealias ResizeWhenDrawn = @convention(c) (NSWindow, Selector, NSRect) -> Void
    private static let resizeWhenDrawnSelector = NSSelectorFromString("riseResizeToFrameWhenDrawn:")
    private static func resizeWhenDrawn(of window: NSWindow) -> ResizeWhenDrawn? {
        class_getInstanceMethod(type(of: window), resizeWhenDrawnSelector).map {
            unsafeBitCast(method_getImplementation($0), to: ResizeWhenDrawn.self)
        }
    }
}
