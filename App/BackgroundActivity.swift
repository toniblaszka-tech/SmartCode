import Foundation
import Observation
import UIKit
import BackgroundTasks
import Network
import UserNotifications

/// Callers from before the BackgroundTaskManager keep working.
typealias BackgroundActivity = BackgroundTaskManager

/// Central manager for running AI work (answers, DeepSearch, agents, files), independent of any view.
///
/// Layers, best first:
/// 1. Server-side jobs: OpenAI background responses (API key) and Worker Server research jobs keep running when
///    iOS suspends SmartCode; the app resumes the stream from the last received event (no new request).
/// 2. iOS 26 continued processing task: system progress in the Dynamic Island while the app is in the background.
///    It now reports progress continuously (also while researching or while a reasoning model thinks), shows the
///    real phase and ends with the real outcome – "failed" only for a final failure.
/// 3. A classic background task (about 30 seconds) on older iOS versions.
/// 4. If iOS still suspends the app, the work is marked as interrupted – not failed – and continues on return.
@Observable
@MainActor
final class BackgroundTaskManager {
    static let shared = BackgroundTaskManager()

    enum State: String, Codable {
        case waiting, processing, researching, generating, reconnecting, completed, failed, cancelled, interrupted

        var title: String {
            switch self {
            case .waiting: return String(localized: "Waiting")
            case .processing: return String(localized: "Processing")
            case .researching: return String(localized: "Researching")
            case .generating: return String(localized: "Writing the answer")
            case .reconnecting: return String(localized: "Reconnecting")
            case .completed: return String(localized: "Completed")
            case .failed: return String(localized: "Failed")
            case .cancelled: return String(localized: "Cancelled by you")
            case .interrupted: return String(localized: "Paused – continues when SmartCode is open")
            }
        }

        var isFinal: Bool { [.completed, .failed, .cancelled].contains(self) }
    }

    enum Kind: String, Codable { case answer, research, agents, coding, file }

    struct Job: Identifiable, Equatable {
        let id: UUID
        var threadID: UUID?
        var title: String
        var kind: Kind
        var state: State
        var detail: String?
        var startedAt: Date
        var endedAt: Date?
        var characters = 0
        var discovered = 0
        var fetched = 0
        var reconnects = 0
        var serverJobID: String?
        var reason: String?
        /// Last real event of the work (stream event, research progress) – a running timer is no evidence.
        var clock: ActivityClock?
        var elapsed: TimeInterval { (endedAt ?? Date()).timeIntervalSince(startedAt) }
        var lastActivity: Date { clock?.last ?? startedAt }
        static func == (a: Job, b: Job) -> Bool {
            a.id == b.id && a.state == b.state && a.characters == b.characters && a.discovered == b.discovered
                && a.fetched == b.fetched && a.reconnects == b.reconnects && a.endedAt == b.endedAt && a.serverJobID == b.serverJobID
                && a.detail == b.detail && a.reason == b.reason && a.title == b.title
        }
    }

    /// Running and recently finished jobs (diagnostics).
    private(set) var jobs: [Job] = []
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var continuedTask: AnyObject?
    private var continuedSubmitted = false
    private var heartbeat: Task<Void, Never>?
    private var continuedUnits: Int64 = 0

    // MARK: Per-chat status for the sidebar

    /// What the sidebar shows next to a chat. Changes only when a state changes (never per streamed character),
    /// so the chat list isn't redrawn while answers stream.
    enum ChatActivity: String, Codable, Equatable {
        /// Waiting, or interrupted by iOS (continues on return – not a failure).
        case queued
        case working
        case research
        /// The chat waits for the user (tool permission, provider switch, prompt review).
        case approval
        /// A finished answer the user hasn't opened yet.
        case unread
        case failed
    }

    private(set) var chatActivity: [UUID: ChatActivity] = [:]
    /// Whether a chat is on screen right now (set by AppState): an answer finished there is already read.
    @ObservationIgnored var isVisible: ((UUID) -> Bool)?
    @ObservationIgnored private var approvals = Set<UUID>()
    @ObservationIgnored private var readAt: [UUID: Date] = [:]
    private static let finishedKey = "smartcode.chatActivity.finished"

    /// The chat was opened: its finished/failed mark goes away.
    func markRead(_ threadID: UUID?) {
        guard let threadID else { return }
        readAt[threadID] = Date()
        syncActivity(threadID)
    }

    /// A chat waits for / no longer waits for the user's decision.
    func setNeedsApproval(_ threadID: UUID?, _ needed: Bool) {
        guard let threadID else { return }
        if needed { approvals.insert(threadID) } else { approvals.remove(threadID) }
        syncActivity(threadID)
    }

    private func syncActivity(_ threadID: UUID?) {
        guard let threadID else { return }
        var next: ChatActivity?
        if approvals.contains(threadID) {
            next = .approval
        } else if let job = jobs.first(where: { $0.threadID == threadID }) {   // newest first
            let seen = (readAt[threadID] ?? .distantPast) >= (job.endedAt ?? .distantFuture)
            switch job.state {
            case .waiting, .interrupted: next = .queued
            case .researching: next = .research
            case .processing, .generating, .reconnecting: next = .working
            case .completed: next = seen ? nil : .unread
            case .failed: next = seen ? nil : .failed
            case .cancelled: next = nil
            }
        } else if (readAt[threadID] ?? .distantPast) > .distantPast {
            next = nil
        } else {
            next = chatActivity[threadID].flatMap { [.unread, .failed].contains($0) ? $0 : nil }
        }
        guard chatActivity[threadID] != next else { return }
        chatActivity[threadID] = next
        saveFinished()
    }

    /// Unread and failed marks survive an app restart (running states come back from the real work).
    private func saveFinished() {
        let finished = chatActivity.filter { $0.value == .unread || $0.value == .failed }
            .reduce(into: [String: String]()) { $0[$1.key.uuidString] = $1.value.rawValue }
        UserDefaults.standard.set(finished, forKey: Self.finishedKey)
    }

    private func loadFinished() {
        let raw = UserDefaults.standard.dictionary(forKey: Self.finishedKey) as? [String: String] ?? [:]
        for (key, value) in raw {
            if let id = UUID(uuidString: key), let a = ChatActivity(rawValue: value) { chatActivity[id] = a }
        }
    }

    init() { loadFinished() }

    var activeJobs: [Job] { jobs.filter { !$0.state.isFinal && $0.state != .interrupted } }
    var isWorking: Bool { !activeJobs.isEmpty }

    // MARK: Lifecycle of one job

    /// Starts protecting one piece of work. Call `end` with the real outcome when it finishes.
    func begin(_ id: UUID, title: String, threadID: UUID? = nil, kind: Kind = .answer, clock: ActivityClock? = nil) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { jobs.remove(at: i) }
        var job = Job(id: id, threadID: threadID, title: title, kind: kind, state: .processing, startedAt: Date())
        job.clock = clock
        jobs.insert(job, at: 0)
        if jobs.count > 40 { jobs.removeLast(jobs.count - 40) }
        syncActivity(threadID)
        startBackgroundTaskIfNeeded()
        if #available(iOS 26.0, *) { startContinuedTaskIfPossible(title: title) }
    }

    func update(_ id: UUID, state: State? = nil, detail: String? = nil, kind: Kind? = nil, serverJobID: String? = nil) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        if let state { jobs[i].state = state }
        if let detail { jobs[i].detail = detail }
        if let kind { jobs[i].kind = kind }
        if let serverJobID { jobs[i].serverJobID = serverJobID }
        if state != nil { syncActivity(jobs[i].threadID) }
        if #available(iOS 26.0, *) { refreshContinued() }
    }

    /// Reports streamed characters (the answer is growing).
    func report(_ id: UUID, amount: Int) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].characters = amount
        if jobs[i].state != .generating && amount > 0 { jobs[i].state = .generating; syncActivity(jobs[i].threadID) }
    }

    func research(_ id: UUID, discovered: Int, fetched: Int) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].discovered = discovered
        jobs[i].fetched = fetched
        if jobs[i].state != .researching { jobs[i].state = .researching; syncActivity(jobs[i].threadID) }
    }

    func noteReconnect(_ id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].reconnects += 1
        jobs[i].state = .reconnecting
        syncActivity(jobs[i].threadID)
    }

    /// Ends a job with its real outcome. Interrupted work (app suspended, connection lost) is not a failure.
    func end(_ id: UUID, outcome: State = .completed, reason: String? = nil) {
        if let i = jobs.firstIndex(where: { $0.id == id }) {
            if !jobs[i].state.isFinal { jobs[i].state = outcome }
            jobs[i].endedAt = Date()
            if let reason { jobs[i].reason = reason }
            // Finished while the user looks at this chat: nothing to mark as unread.
            if let t = jobs[i].threadID, isVisible?(t) == true { readAt[t] = Date() }
            syncActivity(jobs[i].threadID)
        }
        guard activeJobs.isEmpty else { return }
        if #available(iOS 26.0, *) { finishContinuedTask(success: outcome != .failed) }
        endBackgroundTask()
    }

    // MARK: Classic background time

    private func startBackgroundTaskIfNeeded() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "SmartCode work") { [weak self] in
            // Time is up: iOS will suspend the app. Running work resumes when the app returns.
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
            Task { @MainActor in BackgroundTaskManager.shared.attach(task) }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: State.processing.title)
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
        guard isWorking else {
            task.setTaskCompleted(success: true)
            return
        }
        continuedTask = task
        continuedUnits = 1
        task.progress.totalUnitCount = 1_000
        task.progress.completedUnitCount = 1
        task.expirationHandler = {
            // iOS takes the time back. The work is interrupted, not failed: it continues when SmartCode is open
            // (server-side jobs keep running). The system requires completing the task here.
            Task { @MainActor in
                let manager = BackgroundTaskManager.shared
                for job in manager.activeJobs { manager.update(job.id, state: .interrupted) }
                if let t = manager.continuedTask as? BGContinuedProcessingTask { t.setTaskCompleted(success: false) }
                manager.continuedTask = nil
                manager.heartbeat?.cancel()
            }
        }
        refreshContinued()
        // Checks every 1.5 s whether real events arrived (see refreshContinued) and updates the system UI.
        heartbeat?.cancel()
        heartbeat = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, self.continuedTask != nil, self.isWorking else { return }
                self.refreshContinued()
            }
        }
    }

    @available(iOS 26.0, *)
    private func refreshContinued() {
        guard let task = continuedTask as? BGContinuedProcessingTask, let job = activeJobs.first else { return }
        // Progress only moves with real events (text, search/reading progress, provider status such as
        // "searching the web"). Without any for 20 s it stands still – then iOS may end the task, which is
        // shown as interrupted and continued when SmartCode is open, never faked by a timer.
        let idle = Date().timeIntervalSince(job.lastActivity)
        if idle < 20 {
            let byText = 1 - exp(-Double(job.characters) / 4_000)
            let byPages = job.discovered > 0 ? Double(job.fetched) / Double(max(job.discovered, 20)) : 0
            let target = Int64(950 * max(byText, byPages * 0.9))
            continuedUnits = min(950, max(continuedUnits + 1, target))
            task.progress.completedUnitCount = continuedUnits
        }
        var subtitle = job.state.title
        if job.state == .researching, job.discovered > 0 {
            subtitle += " · " + String(localized: "\(job.fetched) of \(job.discovered) pages")
        }
        if idle >= 10 {
            subtitle += " · " + String(localized: "last activity \(Int(idle)) s ago")
        } else if job.characters > 0 {
            subtitle += " · " + String(localized: "\(job.characters) characters")
        }
        if activeJobs.count > 1 { subtitle += " · " + String(localized: "\(activeJobs.count) tasks") }
        task.updateTitle(job.title, subtitle: subtitle)
    }

    @available(iOS 26.0, *)
    private func finishContinuedTask(success: Bool) {
        heartbeat?.cancel()
        guard let task = continuedTask as? BGContinuedProcessingTask else { return }
        task.progress.completedUnitCount = 1_000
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

/// Local notifications when work finishes while SmartCode is in the background (each kind can be turned off).
enum AnswerNotifier {
    enum Category: String, CaseIterable {
        case answer, research, file, coding
    }

    @MainActor
    static func enabled(_ category: Category, settings: SettingsData) -> Bool {
        guard settings.notificationsEnabled else { return false }
        return !(settings.notificationsOff ?? []).contains(category.rawValue)
    }

    @MainActor
    static func finished(_ category: Category, chatTitle: String, preview: String, threadID: UUID, settings: SettingsData) {
        guard enabled(category, settings: settings), UIApplication.shared.applicationState != .active else { return }
        let title: String
        switch category {
        case .research: title = String(localized: "Your DeepSearch research is finished.")
        case .file: title = String(localized: "SmartCode created your file.")
        case .coding: title = String(localized: "Your coding task is finished.")
        case .answer: title = chatTitle.isEmpty ? "SmartCode" : chatTitle
        }
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.subtitle = category == .answer ? "" : chatTitle
            content.body = String(MarkdownPlain.strip(preview).prefix(180))
            content.sound = .default
            content.threadIdentifier = threadID.uuidString
            content.userInfo = ["thread": threadID.uuidString]
            try? await center.add(UNNotificationRequest(identifier: "\(category.rawValue)-\(threadID.uuidString)", content: content, trigger: nil))
        }
    }

    /// Kept for older call sites.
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

/// Time of the last real event (stream event, research progress) of a running task. Thread-safe.
final class ActivityClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date()
    var last: Date { lock.lock(); defer { lock.unlock() }; return date }
    func touch() { lock.lock(); date = Date(); lock.unlock() }
}
