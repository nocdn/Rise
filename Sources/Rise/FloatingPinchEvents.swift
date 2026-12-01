import AppKit
import os

/// AppKit sends gestures to the key window. A listen-only session tap also
/// sees raw gestures when another app is in front of a floating window.
@MainActor final class FloatingPinchEvents {
    static let shared = FloatingPinchEvents()
    typealias Route = (NSEvent, NSEvent.EventType, String) -> Bool
    private static let types: NSEvent.EventTypeMask = [.magnify, .beginGesture, .endGesture]
    private var routes: [(ObjectIdentifier, Route)] = []
    private var local: Any?, global: Any?
    private var tap: CFMachPort?, tapSource: CFRunLoopSource?

    func watch(_ owner: AnyObject, route: @escaping Route) {
        let id = ObjectIdentifier(owner)
        guard !routes.contains(where: { $0.0 == id }) else { return }
        routes.append((id, route))
        guard local == nil else { return }
        local = NSEvent.addLocalMonitorForEvents(matching: Self.types) { [weak self] event in
            self?.route(event, raw: event.type, via: "Rise") == true ? nil : event
        }
        global = NSEvent.addGlobalMonitorForEvents(matching: Self.types.union(.gesture)) { [weak self] event in
            MainActor.assumeIsolated {
                let decoded = event.type == .gesture ? event.cgEvent.flatMap(NSEvent.init(cgEvent:)) ?? event : event
                _ = self?.route(decoded, raw: event.type, via: "another app")
            }
        }
        installTap()
    }

    func unwatch(_ owner: AnyObject) {
        routes.removeAll { $0.0 == ObjectIdentifier(owner) }
        guard routes.isEmpty else { return }
        if let local { NSEvent.removeMonitor(local); self.local = nil }
        if let global { NSEvent.removeMonitor(global); self.global = nil }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        tapSource = nil; tap = nil
    }

    private func route(_ event: NSEvent, raw: NSEvent.EventType, via source: String) -> Bool {
        routes.reversed().contains { $0.1(event, raw, source) }
    }

    private func installTap() {
        let gestureType: CGEventMask = 29 // NSEventType.gesture, as the trackpad sends a pinch
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: 1 << gestureType, callback: { _, type, event, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { FloatingPinchEvents.shared.tapped(type, event) }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else {
            Logger(subsystem: "Rise", category: "PictureInPicture").error("Can't watch for background pinches: no event tap (listen access \(CGPreflightListenEventAccess()))")
            return
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap; tapSource = source
    }

    private func tapped(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        } else if !NSApp.isActive, let pinch = NSEvent(cgEvent: event),
                  [.magnify, .beginGesture, .endGesture].contains(pinch.type) {
            _ = route(pinch, raw: .gesture, via: "the event tap")
        }
    }
}

/// The same event can arrive through both the global monitor and the session tap.
struct FloatingMagnifyDeduplicator {
    private var last: (TimeInterval, UInt, CGFloat)?

    mutating func accepts(_ event: NSEvent) -> Bool {
        let current = (event.timestamp, event.phase.rawValue, event.magnification)
        if let last, last == current { return false }
        last = current
        return true
    }
}
