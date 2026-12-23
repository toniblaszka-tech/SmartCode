import Foundation

/// Checks whether the user explicitly enabled paid API usage for a provider.
/// Providers in `.api` mode refuse to send requests without it (defense in depth;
/// the Cost Manager checks budgets before routing as well).
public protocol APIConsentChecking: Sendable {
    func isAPIUsageApproved(for provider: ProviderID) async -> Bool
}

/// OpenAI provider.
/// - `.subscription`: Sign in with ChatGPT plan usage via the Responses API
///   (`store: false`, `stream: true` are mandatory in this flow).
/// - `.api`: the official OpenAI API with the user's own key (opt-in, billed).
public struct OpenAIProvider: AIProvider {
    public enum Credentials: Sendable {
        case chatGPTPlan(ChatGPTTokenManager)
        case apiKey(store: CredentialStore, key: String)
    }

    public static let apiKeyStorageKey = "openai.api.key"
    public let id: ProviderID = .openAI
    public let accessMode: AccessMode
    private let credentials: Credentials
    private let transport: HTTPTransport
    private let consent: APIConsentChecking
    private let registry: CapabilityRegistry
    private let baseURL: URL

    public init(credentials: Credentials,
                consent: APIConsentChecking,
                registry: CapabilityRegistry = .shared,
                transport: HTTPTransport = URLSessionTransport(),
                baseURL: URL = URL(string: "https://api.openai.com/v1")!) {
        self.credentials = credentials
        self.consent = consent
        self.registry = registry
        self.transport = transport
        self.baseURL = baseURL
        switch credentials {
        case .chatGPTPlan: accessMode = .subscription
        case .apiKey: accessMode = .api
        }
    }

    // MARK: Status

    public func connectionStatus() async -> ConnectionStatus {
        switch credentials {
        case .chatGPTPlan(let manager):
            do {
                guard let tokens = try await manager.current() else { return .notConnected }
                guard tokens.canUsePlan else {
                    return .unavailable(reason: String(localized: "ChatGPT plan usage was not granted for this sign-in."))
                }
                if tokens.isExpired() {
                    do { try await manager.forceRefresh(tokens) } catch { return .expired }
                }
                return .connected(accountLabel: tokens.accountEmail ?? tokens.accountName ?? "ChatGPT")
            } catch {
                return .error(error.localizedDescription)
            }
        case .apiKey(let store, let key):
            let stored = try? await store.readString(key)
            return (stored?.isEmpty == false) ? .connected(accountLabel: String(localized: "OpenAI API key")) : .notConnected
        }
    }

    public func usageInfo() async -> UsageSnapshot? {
        // No official usage endpoint is documented for SIWC plan usage; limits surface as
        // `subscription_sharing_usage_limit_exceeded` errors during streaming.
        nil
    }

    // MARK: Models

    public func availableModels() async throws -> [AIModel] {
        var request = try await authorizedRequest(baseURL.appendingPathComponent("models"))
        request.httpMethod = "GET"
        let (data, response) = try await transport.data(for: request)
        try checkStatus(response, data: data)
        guard let json = JSON.object(data) else { throw AIProviderError.invalidResponse("models") }
        return Self.parseModels(json, accessMode: accessMode, registry: registry)
    }

    /// Supports both shapes: SIWC (`models[]` with `slug`, `display_name`, `visibility`)
    /// and the public API (`data[]` with `id`).
    static func parseModels(_ json: [String: Any], accessMode: AccessMode, registry: CapabilityRegistry) -> [AIModel] {
        var result: [AIModel] = []
        if let models = json["models"] as? [[String: Any]] {
            for m in models where (m["visibility"] as? String ?? "list") == "list" {
                guard let slug = m["slug"] as? String else { continue }
                let name = m["display_name"] as? String ?? slug
                result.append(registry.model(slug: slug, displayName: name, provider: .openAI, accessMode: accessMode,
                                             thinking: ThinkingCatalog.reported(m, provider: .openAI, slug: slug)))
            }
        } else if let data = json["data"] as? [[String: Any]] {
            for m in data {
                guard let slug = m["id"] as? String, registry.isChatModel(slug: slug, provider: .openAI) else { continue }
                result.append(registry.model(slug: slug, displayName: slug, provider: .openAI, accessMode: accessMode))
            }
        }
        return result
    }

    // MARK: Streaming

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // If a model rejects the requested effort, retry one level lower (then without).
                    var attempt = request
                    var lines: AsyncThrowingStream<String, Error>
                    while true {
                        let urlRequest: URLRequest
                        if let checkpoint = attempt.resumeFrom {
                            urlRequest = try await makeResumeRequest(checkpoint)
                        } else {
                            urlRequest = try await makeResponsesRequest(attempt)
                        }
                        let (l, response) = try await transport.lines(for: urlRequest)
                        if (200..<300).contains(response.statusCode) { lines = l; break }
                        let body = await transport.collectBody(l)
                        if let effort = attempt.reasoningEffort, ReasoningSupport.isEffortRejection(status: response.statusCode, body: body) {
                            attempt.reasoningEffort = effort.lower
                            continuation.yield(.status(ReasoningSupport.rejectedNotice(effort, now: effort.lower)))
                            continue
                        }
                        throw Self.error(status: response.statusCode, body: body, mode: accessMode)
                    }
                    var parser = SSEParser()
                    var functionCalls: [String: (name: String, callID: String)] = [:]
                    var sources: [SourceRef] = []
                    // Background jobs: remember the response ID and the last event so the stream can be resumed.
                    var responseID = attempt.resumeFrom?.responseID
                    var lastReported = attempt.resumeFrom?.sequence ?? -1
                    for try await line in lines {
                        try Task.checkCancellation()
                        guard let event = parser.consume(line), event.data != "[DONE]",
                              let json = JSON.object(event.data) else { continue }
                        if attempt.background || attempt.resumeFrom != nil {
                            if responseID == nil, let id = (json["response"] as? [String: Any])?["id"] as? String { responseID = id }
                            if let id = responseID, let seq = json["sequence_number"] as? Int, seq >= lastReported + 10 || lastReported < 0 {
                                lastReported = seq
                                continuation.yield(.checkpoint(ResponseCheckpoint(responseID: id, sequence: seq)))
                            }
                        }
                        Self.collectSources(json, into: &sources, continuation: continuation)
                        if json["type"] as? String == "response.completed", !sources.isEmpty {
                            continuation.yield(.sources(sources))
                        }
                        let done = try Self.handle(json, continuation: continuation, functionCalls: &functionCalls)
                        if done { break }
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

    /// Handles one Responses API stream event. Returns true when the response is finished.
    static func handle(_ json: [String: Any],
                       continuation: AsyncThrowingStream<StreamEvent, Error>.Continuation,
                       functionCalls: inout [String: (name: String, callID: String)]) throws -> Bool {
        let type = json["type"] as? String ?? ""
        switch type {
        case "response.output_text.delta":
            if let delta = json["delta"] as? String { continuation.yield(.textDelta(delta)) }
        case "response.output_item.done":
            // Encrypted reasoning items are echoed back in follow-up tool turns (store=false).
            if let item = json["item"] as? [String: Any], item["type"] as? String == "reasoning",
               item["encrypted_content"] is String, let data = try? JSON.data(item),
               let text = String(data: data, encoding: .utf8) {
                continuation.yield(.opaque(provider: "openai", json: text))
            }
        case "response.output_item.added":
            if let item = json["item"] as? [String: Any], item["type"] as? String == "function_call",
               let itemID = item["id"] as? String {
                functionCalls[itemID] = (item["name"] as? String ?? "", item["call_id"] as? String ?? itemID)
            }
        case "response.function_call_arguments.done":
            if let itemID = json["item_id"] as? String, let call = functionCalls[itemID] {
                continuation.yield(.toolCall(ToolCall(id: call.callID, name: call.name, argumentsJSON: json["arguments"] as? String ?? "{}")))
            }
        case "response.completed", "response.incomplete":
            let response = json["response"] as? [String: Any]
            if let usage = response?["usage"] as? [String: Any] {
                continuation.yield(.usage(TokenUsage(inputTokens: usage["input_tokens"] as? Int ?? 0,
                                                     outputTokens: usage["output_tokens"] as? Int ?? 0)))
            }
            let reason = (response?["incomplete_details"] as? [String: Any])?["reason"] as? String
            continuation.yield(.completed(stopReason: reason ?? (type == "response.completed" ? "completed" : "incomplete")))
            return true
        case "response.failed":
            let err = (json["response"] as? [String: Any])?["error"] as? [String: Any]
            throw mapStreamError(code: err?["code"] as? String, message: err?["message"] as? String)
        case "error":
            throw mapStreamError(code: json["code"] as? String, message: json["message"] as? String)
        default:
            break
        }
        return false
    }

    /// Web search progress and `url_citation` annotations (Deep Research).
    static func collectSources(_ json: [String: Any], into sources: inout [SourceRef],
                               continuation: AsyncThrowingStream<StreamEvent, Error>.Continuation) {
        let type = json["type"] as? String ?? ""
        func add(_ annotation: [String: Any]) {
            guard annotation["type"] as? String == "url_citation", let url = annotation["url"] as? String,
                  !sources.contains(where: { $0.url == url }) else { return }
            sources.append(SourceRef(title: annotation["title"] as? String ?? url, url: url))
        }
        if type == "response.web_search_call.searching" || type == "response.web_search_call.in_progress" {
            continuation.yield(.status(String(localized: "Searching the web…")))
        } else if type == "response.output_text.annotation.added", let a = json["annotation"] as? [String: Any] {
            add(a)
        } else if type == "response.completed", let output = (json["response"] as? [String: Any])?["output"] as? [[String: Any]] {
            for item in output {
                for content in item["content"] as? [[String: Any]] ?? [] {
                    for a in content["annotations"] as? [[String: Any]] ?? [] { add(a) }
                }
            }
        }
    }

    static func mapStreamError(code: String?, message: String?) -> AIProviderError {
        switch code {
        case "subscription_sharing_usage_limit_exceeded":
            return .usageLimitReached(message ?? String(localized: "Your ChatGPT plan limit has been reached."))
        case "subscription_sharing_usage_unavailable":
            return .providerApprovalMissing(message ?? String(localized: "ChatGPT plan usage is unavailable for this account."))
        case "model_not_found":
            return .modelUnavailable(message ?? "")
        default:
            return .server(message ?? code ?? "unknown")
        }
    }

    /// Resumes a background response's stream after the last received event (official Responses API).
    func makeResumeRequest(_ checkpoint: ResponseCheckpoint) async throws -> URLRequest {
        var c = URLComponents(url: baseURL.appendingPathComponent("responses").appendingPathComponent(checkpoint.responseID), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "stream", value: "true"), URLQueryItem(name: "starting_after", value: String(checkpoint.sequence))]
        var urlRequest = try await authorizedRequest(c.url!)
        urlRequest.httpMethod = "GET"
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return urlRequest
    }

    /// Background mode needs the official API (an API key); ChatGPT plan requests stay normal streams.
    public func supportsBackground(_ model: AIModel) -> Bool {
        if case .apiKey = credentials { return model.provider == .openAI && baseURL.host == "api.openai.com" }
        return false
    }

    public func cancelBackground(responseID: String) async {
        guard var r = try? await authorizedRequest(baseURL.appendingPathComponent("responses").appendingPathComponent(responseID).appendingPathComponent("cancel")) else { return }
        r.httpMethod = "POST"
        _ = try? await transport.data(for: r)
    }

    func makeResponsesRequest(_ request: ChatRequest) async throws -> URLRequest {
        var urlRequest = try await authorizedRequest(baseURL.appendingPathComponent("responses"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        urlRequest.httpBody = try JSON.data(Self.responsesBody(request))
        return urlRequest
    }

    static func responsesBody(_ request: ChatRequest) -> [String: Any] {
        var input: [[String: Any]] = []
        for message in request.messages where message.role != .system {
            if message.role == .tool {
                for part in message.parts {
                    if case .toolResult(let callID, _, let output, _) = part {
                        input.append(["type": "function_call_output", "call_id": callID, "output": output])
                    }
                }
                continue
            }
            let isAssistant = message.role == .assistant
            if isAssistant {
                for part in message.parts {
                    if case .opaque(let provider, let json) = part, provider == "openai", let item = JSON.object(json) {
                        input.append(item)
                    }
                }
            }
            var content: [[String: Any]] = []
            for part in message.parts {
                switch part {
                case .text(let t):
                    content.append(["type": isAssistant ? "output_text" : "input_text", "text": t])
                case .image(let data, let mime) where !isAssistant:
                    content.append(["type": "input_image", "image_url": "data:\(mime);base64,\(data.base64EncodedString())"])
                case .file(let name, let data, let mime) where !isAssistant && mime == "text/plain":
                    // Text (source code, analysis reports) inline – input_file only accepts certain file types.
                    if let text = String(data: data, encoding: .utf8) {
                        content.append(["type": "input_text", "text": "File \(name):\n\(text)"])
                    }
                case .file(let name, let data, let mime) where !isAssistant:
                    content.append(["type": "input_file", "filename": name, "file_data": "data:\(mime);base64,\(data.base64EncodedString())"])
                default:
                    break
                }
            }
            if !content.isEmpty {
                input.append(["role": isAssistant ? "assistant" : "user", "content": content])
            }
            if isAssistant {
                for part in message.parts {
                    if case .toolUse(let call) = part {
                        input.append(["type": "function_call", "call_id": call.id, "name": call.name, "arguments": call.argumentsJSON])
                    }
                }
            }
        }
        var body: [String: Any] = [
            "model": request.model.slug,
            "input": input,
            "stream": true,
            "store": request.background,
            "max_output_tokens": request.maxOutputTokens,
        ]
        // Server-side job: keeps running when the app is suspended; stored so the stream can be resumed.
        if request.background { body["background"] = true }
        let systemText = ([request.systemPrompt].compactMap { $0 } + request.messages.filter { $0.role == .system }.map(\.text))
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !systemText.isEmpty { body["instructions"] = systemText }
        if let effort = request.model.thinkingLevel(for: request.reasoningEffort) {
            body["reasoning"] = ["effort": effort.rawValue]
            // Needed to continue reasoning across tool calls without server-side storage.
            if !request.tools.isEmpty && !request.background { body["include"] = ["reasoning.encrypted_content"] }
        }
        var tools: [[String: Any]] = request.tools.map { tool -> [String: Any] in
            ["type": "function", "name": tool.name, "description": tool.description,
             "parameters": JSON.object(tool.inputSchemaJSON) ?? [:]]
        }
        if request.webSearch { tools.append(["type": "web_search"]) }
        if !tools.isEmpty { body["tools"] = tools }
        return body
    }

    // MARK: Helpers

    private func authorizedRequest(_ url: URL) async throws -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 900
        switch credentials {
        case .chatGPTPlan(let manager):
            request.setValue("Bearer \(try await manager.validAccessToken())", forHTTPHeaderField: "Authorization")
        case .apiKey(let store, let key):
            guard await consent.isAPIUsageApproved(for: .openAI) else { throw AIProviderError.apiCostsNotApproved(.openAI) }
            guard let apiKey = try await store.readString(key), !apiKey.isEmpty else { throw AIProviderError.notConnected(.openAI) }
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func checkStatus(_ response: HTTPURLResponse, data: Data) throws {
        guard !(200..<300).contains(response.statusCode) else { return }
        throw Self.error(status: response.statusCode, body: String(data: data, encoding: .utf8) ?? "", mode: accessMode)
    }

    static func error(status: Int, body: String, mode: AccessMode) -> AIProviderError {
        let json = JSON.object(body)
        let err = json?["error"] as? [String: Any]
        let message = err?["message"] as? String ?? (body.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: status) : String(body.prefix(300)))
        if let code = err?["code"] as? String, code.hasPrefix("subscription_sharing") {
            return mapStreamError(code: code, message: message)
        }
        switch status {
        case 401: return mode == .subscription ? .sessionExpired(.openAI) : .http(status: 401, message: message)
        case 404: return .modelUnavailable(message)
        case 429: return .usageLimitReached(message)
        case 500...: return .server(message)
        default: return .http(status: status, message: message)
        }
    }
}
