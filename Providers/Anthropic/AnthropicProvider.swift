import Foundation

/// Anthropic provider using the official Claude API with the user's own API key.
///
/// Claude subscription (Free/Pro/Max/Ultra) sign-in is intentionally NOT implemented:
/// Anthropic does not permit third-party apps to offer Claude.ai login or to route
/// requests through consumer plan credentials (Claude Code docs, "Legal and compliance",
/// checked 2026-12-16). See Documentation/AUTHENTICATION.md.
public struct AnthropicProvider: AIProvider {
    public static let apiKeyStorageKey = "anthropic.api.key"
    public static let apiVersion = "2023-06-01"

    /// Status shown in Connected Accounts for the subscription option. Honest, not simulated.
    public static var subscriptionStatus: ConnectionStatus { .unavailable(
        reason: String(localized: "Anthropic does not allow third-party apps to sign in with Claude subscriptions. Use an Anthropic API key instead (billed separately).")
    ) }

    public let id: ProviderID = .anthropic
    private let store: CredentialStore
    private let consent: APIConsentChecking
    private let registry: CapabilityRegistry
    private let transport: HTTPTransport
    private let baseURL: URL

    public init(store: CredentialStore,
                consent: APIConsentChecking,
                registry: CapabilityRegistry = .shared,
                transport: HTTPTransport = URLSessionTransport(),
                baseURL: URL = URL(string: "https://api.anthropic.com/v1")!) {
        self.store = store
        self.consent = consent
        self.registry = registry
        self.transport = transport
        self.baseURL = baseURL
    }

    public func connectionStatus() async -> ConnectionStatus {
        let key = try? await store.readString(Self.apiKeyStorageKey)
        return (key?.isEmpty == false) ? .connected(accountLabel: String(localized: "Anthropic API key")) : .notConnected
    }

    public func usageInfo() async -> UsageSnapshot? { nil }

    /// Validates a key without storing it (GET /v1/models is free of charge).
    public func validate(apiKey: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw Self.error(status: response.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
    }

    public func availableModels() async throws -> [AIModel] {
        var url = URLComponents(url: baseURL.appendingPathComponent("models"), resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "limit", value: "100")]
        // Listing models is free; consent is only required for billed inference.
        let request = try await baseRequest(url.url!, requireConsent: false)
        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw Self.error(status: response.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = JSON.object(data) else { throw AIProviderError.invalidResponse("models") }
        return Self.parseModels(json, registry: registry)
    }

    static func parseModels(_ json: [String: Any], registry: CapabilityRegistry) -> [AIModel] {
        (json["data"] as? [[String: Any]] ?? []).compactMap { m in
            guard let slug = m["id"] as? String else { return nil }
            return registry.model(slug: slug, displayName: m["display_name"] as? String ?? slug,
                                  provider: .anthropic, accessMode: .api,
                                  thinking: ThinkingCatalog.reported(m, provider: .anthropic, slug: slug))
        }
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var attempt = request
                    var lines: AsyncThrowingStream<String, Error>
                    while true {
                        var urlRequest = try await baseRequest(baseURL.appendingPathComponent("messages"), requireConsent: true)
                        urlRequest.httpMethod = "POST"
                        urlRequest.setValue("application/json", forHTTPHeaderField: "content-type")
                        urlRequest.httpBody = try JSON.data(Self.messagesBody(attempt))
                        let (l, response) = try await transport.lines(for: urlRequest)
                        if (200..<300).contains(response.statusCode) { lines = l; break }
                        let body = await transport.collectBody(l)
                        // A model that rejects the effort level is retried one level lower, then without.
                        if let effort = attempt.reasoningEffort, ReasoningSupport.isEffortRejection(status: response.statusCode, body: body) {
                            attempt.reasoningEffort = effort.lower
                            continuation.yield(.status(ReasoningSupport.rejectedNotice(effort, now: effort.lower)))
                            continue
                        }
                        throw Self.error(status: response.statusCode, body: body)
                    }
                    var parser = SSEParser()
                    var state = StreamState()
                    for try await line in lines {
                        try Task.checkCancellation()
                        guard let event = parser.consume(line), let json = JSON.object(event.data) else { continue }
                        if try Self.handle(json, state: &state, continuation: continuation) { break }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: AIProviderError.cancelled)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    struct StreamState {
        var sources: [SourceRef] = []
        var usage = TokenUsage()
        var stopReason: String?
        var toolBlocks: [Int: (id: String, name: String, json: String)] = [:]
        /// Thinking blocks are kept (text + signature) so they can be echoed back after tool use.
        var thinkingBlocks: [Int: (thinking: String, signature: String)] = [:]
        var redactedBlocks: [Int: String] = [:]
    }

    static func handle(_ json: [String: Any], state: inout StreamState,
                       continuation: AsyncThrowingStream<StreamEvent, Error>.Continuation) throws -> Bool {
        switch json["type"] as? String ?? "" {
        case "message_start":
            let usage = (json["message"] as? [String: Any])?["usage"] as? [String: Any]
            state.usage.inputTokens = usage?["input_tokens"] as? Int ?? 0
        case "content_block_start":
            let block = json["content_block"] as? [String: Any]
            switch block?["type"] as? String {
            case "tool_use":
                if let index = json["index"] as? Int {
                    state.toolBlocks[index] = (block?["id"] as? String ?? "", block?["name"] as? String ?? "", "")
                }
            case "thinking":
                if let index = json["index"] as? Int {
                    state.thinkingBlocks[index] = (block?["thinking"] as? String ?? "", block?["signature"] as? String ?? "")
                }
            case "redacted_thinking":
                if let index = json["index"] as? Int, let data = block?["data"] as? String {
                    state.redactedBlocks[index] = data
                }
            case "server_tool_use":
                continuation.yield(.status(String(localized: "Searching the web…")))
            case "web_search_tool_result":
                for r in block?["content"] as? [[String: Any]] ?? [] {
                    guard let url = r["url"] as? String, !state.sources.contains(where: { $0.url == url }) else { continue }
                    state.sources.append(SourceRef(title: r["title"] as? String ?? url, url: url))
                }
            default:
                break
            }
        case "content_block_delta":
            let delta = json["delta"] as? [String: Any]
            switch delta?["type"] as? String {
            case "text_delta":
                if let text = delta?["text"] as? String { continuation.yield(.textDelta(text)) }
            case "thinking_delta":
                if let index = json["index"] as? Int, let t = delta?["thinking"] as? String {
                    state.thinkingBlocks[index]?.thinking += t
                }
            case "signature_delta":
                if let index = json["index"] as? Int, let sig = delta?["signature"] as? String {
                    state.thinkingBlocks[index]?.signature += sig
                }
            case "input_json_delta":
                if let index = json["index"] as? Int, let partial = delta?["partial_json"] as? String {
                    state.toolBlocks[index]?.json += partial
                }
            default: break
            }
        case "content_block_stop":
            guard let index = json["index"] as? Int else { break }
            if let tool = state.toolBlocks.removeValue(forKey: index) {
                continuation.yield(.toolCall(ToolCall(id: tool.id, name: tool.name, argumentsJSON: tool.json.isEmpty ? "{}" : tool.json)))
            } else if let block = state.thinkingBlocks.removeValue(forKey: index), !block.signature.isEmpty,
                      let data = try? JSON.data(["type": "thinking", "thinking": block.thinking, "signature": block.signature]),
                      let text = String(data: data, encoding: .utf8) {
                continuation.yield(.opaque(provider: "anthropic", json: text))
            } else if let redacted = state.redactedBlocks.removeValue(forKey: index),
                      let data = try? JSON.data(["type": "redacted_thinking", "data": redacted]),
                      let text = String(data: data, encoding: .utf8) {
                continuation.yield(.opaque(provider: "anthropic", json: text))
            }
        case "message_delta":
            if let usage = json["usage"] as? [String: Any], let out = usage["output_tokens"] as? Int {
                state.usage.outputTokens = out
            }
            state.stopReason = (json["delta"] as? [String: Any])?["stop_reason"] as? String
        case "message_stop":
            if !state.sources.isEmpty { continuation.yield(.sources(state.sources)) }
            continuation.yield(.usage(state.usage))
            continuation.yield(.completed(stopReason: state.stopReason))
            return true
        case "error":
            let err = json["error"] as? [String: Any]
            let type = err?["type"] as? String
            let message = err?["message"] as? String ?? "unknown"
            switch type {
            case "overloaded_error", "api_error": throw AIProviderError.server(message)
            case "rate_limit_error": throw AIProviderError.usageLimitReached(message)
            default: throw AIProviderError.invalidResponse(message)
            }
        default:
            break
        }
        return false
    }

    static func messagesBody(_ request: ChatRequest) -> [String: Any] {
        var messages: [[String: Any]] = []
        for message in request.messages where message.role != .system {
            var content: [[String: Any]] = []
            let role = message.role == .assistant ? "assistant" : "user"
            // Thinking blocks must come first in an assistant turn that used tools.
            for part in message.parts where message.role == .assistant {
                if case .opaque(let provider, let json) = part, provider == "anthropic", let block = JSON.object(json) {
                    content.append(block)
                }
            }
            for part in message.parts {
                switch part {
                case .toolResult(let callID, _, let output, let isError):
                    content.append(["type": "tool_result", "tool_use_id": callID, "content": output, "is_error": isError])
                case .text(let t) where !t.isEmpty:
                    content.append(["type": "text", "text": t])
                case .image(let data, let mime) where message.role == .user:
                    content.append(["type": "image", "source": ["type": "base64", "media_type": mime, "data": data.base64EncodedString()]])
                case .file(_, let data, let mime) where message.role == .user && mime == "application/pdf":
                    content.append(["type": "document", "source": ["type": "base64", "media_type": mime, "data": data.base64EncodedString()]])
                case .file(let name, let data, _) where message.role == .user:
                    // Plain-text documents are inlined; binary non-PDF files are rejected earlier by AttachmentValidator.
                    if let text = String(data: data, encoding: .utf8) {
                        content.append(["type": "text", "text": "File \(name):\n\(text)"])
                    }
                default: break
                }
            }
            for part in message.parts where message.role == .assistant {
                if case .toolUse(let call) = part {
                    content.append(["type": "tool_use", "id": call.id, "name": call.name,
                                    "input": JSON.object(call.argumentsJSON) ?? [String: Any]()])
                }
            }
            guard !content.isEmpty else { continue }
            // The Messages API requires alternating roles; merge consecutive same-role messages.
            if let last = messages.last, last["role"] as? String == role,
               var lastContent = last["content"] as? [[String: Any]] {
                lastContent += content
                messages[messages.count - 1]["content"] = lastContent
            } else {
                messages.append(["role": role, "content": content])
            }
        }
        var body: [String: Any] = [
            "model": request.model.slug,
            "max_tokens": request.maxOutputTokens,
            "messages": messages,
            "stream": true,
        ]
        let systemText = ([request.systemPrompt].compactMap { $0 } + request.messages.filter { $0.role == .system }.map(\.text))
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !systemText.isEmpty { body["system"] = systemText }
        if let effort = request.model.thinkingLevel(for: request.reasoningEffort) {
            let support = request.model.thinkingSupport
            switch (support.control, effort) {
            case (.budget, .off): break                     // these models think only when asked to
            case (.budget, _):
                // At least 1,024 tokens, and room for the answer itself below max_tokens.
                let wanted = effort == .low ? 4_096 : effort == .medium ? 10_000 : 24_000
                let budget = min(wanted, request.maxOutputTokens - 2_048)
                if budget >= 1_024 { body["thinking"] = ["type": "enabled", "budget_tokens": budget] }
            case (.effort, .off):
                // Claude 5 thinks unless it is switched off; Claude 4.6–4.8 only think when asked to.
                if (ReasoningSupport.claudeVersion(request.model.slug)?.major ?? 5) >= 5 { body["thinking"] = ["type": "disabled"] }
                body["output_config"] = ["effort": "low"]
            default:
                body["thinking"] = ["type": "adaptive"]
                body["output_config"] = ["effort": effort.rawValue]
            }
        }
        var tools: [[String: Any]] = request.tools.map { ["name": $0.name, "description": $0.description,
                                                          "input_schema": JSON.object($0.inputSchemaJSON) ?? ["type": "object"]] }
        if request.webSearch { tools.append(["type": "web_search_20250305", "name": "web_search", "max_uses": 8]) }
        if !tools.isEmpty { body["tools"] = tools }
        return body
    }

    private func baseRequest(_ url: URL, requireConsent: Bool) async throws -> URLRequest {
        if requireConsent, !(await consent.isAPIUsageApproved(for: .anthropic)) {
            throw AIProviderError.apiCostsNotApproved(.anthropic)
        }
        guard let key = try await store.readString(Self.apiKeyStorageKey), !key.isEmpty else {
            throw AIProviderError.notConnected(.anthropic)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 900
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        return request
    }

    static func error(status: Int, body: String) -> AIProviderError {
        let message = ((JSON.object(body)?["error"] as? [String: Any])?["message"] as? String) ?? String(body.prefix(300))
        switch status {
        case 401, 403: return .http(status: status, message: message.isEmpty ? "Invalid API key" : message)
        case 404: return .modelUnavailable(message)
        case 429: return .usageLimitReached(message)
        case 500...: return .server(message)
        default: return .http(status: status, message: message)
        }
    }
}
