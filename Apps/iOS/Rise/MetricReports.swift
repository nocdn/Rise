import Foundation
import MetricKit

/// The system's own reports about the app, kept for Send Logs: a crash's stacks, hangs and heavy
/// processor or disk use as iOS saw them, handed over at the next launch, and each day's totals
/// for launches, scrolling, memory and why the app was ended.
final class MetricReports: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = MetricReports()
    static let folder = URL.applicationSupportDirectory.appendingPathComponent("RiseDiagnostics/Metrics", isDirectory: true)
    private static let kept = 30
    private let queue = DispatchQueue(label: "Rise.MetricReports", qos: .utility)

    func start() { MXMetricManager.shared.add(self) }
    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads { save(payload.jsonRepresentation(), as: "day", from: payload.timeStampBegin) }
    }
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            save(payload.jsonRepresentation(), as: "diagnostic", from: payload.timeStampBegin)
            RiseLog.note(.metric, "diagnostic", ["crashes": payload.crashDiagnostics?.count ?? 0, "hangs": payload.hangDiagnostics?.count ?? 0,
                "cpu": payload.cpuExceptionDiagnostics?.count ?? 0, "disk": payload.diskWriteExceptionDiagnostics?.count ?? 0])
        }
    }
    private func save(_ data: Data, as kind: String, from date: Date) {
        queue.async {
            let manager = FileManager.default
            var folder = Self.folder
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
            let name = "\(Int(date.timeIntervalSince1970))-\(kind)-\(UUID().uuidString.prefix(4)).json"
            try? data.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let files = ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
            for old in files.dropLast(Self.kept) { try? manager.removeItem(at: old) }
        }
    }
}
