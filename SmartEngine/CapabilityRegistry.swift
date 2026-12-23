import Foundation

/// Relative strengths of a model, 0…1. Used for routing, never shown as facts.
public struct ModelProfile: Codable, Sendable, Hashable {
    public var quality: Double
    public var speed: Double
    public var coding: Double
    public var reasoning: Double
    public var writing: Double
    public var tier: Tier

    public enum Tier: String, Codable, Sendable { case fast, balanced, frontier }

    public static let neutral = ModelProfile(quality: 0.6, speed: 0.6, coding: 0.6, reasoning: 0.6, writing: 0.6, tier: .balanced)
}

/// Capability Registry: derives capabilities/profiles for dynamically discovered models.
///
/// Model lists come from the providers at runtime. Providers do not report strengths,
/// so the registry maps *families* (pattern rules) to profiles. Unknown models get a
/// neutral profile and still participate in routing. Users can override profiles and
/// prices in Settings › Models; overrides take precedence.
public struct CapabilityRegistry: Sendable {
    public struct Rule: Sendable {
        public var provider: ProviderID
        public var matches: @Sendable (String) -> Bool
        public var profile: ModelProfile
        public var capabilities: ModelCapabilities
        public var contextWindow: Int
    }

    public static let shared = CapabilityRegistry()

    public var rules: [Rule]
    public var profileOverrides: [String: ModelProfile] = [:]   // key: slug
    public var pricingOverrides: [String: ModelPricing] = [:]   // key: slug

    /// Rough, deliberately conservative tier estimates (USD / MTok) used only when the user
    /// has not entered real prices. Always labelled "estimate" in the UI.
    public static let tierEstimates: [ModelProfile.Tier: ModelPricing] = [
        .fast: ModelPricing(inputPerMTok: 1, outputPerMTok: 5),
        .balanced: ModelPricing(inputPerMTok: 3, outputPerMTok: 15),
        .frontier: ModelPricing(inputPerMTok: 15, outputPerMTok: 75),
    ]

    public init(rules: [Rule] = CapabilityRegistry.defaultRules) {
        self.rules = rules
    }

    public func rule(for slug: String, provider: ProviderID) -> Rule? {
        let s = slug.lowercased()
        if provider == .openrouter {
            // OpenRouter ids look like "vendor/model": reuse the rule of the original family.
            let bare = s.split(separator: "/").last.map(String.init) ?? s
            return rules.first { $0.matches(bare) }
        }
        return rules.first { $0.provider == provider && $0.matches(s) }
    }

    public func profile(for model: AIModel) -> ModelProfile {
        profileOverrides[model.slug] ?? rule(for: model.slug, provider: model.provider)?.profile ?? .neutral
    }

    public func estimatedPricing(for model: AIModel) -> ModelPricing {
        model.pricing ?? pricingOverrides[model.slug] ?? Self.tierEstimates[profile(for: model).tier]!
    }

    public func model(slug: String, displayName: String, provider: ProviderID, accessMode: AccessMode,
                      thinking: ThinkingSupport? = nil) -> AIModel {
        let rule = rule(for: slug, provider: provider)
        return AIModel(slug: slug,
                       displayName: displayName,
                       provider: provider,
                       accessMode: accessMode,
                       capabilities: rule?.capabilities ?? [.streaming],
                       contextWindow: rule?.contextWindow,
                       pricing: pricingOverrides[slug],
                       thinking: thinking)
    }

    /// Filters non-chat models from the public OpenAI model list.
    public func isChatModel(slug: String, provider: ProviderID) -> Bool {
        let s = slug.lowercased()
        let excluded = ["embedding", "whisper", "tts", "dall-e", "image", "moderation", "audio",
                        "realtime", "transcribe", "babbage", "davinci", "search", "computer-use", "sora"]
        if excluded.contains(where: { s.contains($0) }) { return false }
        switch provider {
        case .openAI: return s.hasPrefix("gpt") || s.hasPrefix("o1") || s.hasPrefix("o3") || s.hasPrefix("o4") || s.hasPrefix("chatgpt") || s.contains("codex")
        case .anthropic: return s.hasPrefix("claude")
        case .gemini: return s.contains("gemini") && !s.contains("embedding") && !s.contains("imagen")
        default:
            let other = ["whisper", "embed", "rerank", "guard", "ocr", "moderation", "tts", "playai", "distil"]
            return !other.contains(where: { s.contains($0) })
        }
    }

    // MARK: Default family rules (order matters: first match wins)

    public static let defaultRules: [Rule] = {
        let all: ModelCapabilities = [.streaming, .toolCalling, .vision, .fileInput]
        let web: ModelCapabilities = all.union([.reasoning, .webSearch])
        let text: ModelCapabilities = [.streaming, .toolCalling]
        func r(_ p: ProviderID, _ m: @escaping @Sendable (String) -> Bool, _ profile: ModelProfile, _ caps: ModelCapabilities, _ ctx: Int) -> Rule {
            Rule(provider: p, matches: m, profile: profile, capabilities: caps, contextWindow: ctx)
        }
        return [
            // Anthropic
            r(.apple, { _ in true },
              .init(quality: 0.42, speed: 0.92, coding: 0.35, reasoning: 0.38, writing: 0.55, tier: .fast), [.streaming], 4_096),
            r(.anthropic, { $0.contains("haiku") },
              .init(quality: 0.6, speed: 0.95, coding: 0.65, reasoning: 0.55, writing: 0.65, tier: .fast), all, 200_000),
            r(.anthropic, { $0.contains("sonnet") },
              .init(quality: 0.85, speed: 0.7, coding: 0.92, reasoning: 0.82, writing: 0.85, tier: .balanced), web, 200_000),
            r(.anthropic, { $0.contains("opus") || $0.contains("fable") || $0.contains("mythos") },
              .init(quality: 0.97, speed: 0.45, coding: 0.96, reasoning: 0.95, writing: 0.93, tier: .frontier), web, 200_000),
            // OpenAI
            r(.openAI, { $0.contains("nano") },
              .init(quality: 0.5, speed: 0.98, coding: 0.5, reasoning: 0.45, writing: 0.55, tier: .fast), all, 400_000),
            r(.openAI, { $0.contains("mini") },
              .init(quality: 0.68, speed: 0.9, coding: 0.7, reasoning: 0.68, writing: 0.68, tier: .fast), all.union(.reasoning), 400_000),
            r(.openAI, { $0.contains("codex") },
              .init(quality: 0.88, speed: 0.55, coding: 0.97, reasoning: 0.88, writing: 0.7, tier: .frontier), all.union(.reasoning), 400_000),
            r(.openAI, { $0.hasSuffix("-pro") || $0.contains("-pro-") },
              .init(quality: 0.97, speed: 0.25, coding: 0.92, reasoning: 0.98, writing: 0.9, tier: .frontier), all.union(.reasoning), 400_000),
            r(.openAI, { $0.hasPrefix("o1") || $0.hasPrefix("o3") || $0.hasPrefix("o4") },
              .init(quality: 0.88, speed: 0.4, coding: 0.85, reasoning: 0.95, writing: 0.75, tier: .frontier), web, 200_000),
            r(.openAI, { $0.hasPrefix("gpt-5") || $0.hasPrefix("gpt-6") || $0.hasPrefix("gpt-7") },
              .init(quality: 0.92, speed: 0.6, coding: 0.9, reasoning: 0.9, writing: 0.9, tier: .balanced), web, 400_000),
            r(.openAI, { $0.hasPrefix("gpt-4") || $0.hasPrefix("chatgpt") },
              .init(quality: 0.75, speed: 0.75, coding: 0.72, reasoning: 0.65, writing: 0.8, tier: .balanced), all, 128_000),
            // Google Gemini
            r(.gemini, { $0.contains("lite") },
              .init(quality: 0.6, speed: 0.97, coding: 0.6, reasoning: 0.55, writing: 0.65, tier: .fast), all, 1_000_000),
            r(.gemini, { $0.contains("flash") },
              .init(quality: 0.78, speed: 0.92, coding: 0.78, reasoning: 0.78, writing: 0.78, tier: .fast), all.union(.reasoning), 1_000_000),
            r(.gemini, { $0.contains("pro") || $0.contains("ultra") },
              .init(quality: 0.94, speed: 0.55, coding: 0.92, reasoning: 0.94, writing: 0.9, tier: .frontier), all.union(.reasoning), 1_000_000),
            // Mistral
            r(.mistral, { $0.contains("codestral") || $0.contains("devstral") },
              .init(quality: 0.75, speed: 0.85, coding: 0.88, reasoning: 0.65, writing: 0.6, tier: .balanced), text, 256_000),
            r(.mistral, { $0.contains("small") || $0.contains("ministral") || $0.contains("tiny") },
              .init(quality: 0.6, speed: 0.95, coding: 0.6, reasoning: 0.55, writing: 0.65, tier: .fast), text, 128_000),
            r(.mistral, { $0.contains("large") || $0.contains("medium") || $0.contains("magistral") },
              .init(quality: 0.85, speed: 0.7, coding: 0.82, reasoning: 0.82, writing: 0.85, tier: .balanced), all.union(.reasoning), 128_000),
            // DeepSeek
            r(.deepseek, { $0.contains("reasoner") || $0.contains("r1") },
              .init(quality: 0.86, speed: 0.45, coding: 0.86, reasoning: 0.93, writing: 0.75, tier: .balanced), text.union(.reasoning), 128_000),
            r(.deepseek, { _ in true },
              .init(quality: 0.82, speed: 0.75, coding: 0.86, reasoning: 0.8, writing: 0.78, tier: .fast), text, 128_000),
            // xAI
            r(.xai, { $0.contains("mini") || $0.contains("fast") },
              .init(quality: 0.75, speed: 0.9, coding: 0.75, reasoning: 0.75, writing: 0.72, tier: .fast), all, 256_000),
            r(.xai, { $0.contains("grok") },
              .init(quality: 0.92, speed: 0.6, coding: 0.88, reasoning: 0.9, writing: 0.85, tier: .frontier), all.union(.reasoning), 256_000),
            // Perplexity (built-in web search)
            r(.perplexity, { $0.contains("deep-research") },
              .init(quality: 0.9, speed: 0.15, coding: 0.5, reasoning: 0.9, writing: 0.85, tier: .frontier), [.streaming, .webSearch, .reasoning], 128_000),
            r(.perplexity, { $0.contains("reasoning") || $0.contains("pro") },
              .init(quality: 0.85, speed: 0.6, coding: 0.6, reasoning: 0.85, writing: 0.82, tier: .balanced), [.streaming, .webSearch, .reasoning], 128_000),
            r(.perplexity, { _ in true },
              .init(quality: 0.72, speed: 0.85, coding: 0.5, reasoning: 0.65, writing: 0.75, tier: .fast), [.streaming, .webSearch], 128_000),
            // Groq (fast open models)
            r(.groq, { _ in true },
              .init(quality: 0.68, speed: 0.99, coding: 0.68, reasoning: 0.62, writing: 0.68, tier: .fast), text, 128_000),
        ]
    }()
}
