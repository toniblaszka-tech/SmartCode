import Foundation

/// A recorded usage event. Contains no message content and no credentials.
public struct UsageRecord: Codable, Sendable, Hashable, Identifiable {
    public var id = UUID()
    public var date: Date
    public var modelID: String
    public var provider: ProviderID
    public var accessMode: AccessMode
    public var usage: TokenUsage
    public var estimatedCostUSD: Double
    public var projectID: UUID?
    public var agentName: String?
    public var durationSeconds: Double
}

public struct CostLimits: Codable, Sendable, Equatable {
    public var dailyUSD: Double?
    public var monthlyUSD: Double?
    public var perProjectUSD: Double?
    public var perAgentRunUSD: Double?
    /// Warn when this fraction of a limit is used.
    public var warningThreshold: Double = 0.8

    public init(dailyUSD: Double? = 5, monthlyUSD: Double? = 50, perProjectUSD: Double? = 20, perAgentRunUSD: Double? = 2) {
        self.dailyUSD = dailyUSD
        self.monthlyUSD = monthlyUSD
        self.perProjectUSD = perProjectUSD
        self.perAgentRunUSD = perAgentRunUSD
    }
}

public enum BudgetVerdict: Sendable, Equatable {
    case allowed
    case warning(String)
    case blocked(String)
}

/// Cost Manager: estimates request costs and enforces limits for *API* usage.
/// Subscription usage has no marginal cost and is never blocked here (only by provider limits).
public struct CostManager: Sendable {
    public var registry: CapabilityRegistry
    public init(registry: CapabilityRegistry = .shared) { self.registry = registry }

    public func estimateCost(model: AIModel, inputTokens: Int, outputTokens: Int) -> Double {
        guard model.accessMode == .api else { return 0 }
        let p = registry.estimatedPricing(for: model)
        return Double(inputTokens) / 1_000_000 * p.inputPerMTok + Double(outputTokens) / 1_000_000 * p.outputPerMTok
    }

    public func check(estimatedCost: Double, spentToday: Double, spentThisMonth: Double,
                      spentOnProject: Double?, limits: CostLimits) -> BudgetVerdict {
        guard estimatedCost > 0 else { return .allowed }
        var warning: String?
        func evaluate(_ spent: Double, _ limit: Double?, _ label: String) -> BudgetVerdict? {
            guard let limit else { return nil }
            if spent + estimatedCost > limit {
                return .blocked(String(format: "%@ $%.2f / $%.2f", label, spent, limit))
            }
            if (spent + estimatedCost) / limit >= limits.warningThreshold {
                warning = String(format: "%@ $%.2f / $%.2f", label, spent + estimatedCost, limit)
            }
            return nil
        }
        if let v = evaluate(spentToday, limits.dailyUSD, String(localized: "Daily limit")) { return v }
        if let v = evaluate(spentThisMonth, limits.monthlyUSD, String(localized: "Monthly limit")) { return v }
        if let spentOnProject, let v = evaluate(spentOnProject, limits.perProjectUSD, String(localized: "Project limit")) { return v }
        return warning.map(BudgetVerdict.warning) ?? .allowed
    }
}

/// Usage Manager: records usage, tracks provider limit cool-downs and success rates.
public actor UsageManager {
    public private(set) var records: [UsageRecord] = []
    /// Models temporarily excluded after a limit error, until the given date.
    public private(set) var cooldowns: [String: Date] = [:]
    /// Exponential moving average success rate per "modelID|taskKind".
    public private(set) var successRates: [String: Double] = [:]
    private let persistURL: URL?

    public init(persistURL: URL? = nil) {
        self.persistURL = persistURL
        if let persistURL, let data = try? Data(contentsOf: persistURL),
           let state = try? JSONDecoder().decode(PersistedState.self, from: data) {
            records = state.records
            successRates = state.successRates
        }
    }

    struct PersistedState: Codable {
        var records: [UsageRecord]
        var successRates: [String: Double]
    }

    public func record(_ r: UsageRecord) {
        records.append(r)
        if records.count > 20_000 { records.removeFirst(records.count - 20_000) }
        persist()
    }

    public func markLimitReached(modelID: String, until: Date = Date().addingTimeInterval(15 * 60)) {
        cooldowns[modelID] = until
    }

    public func isCoolingDown(_ modelID: String, now: Date = Date()) -> Bool {
        guard let until = cooldowns[modelID] else { return false }
        return until > now
    }

    public func activeCooldowns(now: Date = Date()) -> Set<String> {
        Set(cooldowns.filter { $0.value > now }.keys)
    }

    public func reportOutcome(modelID: String, kind: TaskKind, success: Bool) {
        let key = "\(modelID)|\(kind.rawValue)"
        let previous = successRates[key] ?? 0.8
        successRates[key] = previous * 0.85 + (success ? 1 : 0) * 0.15
        persist()
    }

    public func successRate(modelID: String, kind: TaskKind) -> Double? {
        successRates["\(modelID)|\(kind.rawValue)"]
    }

    public func spent(since start: Date, projectID: UUID? = nil) -> Double {
        records.filter { $0.date >= start && (projectID == nil || $0.projectID == projectID) }
            .reduce(0) { $0 + $1.estimatedCostUSD }
    }

    public func spentToday(calendar: Calendar = .current) -> Double {
        spent(since: calendar.startOfDay(for: Date()))
    }

    public func spentThisMonth(calendar: Calendar = .current) -> Double {
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: Date())) ?? Date()
        return spent(since: start)
    }

    public func clear() {
        records.removeAll()
        successRates.removeAll()
        cooldowns.removeAll()
        persist()
    }

    private func persist() {
        guard let persistURL else { return }
        let state = PersistedState(records: records, successRates: successRates)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: persistURL, options: [.atomic, .completeFileProtection])
        }
    }
}

/// Provider Health Monitoring with a simple circuit breaker.
public actor ProviderHealthMonitor {
    public struct Health: Sendable, Equatable {
        public var consecutiveFailures = 0
        public var lastLatency: TimeInterval?
        public var openUntil: Date?
    }

    private var health: [ProviderID: Health] = [:]
    private let failureThreshold: Int
    private let openDuration: TimeInterval

    public init(failureThreshold: Int = 3, openDuration: TimeInterval = 60) {
        self.failureThreshold = failureThreshold
        self.openDuration = openDuration
    }

    public func recordSuccess(_ p: ProviderID, latency: TimeInterval) {
        health[p] = Health(consecutiveFailures: 0, lastLatency: latency, openUntil: nil)
    }

    public func recordFailure(_ p: ProviderID) {
        var h = health[p] ?? Health()
        h.consecutiveFailures += 1
        if h.consecutiveFailures >= failureThreshold { h.openUntil = Date().addingTimeInterval(openDuration) }
        health[p] = h
    }

    /// 1 = healthy, 0 = circuit open.
    public func score(_ p: ProviderID, now: Date = Date()) -> Double {
        guard let h = health[p] else { return 1 }
        if let open = h.openUntil, open > now { return 0 }
        return max(0.3, 1 - Double(h.consecutiveFailures) * 0.2)
    }

    public func snapshot() -> [ProviderID: Health] { health }
}
