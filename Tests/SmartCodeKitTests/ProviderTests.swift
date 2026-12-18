import XCTest
@testable import SmartCodeKit

final class SSEParserTests: XCTestCase {
    func testParsesEventAndData() {
        var p = SSEParser()
        XCTAssertNil(p.consume("event: response.output_text.delta"))
        let e = p.consume("data: {\"type\":\"x\"}")
        XCTAssertEqual(e, SSEEvent(event: "response.output_text.delta", data: "{\"type\":\"x\"}"))
    }

    func testIgnoresCommentsAndHandlesCRLF() {
        var p = SSEParser()
        XCTAssertNil(p.consume(": keep-alive"))
        XCTAssertEqual(p.consume("data: hi\r")?.data, "hi")
    }
}

final class PKCETests: XCTestCase {
    func testChallengeMatchesSHA256() {
        XCTAssertEqual(PKCEBundle.challenge(for: "dBjftJeZ4CVP-mJ92K9XHvGcfxcBEWRl4bvVwNo-hYbg"),
                       "m0lMwf8djKkRS2FM6vcXw2q_260-D7bD--huH-aCRWw")
    }

    func testFreshValuesEachTime() throws {
        let a = try PKCEBundle.generate(), b = try PKCEBundle.generate()
        XCTAssertNotEqual(a.verifier, b.verifier)
        XCTAssertNotEqual(a.state, b.state)
        XCTAssertGreaterThanOrEqual(a.verifier.count, 43)
    }
}

final class ChatGPTAuthTests: XCTestCase {
    func testAuthorizeURLContainsRequiredParameters() throws {
        let client = ChatGPTAuthClient(transport: StubTransport(), verifier: StubVerifier())
        let pending = try client.beginAuthorization(savedClientID: nil, hostID: "urn:uuid:1b4e28ba-2fa1-41d2-883f-0016d3cca427")
        let items = URLComponents(url: pending.url, resolvingAgainstBaseURL: false)!.queryItems!
        func q(_ n: String) -> String? { items.first { $0.name == n }?.value }
        XCTAssertEqual(q("client_id"), "dynamic_agent_client")
        XCTAssertEqual(q("code_challenge_method"), "S256")
        XCTAssertEqual(q("resource"), "https://api.openai.com/v1")
        XCTAssertTrue(q("scope")!.contains("chatgpt.tokens.use.direct"))
        XCTAssertEqual(q("redirect_uri"), "http://127.0.0.1:1455/auth/callback")
        XCTAssertNotNil(q("agent_name_hint"))
        XCTAssertEqual(q("state"), pending.pkce.state)
    }

    func testRejectsStateMismatch() async throws {
        let client = ChatGPTAuthClient(transport: StubTransport(), verifier: StubVerifier())
        let pending = try client.beginAuthorization(savedClientID: "oaiapp_1", hostID: "urn:uuid:x")
        let cb = URL(string: "http://127.0.0.1:1455/auth/callback?code=abc&state=WRONG")!
        do {
            _ = try await client.completeAuthorization(callback: cb, pending: pending)
            XCTFail("expected failure")
        } catch AIProviderError.invalidResponse(let m) {
            XCTAssertTrue(m.contains("state"))
        }
    }

    func testCodeExchangeStoresIssuedClientID() async throws {
        let transport = StubTransport()
        transport.replies["/oauth/token"] = .init(status: 200, body: """
        {"access_token":"at","refresh_token":"rt","id_token":"a.b.c","expires_in":3600,
         "scope":"openid offline_access resource.invoke chatgpt.tokens.use.direct"}
        """)
        let client = ChatGPTAuthClient(transport: transport, verifier: StubVerifier())
        let pending = try client.beginAuthorization(savedClientID: nil, hostID: "urn:uuid:x")
        let cb = URL(string: "http://127.0.0.1:1455/auth/callback?code=abc&state=\(pending.pkce.state)&client_id=oaiapp_42")!
        let tokens = try await client.completeAuthorization(callback: cb, pending: pending)
        XCTAssertEqual(tokens.clientID, "oaiapp_42")
        XCTAssertTrue(tokens.canUsePlan)
        XCTAssertEqual(tokens.accountEmail, "test@example.com")
        let body = String(data: transport.lastRequest!.httpBody!, encoding: .utf8)!
        XCTAssertTrue(body.contains("code_verifier=\(pending.pkce.verifier)"))
        XCTAssertFalse(body.contains("client_secret"))
    }

    func testIDTokenClaimValidation() {
        let now = Date()
        let payload: [String: Any] = ["iss": "https://auth.openai.com", "aud": "oaiapp_1", "exp": now.timeIntervalSince1970 + 60, "nonce": "n1"]
        XCTAssertNoThrow(try JWKSIDTokenVerifier.validateClaims(payload, issuer: "https://auth.openai.com", audience: "oaiapp_1", nonce: "n1", skew: 0, now: now))
        XCTAssertThrowsError(try JWKSIDTokenVerifier.validateClaims(payload, issuer: "https://auth.openai.com", audience: "other", nonce: "n1", skew: 0, now: now))
        XCTAssertThrowsError(try JWKSIDTokenVerifier.validateClaims(payload, issuer: "https://auth.openai.com", audience: "oaiapp_1", nonce: "n2", skew: 0, now: now))
    }
}

final class OpenAIProviderTests: XCTestCase {
    func testResponsesBodyUsesStoreFalseAndStreamTrue() {
        let model = AIModel.test("gpt-5", .openAI, .subscription)
        let req = ChatRequest(model: model, messages: [ChatMessage(role: .user, text: "Hi")], systemPrompt: "Be brief")
        let body = OpenAIProvider.responsesBody(req)
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["instructions"] as? String, "Be brief")
    }

    func testStreamsTextAndUsage() async throws {
        let store = InMemoryCredentialStore()
        try await store.writeString("sk-test", for: OpenAIProvider.apiKeyStorageKey)
        let t = StubTransport()
        t.streamLines = [
            "event: response.output_text.delta", #"data: {"type":"response.output_text.delta","delta":"Hal"}"#,
            "event: response.output_text.delta", #"data: {"type":"response.output_text.delta","delta":"lo"}"#,
            #"data: {"type":"response.completed","response":{"usage":{"input_tokens":5,"output_tokens":2}}}"#,
        ]
        let p = OpenAIProvider(credentials: .apiKey(store: store, key: OpenAIProvider.apiKeyStorageKey),
                               consent: FixedConsent(approved: [.openAI]), transport: t)
        let events = try await collect(p.stream(ChatRequest(model: .test("gpt-5", .openAI, .api), messages: [ChatMessage(role: .user, text: "Hi")])))
        XCTAssertEqual(events, [.textDelta("Hal"), .textDelta("lo"), .usage(TokenUsage(inputTokens: 5, outputTokens: 2)), .completed(stopReason: "completed")])
    }

    func testAPIUsageRequiresConsent() async throws {
        let store = InMemoryCredentialStore()
        try await store.writeString("sk-test", for: OpenAIProvider.apiKeyStorageKey)
        let p = OpenAIProvider(credentials: .apiKey(store: store, key: OpenAIProvider.apiKeyStorageKey),
                               consent: FixedConsent(approved: []), transport: StubTransport())
        do {
            _ = try await collect(p.stream(ChatRequest(model: .test("gpt-5", .openAI, .api), messages: [ChatMessage(role: .user, text: "Hi")])))
            XCTFail("expected consent error")
        } catch let e as AIProviderError {
            XCTAssertEqual(e, .apiCostsNotApproved(.openAI))
        }
    }

    func testPlanLimitErrorIsMapped() async throws {
        let e = OpenAIProvider.mapStreamError(code: "subscription_sharing_usage_limit_exceeded", message: nil)
        if case .usageLimitReached = e {} else { XCTFail() }
    }

    func testParsesSIWCModelList() {
        let json: [String: Any] = ["models": [["slug": "gpt-5", "display_name": "GPT-5", "visibility": "list"],
                                             ["slug": "hidden", "visibility": "hide"]]]
        let models = OpenAIProvider.parseModels(json, accessMode: .subscription, registry: .shared)
        XCTAssertEqual(models.map(\.slug), ["gpt-5"])
        XCTAssertEqual(models.first?.accessMode, .subscription)
    }
}

final class AnthropicProviderTests: XCTestCase {
    func testStreamsTextUsageAndStopReason() async throws {
        let store = InMemoryCredentialStore()
        try await store.writeString("sk-ant", for: AnthropicProvider.apiKeyStorageKey)
        let t = StubTransport()
        t.streamLines = [
            #"data: {"type":"message_start","message":{"usage":{"input_tokens":7}}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi"}}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":3}}"#,
            #"data: {"type":"message_stop"}"#,
        ]
        let p = AnthropicProvider(store: store, consent: FixedConsent(approved: [.anthropic]), transport: t)
        let events = try await collect(p.stream(ChatRequest(model: .test("claude-sonnet-4-5", .anthropic, .api), messages: [ChatMessage(role: .user, text: "Hi")])))
        XCTAssertEqual(events, [.textDelta("Hi"), .usage(TokenUsage(inputTokens: 7, outputTokens: 3)), .completed(stopReason: "end_turn")])
        XCTAssertEqual(t.lastRequest?.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
    }

    func testMergesConsecutiveRoles() {
        let req = ChatRequest(model: .test("claude-haiku", .anthropic, .api),
                              messages: [ChatMessage(role: .user, text: "a"), ChatMessage(role: .user, text: "b")])
        let msgs = AnthropicProvider.messagesBody(req)["messages"] as! [[String: Any]]
        XCTAssertEqual(msgs.count, 1)
    }

    func testSubscriptionIsHonestlyUnavailable() {
        if case .unavailable = AnthropicProvider.subscriptionStatus {} else { XCTFail() }
    }
}

final class ChatGPTInvalidGrantTests: XCTestCase {
    func testInvalidGrantCarriesIssuedClientID() async throws {
        let transport = StubTransport()
        transport.replies["/oauth/token"] = .init(status: 400, body: #"{"error":"invalid_grant"}"#)
        let client = ChatGPTAuthClient(transport: transport, verifier: StubVerifier())
        let pending = try client.beginAuthorization(savedClientID: nil, hostID: "urn:uuid:x")
        let cb = URL(string: "http://127.0.0.1:1455/auth/callback?code=abc&state=\(pending.pkce.state)&client_id=oaiapp_7")!
        do {
            _ = try await client.completeAuthorization(callback: cb, pending: pending)
            XCTFail("expected invalid_grant")
        } catch ChatGPTAuthError.invalidGrant(let id, _) {
            XCTAssertEqual(id, "oaiapp_7")
        }
    }
}

final class CompatibleProviderTests: XCTestCase {
    func testStreamsChatCompletionsAndPerplexitySources() async throws {
        let store = InMemoryCredentialStore()
        try await store.writeString("pplx-test-key-1234567", for: ProviderID.perplexity.apiKeyStorageKey)
        let t = StubTransport()
        t.streamLines = [
            #"data: {"choices":[{"delta":{"content":"Hal"}}]}"#,
            #"data: {"choices":[{"delta":{"content":"lo"},"finish_reason":"stop"}],"citations":["https://a.example"],"usage":{"prompt_tokens":3,"completion_tokens":2}}"#,
            "data: [DONE]",
        ]
        let p = CompatibleProvider(id: .perplexity, store: store, consent: FixedConsent(approved: [.perplexity]), transport: t)!
        let events = try await collect(p.stream(ChatRequest(model: .test("sonar", .perplexity, .api), messages: [ChatMessage(role: .user, text: "Hi")])))
        XCTAssertEqual(events, [.textDelta("Hal"), .textDelta("lo"), .sources([SourceRef(title: "https://a.example", url: "https://a.example")]),
                                .usage(TokenUsage(inputTokens: 3, outputTokens: 2)), .completed(stopReason: "stop")])
        XCTAssertEqual(t.lastRequest?.url?.absoluteString, "https://api.perplexity.ai/chat/completions")
    }

    func testEveryCompatibleProviderHasBaseURLAndRequiresConsent() async throws {
        for id in ProviderID.allCases where id.compatibleBaseURL != nil {
            let p = CompatibleProvider(id: id, store: InMemoryCredentialStore(), consent: FixedConsent(approved: []), transport: StubTransport())!
            do {
                _ = try await collect(p.stream(ChatRequest(model: .test("m", id, .api), messages: [ChatMessage(role: .user, text: "Hi")])))
                XCTFail("\(id) must require consent")
            } catch let e as AIProviderError {
                XCTAssertEqual(e, .apiCostsNotApproved(id))
            }
        }
    }

    func testWebSearchToolsAreAdded() {
        let req = ChatRequest(model: .test("gpt-5", .openAI, .api), messages: [ChatMessage(role: .user, text: "x")], webSearch: true)
        let tools = OpenAIProvider.responsesBody(req)["tools"] as? [[String: Any]]
        XCTAssertEqual(tools?.first?["type"] as? String, "web_search")
        let creq = ChatRequest(model: .test("claude-sonnet", .anthropic, .api), messages: [ChatMessage(role: .user, text: "x")], webSearch: true)
        let ctools = AnthropicProvider.messagesBody(creq)["tools"] as? [[String: Any]]
        XCTAssertEqual(ctools?.first?["type"] as? String, "web_search_20250305")
    }

    /// Normal chat with automatic web search: the native search tool goes out next to the connector functions,
    /// and the model decides (no forced tool choice).
    func testWebSearchToolIsSentTogetherWithFunctionTools() {
        let fn = ToolDefinition(name: "github__search", description: "Search code", inputSchemaJSON: #"{"type":"object","properties":{}}"#)
        var req = ChatRequest(model: .test("gpt-5", .openAI, .subscription), messages: [ChatMessage(role: .user, text: "News?")], tools: [fn], webSearch: true)
        var body = OpenAIProvider.responsesBody(req)
        var types = (body["tools"] as? [[String: Any]])?.compactMap { $0["type"] as? String } ?? []
        XCTAssertEqual(Set(types), ["function", "web_search"])
        XCTAssertNil(body["tool_choice"], "the model chooses its tools itself")
        req.tools = []
        req.background = true
        body = OpenAIProvider.responsesBody(req)
        types = (body["tools"] as? [[String: Any]])?.compactMap { $0["type"] as? String } ?? []
        XCTAssertEqual(types, ["web_search"], "server-side jobs keep the web search")
        XCTAssertEqual(body["background"] as? Bool, true)
        let creq = ChatRequest(model: .test("claude-sonnet", .anthropic, .api), messages: [ChatMessage(role: .user, text: "x")], tools: [fn], webSearch: true)
        let ctypes = (AnthropicProvider.messagesBody(creq)["tools"] as? [[String: Any]])?.compactMap { ($0["type"] as? String) ?? ($0["name"] as? String) } ?? []
        XCTAssertTrue(ctypes.contains("web_search_20250305"))
        XCTAssertEqual(ctypes.count, 2)
    }

    func testGeminiAndOpenRouterProfiles() {
        XCTAssertEqual(CapabilityRegistry.shared.profile(for: .test("gemini-3-pro", .gemini, .api)).tier, .frontier)
        XCTAssertEqual(CapabilityRegistry.shared.profile(for: .test("anthropic/claude-haiku-5", .openrouter, .api)).tier, .fast)
    }
}
