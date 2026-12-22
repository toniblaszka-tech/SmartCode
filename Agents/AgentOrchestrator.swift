import Foundation

public struct AgentResult: Codable, Sendable, Hashable {
    public var taskID: String
    public var agentName: String
    public var output: String
    public var modelName: String
    public var usage: TokenUsage
    public var estimatedCostUSD: Double
    public var durationSeconds: Double
}

/// Executes a single agent task. Production: `SmartEngineAgentExecutor`. Tests: mocks.
public protocol AgentExecutor: Sendable {
    func run(agent: AgentDefinition, task: AgentTask, sharedContext: String) async throws -> AgentResult
}

public enum AgentTaskState: String, Codable, Sendable {
    case pending, running, completed, failed, skipped, cancelled
}

/// Visible progress events — actual work steps and results, never hidden model reasoning.
public enum OrchestratorEvent: Sendable, Equatable {
    case planReady(ExecutionPlan)
    case taskStarted(id: String, agent: String)
    case taskRetrying(id: String, attempt: Int)
    case taskCompleted(AgentResult)
    case taskFailed(id: String, message: String)
    case taskSkipped(id: String)
    case paused
    case resumed
    case finished(succeeded: Int, failed: Int)
}

public struct OrchestratorLimits: Sendable, Equatable {
    public var maxParallel = 3
    public var maxTasks = 12
    public var maxRetries = 1
    public var totalTimeoutSeconds: Double = 1_800
    public var costLimitUSD: Double = 2
    public init() {}
}

/// Multi-agent orchestrator: dependency-aware parallel execution with retries,
/// per-task and total timeouts, cost control, pause/resume and cancellation.
public actor AgentOrchestrator {
    public nonisolated let events: AsyncStream<OrchestratorEvent>
    private let continuation: AsyncStream<OrchestratorEvent>.Continuation
    private let limits: OrchestratorLimits
    private(set) var states: [String: AgentTaskState] = [:]
    private var paused = false
    private var spentUSD = 0.0

    public init(limits: OrchestratorLimits = OrchestratorLimits()) {
        self.limits = limits
        (events, continuation) = AsyncStream.makeStream(of: OrchestratorEvent.self, bufferingPolicy: .unbounded)
    }

    public func pause() { paused = true; continuation.yield(.paused) }
    public func resume() { paused = false; continuation.yield(.resumed) }
    public func state(of id: String) -> AgentTaskState? { states[id] }

    /// Runs the plan. Cancel the calling Task to abort everything.
    public func run(plan: ExecutionPlan, agents: [AgentDefinition], executor: AgentExecutor) async throws -> [AgentResult] {
        let byRole = Dictionary(agents.map { ($0.role, $0) }, uniquingKeysWith: { a, _ in a })
        try plan.validate(knownRoles: Set(byRole.keys), maxTasks: limits.maxTasks)
        continuation.yield(.planReady(plan))
        for t in plan.tasks { states[t.id] = .pending }

        let limits = self.limits
        let cont = continuation
        let deadline = Date().addingTimeInterval(limits.totalTimeoutSeconds)
        var results: [String: AgentResult] = [:]

        do {
            // The group body runs outside the actor; actor state is only touched via `await self.…`.
            try await withThrowingTaskGroup(of: (String, Result<AgentResult, Error>).self) { group in
                var running = 0

                func startReady() async throws {
                    try await self.waitWhilePaused()
                    let ready = await self.takeReady(plan: plan, byRole: byRole, capacity: limits.maxParallel - running)
                    for (task, agent) in ready {
                        running += 1
                        let context = AgentOrchestrator.sharedContext(goal: plan.goal, task: task, results: results)
                        let maxRetries = limits.maxRetries
                        let timeout = min(agent.maxRuntimeSeconds, max(deadline.timeIntervalSinceNow, 1))
                        group.addTask {
                            var attempt = 0
                            while true {
                                do {
                                    let r = try await withTimeout(seconds: timeout) {
                                        try await executor.run(agent: agent, task: task, sharedContext: context)
                                    }
                                    return (task.id, .success(r))
                                } catch {
                                    if error is CancellationError || Task.isCancelled { return (task.id, .failure(CancellationError())) }
                                    if case AIProviderError.budgetExceeded = error { return (task.id, .failure(error)) }
                                    if case AIProviderError.apiCostsNotApproved = error { return (task.id, .failure(error)) }
                                    attempt += 1
                                    if attempt > maxRetries { return (task.id, .failure(error)) }
                                    cont.yield(.taskRetrying(id: task.id, attempt: attempt))
                                }
                            }
                        }
                    }
                }

                try await startReady()
                while let (id, outcome) = try await group.next() {
                    running -= 1
                    switch outcome {
                    case .success(let r):
                        results[id] = r
                        let spent = await self.markCompleted(r)
                        if spent > limits.costLimitUSD {
                            group.cancelAll()
                            throw AIProviderError.budgetExceeded(String(format: "Agent run $%.2f / $%.2f", spent, limits.costLimitUSD))
                        }
                    case .failure(let error):
                        await self.markFailed(id, error: error)
                    }
                    if Date() > deadline {
                        group.cancelAll()
                        throw AIProviderError.budgetExceeded(String(localized: "Total time limit reached"))
                    }
                    try Task.checkCancellation()
                    try await startReady()
                }
            }
        } catch {
            for (id, s) in states where s == .pending || s == .running { states[id] = .cancelled }
            finish()
            throw error is CancellationError ? AIProviderError.cancelled : error
        }

        // Tasks blocked by failed dependencies that were never reached.
        for task in plan.tasks where states[task.id] == .pending { markSkipped(task.id) }
        finish()
        return plan.tasks.compactMap { results[$0.id] }
    }

    private func waitWhilePaused() async throws {
        while paused {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    /// Marks ready tasks as running (and blocked ones as skipped) and returns those to start.
    private func takeReady(plan: ExecutionPlan, byRole: [String: AgentDefinition], capacity: Int) -> [(AgentTask, AgentDefinition)] {
        var ready: [(AgentTask, AgentDefinition)] = []
        for task in plan.tasks where states[task.id] == .pending && ready.count < capacity {
            let deps = task.dependsOn.map { states[$0] }
            if deps.contains(where: { $0 == .failed || $0 == .skipped || $0 == .cancelled }) {
                markSkipped(task.id)
                continue
            }
            guard deps.allSatisfy({ $0 == .completed }), let agent = byRole[task.agentRole] else { continue }
            states[task.id] = .running
            continuation.yield(.taskStarted(id: task.id, agent: agent.name))
            ready.append((task, agent))
        }
        return ready
    }

    /// Records a completed task and returns the total spent so far.
    private func markCompleted(_ r: AgentResult) -> Double {
        states[r.taskID] = .completed
        spentUSD += r.estimatedCostUSD
        continuation.yield(.taskCompleted(r))
        return spentUSD
    }

    private func markFailed(_ id: String, error: Error) {
        if error is CancellationError {
            states[id] = .cancelled
        } else {
            states[id] = .failed
            continuation.yield(.taskFailed(id: id, message: error.localizedDescription))
        }
    }

    private func markSkipped(_ id: String) {
        guard states[id] == .pending else { return }
        states[id] = .skipped
        continuation.yield(.taskSkipped(id: id))
    }

    private func finish() {
        let ok = states.values.filter { $0 == .completed }.count
        let failed = states.values.filter { $0 == .failed }.count
        continuation.yield(.finished(succeeded: ok, failed: failed))
    }

    /// Shared project context: goal + results of direct dependencies (bounded size).
    static func sharedContext(goal: String, task: AgentTask, results: [String: AgentResult]) -> String {
        var parts = ["Overall goal:\n\(goal)"]
        for dep in task.dependsOn {
            if let r = results[dep] {
                parts.append("Result of \(r.agentName) (\(dep)):\n\(r.output.prefix(12_000))")
            }
        }
        return parts.joined(separator: "\n\n---\n\n")
    }
}

/// Runs `operation` with a timeout.
public func withTimeout<T: Sendable>(seconds: Double, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(max(seconds, 0.001) * 1_000_000_000))
            throw AIProviderError.server(String(localized: "Time limit of \(Int(seconds)) s exceeded"))
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else { throw CancellationError() }
        return result
    }
}

/// Production executor: lets the Smart Engine choose (or uses the agent's preferred model).
public struct SmartEngineAgentExecutor: AgentExecutor {
    let engine: SmartEngine
    let candidates: @Sendable () async -> [AIModel]
    let preferences: RoutingPreferences
    let limits: CostLimits
    let projectID: UUID?
    /// Performance level of the run (nil = as before: the models' defaults).
    let tier: SmartTier?

    public init(engine: SmartEngine, candidates: @escaping @Sendable () async -> [AIModel],
                preferences: RoutingPreferences, limits: CostLimits, projectID: UUID?, tier: SmartTier? = nil) {
        self.engine = engine
        self.candidates = candidates
        self.preferences = tier?.apply(to: preferences) ?? preferences
        self.limits = limits
        self.projectID = projectID
        self.tier = tier
    }

    /// Pauses before restarting a step after a transient network error.
    public static let retryDelays: [Double] = [1, 3, 6]

    public func run(agent: AgentDefinition, task: AgentTask, sharedContext: String) async throws -> AgentResult {
        let messages = [ChatMessage(role: .user, text: "\(sharedContext)\n\n---\n\nYour task (\(task.title)):\n\(task.instructions)")]
        let models = await candidates()
        let decision: RoutingDecision?
        let model: AIModel
        if let preferred = agent.preferredModelID, let m = models.first(where: { $0.id == preferred }) {
            model = m
            decision = nil
        } else {
            let plan = try await engine.plan(messages: messages, candidates: models, preferences: preferences)
            model = plan.decision.model
            decision = plan.decision
        }
        let effort = tier.map { $0.effort(for: engine.classifier.classify(messages: messages)) }
        // Thinking counts towards the output. More room only where it costs nothing extra; paid requests keep the agent's limit.
        let room = model.accessMode == .subscription ? max(agent.maxOutputTokens, model.thinkingLevel(for: effort)?.outputTokenBudget ?? 0)
                                                     : agent.maxOutputTokens
        let request = ChatRequest(model: model, messages: messages, systemPrompt: agent.systemPrompt,
                                  maxOutputTokens: room, reasoningEffort: effort)
        let worstCase = CostManager().estimateCost(model: model, inputTokens: ContextManager.estimateTokens(messages),
                                                   outputTokens: agent.maxOutputTokens)
        if worstCase > agent.costLimitUSD {
            throw AIProviderError.budgetExceeded(String(format: "%@ ≈ $%.2f > $%.2f", agent.name, worstCase, agent.costLimitUSD))
        }
        let started = Date()
        // Agent output is collected, not shown live, so a step can safely start over after a
        // dropped connection – even mid-answer (mobile networks drop long streams now and then).
        var attempt = 0
        var collector = TextCollector()
        var executed: SmartEngine.ExecutionResult?
        while executed == nil {
            collector = TextCollector()
            let current = collector
            do {
                executed = try await engine.execute(request, decision: decision, limits: limits, projectID: projectID,
                                                    agentName: agent.name, kind: agent.kind) { event in
                    if case .textDelta(let t) = event { await current.append(t) }
                }
            } catch let error as AIProviderError where error.isTransient && attempt < Self.retryDelays.count {
                let delay = Self.retryDelays[attempt]
                attempt += 1
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { throw AIProviderError.cancelled }
            }
        }
        guard let result = executed else { throw AIProviderError.cancelled }
        let cost = CostManager().estimateCost(model: result.model, inputTokens: result.usage.inputTokens,
                                              outputTokens: result.usage.outputTokens)
        return AgentResult(taskID: task.id, agentName: agent.name, output: await collector.text,
                           modelName: result.model.displayName, usage: result.usage,
                           estimatedCostUSD: cost, durationSeconds: Date().timeIntervalSince(started))
    }
}

public actor TextCollector {
    public private(set) var text = ""
    public var isEmpty: Bool { text.isEmpty }
    public init() {}
    public func append(_ s: String) { text += s }
    public func replace(with s: String) { text = s }
}
