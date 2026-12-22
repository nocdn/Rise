import Foundation
import QuartzCore
import WebKit

/// Where Send Logs sends to. Only a build made with `scripts/ios-ota.py` has one, so any other, the
/// App Store's included, keeps no log, watches nothing and has no Send Logs. See docs/iOSLogs.md.
struct LogDestination: Sendable {
    let url: URL
    let token: String
    static let current: LogDestination? = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let token = info["RiseLogsToken"] as? String, !token.isEmpty,
              let url = (info["RiseLogsURL"] as? String).flatMap(URL.init(string:)), url.scheme == "https" else { return nil }
        return LogDestination(url: url, token: token)
    }()
}

/// Something a log line can say of an event.
protocol LogValue: Sendable { var json: String { get } }
extension Int: LogValue { var json: String { String(self) } }
extension Bool: LogValue { var json: String { self ? "true" : "false" } }
extension Double: LogValue {
    /// To a hundredth, which is as fine as a millisecond measurement means anything.
    var json: String { isFinite ? String((self*100).rounded()/100) : "null" }
}
extension String: LogValue {
    var json: String {
        var text = "\""
        for scalar in unicodeScalars {
            switch scalar {
            case "\"": text += "\\\""
            case "\\": text += "\\\\"
            case "\n": text += "\\n"
            case "\u{0}"..."\u{1F}": text += String(format: "\\u%04x", scalar.value)
            default: text.unicodeScalars.append(scalar)
            }
        }
        return text+"\""
    }
}
/// JSON already written, for what isn't a single value.
struct RawLogValue: LogValue { let json: String }

/// What Rise does and how long it takes, kept on the phone as it happens: a JSON object a line, with
/// when, how far into the run, which run, and what. Private tabs' addresses are never written, and
/// other addresses lose their queries' values and anything that looks like a secret (`PopupLogURL`).
enum RiseLog {
    enum Area: String, Sendable {
        case app, launch, page, tabs, session, previews, sync, panel, touch, hang, work, sample, network, downloads, metric
    }
    static let isOn = LogDestination.current != nil
    static let runID = String(UUID().uuidString.prefix(8))
    /// When the process started, on the clock `CACurrentMediaTime` reads, so launch counts from the tap on the icon's
    /// process being made rather than from the first of Rise's own code.
    static let processStarted: CFTimeInterval = {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0 else { return CACurrentMediaTime() }
        let started = info.kp_proc.p_starttime
        let wall = Double(started.tv_sec)+Double(started.tv_usec)/1_000_000
        return CACurrentMediaTime()-max(0, Date().timeIntervalSince1970-wall)
    }()
    /// Milliseconds since the process started.
    static var elapsed: Double { (CACurrentMediaTime()-processStarted)*1000 }

    static func note(_ area: Area, _ name: String, _ details: @autoclosure () -> [String: any LogValue] = [:]) {
        guard isOn else { return }
        let details = details()
        var line = "{\"t\":\(String(format: "%.3f", Date().timeIntervalSince1970)),\"ms\":\(elapsed.json),\"run\":\"\(runID)\",\"area\":\"\(area.rawValue)\",\"name\":\(name.json)"
        for key in details.keys.sorted() { line += ",\(key.json):\(details[key]!.json)" }
        LogFile.shared.append(line+"}")
    }
    /// Notes how long something took, if it took at least `least` milliseconds.
    @discardableResult static func timed<T>(_ area: Area, _ name: String, least: Double = 0,
                                            _ details: @autoclosure () -> [String: any LogValue] = [:], _ body: () throws -> T) rethrows -> T {
        guard isOn else { return try body() }
        let started = CACurrentMediaTime()
        defer {
            let took = (CACurrentMediaTime()-started)*1000
            if took >= least { note(area, name, details().merging(["took": took]) { $1 }) }
        }
        return try body()
    }
    /// An address as the log may have it: nothing of a private tab's.
    static func address(_ url: URL?, isPrivate: Bool = false) -> String {
        isPrivate ? "private" : PopupLogURL.describe(url) ?? "none"
    }
}

/// Work on the main thread that's too frequent to note each time: how often it ran, for how long
/// altogether and at its longest, noted with each sample of the app's performance.
@MainActor enum WorkMeter {
    private static var work: [String: (count: Int, total: Double, longest: Double)] = [:]
    static func measure<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        guard RiseLog.isOn else { return try body() }
        let started = CACurrentMediaTime()
        defer {
            let took = (CACurrentMediaTime()-started)*1000
            var entry = work[name] ?? (0, 0, 0)
            entry.count += 1; entry.total += took; entry.longest = max(entry.longest, took)
            work[name] = entry
        }
        return try body()
    }
    static func flush() {
        guard !work.isEmpty else { return }
        let entries = work.sorted { $0.key < $1.key }.map {
            "\($0.key.json):{\"count\":\($0.value.count),\"total\":\($0.value.total.json),\"longest\":\($0.value.longest.json)}"
        }
        work = [:]
        RiseLog.note(.work, "main", ["work": RawLogValue(json: "{"+entries.joined(separator: ",")+"}")])
    }
}

/// The log's files, oldest first: about 24 MB at most, over a week's use, out of backups. Each line
/// is written as it comes, off the main thread, so a crash or a force quit loses nothing before it.
final class LogFile: @unchecked Sendable {
    static let shared = LogFile()
    static let folder = URL.applicationSupportDirectory.appendingPathComponent("RiseDiagnostics/App", isDirectory: true)
    private static let largest = 4*1024*1024, kept = 6
    private let queue = DispatchQueue(label: "Rise.Log", qos: .utility)
    private var handle: FileHandle?, size = 0

    func append(_ line: String) {
        queue.async { [self] in
            guard let data = (line+"\n").data(using: .utf8), let handle = open(for: data.count) else { return }
            do { try handle.write(contentsOf: data); size += data.count } catch { self.handle = nil }
        }
    }
    /// The files as they stand, everything asked for before now in them.
    func files() async -> [URL] {
        await withCheckedContinuation { done in queue.async { done.resume(returning: Self.list()) } }
    }
    private static func list() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    /// A run goes on in the last file until it's full. A line cut short by a crash ends there.
    private func open(for bytes: Int) -> FileHandle? {
        if let handle, size+bytes <= Self.largest { return handle }
        let manager = FileManager.default
        do {
            let resumed = handle == nil ? Self.list().last : nil
            try handle?.close(); handle = nil
            var folder = Self.folder
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            var file = folder.appendingPathComponent("app-\(String(format: "%.0f", Date().timeIntervalSince1970*1000)).jsonl")
            size = 0
            if let resumed, let length = try resumed.resourceValues(forKeys: [.fileSizeKey]).fileSize, length+bytes+1 <= Self.largest {
                file = resumed; size = length
            } else {
                guard manager.createFile(atPath: file.path, contents: nil,
                                         attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else { return nil }
            }
            let opened = try FileHandle(forWritingTo: file)
            try opened.seekToEnd()
            if size > 0 { try opened.write(contentsOf: Data([10])); size += 1 }
            handle = opened
            for old in Self.list().dropLast(Self.kept) { try manager.removeItem(at: old) }
            return opened
        } catch { handle = nil; return nil }
    }
}
