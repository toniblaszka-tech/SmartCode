import Foundation

public struct RoutingPreferences: Sendable, Equatable {
    public var preferSubscription = true
    /// Providers for which paid API usage was explicitly enabled.
    public var apiApprovedProviders: Set<ProviderID> = []
    /// Privacy: providers the user does not want to send data to in Auto mode.
    public var excludedProviders: Set<ProviderID> = []
    /// -1 … +1: negative favours quality, positive favours speed.
    public var speedBias: Double = 0
    /// Chosen performance level of the automatic selection.
    public enum Focus: String, Sendable { case balanced, speed, depth }
    public var focus: Focus = .balanced
    public init() {}
}

/// Live signals the router takes into account.
public struct RoutingSignals: Sendable {
    public var coolingDown: Set<String> = []
    public var healthScores: [ProviderID: Double] = [:]
    public var successRates: [String: Double] = [:]   // "modelID|kind"
    public init() {}
}

public struct RoutingDecision: Sendable, Equatable {
    public var model: AIModel
    public var score: Double
    /// Ranked fallbacks (best first).
    public var alternatives: [AIModel]
    /// Short human-readable reasons, shown on request ("Why this model?").
    public var reasons: [String]
}

public enum RoutingError: Error, LocalizedError, Equatable {
    case noModelsConnected
    case noSuitableModel([String])

    public var errorDescription: String? {
        switch self {
        case .noModelsConnected:
            return String(localized: "No AI account is connected. Connect one in Settings › Connected Accounts.")
        case .noSuitableModel(let reasons):
            return String(localized: "No available model fits this request.") + (reasons.isEmpty ? "" : " " + reasons.joined(separator: " "))
        }
    }
}

/// Model Router: scores every available model against the task profile. There is no
/// fixed task→model table; the outcome depends on what is connected, limits, health,
/// costs and learned success rates.
public struct ModelRouter: Sendable {
    public var registry: CapabilityRegistry
    public var costManager: CostManager

    public init(registry: CapabilityRegistry = .shared) {
        self.registry = registry
        self.costManager = CostManager(registry: registry)
    }

    public func route(task: TaskProfile, candidates: [AIModel], preferences: RoutingPreferences,
                      signals: RoutingSignals) throws -> RoutingDecision {
        guard !candidates.isEmpty else { throw RoutingError.noModelsConnected }
        var rejections = Set<String>()
        var scored: [(AIModel, Double, [String])] = []

        for model in candidates {
            if let reason = rejection(model, task: task, preferences: preferences, signals: signals) {
                rejections.insert(reason)
                continue
            }
            let (score, reasons) = self.score(model, task: task, preferences: preferences, signals: signals)
            scored.append((model, score, reasons))
        }

        scored.sort { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 > $1.1 }
        guard let best = scored.first else { throw RoutingError.noSuitableModel(Array(rejections).sorted()) }
        return RoutingDecision(model: best.0, score: best.1,
                               alternatives: scored.dropFirst().map(\.0),
                               reasons: best.2)
    }

    /// Hard constraints.
    func rejection(_ m: AIModel, task: TaskProfile, preferences: RoutingPreferences, signals: RoutingSignals) -> String? {
        if preferences.excludedProviders.contains(m.provider) { return String(localized: "Some providers are excluded by your privacy settings.") }
        if m.accessMode == .api && !preferences.apiApprovedProviders.contains(m.provider) {
            return String(localized: "Paid API usage is not enabled.")
        }
        if task.needsVision && !m.capabilities.contains(.vision) { return String(localized: "Image input requires a vision model.") }
        if task.needsFiles && !m.capabilities.contains(.fileInput) { return String(localized: "File input is not supported by some models.") }
        if let ctx = m.contextWindow, Double(task.estimatedInputTokens) * 1.15 + 4_000 > Double(ctx) {
            return String(localized: "The conversation is too long for some models.")
        }
        if signals.coolingDown.contains(m.id) { return String(localized: "Some models reached their usage limit.") }
        if (signals.healthScores[m.provider] ?? 1) <= 0 { return String(localized: "A provider is currently unreachable.") }
        return nil
    }

    func score(_ m: AIModel, task: TaskProfile, preferences: RoutingPreferences, signals: RoutingSignals) -> (Double, [String]) {
        let p = registry.profile(for: m)
        var reasons: [(Double, String)] = []

        func strength(_ kind: TaskKind) -> Double {
            switch kind {
            case .chat: return p.writing * 0.5 + p.speed * 0.5
            case .coding: return p.coding
            case .math: return p.reasoning
            case .research: return p.quality * 0.8 + (m.capabilities.contains(.webSearch) ? 0.2 : 0)
            case .analysis: return (p.quality + p.reasoning) / 2
            case .writing: return p.writing
            case .vision: return p.quality
            }
        }

        let fit = TaskKind.allCases.reduce(0) { $0 + task.weight($1) * strength($1) }
        var score = fit
        let dominant = task.dominantKind
        if dominant != .chat && strength(dominant) >= 0.85 {
            reasons.append((strength(dominant), String(localized: "Strong at \(dominant.localizedName).")))
        }

        let speedWeight = (1 - task.complexity) * 0.4 + max(preferences.speedBias, 0) * 0.2
        let qualityWeight = task.complexity * 0.5 + max(-preferences.speedBias, 0) * 0.2
        score += speedWeight * p.speed + qualityWeight * p.quality
        if task.complexity < 0.3 && p.speed >= 0.85 { reasons.append((0.9, String(localized: "Fast for a simple request."))) }
        if task.complexity > 0.6 && p.quality >= 0.9 { reasons.append((0.95, String(localized: "High quality for a complex task."))) }

        if m.capabilities.contains(.reasoning) && (task.weight(.math) > 0.2 || task.complexity > 0.65) {
            score += 0.1
            reasons.append((0.8, String(localized: "Supports extended reasoning.")))
        }

        switch preferences.focus {
        case .balanced: break
        case .speed: score += 0.8 * p.speed
        case .depth: score += 0.9 * p.quality + 0.6 * p.reasoning + (m.thinkingSupport.isAdjustable ? 0.1 : 0)
        }

        switch m.accessMode {
        case .subscription:
            if preferences.preferSubscription {
                score += 0.25
                reasons.append((1.0, String(localized: "Included in your subscription — no extra cost.")))
            }
        case .api:
            let cost = costManager.estimateCost(model: m, inputTokens: max(task.estimatedInputTokens, 500), outputTokens: 1_500)
            score -= 0.1 + (cost / (cost + 0.05)) * 0.2
            reasons.append((0.5, String(format: String(localized: "Uses paid API (≈ $%.3f)."), cost)))
        }

        if let rate = signals.successRates["\(m.id)|\(dominant.rawValue)"] {
            score += (rate - 0.8) * 0.3
            if rate > 0.9 { reasons.append((0.7, String(localized: "Performed well on similar tasks."))) }
        }

        let health = signals.healthScores[m.provider] ?? 1
        score *= health
        if health < 1 { reasons.append((0.6, String(localized: "Provider had recent errors."))) }

        return (score, reasons.sorted { $0.0 > $1.0 }.prefix(3).map(\.1))
    }
}

public extension TaskKind {
    var localizedName: String {
        switch self {
        case .chat: return String(localized: "conversation")
        case .coding: return String(localized: "coding")
        case .math: return String(localized: "math and reasoning")
        case .research: return String(localized: "research")
        case .analysis: return String(localized: "document analysis")
        case .writing: return String(localized: "writing")
        case .vision: return String(localized: "image understanding")
        }
    }
}
