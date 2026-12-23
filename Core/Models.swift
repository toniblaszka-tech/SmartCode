import Foundation

// MARK: - Provider identity

/// Identifies an AI provider. Providers with an OpenAI-compatible Chat Completions API only need
/// a case here (base URL, key page); the generic `CompatibleProvider` does the rest.
public enum ProviderID: String, Codable, Sendable, CaseIterable, Hashable {
    case openAI = "openai"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case mistral = "mistral"
    case deepseek = "deepseek"
    case xai = "xai"
    case perplexity = "perplexity"
    case groq = "groq"
    case openrouter = "openrouter"
    /// Apple Intelligence: Apple's on-device foundation model (iOS 26+, no key, no cost, nothing leaves the device).
    case apple = "apple"

    /// Providers connected with an API key (Apple Intelligence runs on the device instead).
    public var usesAPIKey: Bool { self != .apple }

    public var displayName: String {
        switch self {
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .gemini: return "Google Gemini"
        case .mistral: return "Mistral"
        case .deepseek: return "DeepSeek"
        case .xai: return "xAI Grok"
        case .perplexity: return "Perplexity"
        case .groq: return "Groq"
        case .openrouter: return "OpenRouter"
        case .apple: return "Apple Intelligence"
        }
    }

    /// Short name for model lists ("GPT", "Claude", …).
    public var modelFamilyName: String {
        switch self {
        case .openAI: return "GPT"
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        case .xai: return "Grok"
        default: return displayName
        }
    }

    /// Neutral icon (SF Symbol) used in the UI; no third-party logos are bundled.
    public var symbolName: String {
        switch self {
        case .openAI: return "circle.hexagongrid.fill"
        case .anthropic: return "asterisk"
        case .gemini: return "sparkle"
        case .mistral: return "wind"
        case .deepseek: return "water.waves"
        case .xai: return "xmark"
        case .perplexity: return "magnifyingglass"
        case .groq: return "bolt.fill"
        case .openrouter: return "arrow.triangle.branch"
        case .apple: return "apple.intelligence"
        }
    }

    /// Accent colour for the icon tile (hex RGB).
    public var colorHex: String {
        switch self {
        case .openAI: return "10A37F"
        case .anthropic: return "D97757"
        case .gemini: return "4285F4"
        case .mistral: return "FA520F"
        case .deepseek: return "4D6BFE"
        case .xai: return "1A1A1A"
        case .perplexity: return "20808D"
        case .groq: return "F55036"
        case .openrouter: return "6467F2"
        case .apple: return "8E5CF7"
        }
    }

    /// Base URL of an OpenAI-compatible Chat Completions API (nil = dedicated provider type).
    public var compatibleBaseURL: URL? {
        switch self {
        case .openAI, .anthropic, .apple: return nil
        case .gemini: return URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")
        case .mistral: return URL(string: "https://api.mistral.ai/v1")
        case .deepseek: return URL(string: "https://api.deepseek.com")
        case .xai: return URL(string: "https://api.x.ai/v1")
        case .perplexity: return URL(string: "https://api.perplexity.ai")
        case .groq: return URL(string: "https://api.groq.com/openai/v1")
        case .openrouter: return URL(string: "https://openrouter.ai/api/v1")
        }
    }

    /// Where users create an API key.
    public var apiKeyPageURL: URL {
        let s: String
        switch self {
        case .openAI: s = "https://platform.openai.com/api-keys"
        case .anthropic: s = "https://platform.claude.com/"
        case .gemini: s = "https://aistudio.google.com/apikey"
        case .mistral: s = "https://console.mistral.ai/api-keys"
        case .deepseek: s = "https://platform.deepseek.com/api_keys"
        case .xai: s = "https://console.x.ai/"
        case .perplexity: s = "https://www.perplexity.ai/settings/api"
        case .groq: s = "https://console.groq.com/keys"
        case .openrouter: s = "https://openrouter.ai/keys"
        case .apple: s = "https://support.apple.com/121115"
        }
        return URL(string: s)!
    }

    /// Keychain key of the user's API key for this provider.
    public var apiKeyStorageKey: String { "\(rawValue).api.key" }

    /// Whether the provider offers web search (used by Deep Research).
    public var supportsWebSearch: Bool {
        switch self {
        case .openAI, .anthropic, .perplexity: return true
        default: return false
        }
    }
}

/// How a request is paid for. Subscription usage is preferred by the Smart Engine;
/// API usage creates extra costs and therefore requires explicit user consent.
public enum AccessMode: String, Codable, Sendable, Hashable {
    /// Usage included in an existing plan (e.g. "Sign in with ChatGPT" plan usage).
    case subscription
    /// Metered, pay-as-you-go API usage billed to the user's own API key.
    case api
}

// MARK: - Model capabilities

public struct ModelCapabilities: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let streaming   = ModelCapabilities(rawValue: 1 << 0)
    public static let toolCalling = ModelCapabilities(rawValue: 1 << 1)
    public static let vision      = ModelCapabilities(rawValue: 1 << 2)
    public static let fileInput   = ModelCapabilities(rawValue: 1 << 3)
    public static let reasoning   = ModelCapabilities(rawValue: 1 << 4)
    public static let webSearch   = ModelCapabilities(rawValue: 1 << 5)

    public var labels: [String] {
        var result: [String] = []
        if contains(.streaming) { result.append("Streaming") }
        if contains(.toolCalling) { result.append("Tools") }
        if contains(.vision) { result.append("Vision") }
        if contains(.fileInput) { result.append("Files") }
        if contains(.reasoning) { result.append("Reasoning") }
        if contains(.webSearch) { result.append("Web") }
        return result
    }
}

/// Pricing in USD per million tokens. Only used for *estimates*; real costs come
/// from the provider's billing dashboard.
public struct ModelPricing: Codable, Sendable, Hashable {
    public var inputPerMTok: Double
    public var outputPerMTok: Double
    public init(inputPerMTok: Double, outputPerMTok: Double) {
        self.inputPerMTok = inputPerMTok
        self.outputPerMTok = outputPerMTok
    }
}

/// A model that is *actually* available through a connected account.
public struct AIModel: Identifiable, Codable, Sendable, Hashable {
    /// Unique across providers and access modes: "<provider>:<mode>:<slug>".
    public var id: String { "\(provider.rawValue):\(accessMode.rawValue):\(slug)" }
    public var slug: String
    public var displayName: String
    public var provider: ProviderID
    public var accessMode: AccessMode
    public var capabilities: ModelCapabilities
    public var contextWindow: Int?
    public var pricing: ModelPricing?
    /// Thinking levels reported by the provider or set by the user; nil = see `thinkingSupport`.
    public var thinking: ThinkingSupport?

    public init(slug: String,
                displayName: String,
                provider: ProviderID,
                accessMode: AccessMode,
                capabilities: ModelCapabilities,
                contextWindow: Int? = nil,
                pricing: ModelPricing? = nil,
                thinking: ThinkingSupport? = nil) {
        self.slug = slug
        self.displayName = displayName
        self.provider = provider
        self.accessMode = accessMode
        self.capabilities = capabilities
        self.contextWindow = contextWindow
        self.pricing = pricing
        self.thinking = thinking
    }
}

// MARK: - Messages

public enum MessageRole: String, Codable, Sendable {
    case system, user, assistant, tool
}

public enum ContentPart: Codable, Sendable, Hashable {
    case text(String)
    case image(data: Data, mimeType: String)
    case file(name: String, data: Data, mimeType: String)
    /// A tool call the assistant made (only inside one tool-calling turn).
    case toolUse(ToolCall)
    /// The result of a tool call, sent back to the model in a `.tool` message.
    case toolResult(callID: String, name: String, output: String, isError: Bool)
    /// Provider-specific item that must be echoed back unchanged within the same turn
    /// (e.g. Anthropic thinking blocks with signature, OpenAI encrypted reasoning items).
    /// Never sent to a different provider.
    case opaque(provider: String, json: String)

    public var textValue: String? {
        if case .text(let t) = self { return t }
        return nil
    }
}

public struct ChatMessage: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var role: MessageRole
    public var parts: [ContentPart]
    public var createdAt: Date

    public init(id: UUID = UUID(), role: MessageRole, parts: [ContentPart], createdAt: Date = Date()) {
        self.id = id
        self.role = role
        self.parts = parts
        self.createdAt = createdAt
    }

    public init(role: MessageRole, text: String) {
        self.init(role: role, parts: [.text(text)])
    }

    public var text: String {
        parts.compactMap(\.textValue).joined(separator: "\n")
    }

    public var hasImages: Bool {
        parts.contains { if case .image = $0 { return true } else { return false } }
    }

    public var hasFiles: Bool {
        parts.contains { if case .file = $0 { return true } else { return false } }
    }
}

// MARK: - Tools

public struct ToolDefinition: Codable, Sendable, Hashable {
    public var name: String
    public var description: String
    /// JSON schema of the tool input, as raw JSON.
    public var inputSchemaJSON: String

    public init(name: String, description: String, inputSchemaJSON: String) {
        self.name = name
        self.description = description
        self.inputSchemaJSON = inputSchemaJSON
    }
}

public struct ToolCall: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var argumentsJSON: String
    public init(id: String, name: String, argumentsJSON: String) {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
    }
}

// MARK: - Requests and streaming

public enum ReasoningEffort: String, Codable, Sendable, CaseIterable {
    /// Answers without thinking first ("none" at the providers). Named `off` because `.none` would mean "no value" in Swift.
    case off = "none"
    case minimal, low, medium, high, xhigh, max

    /// Next lower level, used when a model rejects the requested one.
    public var lower: ReasoningEffort? {
        switch self {
        case .max: return .xhigh
        case .xhigh: return .high
        case .high: return .medium
        case .medium: return .low
        case .low, .minimal, .off: return nil
        }
    }

    /// Suggested output budget: thinking counts towards the output limit.
    public var outputTokenBudget: Int {
        switch self {
        case .off, .minimal, .low: return 8_000
        case .medium: return 16_000
        case .high: return 32_000
        case .xhigh, .max: return 64_000
        }
    }
}

public struct ChatRequest: Sendable {
    public var model: AIModel
    public var messages: [ChatMessage]
    public var systemPrompt: String?
    public var maxOutputTokens: Int
    public var reasoningEffort: ReasoningEffort?
    public var tools: [ToolDefinition]
    /// Deep Research: let the provider search the web and return sources.
    public var webSearch: Bool
    /// Run as a server-side background job where the provider supports it (OpenAI Responses API with an API key).
    /// The provider then keeps working when the app is suspended; the stream can be resumed.
    public var background = false
    /// Resume a background job instead of starting a new request (no second request, no double billing).
    public var resumeFrom: ResponseCheckpoint?

    public init(model: AIModel,
                messages: [ChatMessage],
                systemPrompt: String? = nil,
                maxOutputTokens: Int = 4096,
                reasoningEffort: ReasoningEffort? = nil,
                tools: [ToolDefinition] = [],
                webSearch: Bool = false) {
        self.model = model
        self.messages = messages
        self.systemPrompt = systemPrompt
        self.maxOutputTokens = maxOutputTokens
        self.reasoningEffort = reasoningEffort
        self.tools = tools
        self.webSearch = webSearch
    }
}

public struct TokenUsage: Codable, Sendable, Hashable {
    public var inputTokens: Int
    public var outputTokens: Int
    public init(inputTokens: Int = 0, outputTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }
    public static func + (a: TokenUsage, b: TokenUsage) -> TokenUsage {
        TokenUsage(inputTokens: a.inputTokens + b.inputTokens, outputTokens: a.outputTokens + b.outputTokens)
    }
}

/// A web source returned by search-enabled providers.
public struct SourceRef: Codable, Sendable, Hashable {
    public var title: String
    public var url: String
    public init(title: String, url: String) { self.title = title; self.url = url }
}

/// Position in a provider-side background response: its ID and the last stream event received.
public struct ResponseCheckpoint: Sendable, Equatable, Codable {
    public var responseID: String
    public var sequence: Int
    public init(responseID: String, sequence: Int) { self.responseID = responseID; self.sequence = sequence }
}

public enum StreamEvent: Sendable, Equatable {
    case textDelta(String)
    case toolCall(ToolCall)
    case usage(TokenUsage)
    /// Visible progress such as "Searching the web…" (never hidden model reasoning).
    case status(String)
    case sources([SourceRef])
    /// Provider item to echo back in a follow-up tool turn (see `ContentPart.opaque`).
    case opaque(provider: String, json: String)
    case completed(stopReason: String?)
    /// Background job position (task ID + last event), stored so an interrupted stream can be resumed.
    case checkpoint(ResponseCheckpoint)
}

// MARK: - Connection status and usage

public enum ConnectionStatus: Sendable, Equatable {
    case notConnected
    case connected(accountLabel: String)
    case expired
    /// Integration exists in principle but a provider-side approval/prerequisite is missing.
    case unavailable(reason: String)
    case error(String)

    public var isUsable: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Only facts the provider actually reports. Nil fields mean "not officially available".
public struct UsageSnapshot: Sendable, Equatable {
    public var planName: String?
    public var remainingDescription: String?
    public var resetsAt: Date?
    public init(planName: String? = nil, remainingDescription: String? = nil, resetsAt: Date? = nil) {
        self.planName = planName
        self.remainingDescription = remainingDescription
        self.resetsAt = resetsAt
    }
}
