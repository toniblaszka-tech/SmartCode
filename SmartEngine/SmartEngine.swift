import Foundation

/// Execution Planner: decides whether a normal answer, a single agent, several agents
/// or a full Work process is appropriate.
public struct ExecutionPlanner: Sendable {
    public init() {}

    public func recommend(for task: TaskProfile) -> (mode: ExecutionMode, reason: String) {
        if task.complexity >= 0.75 && task.deliverableCount >= 4 {
            return (.work, String(localized: "Large task with several deliverables — Work mode can plan, build and review it."))
        }
        if task.complexity >= 0.6 && task.deliverableCount >= 2 {
            return (.multiAgent, String(localized: "Several parts that benefit from specialised agents."))
        }
        if task.complexity >= 0.45 && (task.weight(.coding) > 0.3 || task.needsTools) {
            return (.agent, String(localized: "A focused agent can work through this step by step."))
        }
        return (.chat, String(localized: "A normal answer is sufficient."))
    }
}

/// Fallback Manager: picks the next model after a retryable failure.
public struct FallbackManager: Sendable {
    public var maxAttempts: Int
    public init(maxAttempts: Int = 3) { self.maxAttempts = maxAttempts }

    public func next(after failed: AIModel, error: Error, decision: RoutingDecision, tried: Set<String>) -> AIModel? {
        guard let e = error as? AIProviderError, e.isRetryableWithOtherModel, tried.count < maxAttempts else { return nil }
        // Prefer staying on subscription usage; never silently switch to paid API —
        // alternatives only contain API models if API usage was approved.
        return decision.alternatives.first { !tried.contains($0.id) }
    }
}

/// Smart Engine facade used by Chat, Agents and Work.
public actor SmartEngine {
    public nonisolated let classifier = TaskClassifier()
    public nonisolated let planner = ExecutionPlanner()
    public nonisolated let contextManager = ContextManager()
    public nonisolated let fallback = FallbackManager()
    public nonisolated let usage: UsageManager
    public nonisolated let health: ProviderHealthMonitor
    public private(set) var router: ModelRouter
    private let registry: ProviderRegistry

    /// Whether this model can run as a resumable server-side background job.
    public func supportsBackground(_ model: AIModel) async -> Bool {
        await registry.provider(for: model)?.supportsBackground(model) ?? false
    }

    /// Stops a provider-side background job.
    public func cancelBackground(model: AIModel, responseID: String) async {
        await registry.provider(for: model)?.cancelBackground(responseID: responseID)
    }

    public init(registry: ProviderRegistry, usage: UsageManager, health: ProviderHealthMonitor = ProviderHealthMonitor(),
                capabilities: CapabilityRegistry = .shared) {
        self.registry = registry
        self.usage = usage
        self.health = health
        self.router = ModelRouter(registry: capabilities)
    }

    public func updateCapabilities(_ capabilities: CapabilityRegistry) {
        router = ModelRouter(registry: capabilities)
    }

    public struct Plan: Sendable {
        public var task: TaskProfile
        public var decision: RoutingDecision
        public var recommendedMode: ExecutionMode
        public var modeReason: String
    }

    public func plan(messages: [ChatMessage], candidates: [AIModel], preferences: RoutingPreferences) async throws -> Plan {
        let task = classifier.classify(messages: messages)
        var signals = RoutingSignals()
        signals.coolingDown = await usage.activeCooldowns()
        for p in ProviderID.allCases { signals.healthScores[p] = await health.score(p) }
        for m in candidates {
            if let r = await usage.successRate(modelID: m.id, kind: task.dominantKind) {
                signals.successRates["\(m.id)|\(task.dominantKind.rawValue)"] = r
            }
        }
        let decision = try router.route(task: task, candidates: candidates, preferences: preferences, signals: signals)
        let rec = planner.recommend(for: task)
        return Plan(task: task, decision: decision, recommendedMode: rec.mode, modeReason: rec.reason)
    }

    public struct ExecutionResult: Sendable {
        public var model: AIModel
        public var usage: TokenUsage
    }

    /// Executes a request with streaming, budget checks, context fitting and fallback.
    /// `onEvent` receives text deltas and model switches.
    /// Waits between quiet retries after transient network errors.
    public static let transientRetryDelays: [Double] = [0.8, 2, 4.5]
    /// Context window assumed for models without a known one.
    public static let defaultContextWindow = 64_000

    public func execute(_ base: ChatRequest,
                        decision: RoutingDecision?,
                        limits: CostLimits,
                        projectID: UUID? = nil,
                        agentName: String? = nil,
                        kind: TaskKind = .chat,
                        onModel: @Sendable (AIModel) async -> Void = { _ in },
                        onEvent: @Sendable (StreamEvent) async -> Void) async throws -> ExecutionResult {
        var model = base.model
        var tried = Set<String>()
        var transientAttempts = 0
        while true {
            try Task.checkCancellation()
            tried.insert(model.id)
            var request = base
            request.model = model
            // Unknown models (no family rule) get a conservative window instead of no limit, so a long chat
            // is shortened with a note rather than failing with a context-length error.
            do {
                let ctx = model.contextWindow ?? Self.defaultContextWindow
                // The system prompt (instructions, project files, memory) shares the window with the history.
                let systemTokens = (base.systemPrompt?.count ?? 0) / 4
                request.messages = contextManager.fit(base.messages,
                                                      budget: max(2_000, ctx - base.maxOutputTokens - systemTokens - 2_000))
            }

            // Budget check (API usage only).
            let estimate = router.costManager.estimateCost(model: model,
                                                           inputTokens: ContextManager.estimateTokens(request.messages),
                                                           outputTokens: request.maxOutputTokens)
            var projectSpent: Double? = nil
            if let projectID { projectSpent = await usage.spent(since: .distantPast, projectID: projectID) }
            let spentToday = await usage.spentToday()
            let spentMonth = await usage.spentThisMonth()
            let verdict = router.costManager.check(estimatedCost: estimate,
                                                   spentToday: spentToday,
                                                   spentThisMonth: spentMonth,
                                                   spentOnProject: projectSpent, limits: limits)
            if case .blocked(let why) = verdict { throw AIProviderError.budgetExceeded(why) }

            guard let provider = await registry.provider(for: model) else { throw AIProviderError.notConnected(model.provider) }
            await onModel(model)
            let started = Date()
            var total = TokenUsage()
            var receivedText = false
            var receivedOutput = false
            do {
                for try await event in provider.stream(request) {
                    switch event {
                    case .usage(let u): total = u
                    case .textDelta: receivedText = true; receivedOutput = true
                    case .toolCall, .opaque, .sources: receivedOutput = true
                    default: break
                    }
                    await onEvent(event)
                }
                let duration = Date().timeIntervalSince(started)
                await health.recordSuccess(model.provider, latency: duration)
                await usage.reportOutcome(modelID: model.id, kind: kind, success: true)
                await usage.record(UsageRecord(date: Date(), modelID: model.id, provider: model.provider,
                                               accessMode: model.accessMode, usage: total,
                                               estimatedCostUSD: router.costManager.estimateCost(model: model, inputTokens: total.inputTokens, outputTokens: total.outputTokens),
                                               projectID: projectID, agentName: agentName, durationSeconds: duration))
                // A cancelled task ends the stream without an error; that is no finished answer.
                if Task.isCancelled { throw AIProviderError.cancelled }
                return ExecutionResult(model: model, usage: total)
            } catch {
                if let e = error as? AIProviderError {
                    if case .cancelled = e { throw e }
                    if case .usageLimitReached = e { await usage.markLimitReached(modelID: model.id) }
                    if case .server = e { await health.recordFailure(model.provider) }
                    if case .network = e { await health.recordFailure(model.provider) }
                }
                if error is CancellationError || Task.isCancelled { throw AIProviderError.cancelled }
                // Lost connection / timeout / overloaded: retry the same model quietly,
                // as long as nothing was shown yet (no duplicated text or tool calls).
                if !receivedOutput, let e = error as? AIProviderError, e.isTransient,
                   transientAttempts < Self.transientRetryDelays.count {
                    let delay = Self.transientRetryDelays[transientAttempts]
                    transientAttempts += 1
                    await onEvent(.status(String(localized: "Connection interrupted – retrying…")))
                    do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { throw AIProviderError.cancelled }
                    tried.remove(model.id)
                    continue
                }
                await usage.reportOutcome(modelID: model.id, kind: kind, success: false)
                // Only fall back if nothing was streamed yet (avoid mixing two answers).
                guard !receivedText, let decision,
                      let next = fallback.next(after: model, error: error, decision: decision, tried: tried) else { throw error }
                model = next
            }
        }
    }
}
