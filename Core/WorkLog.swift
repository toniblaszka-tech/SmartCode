import Foundation

/// One step of an answer: what was really done, with its state and times. Written only by events of the running work.
public struct ActivityEntry: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case update, tool, file }

    public enum State: String, Codable, Sendable {
        case waiting, running, done, failed, cancelled
        /// The user has to allow it first.
        case approval
        public var isOpen: Bool { self == .waiting || self == .running || self == .approval }
    }

    public enum Stage: String, Codable, Sendable {
        case prompt, model, level, context, think, search, research, sources, plan, agent, summary, tool, file, check, write, reconnect, note

        /// One after the other: the next one ends the one before. Agents and tools end on their own.
        var isSequential: Bool {
            switch self {
            case .prompt, .model, .think, .search, .research, .plan, .summary, .check, .write, .reconnect: return true
            case .level, .context, .sources, .agent, .tool, .file, .note: return false
            }
        }
    }

    public var id: UUID
    public var kind: Kind
    public var title: String
    /// Arguments and result of a tool, or the reason of a failure.
    public var detail: String?
    public var path: String?
    public var failed: Bool
    public var date: Date
    /// nil in answers from before December 23, 2026: only the title is known.
    public var stage: Stage?
    public var state: State?
    public var endedAt: Date?
    /// Short facts beside the title: model, number of sources …
    public var note: String?
    /// Tells steps of the same stage apart (agent task, research phase) or says what is being written.
    public var key: String?

    public init(id: UUID = UUID(), kind: Kind, title: String, detail: String? = nil, path: String? = nil, failed: Bool = false, date: Date = Date(),
                stage: Stage? = nil, state: State? = nil, endedAt: Date? = nil, note: String? = nil, key: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.detail = detail; self.path = path; self.failed = failed; self.date = date
        self.stage = stage; self.state = state; self.endedAt = endedAt; self.note = note; self.key = key
    }

    /// Older and newer versions of the app write other fields: whatever is unknown is left out instead of losing the whole summary.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .update
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        failed = (try? c.decode(Bool.self, forKey: .failed)) ?? false
        date = try c.decode(Date.self, forKey: .date)
        stage = try? c.decodeIfPresent(Stage.self, forKey: .stage)
        state = try? c.decodeIfPresent(State.self, forKey: .state)
        endedAt = try? c.decodeIfPresent(Date.self, forKey: .endedAt)
        note = try? c.decodeIfPresent(String.self, forKey: .note)
        key = try? c.decodeIfPresent(String.self, forKey: .key)
    }

    public var current: State { state ?? (failed ? .failed : .done) }
    public var seconds: TimeInterval? { endedAt.map { max(0, $0.timeIntervalSince(date)) } }
}

/// Everything about the work on one answer: steps, real working time and outcome. Stored with the message.
public struct WorkLog: Codable, Hashable, Sendable {
    public enum Outcome: String, Codable, Sendable { case done, failed, cancelled, interrupted }

    public private(set) var steps: [ActivityEntry]
    public private(set) var startedAt: Date
    public private(set) var endedAt: Date?
    public private(set) var outcome: Outcome?
    /// Time in which nothing worked on the answer (app closed without a job on a server).
    public private(set) var paused: TimeInterval
    /// Last moment the work was certainly running; the end if the app is killed.
    public var aliveAt: Date

    static let maxSteps = 300
    /// Shorter than this, thinking is not worth a line of its own.
    static let shortestThought: TimeInterval = 0.7

    public init(startedAt: Date = Date()) {
        steps = []; self.startedAt = startedAt; paused = 0; aliveAt = startedAt
    }

    // MARK: Steps

    /// Begins a step. The sequential step before it is finished; the same step again just continues.
    @discardableResult
    public mutating func start(_ stage: ActivityEntry.Stage, title: String = "", detail: String? = nil, note: String? = nil, key: String? = nil,
                               state: ActivityEntry.State = .running, now: Date = Date()) -> UUID {
        let hasKeys = stage == .research || stage == .agent
        if hasKeys, var i = steps.lastIndex(where: { $0.stage == stage && $0.key == key }) {
            // Research goes back and forth between searching and reading: one line each, with the time spent on it.
            if steps[i].current != .running, state == .running {
                if stage.isSequential {
                    let id = steps[i].id
                    finishSequential(now: now)
                    i = steps.lastIndex(where: { $0.id == id }) ?? i
                }
                steps[i].date = now.addingTimeInterval(-(steps[i].seconds ?? 0))
                steps[i].endedAt = nil
                steps[i].state = .running
                steps[i].failed = false
            }
            if let note { steps[i].note = note }
            return steps[i].id
        }
        if !hasKeys, stage.isSequential, let i = steps.lastIndex(where: { $0.stage == stage && $0.current == .running }) {
            if let note { steps[i].note = note }
            return steps[i].id
        }
        // A finished answer that is only checked or combined stays; text between two tools does not count as the answer.
        if stage.isSequential || stage == .tool { finishSequential(now: now, keepsAnswer: stage == .check || stage == .summary) }
        return append(ActivityEntry(kind: stage == .tool || stage == .agent ? .tool : .update, title: title, detail: detail, date: now,
                                    stage: stage, state: state, note: note, key: key))
    }

    /// Something that happened at once (model chosen, sources arrived, file finished). Stands before the answer that is still being written.
    public mutating func mark(_ stage: ActivityEntry.Stage, title: String = "", detail: String? = nil, note: String? = nil, path: String? = nil,
                              key: String? = nil, now: Date = Date()) {
        if stage == .note, steps.last(where: { $0.stage == .note })?.title == title { return }
        if stage == .sources, let i = steps.lastIndex(where: { $0.stage == .sources }) { steps[i].note = note; steps[i].detail = detail; return }
        let e = ActivityEntry(kind: stage == .file ? .file : .update, title: title, detail: detail, path: path, date: now,
                              stage: stage, state: .done, endedAt: now, note: note, key: key)
        append(e, at: steps.lastIndex(where: { $0.stage == .write && $0.current == .running }))
    }

    /// Ends one step with its result.
    public mutating func finish(_ id: UUID, failed: Bool = false, detail: String? = nil, note: String? = nil, now: Date = Date()) {
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[i].state = failed ? .failed : .done
        steps[i].failed = failed
        steps[i].endedAt = now
        if let detail { steps[i].detail = detail }
        if let note { steps[i].note = note }
    }

    /// Ends the open step of a stage, if there is one.
    public mutating func finish(_ stage: ActivityEntry.Stage, key: String? = nil, failed: Bool = false, detail: String? = nil, note: String? = nil,
                                now: Date = Date()) {
        guard let s = steps.last(where: { $0.stage == stage && $0.current.isOpen && (key == nil || $0.key == key) }) else { return }
        finish(s.id, failed: failed, detail: detail, note: note, now: now)
    }

    /// An agent task that is not carried out because one before it failed.
    public mutating func skip(agent key: String, now: Date = Date()) {
        guard let i = steps.lastIndex(where: { $0.stage == .agent && $0.key == key }) else { return }
        steps[i].state = .cancelled
        steps[i].date = now                 // never began: no working time
        steps[i].endedAt = now
    }

    /// The user paused the research; `start` continues it.
    public mutating func pauseResearch(now: Date = Date()) {
        guard let i = steps.lastIndex(where: { $0.stage == .research && $0.current == .running }) else { return }
        steps[i].state = .waiting
        steps[i].endedAt = now
    }

    /// What the open answer consists of right now ("text", "code", "file").
    public mutating func writing(_ what: String) {
        guard let i = steps.lastIndex(where: { $0.stage == .write && $0.current == .running }), steps[i].key != what else { return }
        steps[i].key = what
    }

    public mutating func key(_ key: String?, on stage: ActivityEntry.Stage) {
        guard let i = steps.lastIndex(where: { $0.stage == stage }) else { return }
        steps[i].key = key
    }

    /// The running step waits for the user's decision, or goes on after it.
    public mutating func needsApproval(_ needed: Bool) {
        if needed {
            if let i = steps.lastIndex(where: { $0.current == .running }) { steps[i].state = .approval }
        } else {
            for i in steps.indices where steps[i].state == .approval { steps[i].state = .running }
        }
    }

    // MARK: End, interruption, continuation

    public mutating func close(_ outcome: Outcome, error: String? = nil, now: Date = Date()) {
        guard endedAt == nil else { return }
        if outcome == .done { finishSequential(now: now, keepsAnswer: true, keepsThought: true) }
        let failing = outcome == .failed ? steps.lastIndex(where: { $0.current == .running || $0.current == .approval }) : nil
        for i in steps.indices where steps[i].current.isOpen {
            if outcome != .interrupted, steps[i].current == .waiting, steps[i].endedAt == nil { steps[i].date = now }
            switch outcome {
            case .done: steps[i].state = steps[i].current == .waiting ? .cancelled : .done
            case .failed: steps[i].state = i == failing ? .failed : .cancelled
            case .cancelled: steps[i].state = .cancelled
            case .interrupted: steps[i].state = .waiting; continue
            }
            steps[i].endedAt = now
        }
        if let failing { steps[failing].failed = true; steps[failing].detail = error ?? steps[failing].detail }
        self.outcome = outcome
        endedAt = max(now, startedAt)
        aliveAt = endedAt ?? now
    }

    /// The same answer goes on. A job on a server kept working meanwhile, so its time counts; otherwise the break does not.
    public mutating func resume(serverJob: Bool, now: Date = Date()) {
        if !serverJob { paused += max(0, now.timeIntervalSince(endedAt ?? aliveAt)) }
        endedAt = nil
        outcome = nil
        aliveAt = now
        // What was interrupted begins again as its own step; a server job simply continues it.
        if !serverJob { steps.removeAll { $0.current == .waiting && $0.stage != .agent } }
        else { for i in steps.indices where steps[i].state == .waiting && steps[i].stage != .agent { steps[i].state = .running } }
    }

    public func elapsed(at now: Date = Date()) -> TimeInterval { max(0, (endedAt ?? now).timeIntervalSince(startedAt) - paused) }

    // MARK: Reading

    /// What is being done right now.
    public var currentStep: ActivityEntry? {
        steps.last(where: { $0.current == .approval }) ?? steps.last(where: { $0.current == .running })
    }

    public var agents: (done: Int, total: Int) {
        let all = steps.filter { $0.stage == .agent }
        return (all.filter { !$0.current.isOpen }.count, all.count)
    }

    // MARK: Storage

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    /// Also reads the plain list of steps that answers had before.
    public static func decode(_ data: Data?) -> WorkLog? {
        guard let data else { return nil }
        if let log = try? JSONDecoder().decode(WorkLog.self, from: data) { return log }
        guard let old = try? JSONDecoder().decode([ActivityEntry].self, from: data), let first = old.first, let last = old.last else { return nil }
        var log = WorkLog(startedAt: first.date)
        log.steps = old
        log.endedAt = last.date
        log.aliveAt = last.date
        log.outcome = .done
        return log
    }

    /// For the user's other devices: without what tools were given and returned (that stays on this device).
    public func forSync(maxBytes: Int = 60_000) -> String? {
        var copy = self
        for i in copy.steps.indices where copy.steps[i].kind == .tool && copy.steps[i].stage != .agent { copy.steps[i].detail = nil }
        if (copy.encoded()?.count ?? 0) > maxBytes { for i in copy.steps.indices { copy.steps[i].detail = nil } }
        guard let data = copy.encoded(), data.count <= maxBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: Helpers

    @discardableResult
    private mutating func append(_ e: ActivityEntry, at index: Int? = nil) -> UUID {
        steps.insert(e, at: index ?? steps.count)
        if steps.count > Self.maxSteps { steps.removeFirst(steps.count - Self.maxSteps) }
        return e.id
    }

    private mutating func finishSequential(now: Date, keepsAnswer: Bool = false, keepsThought: Bool = false) {
        for i in steps.indices.reversed() where steps[i].stage?.isSequential == true && (steps[i].current == .running || steps[i].current == .approval) {
            // A blink is no thought.
            if !keepsAnswer, steps[i].stage == .write { steps.remove(at: i); continue }
            if !keepsThought, steps[i].stage == .think, now.timeIntervalSince(steps[i].date) < Self.shortestThought { steps.remove(at: i); continue }
            steps[i].state = .done
            steps[i].endedAt = now
        }
    }
}

/// What a growing answer consists of at its end.
public enum StreamingText {
    /// "text", "code", or "file" inside a code block that belongs to a file (`File: path` before it).
    public static func current(_ text: String) -> String {
        let parts = text.components(separatedBy: "```")
        guard parts.count % 2 == 0 else { return "text" }
        let before = (parts[parts.count - 2].split(separator: "\n", omittingEmptySubsequences: true).last ?? "")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "*#`")))
        return before.hasPrefix("File:") || before.hasPrefix("Datei:") ? "file" : "code"
    }

    /// The answer without a code block that is still being written (its file is not finished yet).
    public static func finishedPart(_ text: String) -> Substring {
        guard current(text) != "text", let open = text.range(of: "```", options: .backwards) else { return text[...] }
        return text[..<open.lowerBound]
    }
}
