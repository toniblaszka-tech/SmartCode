import Foundation

/// Generic provider for OpenAI-compatible Chat Completions APIs
/// (Google Gemini, Mistral, DeepSeek, xAI Grok, Perplexity, Groq, OpenRouter).
/// Always `.api` access with the user's own key; requests need explicit cost consent.
public struct CompatibleProvider: AIProvider {
    public let id: ProviderID
    private let baseURL: URL
    private let store: CredentialStore
    private let consent: APIConsentChecking
    private let registry: CapabilityRegistry
    private let transport: HTTPTransport

    /// `baseURL`: the user's custom base URL (proxy, gateway, local server); nil = official endpoint.
    public init?(id: ProviderID, store: CredentialStore, consent: APIConsentChecking,
                 registry: CapabilityRegistry = .shared, transport: HTTPTransport = URLSessionTransport(),
                 baseURL custom: URL? = nil) {
        guard let base = id.compatibleBaseURL else { return nil }
        self.id = id
        self.baseURL = custom ?? base
        self.store = store
        self.consent = consent
        self.registry = registry
        self.transport = transport
    }

    public func connectionStatus() async -> ConnectionStatus {
        let key = try? await store.readString(id.apiKeyStorageKey)
        return (key?.isEmpty == false) ? .connected(accountLabel: "\(id.displayName) API") : .notConnected
    }

    public func usageInfo() async -> UsageSnapshot? { nil }

    /// Validates a key with the free model list (or a 1-token call where no list exists).
    public func validate(apiKey: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.data(for: request)
        if response.statusCode == 401 || response.statusCode == 403 {
            throw Self.error(status: response.statusCode, body: String(data: data, encoding: .utf8) ?? "", provider: id)
        }
    }

    public func availableModels() async throws -> [AIModel] {
        let key = try await apiKey()
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.data(for: request)
        if !(200..<300).contains(response.statusCode) {
            if response.statusCode == 404, let fallback = Self.knownModels[id] {
                return fallback.map { registry.model(slug: $0, displayName: $0, provider: id, accessMode: .api) }
            }
            throw Self.error(status: response.statusCode, body: String(data: data, encoding: .utf8) ?? "", provider: id)
        }
        guard let json = JSON.object(data) else { throw AIProviderError.invalidResponse("models") }
        return Self.parseModels(json, provider: id, registry: registry)
    }

    /// Providers without a model list endpoint (as of 2026-12); users can still pick these.
    static let knownModels: [ProviderID: [String]] = [
        .perplexity: ["sonar", "sonar-pro", "sonar-reasoning-pro", "sonar-deep-research"],
    ]

    static func parseModels(_ json: [String: Any], provider: ProviderID, registry: CapabilityRegistry) -> [AIModel] {
        let items = json["data"] as? [[String: Any]] ?? json["models"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        return items.compactMap { m -> AIModel? in
            guard var slug = m["id"] as? String ?? m["name"] as? String else { return nil }
            if slug.hasPrefix("models/") { slug.removeFirst("models/".count) } // Gemini
            guard registry.isChatModel(slug: slug, provider: provider), seen.insert(slug).inserted else { return nil }
            let name = m["display_name"] as? String ?? m["name"] as? String ?? slug
            return registry.model(slug: slug, displayName: name.hasPrefix("models/") ? slug : name, provider: provider, accessMode: .api,
                                  thinking: ThinkingCatalog.reported(m, provider: provider, slug: slug))
        }
        .sorted { $0.slug > $1.slug }
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard await consent.isAPIUsageApproved(for: id) else { throw AIProviderError.apiCostsNotApproved(id) }
                    var urlRequest = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
                    urlRequest.httpMethod = "POST"
                    urlRequest.timeoutInterval = request.webSearch ? 900 : 300
                    urlRequest.setValue("Bearer \(try await apiKey())", forHTTPHeaderField: "Authorization")
                    urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    if id == .openrouter {
                        urlRequest.setValue("SmartCode", forHTTPHeaderField: "X-Title")
                    }
                    var attempt = request
                    var lines: AsyncThrowingStream<String, Error>
                    while true {
                        urlRequest.httpBody = try JSON.data(Self.body(attempt))
                        let (l, response) = try await transport.lines(for: urlRequest)
                        if (200..<300).contains(response.statusCode) { lines = l; break }
                        let body = await transport.collectBody(l)
                        if let effort = attempt.reasoningEffort, ReasoningSupport.isEffortRejection(status: response.statusCode, body: body) {
                            attempt.reasoningEffort = nil
                            continuation.yield(.status(ReasoningSupport.rejectedNotice(effort, now: nil)))
                            continue
                        }
                        throw Self.error(status: response.statusCode, body: body, provider: id)
                    }
                    var toolCalls: [Int: (id: String, name: String, args: String)] = [:]
                    var parser = SSEParser()
                    var usage = TokenUsage()
                    var sources: [SourceRef] = []
                    var finish: String?
                    var outputChars = 0
                    var thoughts = ""
                    for try await line in lines {
                        try Task.checkCancellation()
                        guard let event = parser.consume(line) else { continue }
                        if event.data == "[DONE]" { break }
                        guard let json = JSON.object(event.data) else { continue }
                        if let err = json["error"] as? [String: Any] {
                            throw AIProviderError.server(err["message"] as? String ?? "error")
                        }
                        if let choice = (json["choices"] as? [[String: Any]])?.first {
                            if let delta = choice["delta"] as? [String: Any] {
                                let text = Self.visibleText(delta["content"])
                                if !text.isEmpty {
                                    outputChars += text.count
                                    continuation.yield(.textDelta(text))
                                }
                                if id == .deepseek, let t = delta["reasoning_content"] as? String { thoughts += t }
                            }
                            for call in (choice["delta"] as? [String: Any])?["tool_calls"] as? [[String: Any]] ?? [] {
                                let index = call["index"] as? Int ?? 0
                                let fn = call["function"] as? [String: Any]
                                var current = toolCalls[index] ?? ("", "", "")
                                if let id = call["id"] as? String, !id.isEmpty { current.id = id }
                                if let name = fn?["name"] as? String, !name.isEmpty { current.name = name }
                                if let args = fn?["arguments"] as? String { current.args += args }
                                toolCalls[index] = current
                            }
                            if let reason = choice["finish_reason"] as? String { finish = reason }
                        }
                        if let u = json["usage"] as? [String: Any] {
                            usage = TokenUsage(inputTokens: u["prompt_tokens"] as? Int ?? 0, outputTokens: u["completion_tokens"] as? Int ?? 0)
                        }
                        // Perplexity returns its sources as `citations` (URLs) or `search_results`.
                        if let results = json["search_results"] as? [[String: Any]] {
                            sources = results.compactMap { r in (r["url"] as? String).map { SourceRef(title: r["title"] as? String ?? $0, url: $0) } }
                        } else if let urls = json["citations"] as? [String], sources.isEmpty {
                            sources = urls.map { SourceRef(title: $0, url: $0) }
                        }
                    }
                    // DeepSeek wants its thoughts back together with the results of the tools.
                    if !thoughts.isEmpty, !toolCalls.isEmpty, let data = try? JSON.data(["reasoning_content": thoughts]) {
                        continuation.yield(.opaque(provider: id.rawValue, json: String(decoding: data, as: UTF8.self)))
                    }
                    for index in toolCalls.keys.sorted() {
                        guard let call = toolCalls[index], !call.name.isEmpty else { continue }
                        continuation.yield(.toolCall(ToolCall(id: call.id.isEmpty ? "call_\(index)" : call.id,
                                                              name: call.name, argumentsJSON: call.args.isEmpty ? "{}" : call.args)))
                    }
                    if !sources.isEmpty { continuation.yield(.sources(sources)) }
                    if usage.outputTokens == 0 {
                        // Some compatible APIs omit usage when streaming: estimate for cost tracking.
                        usage = TokenUsage(inputTokens: ContextManager.estimateTokens(request.messages), outputTokens: outputChars / 4)
                    }
                    continuation.yield(.usage(usage))
                    continuation.yield(.completed(stopReason: finish))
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

    /// Text of a delta. Mistral sends parts while it thinks (`[{"type":"thinking",…}]`); only answer text is shown.
    static func visibleText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        return (content as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
    }

    /// Several APIs (e.g. DeepSeek reasoner, Mistral) reject two user or two assistant
    /// messages in a row, which happens after a failed or stopped answer. Merge them.
    static func mergeConsecutive(_ messages: [[String: Any]]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for m in messages {
            if var last = out.last,
               let role = m["role"] as? String, role == last["role"] as? String,
               role == "user" || role == "assistant",
               m["tool_calls"] == nil, last["tool_calls"] == nil,
               let a = last["content"] as? String, let b = m["content"] as? String {
                last["content"] = a + "\n\n" + b
                out[out.count - 1] = last
            } else {
                out.append(m)
            }
        }
        return out
    }

    static func body(_ request: ChatRequest) -> [String: Any] {
        var messages: [[String: Any]] = []
        let systemText = ([request.systemPrompt].compactMap { $0 } + request.messages.filter { $0.role == .system }.map(\.text))
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !systemText.isEmpty { messages.append(["role": "system", "content": systemText]) }
        for m in request.messages where m.role != .system {
            if m.role == .tool {
                for part in m.parts {
                    if case .toolResult(let callID, _, let output, _) = part {
                        messages.append(["role": "tool", "tool_call_id": callID, "content": output])
                    }
                }
                continue
            }
            let calls: [[String: Any]] = m.parts.compactMap { part in
                guard case .toolUse(let call) = part else { return nil }
                return ["id": call.id, "type": "function", "function": ["name": call.name, "arguments": call.argumentsJSON]]
            }
            if m.role == .assistant, !calls.isEmpty {
                var turn: [String: Any] = ["role": "assistant", "content": m.text.isEmpty ? (NSNull() as Any) : (m.text as Any), "tool_calls": calls]
                for case .opaque(let provider, let json) in m.parts where provider == request.model.provider.rawValue {
                    turn.merge(JSON.object(json) ?? [:]) { a, _ in a }
                }
                messages.append(turn)
                continue
            }
            let images = m.parts.compactMap { part -> String? in
                if case .image(let data, let mime) = part, m.role == .user { return "data:\(mime);base64,\(data.base64EncodedString())" }
                return nil
            }
            var text = m.text
            for part in m.parts {
                if case .file(let name, let data, let mime) = part, mime == "text/plain", let s = String(data: data, encoding: .utf8) {
                    text += "\n\nFile \(name):\n\(s)"
                }
            }
            if images.isEmpty || !request.model.capabilities.contains(.vision) {
                guard !text.isEmpty else { continue }
                messages.append(["role": m.role.rawValue, "content": text])
            } else {
                var content: [[String: Any]] = images.map { ["type": "image_url", "image_url": ["url": $0]] }
                if !text.isEmpty { content.insert(["type": "text", "text": text], at: 0) }
                messages.append(["role": m.role.rawValue, "content": content])
            }
        }
        messages = mergeConsecutive(messages)
        var body: [String: Any] = [
            "model": request.model.slug,
            "messages": messages,
            "stream": true,
            "max_tokens": request.maxOutputTokens,
        ]
        if let effort = request.model.thinkingLevel(for: request.reasoningEffort) {
            if request.model.provider == .openrouter {
                body["reasoning"] = ["effort": effort.rawValue]
            } else {
                body["reasoning_effort"] = effort.rawValue
                // Qwen on Groq would otherwise write its thoughts into the answer.
                if request.model.provider == .groq, effort != .off, request.model.slug.lowercased().contains("qwen") { body["reasoning_format"] = "hidden" }
            }
        }
        if !request.tools.isEmpty, request.model.capabilities.contains(.toolCalling) {
            body["tools"] = request.tools.map { tool -> [String: Any] in
                ["type": "function", "function": ["name": tool.name, "description": tool.description,
                                                  "parameters": JSON.object(tool.inputSchemaJSON) ?? ["type": "object"]]]
            }
        }
        return body
    }

    private func apiKey() async throws -> String {
        guard let key = try await store.readString(id.apiKeyStorageKey), !key.isEmpty else { throw AIProviderError.notConnected(id) }
        return key
    }

    static func error(status: Int, body: String, provider: ProviderID) -> AIProviderError {
        let json = JSON.object(body)
        let message = ((json?["error"] as? [String: Any])?["message"] as? String)
            ?? (json?["message"] as? String)
            ?? (json?["detail"] as? String)
            ?? String(body.prefix(300))
        switch status {
        case 401, 403: return .http(status: status, message: message.isEmpty ? "Invalid API key" : message)
        case 404: return .modelUnavailable(message)
        case 402, 429: return .usageLimitReached(message)
        case 500...: return .server(message)
        default: return .http(status: status, message: message)
        }
    }
}
