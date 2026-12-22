import Foundation

/// The thinking levels one model really accepts. Empty = the model has no adjustable thinking.
public struct ThinkingSupport: Codable, Sendable, Hashable {
    /// How the level reaches the provider.
    public enum Control: String, Codable, Sendable {
        /// A named level (`reasoning.effort`, `output_config.effort`, `reasoning_effort`).
        case effort
        /// A number of thinking tokens (Claude 4.5 and older).
        case budget
    }

    /// Weakest first.
    public var levels: [ReasoningEffort]
    public var control: Control
    /// "Auto" chooses a level. false = it leaves the model alone: these answer without thinking unless asked, so choosing a
    /// level for the user would make answers more expensive without them knowing.
    public var autoChooses: Bool

    public init(_ levels: [ReasoningEffort], control: Control = .effort, autoChooses: Bool = true) {
        self.levels = Array(Set(levels)).sorted()
        self.control = control
        self.autoChooses = autoChooses
    }

    public static let none = ThinkingSupport([])

    /// Something to choose. With a single level there is nothing to set (it is the model's default).
    public var isAdjustable: Bool { levels.count > 1 }

    /// The level to send for a requested one: the same, else the next lower one, else the lowest. "Off" is only used when
    /// it was asked for. nil = send nothing, the model works with its own default.
    public func nearest(_ wanted: ReasoningEffort) -> ReasoningEffort? {
        guard isAdjustable else { return nil }
        if levels.contains(wanted) { return wanted }
        let thinking = levels.filter { $0 != .off }
        return thinking.last { $0 < wanted } ?? thinking.first
    }
}

/// Which levels a model accepts, from the providers' documentation (as of December 2026). Used only where the provider's own
/// model list does not say it; unknown models get no levels instead of guessed ones.
public enum ThinkingCatalog {
    public static func support(provider: ProviderID, slug: String) -> ThinkingSupport {
        let s = slug.lowercased()
        switch provider {
        case .openAI: return ThinkingSupport(openAI(s))
        case .anthropic: return anthropic(s)
        case .gemini: return ThinkingSupport(gemini(s))
        case .deepseek: return ThinkingSupport(deepSeek(s))
        case .xai: return ThinkingSupport(grok(s))
        case .mistral:
            let levels = mistral(s)
            return ThinkingSupport(levels, autoChooses: levels != [.off, .high])
        case .groq: return ThinkingSupport(groq(s), autoChooses: !s.contains("qwen"))
        case .perplexity: return ThinkingSupport(s.contains("deep-research") ? [.low, .medium, .high] : [])
        case .openrouter: return .none      // its model list names the levels of every model
        case .apple: return .none
        }
    }

    static func openAI(_ s: String) -> [ReasoningEffort] {
        if s.contains("deep-research") || s.contains("-chat") || s.hasPrefix("chatgpt") { return [] }
        if s.hasPrefix("o1-preview") || s.hasPrefix("o1-mini") { return [] }
        if s.hasPrefix("o1") || s.hasPrefix("o3") || s.hasPrefix("o4") { return [.low, .medium, .high] }
        if s.hasPrefix("gpt-oss") { return [.low, .medium, .high] }
        guard let v = ReasoningSupport.version(after: "gpt-", in: s) else { return [] }
        let isPro = s.hasSuffix("-pro") || s.contains("-pro-")
        switch (v.major, v.minor) {
        case (..<5, _): return []
        case (5, 0):
            if isPro { return [.high] }
            return s.contains("codex") ? [.low, .medium, .high] : [.minimal, .low, .medium, .high]
        case (5, 1):
            if s.contains("codex-max") { return [.low, .medium, .high, .xhigh] }
            return s.contains("codex") ? [.low, .medium, .high] : [.off, .low, .medium, .high]
        case (5, 2...5):
            if isPro { return [.medium, .high, .xhigh] }
            return s.contains("codex") ? [.low, .medium, .high, .xhigh] : [.off, .low, .medium, .high, .xhigh]
        case (5, _):
            return isPro ? [.medium, .high, .xhigh] : [.off, .low, .medium, .high, .xhigh, .max]
        default:
            // GPT-6: Luna, Terra and the first Sol can answer without thinking; Astra and newer Sol models always think.
            let canSkip = s.contains("luna") || s.contains("terra") || (s.contains("sol") && v == (6, 0))
            return (canSkip ? [.off] : []) + [.low, .medium, .high, .xhigh, .max]
        }
    }

    static func anthropic(_ s: String) -> ThinkingSupport {
        guard let v = ReasoningSupport.claudeVersion(s) else { return .none }
        let family = s.split(separator: "-").dropFirst().first.map(String.init) ?? ""
        switch v.major {
        case ..<4: return .none
        case 4 where v.minor < 6: return ThinkingSupport([.off, .low, .medium, .high], control: .budget, autoChooses: false)
        case 4 where v.minor == 6: return ThinkingSupport([.off, .low, .medium, .high, .max])      // no "xhigh"
        case 4: return ThinkingSupport([.off, .low, .medium, .high, .xhigh, .max])
        default:
            let canSkip = (family == "opus" && v == (5, 0)) || (family == "haiku" && v == (5, 5))
            return ThinkingSupport((canSkip ? [.off] : []) + [.low, .medium, .high, .xhigh, .max])
        }
    }

    static func gemini(_ s: String) -> [ReasoningEffort] {
        if ["image", "live", "tts", "audio", "robotics"].contains(where: s.contains) { return [] }
        guard let v = ReasoningSupport.version(after: "gemini-", in: s) else { return [] }
        switch (v.major, v.minor) {
        case (2, 5): return s.contains("pro") ? [.low, .medium, .high] : [.off, .low, .medium, .high]
        case (3, 0) where s.contains("pro"): return [.low, .high]
        case (3, _): return (s.contains("flash") ? [.minimal] : []) + [.low, .medium, .high]
        case (4..., _): return [.low, .medium, .high]
        default: return []
        }
    }

    static func deepSeek(_ s: String) -> [ReasoningEffort] {
        s.contains("v4") || s.hasPrefix("deepseek-flash") ? [.off, .low, .high, .max] : []
    }

    static func grok(_ s: String) -> [ReasoningEffort] {
        if s.contains("non-reasoning") || s.contains("multi-agent") || s.contains("image") { return [] }
        if s.hasPrefix("grok-3-mini") { return [.low, .high] }
        guard let v = ReasoningSupport.version(after: "grok-", in: s) else { return [] }
        switch (v.major, v.minor) {
        case (4, 3): return [.off, .low, .medium, .high]
        case (4, 5): return [.low, .medium, .high]
        case (4, 6...9): return [.low, .medium, .high, .xhigh]
        default: return []
        }
    }

    static func mistral(_ s: String) -> [ReasoningEffort] {
        if s.contains("magistral") { return [] }                       // always thinks, not adjustable
        if s.hasPrefix("mistral-large-4") { return [.low, .medium, .high] }
        if s == "mistral-small-latest" || s.hasPrefix("mistral-small-2603") || s.hasPrefix("mistral-small-4")
            || s == "mistral-medium-latest" || s.hasPrefix("mistral-medium-3-5") || s.hasPrefix("mistral-medium-3.5") { return [.off, .high] }
        if s.contains("glm-5-3") { return [.low, .high, .max] }
        return []
    }

    static func groq(_ s: String) -> [ReasoningEffort] {
        if s.contains("safeguard") { return [] }
        if s.contains("gpt-oss") { return [.low, .medium, .high] }
        if s.contains("qwen3.8") { return [.off, .low, .medium, .high] }
        if s.contains("muse-spark") { return [.low, .medium, .high, .xhigh] }
        return []
    }

    // MARK: What the provider's model list says

    /// OpenRouter: `reasoning.supported_efforts` (null = all, missing = not adjustable), `mandatory`.
    /// ChatGPT sign-in: `supported_reasoning_levels`. Anthropic: `capabilities.effort` and `capabilities.thinking`.
    public static func reported(_ m: [String: Any], provider: ProviderID, slug: String) -> ThinkingSupport? {
        switch provider {
        case .openrouter:
            guard let r = m["reasoning"] as? [String: Any], let raw = r["supported_efforts"] else { return ThinkingSupport.none }
            let mandatory = r["mandatory"] as? Bool ?? false
            let named = (raw as? [Any])?.compactMap { ($0 as? String).flatMap(ReasoningEffort.init(rawValue:)) } ?? ReasoningEffort.allCases
            return ThinkingSupport(named.filter { !(mandatory && $0 == .off) }, autoChooses: false)
        case .openAI:
            guard let list = m["supported_reasoning_levels"] as? [Any] else { return nil }
            return ThinkingSupport(list.compactMap { item in
                (item as? String ?? (item as? [String: Any])?["effort"] as? String).flatMap(ReasoningEffort.init(rawValue:))
            })
        case .anthropic:
            guard let c = m["capabilities"] as? [String: Any], let effort = c["effort"] as? [String: Any] else { return nil }
            let known = support(provider: .anthropic, slug: slug)
            guard effort["supported"] as? Bool == true else { return known.control == .budget ? known : ThinkingSupport.none }
            let named = ReasoningEffort.allCases.filter { ((effort[$0.rawValue] as? [String: Any])?["supported"] as? Bool) == true }
            guard !named.isEmpty, known.control == .effort else { return known }
            // Answering without thinking is not part of that list.
            return ThinkingSupport((known.levels.contains(.off) ? [.off] : []) + named)
        default: return nil
        }
    }
}

public extension AIModel {
    /// Reported by the provider, set by the user for an own model, or known from the documentation.
    var thinkingSupport: ThinkingSupport { thinking ?? ThinkingCatalog.support(provider: provider, slug: slug) }

    /// Which level a request to this model carries for the requested one (nil = none).
    func thinkingLevel(for wanted: ReasoningEffort?) -> ReasoningEffort? { wanted.flatMap(thinkingSupport.nearest) }
}

/// Level for "Auto": from what the task needs, without an extra request.
public enum AutoThinking {
    public static func level(for task: TaskProfile, deep: Bool = false) -> ReasoningEffort {
        if deep { return .high }
        switch task.complexity {
        case ..<0.15 where task.deliverableCount <= 1 && task.weight(.math) < 0.3 && task.weight(.coding) < 0.3: return .low
        case ..<0.55: return .medium
        default: return .high
        }
    }
}
