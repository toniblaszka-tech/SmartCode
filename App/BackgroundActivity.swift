import Foundation
import UIKit
import BackgroundTasks
import Network
import UserNotifications

/// Keeps answers running while the user switches to another app.
///
/// Three layers, best first:
/// 1. iOS 26 continued processing task (system progress UI, runs for minutes) – only when the
///    installed bundle ID matches a permitted identifier (sideloading may change the ID).
/// 2. A classic background task (about 30 seconds of extra time).
/// 3. If iOS still suspends the app, the chat resumes the answer when the app is opened again
///    (see `ChatViewModel.resumeInterruptedIfNeeded`).
@MainActor
final class BackgroundActivity {
    static let shared = BackgroundActivity()

    private var active: Set<UUID> = []
    private var progress: [UUID: Int] = [:]
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var continuedTask: AnyObject?
    private var continuedSubmitted = false

    /// Starts protecting one generation. Call `end` when it finishes, fails or is cancelled.
    func begin(_ id: UUID, title: String) {
        active.insert(id)
        progress[id] = 0
        startBackgroundTaskIfNeeded()
        if #available(iOS 26.0, *) { startContinuedTaskIfPossible(title: title) }
    }

    /// Reports progress (e.g. characters received) so iOS sees the work is not stuck.
    func report(_ id: UUID, amount: Int) {
        guard active.contains(id) else { return }
        progress[id] = amount
        if #available(iOS 26.0, *) { updateContinuedProgress() }
    }

    func end(_ id: UUID) {
        active.remove(id)
        progress[id] = nil
        guard active.isEmpty else { return }
        if #available(iOS 26.0, *) { finishContinuedTask(success: true) }
        endBackgroundTask()
    }

    var isWorking: Bool { !active.isEmpty }

    // MARK: Classic background time

    private func startBackgroundTaskIfNeeded() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "SmartCode answer") { [weak self] in
            // Time is up: iOS will suspend the app. The answer resumes when the app returns.
            Task { @MainActor in self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    // MARK: Continued processing (iOS 26+)

    /// The identifier prefix allowed by Info.plist (`<bundle id>.generation.*`).
    nonisolated static func permittedIdentifier(bundleID: String, permitted: [String], suffix: String) -> String? {
        let candidate = "\(bundleID).generation.\(suffix)"
        for pattern in permitted {
            if pattern == candidate { return candidate }
            if pattern.hasSuffix("*"), candidate.hasPrefix(String(pattern.dropLast())) { return candidate }
        }
        return nil
    }

    @available(iOS 26.0, *)
    private func startContinuedTaskIfPossible(title: String) {
        guard continuedTask == nil, !continuedSubmitted, UIApplication.shared.applicationState == .active else { return }
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        guard let bundleID = Bundle.main.bundleIdentifier,
              let identifier = Self.permittedIdentifier(bundleID: bundleID, permitted: permitted,
                                                        suffix: String(UUID().uuidString.prefix(8)).lowercased()) else { return }
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in BackgroundActivity.shared.attach(task) }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title,
                                                       subtitle: String(localized: "Writing the answer…"))
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
            continuedSubmitted = true
        } catch {
            // Not allowed or system busy: the classic background task and resume still apply.
        }
    }

    @available(iOS 26.0, *)
    private func attach(_ task: BGContinuedProcessingTask) {
        continuedSubmitted = false
        guard !active.isEmpty else {
            task.setTaskCompleted(success: true)
            return
        }
        continuedTask = task
        task.progress.totalUnitCount = 100
        task.progress.completedUnitCount = 1
        task.expirationHandler = {
            Task { @MainActor in BackgroundActivity.shared.continuedTask = nil }
        }
        updateContinuedProgress()
    }

    @available(iOS 26.0, *)
    private func updateContinuedProgress() {
        guard let task = continuedTask as? BGContinuedProcessingTask else { return }
        // Answers have no known length; approach 95 % as text arrives.
        let chars = progress.values.reduce(0, +)
        let fraction = 1 - exp(-Double(chars) / 4_000)
        let units = Int64(max(1, min(95, Int(fraction * 95))))
        if units > task.progress.completedUnitCount { task.progress.completedUnitCount = units }
    }

    @available(iOS 26.0, *)
    private func finishContinuedTask(success: Bool) {
        guard let task = continuedTask as? BGContinuedProcessingTask else { return }
        task.progress.completedUnitCount = 100
        task.setTaskCompleted(success: success)
        continuedTask = nil
    }
}

/// Live network state for the UI (offline banner, automatic resume).
@Observable
@MainActor
final class NetworkMonitor {
    static let shared = NetworkMonitor()
    private(set) var isOnline = true
    private(set) var isExpensive = false
    /// Called on the main actor whenever the connection comes back.
    var onReconnect: (() -> Void)?
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            let expensive = path.isExpensive
            Task { @MainActor in
                let monitor = NetworkMonitor.shared
                let wasOffline = !monitor.isOnline
                monitor.isOnline = online
                monitor.isExpensive = expensive
                if wasOffline && online { monitor.onReconnect?() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "smartcode.network"))
    }

    /// Waits up to `timeout` seconds for a connection.
    func waitUntilOnline(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !isOnline {
            if Date() > deadline || Task.isCancelled { return false }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return true
    }
}

/// Local notification when an answer finishes while SmartCode is in the background.
enum AnswerNotifier {
    @MainActor
    static func answerFinished(chatTitle: String, preview: String, threadID: UUID, enabled: Bool) {
        guard enabled, UIApplication.shared.applicationState != .active else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = chatTitle.isEmpty ? "SmartCode" : chatTitle
            content.body = String(MarkdownPlain.strip(preview).prefix(180))
            content.sound = .default
            content.threadIdentifier = threadID.uuidString
            content.userInfo = ["thread": threadID.uuidString]
            try? await center.add(UNNotificationRequest(identifier: "answer-\(threadID.uuidString)", content: content, trigger: nil))
        }
    }
}

enum MarkdownPlain {
    /// Very small Markdown → plain text for notification previews.
    static func strip(_ text: String) -> String {
        var t = text
        if let fence = t.range(of: "```") { t = String(t[..<fence.lowerBound]) + "…" }
        for token in ["**", "__", "`", "#", "> "] { t = t.replacingOccurrences(of: token, with: "") }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
