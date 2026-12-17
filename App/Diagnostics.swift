import Foundation
import MetricKit
import UserNotifications

/// Collects crash and hang reports from iOS (MetricKit) on the device, so problems can be
/// found and fixed. Nothing is uploaded: the user can view and share the reports in
/// Settings › Advanced › Crash reports.
final class DiagnosticsCollector: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = DiagnosticsCollector()

    struct Report: Codable, Identifiable, Hashable {
        var id: UUID = UUID()
        var date: Date
        var kind: String
        var summary: String
        var json: String
    }

    private let queue = DispatchQueue(label: "smartcode.diagnostics")
    private var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("diagnostics.json")
    }

    func start() {
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var new: [Report] = []
        for payload in payloads {
            let json = String(data: payload.jsonRepresentation(), encoding: .utf8) ?? "{}"
            for crash in payload.crashDiagnostics ?? [] {
                let reason = [crash.exceptionType.map { "exception \($0)" }, crash.signal.map { "signal \($0)" },
                              crash.terminationReason].compactMap { $0 }.joined(separator: " · ")
                new.append(Report(date: payload.timeStampEnd, kind: "Crash",
                                  summary: "\(crash.metaData.applicationBuildVersion) – \(reason)", json: json))
            }
            for hang in payload.hangDiagnostics ?? [] {
                new.append(Report(date: payload.timeStampEnd, kind: "Hang",
                                  summary: hang.hangDuration.formatted(), json: json))
            }
            for cpu in payload.cpuExceptionDiagnostics ?? [] {
                new.append(Report(date: payload.timeStampEnd, kind: "CPU",
                                  summary: cpu.totalCPUTime.formatted(), json: json))
            }
            for disk in payload.diskWriteExceptionDiagnostics ?? [] {
                new.append(Report(date: payload.timeStampEnd, kind: "Disk",
                                  summary: disk.totalWritesCaused.formatted(), json: json))
            }
        }
        guard !new.isEmpty else { return }
        queue.async {
            var all = self.loadSync()
            all.insert(contentsOf: new, at: 0)
            self.saveSync(Array(all.prefix(30)))
        }
    }

    func load() -> [Report] { queue.sync { loadSync() } }

    func clear() { queue.sync { try? FileManager.default.removeItem(at: url) } }

    private func loadSync() -> [Report] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Report].self, from: data)) ?? []
    }

    private func saveSync(_ reports: [Report]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(reports) {
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }
}

/// Opens the chat of a tapped "answer finished" notification.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationRouter()
    @MainActor var onOpenThread: ((UUID) -> Void)?

    func start() { UNUserNotificationCenter.current().delegate = self }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let raw = response.notification.request.content.userInfo["thread"] as? String,
              let id = UUID(uuidString: raw) else { return }
        await MainActor.run { onOpenThread?(id) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // In the foreground the chat itself shows the answer.
        []
    }
}
