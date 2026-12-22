import OSLog
import UIKit

/// Send Logs: everything Rise has kept about how it's been running, zipped and sent to the server
/// the build was made for, where `scripts/ios-logs.py` picks it up. See docs/iOSLogs.md.
enum LogSender {
    enum Failure: LocalizedError {
        case notSetUp, refused(Int, String)
        var errorDescription: String? {
            switch self {
            case .notSetUp: "This build has nowhere to send logs."
            case .refused(let status, let reason): reason.isEmpty ? "The server answered \(status)." : reason
            }
        }
    }

    /// Sends the logs with `facts`, what's true of the browser now, and returns what they're called on the server.
    static func send(facts: Data) async throws -> String {
        guard let destination = LogDestination.current else { throw Failure.notSetUp }
        let started = Date()
        let folder = URL.temporaryDirectory.appendingPathComponent("RiseLogs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        PopupLogStore.shared.flush()
        let package = try await gather(in: folder, facts: facts)
        let bytes = (try? package.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        var request = URLRequest(url: destination.url, timeoutInterval: 120)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(destination.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        request.setValue(Bundle.main.infoDictionary?["CFBundleVersion"] as? String, forHTTPHeaderField: "X-Rise-Build")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.upload(for: request, fromFile: package)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let answer = try? JSONDecoder().decode([String: String].self, from: data)
        guard status == 200 else { throw Failure.refused(status, answer?["error"] ?? "") }
        RiseLog.note(.app, "logs sent", ["bytes": bytes, "took": Date().timeIntervalSince(started)*1000])
        return answer?["name"] ?? ""
    }

    /// A folder with a copy of each log, zipped.
    private static func gather(in folder: URL, facts: Data) async throws -> URL {
        let app = await LogFile.shared.files()
        return try await Task.detached(priority: .userInitiated) {
            let manager = FileManager.default, logs = folder.appendingPathComponent("logs", isDirectory: true)
            try manager.createDirectory(at: logs, withIntermediateDirectories: true)
            try facts.write(to: logs.appendingPathComponent("info.json"))
            func add(_ files: [URL], as name: String) throws {
                let place = logs.appendingPathComponent(name, isDirectory: true)
                try manager.createDirectory(at: place, withIntermediateDirectories: true)
                // One rotated away meanwhile is no reason to send nothing.
                for file in files { try? manager.copyItem(at: file, to: place.appendingPathComponent(file.lastPathComponent)) }
            }
            func all(in folder: URL) -> [URL] { (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
            try add(app, as: "app")
            try add(all(in: MetricReports.folder), as: "metrics")
            try add(all(in: PopupLogStore.directory), as: "popups")
            for name in ["Summarise", "Panels"] { try add(all(in: URL.cachesDirectory.appendingPathComponent(name)), as: name.lowercased()) }
            try? systemLog().write(to: logs.appendingPathComponent("system.log"))
            // Foundation zips a folder for anything that asks for one to upload.
            var package: Result<URL, Error> = .failure(CocoaError(.fileWriteUnknown)), failure: NSError?
            NSFileCoordinator().coordinate(readingItemAt: logs, options: .forUploading, error: &failure) { zipped in
                package = Result {
                    let kept = folder.appendingPathComponent("logs.zip")
                    try manager.copyItem(at: zipped, to: kept)
                    return kept
                }
            }
            if let failure { throw failure }
            return try package.get()
        }.value
    }

    /// What this run has put in the system's log, WebKit's and UIKit's lines with Rise's own. Reading
    /// it back can be slow, so it stops after a while; the last hour is what matters most.
    private static func systemLog() throws -> Data {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let entries = try store.getEntries(at: store.position(date: Date().addingTimeInterval(-3600)))
        let deadline = Date().addingTimeInterval(12)
        let stamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        var text = "", count = 0
        for case let entry as OSLogEntryLog in entries {
            let level = switch entry.level {
            case .debug: "debug"
            case .info: "info"
            case .notice: "notice"
            case .error: "error"
            case .fault: "fault"
            default: "-"
            }
            text += "\(entry.date.formatted(stamp)) \(level) \(entry.sender) [\(entry.subsystem):\(entry.category)] \(entry.composedMessage)\n"
            count += 1
            if count >= 150_000 || count.isMultiple(of: 500) && Date() > deadline { text += "— cut short after \(count) lines\n"; break }
        }
        return Data(text.utf8)
    }
}

/// Says how sending the logs is going.
@MainActor final class LogSendingToast: Toast {
    init() {
        super.init(message: "Sending logs…", motionName: "logs-toast")
        symbol.setLoading(name: "logs-sending")
    }
    required init?(coder: NSCoder) { fatalError() }

    func finish(_ failure: Error?) {
        guard !dismissed else { return }
        let offline = (failure as? URLError).map { [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains($0.code) } ?? false
        setMessage(failure == nil ? "Logs sent" : offline ? "No connection to send logs" : "Couldn’t send logs")
        if failure == nil {
            symbol.setGlyph(UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), name: "logs-sent")
        } else { symbol.setGlyph(UIImage(named: "GitHubToastError"), name: "logs-failed") }
        UINotificationFeedbackGenerator().notificationOccurred(failure == nil ? .success : .error)
        accessibilityLabel = label.text
        UIAccessibility.post(notification: .announcement, argument: label.text)
        leave(after: failure == nil ? 2.5 : 4, afterDrag: 2.5)
    }
}
