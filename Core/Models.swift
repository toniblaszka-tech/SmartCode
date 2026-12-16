import Foundation

// MARK: - Provider identity

/// Identifies an AI provider. New providers (Gemini, Mistral, DeepSeek, Ollama …)
/// are added as new cases plus a type conforming to `AIProvider`.
public enum ProviderID: String, Codable, Sendable, CaseIterable, Hashable {
    case openAI = "openai"
    case anthropic = "anthropic"

    public var displayName: String {
        switch self {
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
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

    public init(slug: String,
                displayName: String,
                provider: ProviderID,
                accessMode: AccessMode,
                capabilities: ModelCapabilities,
                contextWindow: Int? = nil,
                pricing: ModelPricing? = nil) {
        self.slug = slug
        self.displayName = displayName
        self.provider = provider
        self.accessMode = accessMode
        self.capabilities = capabilities
        self.contextWindow = contextWindow
        self.pricing = pricing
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

public enum ReasoningEffort: String, Codable, Sendable {
    case low, medium, high
}

public struct ChatRequest: Sendable {
    public var model: AIModel
    public var messages: [ChatMessage]
    public var systemPrompt: String?
    public var maxOutputTokens: Int
    public var reasoningEffort: ReasoningEffort?
    public var tools: [ToolDefinition]

    public init(model: AIModel,
                messages: [ChatMessage],
                systemPrompt: String? = nil,
                maxOutputTokens: Int = 4096,
                reasoningEffort: ReasoningEffort? = nil,
                tools: [ToolDefinition] = []) {
        self.model = model
        self.messages = messages
        self.systemPrompt = systemPrompt
        self.maxOutputTokens = maxOutputTokens
        self.reasoningEffort = reasoningEffort
        self.tools = tools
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

public enum StreamEvent: Sendable, Equatable {
    case textDelta(String)
    case toolCall(ToolCall)
    case usage(TokenUsage)
    case completed(stopReason: String?)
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
