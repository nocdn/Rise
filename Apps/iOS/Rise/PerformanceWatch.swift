import Network
import QuartzCore
import UIKit
import WebKit

/// Each touch, from the finger landing until what it set off has settled: how long the app took to
/// hear of it, and how the screen kept up. A touch the main thread was too busy for has a long
/// `delay`; one that set off a choppy animation has dropped frames.
@MainActor final class TouchWatch {
    static let shared = TouchWatch()
    /// What's animating after the finger lifts, such as the tab switcher opening, is part of it.
    private static let settling = 0.9, longest = 20.0
    /// Which part of the browser is showing, asked as a touch begins.
    var screen: () -> String = { "none" }
    private var link: CADisplayLink?
    private var on = "", place = "", began = 0.0, lifted: Double?, handled = 0.0
    private var delays: [Double] = [], vsync: Double?
    private var frames = 0, dropped = 0, worst = 0.0, late = 0.0, interval = 0.0

    /// Sends the event on, noting how it went.
    func send(_ event: UIEvent, through handle: () -> Void) {
        guard RiseLog.isOn, event.type == .touches, let touches = event.allTouches, let touch = touches.first else { return handle() }
        let now = CACurrentMediaTime()
        let starts = touches.contains { $0.phase == .began }
        if starts, link == nil { begin(at: now) }
        if link != nil, starts || delays.count < 2000 { delays.append((now-touch.timestamp)*1000) }
        handle()
        guard link != nil else { return }
        handled = max(handled, (CACurrentMediaTime()-now)*1000)
        if starts, place.isEmpty { place = Self.describe(touch.view) }
        lifted = touches.allSatisfy { $0.phase == .ended || $0.phase == .cancelled } ? now : nil
    }

    private func begin(at now: Double) {
        on = screen(); place = ""; began = now; lifted = nil; handled = 0
        delays = []; vsync = nil; frames = 0; dropped = 0; worst = 0; late = 0
        let link = CADisplayLink(target: FrameTicker { [weak self] in self?.tick() }, selector: #selector(FrameTicker.tick))
        // Whatever rate the screen's already at: watching mustn't change what's watched.
        link.preferredFrameRateRange = .default
        link.add(to: .main, forMode: .common)
        self.link = link
    }
    private func tick() {
        guard let link else { return }
        let now = CACurrentMediaTime(), frame = link.targetTimestamp-link.timestamp
        if let vsync {
            let gap = link.timestamp-vsync
            frames += 1; interval = frame*1000; worst = max(worst, gap*1000)
            if gap > frame*1.5 { dropped += max(1, Int((gap/frame).rounded())-1); late += (gap-frame)*1000 }
        }
        vsync = link.timestamp
        if let lifted, now-lifted >= Self.settling { finish(at: now) } else if now-began >= Self.longest { finish(at: now) }
    }
    private func finish(at now: Double) {
        link?.invalidate(); link = nil
        RiseLog.note(.touch, place.isEmpty ? "unknown" : place, ["screen": on, "began": RiseLog.elapsed-(now-began)*1000,
            "held": ((lifted ?? now)-began)*1000, "delay": delays.first ?? 0, "longestDelay": delays.max() ?? 0, "handling": handled,
            "frames": frames, "dropped": dropped, "worstFrame": worst, "lateTotal": late, "interval": interval])
    }
    func stop() { link?.invalidate(); link = nil }

    /// One of the bar's own buttons by name, and otherwise only what kind of view it was: a tab's
    /// card or a suggestion is named for its page.
    private static let named: Set<String> = ["Tabs", "Close Tabs", "New Page", "More", "Close", "Clear"]
    private static func describe(_ view: UIView?) -> String {
        var next = view
        while let view = next {
            if let label = (view as? UIControl)?.accessibilityLabel, named.contains(label) { return label }
            if view is UIControl || view is WKWebView || view is UIScrollView { return String(describing: type(of: view)) }
            next = view.superview
        }
        return view.map { String(describing: type(of: $0)) } ?? "none"
    }
}

/// How the app and the phone are doing, every few seconds while Rise is in front, and whatever
/// changes in between: memory, processor, heat, power, connection, and coming and going.
@MainActor final class PerformanceWatch {
    static let shared = PerformanceWatch()
    private static let every = 5.0
    /// What the browser adds to each sample, such as how many tabs have live pages.
    var browser: () -> [String: any LogValue] = { [:] }
    private var timer: DispatchSourceTimer?
    private let network = NWPathMonitor()
    private var started = false

    /// From the start of launch.
    func start() {
        guard RiseLog.isOn, !started else { return }
        started = true
        MainThreadWatch.shared.start()
        let device = UIDevice.current, info = Bundle.main.infoDictionary ?? [:]
        device.isBatteryMonitoringEnabled = true
        RiseLog.note(.app, "started", ["version": info["CFBundleShortVersionString"] as? String ?? "?", "build": info["CFBundleVersion"] as? String ?? "?",
            "binary": MainThreadWatch.binary.uuid, "model": Self.model, "system": device.systemVersion,
            "sinceBoot": ProcessInfo.processInfo.systemUptime, "prewarmed": ProcessInfo.processInfo.environment["ActivePrewarm"] == "1",
            "background": UIApplication.shared.applicationState == .background])
        MetricReports.shared.start()
        let changes: [(Notification.Name, String)] = [
            (UIApplication.didBecomeActiveNotification, "active"), (UIApplication.willResignActiveNotification, "inactive"),
            (UIApplication.willEnterForegroundNotification, "foreground"), (UIApplication.didEnterBackgroundNotification, "background"),
            (UIApplication.didReceiveMemoryWarningNotification, "memory warning"), (UIApplication.willTerminateNotification, "terminating"),
            (ProcessInfo.thermalStateDidChangeNotification, "thermal state"), (.NSProcessInfoPowerStateDidChange, "power state"),
        ]
        for (name, word) in changes {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed(word) }
            }
        }
        network.pathUpdateHandler = { path in
            let kinds: [(NWInterface.InterfaceType, String)] = [(.wifi, "wifi"), (.cellular, "cellular"), (.wiredEthernet, "wired"), (.other, "other")]
            RiseLog.note(.network, "path", ["status": String(describing: path.status), "expensive": path.isExpensive, "constrained": path.isConstrained,
                "over": kinds.filter { path.usesInterfaceType($0.0) }.map(\.1).joined(separator: "+")])
        }
        network.start(queue: DispatchQueue(label: "Rise.NetworkWatch", qos: .utility))
        setSampling(true)
    }

    private func changed(_ word: String) {
        switch word {
        case "foreground": MainThreadWatch.shared.setActive(true); setSampling(true)
        case "background": sample(); TouchWatch.shared.stop(); MainThreadWatch.shared.setActive(false); setSampling(false)
        case "memory warning": sample()
        default: break
        }
        RiseLog.note(.app, word, ["memory": Self.footprint, "thermal": Self.thermal, "lowPower": ProcessInfo.processInfo.isLowPowerModeEnabled])
    }

    private func setSampling(_ on: Bool) {
        timer?.cancel(); timer = nil
        guard on else { return }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now()+1, repeating: Self.every, leeway: .milliseconds(200))
        // Measured off the main thread, then the rest asked of it: how long it takes to answer is worth knowing too.
        timer.setEventHandler { @Sendable in
            let usage = Self.usage(), asked = CACurrentMediaTime()
            DispatchQueue.main.async { MainActor.assumeIsolated { PerformanceWatch.shared.sample(usage, waited: (CACurrentMediaTime()-asked)*1000) } }
        }
        timer.resume(); self.timer = timer
    }
    private func sample(_ usage: [String: any LogValue] = PerformanceWatch.usage(), waited: Double = 0) {
        var details = usage.merging(browser()) { $1 }
        details["mainWait"] = waited
        details["battery"] = Double(UIDevice.current.batteryLevel)
        details["charging"] = UIDevice.current.batteryState != .unplugged
        RiseLog.note(.sample, "app", details)
        WorkMeter.flush()
    }

    /// In megabytes, as the system counts it when deciding what to end.
    nonisolated static var footprint: Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return read == KERN_SUCCESS ? Double(info.phys_footprint)/1_048_576 : 0
    }
    nonisolated static var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
    /// The processor time each thread's taking now, as a percentage of a core, the busiest by name.
    nonisolated static func usage() -> [String: any LogValue] {
        var details: [String: any LogValue] = ["memory": footprint, "available": Double(os_proc_available_memory())/1_048_576,
            "thermal": thermal, "lowPower": ProcessInfo.processInfo.isLowPowerModeEnabled]
        var list: thread_act_array_t?, count = mach_msg_type_number_t()
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return details }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count)*MemoryLayout<thread_t>.stride)) }
        var threads: [(name: String, use: Double)] = []
        for index in 0..<Int(count) {
            defer { mach_port_deallocate(mach_task_self_, list[index]) }
            var info = thread_basic_info(), size = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size/MemoryLayout<integer_t>.size)
            let read = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { thread_info(list[index], thread_flavor_t(THREAD_BASIC_INFO), $0, &size) }
            }
            guard read == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 else { continue }
            var name = index == 0 ? "main" : ""
            if name.isEmpty, let thread = pthread_from_mach_thread_np(list[index]) {
                var buffer = [CChar](repeating: 0, count: 64)
                if pthread_getname_np(thread, &buffer, buffer.count) == 0 { name = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) }
            }
            threads.append((name.isEmpty ? "unnamed" : name, Double(info.cpu_usage)*100/Double(TH_USAGE_SCALE)))
        }
        details["cpu"] = threads.reduce(0) { $0+$1.use }
        details["threads"] = threads.count
        let busiest = threads.filter { $0.use >= 5 }.sorted { $0.use > $1.use }.prefix(4)
        if !busiest.isEmpty { details["busiest"] = busiest.map { "\($0.name) \(Int($0.use))%" }.joined(separator: ", ") }
        return details
    }
    nonisolated static let model: String = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var system = utsname(); uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()
}
