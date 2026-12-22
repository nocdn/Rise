import Foundation
import MachO
import QuartzCore
import os

/// Notices the main thread busy for too long to answer a touch or draw, and what it was doing: every
/// few milliseconds until it's free again, its stack is read from another thread. The log then has
/// each freeze's length, and its stacks with how often each was seen, most of all first.
/// `scripts/ios-logs.py` names the functions from the build's symbols.
final class MainThreadWatch: @unchecked Sendable {
    static let shared = MainThreadWatch()
    /// Milliseconds: two frames at 60 Hz go unnoticed, a tenth of a second doesn't.
    static let shortest = 100.0
    private static let look = 0.03, sample = 0.02
    private static let deepest = 96, mostSamples = 400

    private struct State { var busySince: Double?; var turn = 0; var active = true }
    private let state = OSAllocatedUnfairLock(initialState: State(busySince: CACurrentMediaTime()))
    private let awake = DispatchSemaphore(value: 0)
    private var main: thread_t = 0
    private var stackTop: UInt = 0, stackBottom: UInt = 0
    /// One long row of addresses, set aside from the start: nothing may be allocated while the main
    /// thread is held, as it may have been holding the allocator's lock.
    private let addresses = UnsafeMutablePointer<UInt>.allocate(capacity: deepest*mostSamples)
    private let depths = UnsafeMutablePointer<Int>.allocate(capacity: mostSamples)

    /// From the main thread, as early in launch as can be: launch itself is the first long turn.
    @MainActor func start() {
        #if arch(arm64)
        guard main == 0 else { return }
        main = mach_thread_self()
        let thread = pthread_self()
        stackTop = UInt(bitPattern: pthread_get_stackaddr_np(thread))
        stackBottom = stackTop-UInt(pthread_get_stacksize_np(thread))
        // The run loop says when it wakes and when, everything done and drawn, it's about to sleep.
        let woke = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.entry.rawValue, true, .min) { [state] _, _ in
            let now = CACurrentMediaTime()
            state.withLock { if $0.busySince == nil { $0.busySince = now; $0.turn += 1 } }
        }
        let rests = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [state] _, _ in
            state.withLock { $0.busySince = nil }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), woke, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), rests, .commonModes)
        let watcher = Thread { [self] in watch() }
        watcher.name = "Rise.MainThreadWatch"; watcher.qualityOfService = .userInteractive
        watcher.start()
        #endif
    }
    /// Away from the foreground there's nobody to keep waiting, and the system suspends the app mid-turn.
    func setActive(_ active: Bool) {
        let resumed = state.withLock { state in
            defer { state.active = active }
            guard active, !state.active else { return false }
            // Coming back is a turn of its own, already under way.
            state.busySince = CACurrentMediaTime(); state.turn += 1
            return true
        }
        if resumed { awake.signal() }
    }

    #if arch(arm64)
    private func watch() {
        // Once without holding it, so everything the reading needs from Swift's runtime is there by then.
        _ = readStack(into: addresses, holding: false)
        while true {
            let now = state.withLock { $0 }
            guard now.active else { awake.wait(); continue }
            guard let since = now.busySince, CACurrentMediaTime()-since >= Self.look else { Thread.sleep(forTimeInterval: Self.look); continue }
            follow(turn: now.turn, since: since)
        }
    }
    /// Reads the busy turn's stack until it ends, less often the longer it goes on.
    private func follow(turn: Int, since: Double) {
        var count = 0, last = CACurrentMediaTime(), pause = Self.sample
        while true {
            let now = state.withLock { $0 }
            guard now.active, now.turn == turn, now.busySince == since else { break }
            if count < Self.mostSamples { depths[count] = readStack(into: addresses+count*Self.deepest); count += 1 }
            if count == 200 { pause *= 5 }
            last = CACurrentMediaTime()
            Thread.sleep(forTimeInterval: pause)
        }
        let ended = CACurrentMediaTime(), took = (ended-since)*1000
        guard took >= Self.shortest, count > 0 else { return }
        // Suspended with the app partway, it would look like a freeze as long as the app was away.
        guard ended-last < 5 else { return }
        report(samples: count, took: took)
    }

    /// The return addresses of the calls the main thread is in, innermost first. It's held for a few
    /// microseconds, and nothing here takes a lock or allocates until it's let go.
    private func readStack(into row: UnsafeMutablePointer<UInt>, holding: Bool = true) -> Int {
        guard !holding || thread_suspend(main) == KERN_SUCCESS else { return 0 }
        var registers = arm_thread_state64_t()
        var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size/MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &registers) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(size)) { thread_get_state(main, ARM_THREAD_STATE64, $0, &size) }
        }
        var depth = 0
        if read == KERN_SUCCESS {
            // Signed return addresses keep their signature in the top bits.
            let mask: UInt = 0x7F_FFFF_FFFF
            row[0] = UInt(registers.__pc) & mask
            row[1] = UInt(registers.__lr) & mask
            depth = 2
            var frame = UInt(registers.__fp)
            while depth < Self.deepest, frame > stackBottom, frame+16 <= stackTop, frame & 7 == 0,
                  let saved = UnsafePointer<UInt>(bitPattern: frame) {
                let next = saved[0], address = saved[1] & mask
                if address == 0 { break }
                row[depth] = address; depth += 1
                guard next > frame else { break }
                frame = next
            }
        }
        if holding { thread_resume(main) }
        return depth
    }

    /// Its stacks, those the same counted together, in a table of frames as many share most of theirs.
    private func report(samples: Int, took: Double) {
        var seen: [[UInt]: Int] = [:]
        for index in 0..<samples {
            var stack = Array(UnsafeBufferPointer(start: addresses+index*Self.deepest, count: depths[index]))
            // Whether a function had saved its caller's address yet, it's there once or twice.
            if stack.count > 2, stack[1] == stack[2] { stack.remove(at: 1) }
            seen[stack, default: 0] += 1
        }
        var table: [UInt: Int] = [:], frames: [String] = []
        let stacks = seen.sorted { $0.value > $1.value }.prefix(60).map { stack, count in
            let places = stack.map { address -> Int in
                if let place = table[address] { return place }
                table[address] = frames.count; frames.append(Self.describe(address))
                return frames.count-1
            }
            return "[\(count),[\(places.map(String.init).joined(separator: ","))]]"
        }
        RiseLog.note(.hang, "main", ["took": took, "began": RiseLog.elapsed-took, "samples": samples, "of": seen.count,
            "frames": RawLogValue(json: "["+frames.map(\.json).joined(separator: ",")+"]"),
            "stacks": RawLogValue(json: "["+stacks.joined(separator: ",")+"]")])
    }
    /// The library an address is in and how far, and the function if the library says.
    private static func describe(_ address: UInt) -> String {
        var info = Dl_info()
        guard let pointer = UnsafeRawPointer(bitPattern: address), dladdr(pointer, &info) != 0, let base = info.dli_fbase else {
            return "0x"+String(address, radix: 16)
        }
        let image = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "?" } ?? "?"
        let place = "\(image)+0x\(String(address-UInt(bitPattern: base), radix: 16))"
        guard let name = info.dli_sname, let start = info.dli_saddr else { return place }
        return "\(place) \(String(cString: name)) + \(address-UInt(bitPattern: start))"
    }
    #endif

    /// The app's own code: its identity, for matching symbols to the build.
    static let binary: (name: String, uuid: String) = {
        for index in 0..<_dyld_image_count() {
            guard let header = _dyld_get_image_header(index), header.pointee.filetype == MH_EXECUTE else { continue }
            let name = _dyld_get_image_name(index).map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "?" } ?? "?"
            var command = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
            for _ in 0..<header.pointee.ncmds {
                let load = command.assumingMemoryBound(to: load_command.self).pointee
                if load.cmd == LC_UUID { return (name, UUID(uuid: command.assumingMemoryBound(to: uuid_command.self).pointee.uuid).uuidString) }
                command = command.advanced(by: Int(load.cmdsize))
            }
        }
        return ("?", "")
    }()
}
