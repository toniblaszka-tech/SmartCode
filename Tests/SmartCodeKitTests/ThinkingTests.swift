import XCTest
@testable import SmartCodeKit

/// The chosen thinking level must arrive in the real request – with a value the model accepts, or not at all.
final class ThinkingTests: XCTestCase {
    private func levels(_ p: ProviderID, _ slug: String) -> [String] { ThinkingCatalog.support(provider: p, slug: slug).levels.map(\.rawValue) }

    func testLevelsPerModel() {
        let table: [(ProviderID, String, String)] = [
            (.openAI, "gpt-6.3-astra", "low medium high xhigh max"),
            (.openAI, "gpt-6-luna", "none low medium high xhigh max"),
            (.openAI, "gpt-6.1-sol", "low medium high xhigh max"),
            (.openAI, "gpt-6-sol", "none low medium high xhigh max"),
            (.openAI, "gpt-5.6", "none low medium high xhigh max"),
            (.openAI, "gpt-5.4-mini", "none low medium high xhigh"),
            (.openAI, "gpt-5.4-pro", "medium high xhigh"),
            (.openAI, "gpt-5.3-codex", "low medium high xhigh"),
            (.openAI, "gpt-5.1", "none low medium high"),
            (.openAI, "gpt-5-nano", "minimal low medium high"),
            (.openAI, "gpt-5-chat-latest", ""), (.openAI, "gpt-4.1", ""), (.openAI, "o4-mini", "low medium high"), (.openAI, "o3-deep-research", ""),
            (.anthropic, "claude-opus-5-6", "low medium high xhigh max"),
            (.anthropic, "claude-haiku-5-5", "none low medium high xhigh max"),
            (.anthropic, "claude-sonnet-4-6", "none low medium high max"),
            (.anthropic, "claude-sonnet-4-5-20250929", "none low medium high"),
            (.anthropic, "claude-3-7-sonnet-20250219", ""),
            (.gemini, "gemini-2.5-flash", "none low medium high"), (.gemini, "gemini-2.5-pro", "low medium high"),
            (.gemini, "gemini-3.8-flash", "minimal low medium high"), (.gemini, "gemini-4-argon", "low medium high"), (.gemini, "gemini-2.0-flash", ""),
            (.deepseek, "deepseek-v4-pro", "none low high max"), (.deepseek, "deepseek-chat", ""),
            (.xai, "grok-4.7", "low medium high xhigh"), (.xai, "grok-4.3", "none low medium high"), (.xai, "grok-4.20-0309-reasoning", ""),
            (.mistral, "mistral-small-latest", "none high"), (.mistral, "magistral-medium-latest", ""),
            (.groq, "openai/gpt-oss-120b", "low medium high"), (.perplexity, "sonar-deep-research", "low medium high"), (.perplexity, "sonar", ""),
        ]
        for (p, slug, expected) in table { XCTAssertEqual(levels(p, slug).joined(separator: " "), expected, slug) }
    }

    func testAnUnsupportedLevelBecomesTheNextLowerOne() {
        let deepSeek = ThinkingCatalog.support(provider: .deepseek, slug: "deepseek-v4-pro")
        XCTAssertEqual(deepSeek.nearest(.medium), .low)
        XCTAssertEqual(deepSeek.nearest(.xhigh), .high)
        XCTAssertEqual(ThinkingSupport([.low, .medium, .high]).nearest(.off), .low, "a model that always thinks: as little as possible")
        XCTAssertEqual(ThinkingSupport([.medium, .high]).nearest(.low), .medium)
        XCTAssertEqual(ThinkingSupport([.off, .high]).nearest(.medium), .high, "never silently without thinking")
        XCTAssertNil(ThinkingSupport([.high]).nearest(.high), "nothing to choose, nothing to send")
        XCTAssertNil(ThinkingSupport.none.nearest(.high))
    }

    // MARK: Model lists

    func testLevelsFromTheProvidersOwnLists() throws {
        let open = CompatibleProvider.parseModels(JSON.object(#"""
        {"data":[{"id":"google/gemini-3.5-flash","reasoning":{"supported_efforts":["high","medium","low","minimal"],"mandatory":true}},
                 {"id":"x/all","reasoning":{"supported_efforts":null,"mandatory":true}},
                 {"id":"x/plain"},{"id":"x/toggle","reasoning":{"mandatory":false}}]}
        """#)!, provider: .openrouter, registry: .shared)
        func l(_ id: String) -> [ReasoningEffort] { open.first { $0.slug == id }!.thinkingSupport.levels }
        XCTAssertEqual(l("google/gemini-3.5-flash"), [.minimal, .low, .medium, .high])
        XCTAssertEqual(l("x/all"), [.minimal, .low, .medium, .high, .xhigh, .max])
        XCTAssertEqual(l("x/plain"), [])
        XCTAssertEqual(l("x/toggle"), [])

        let claude = AnthropicProvider.parseModels(JSON.object(#"""
        {"data":[{"id":"claude-new-7","display_name":"New","capabilities":{"effort":{"supported":true,"low":{"supported":true},"medium":{"supported":true},"high":{"supported":true},"xhigh":{"supported":false},"max":null}}},
                 {"id":"claude-opus-9-1","capabilities":{"effort":{"supported":false}}},{"id":"claude-opus-5-5"}]}
        """#)!, registry: .shared)
        XCTAssertEqual(claude[0].thinkingSupport.levels, [.low, .medium, .high])
        XCTAssertEqual(claude[1].thinkingSupport.levels, [])
        XCTAssertEqual(claude[2].thinkingSupport.levels.last, .max, "not in the list: from the documentation")

        let plan = OpenAIProvider.parseModels(JSON.object(#"{"models":[{"slug":"gpt-9-x","display_name":"X","supported_reasoning_levels":[{"effort":"medium","description":"m"},{"effort":"high"},{"effort":"ultra"}]}]}"#)!,
                                              accessMode: .subscription, registry: .shared)
        XCTAssertEqual(plan[0].thinkingSupport.levels, [.medium, .high])
    }

    // MARK: Real requests (what goes over the wire, captured at the transport)

    private func sent(_ slug: String, _ provider: ProviderID, _ effort: ReasoningEffort?, thinking: ThinkingSupport? = nil, maxTokens: Int = 32_000,
                      lines: [String] = ["data: [DONE]"], history: [ChatMessage] = [ChatMessage(role: .user, text: "Hi")]) async throws -> (body: [String: Any], events: [StreamEvent]) {
        let transport = StubTransport()
        transport.streamLines = lines
        let store = InMemoryCredentialStore()
        try await store.write(Data("test-key".utf8), for: provider.apiKeyStorageKey)
        let consent = FixedConsent(approved: [provider])
        var model = AIModel.test(slug, provider, .api)
        if let thinking { model.thinking = thinking }
        let request = ChatRequest(model: model, messages: history, maxOutputTokens: maxTokens, reasoningEffort: effort)
        let events: [StreamEvent]
        if provider == .anthropic {
            events = (try? await collect(AnthropicProvider(store: store, consent: consent, transport: transport).stream(request))) ?? []
        } else {
            events = (try? await collect(CompatibleProvider(id: provider, store: store, consent: consent, transport: transport)!.stream(request))) ?? []
        }
        return (JSON.object(transport.lastRequest?.httpBody ?? Data()) ?? [:], events)
    }

    func testEffortInRequestsOfCompatibleProviders() async throws {
        let table: [(ProviderID, String, ReasoningEffort, String?)] = [
            (.gemini, "gemini-3.8-flash", .minimal, "minimal"), (.gemini, "gemini-2.5-flash", .off, "none"), (.gemini, "gemini-2.5-pro", .max, "high"),
            (.xai, "grok-4.7", .xhigh, "xhigh"), (.xai, "grok-4.5", .xhigh, "high"), (.xai, "grok-4.20-0309-reasoning", .high, nil),
            (.deepseek, "deepseek-v4-pro", .max, "max"), (.deepseek, "deepseek-chat", .high, nil),
            (.mistral, "mistral-medium-3-5", .high, "high"), (.mistral, "mistral-medium-3-5", .off, "none"), (.mistral, "codestral-latest", .high, nil),
            (.groq, "openai/gpt-oss-20b", .low, "low"), (.perplexity, "sonar-deep-research", .low, "low"), (.perplexity, "sonar-pro", .high, nil),
        ]
        for (p, slug, wanted, expected) in table {
            let body = try await sent(slug, p, wanted).body
            XCTAssertEqual(body["model"] as? String, slug)
            XCTAssertEqual(body["reasoning_effort"] as? String, expected, "\(slug) \(wanted)")
            XCTAssertNil(body["reasoning"], slug)
        }
        let none = try await sent("grok-4.7", .xai, nil).body
        XCTAssertNil(none["reasoning_effort"], "without a choice nothing is sent")
        let router = try await sent("a/b", .openrouter, .high, thinking: ThinkingSupport([.low, .high])).body
        XCTAssertEqual((router["reasoning"] as? [String: Any])?["effort"] as? String, "high")
        XCTAssertNil(router["reasoning_effort"])
        let qwen = try await sent("qwen/qwen3.8-27b", .groq, .medium).body
        XCTAssertEqual(qwen["reasoning_format"] as? String, "hidden")
    }

    func testClaudeRequests() async throws {
        func parts(_ slug: String, _ e: ReasoningEffort?, max: Int = 32_000) async throws -> (String?, Int?, String?) {
            let b = try await sent(slug, .anthropic, e, maxTokens: max).body
            let t = b["thinking"] as? [String: Any]
            return (t?["type"] as? String, t?["budget_tokens"] as? Int, (b["output_config"] as? [String: Any])?["effort"] as? String)
        }
        var p = try await parts("claude-opus-5-6", .xhigh)
        XCTAssertTrue(p == ("adaptive", nil, "xhigh"))
        p = try await parts("claude-sonnet-4-6", .xhigh)
        XCTAssertTrue(p == ("adaptive", nil, "high"), "no xhigh on 4.6")
        p = try await parts("claude-haiku-5-5", .off)
        XCTAssertTrue(p == ("disabled", nil, "low"))
        p = try await parts("claude-opus-4-8", .off)
        XCTAssertTrue(p == (nil, nil, "low"))
        p = try await parts("claude-opus-5-6", .off)
        XCTAssertTrue(p == ("adaptive", nil, "low"), "cannot be switched off: lowest level instead of an invalid request")
        p = try await parts("claude-haiku-4-5-20251001", .high)
        XCTAssertTrue(p == ("enabled", 24_000, nil))
        p = try await parts("claude-haiku-4-5-20251001", .high, max: 8_000)
        XCTAssertEqual(p.1, 5_952, "always below max_tokens")
        p = try await parts("claude-haiku-4-5-20251001", .off)
        XCTAssertTrue(p == (nil, nil, nil))
    }

    func testOpenAIRequests() {
        func effort(_ slug: String, _ e: ReasoningEffort?) -> String? {
            (OpenAIProvider.responsesBody(ChatRequest(model: .test(slug, .openAI, .api), messages: [ChatMessage(role: .user, text: "Hi")], reasoningEffort: e))["reasoning"] as? [String: Any])?["effort"] as? String
        }
        XCTAssertEqual(effort("gpt-6.3-astra", .max), "max")
        XCTAssertEqual(effort("gpt-6.3-astra", .off), "low", "Astra rejects none")
        XCTAssertEqual(effort("gpt-5.6-luna", .off), "none")
        XCTAssertEqual(effort("gpt-5-nano", .minimal), "minimal")
        XCTAssertEqual(effort("gpt-5.4-pro", .low), "medium")
        XCTAssertNil(effort("gpt-4.1", .high))
        XCTAssertNil(effort("gpt-6.3-astra", nil))
    }

    func testARejectedLevelIsReportedAndTheAnswerStillComes() async throws {
        final class Picky: HTTPTransport, @unchecked Sendable {
            var bodies: [[String: Any]] = []
            func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.unsupportedURL) }
            func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
                let body = JSON.object(request.httpBody ?? Data()) ?? [:]
                bodies.append(body)
                let bad = body["reasoning_effort"] != nil
                let lines = bad ? [#"{"error":{"message":"Model does not support parameter reasoningEffort"}}"#]
                    : [#"data: {"choices":[{"delta":{"content":"Hallo"}}]}"#, "", "data: [DONE]", ""]
                return (AsyncThrowingStream { c in lines.forEach { c.yield($0) }; c.finish() },
                        HTTPURLResponse(url: request.url!, statusCode: bad ? 400 : 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let transport = Picky(), store = InMemoryCredentialStore()
        try await store.write(Data("k".utf8), for: ProviderID.xai.apiKeyStorageKey)
        let events = try await collect(CompatibleProvider(id: .xai, store: store, consent: FixedConsent(approved: [.xai]), transport: transport)!
            .stream(ChatRequest(model: .test("grok-4.7", .xai, .api), messages: [ChatMessage(role: .user, text: "Hi")], reasoningEffort: .high)))
        XCTAssertEqual(transport.bodies.count, 2)
        XCTAssertNil(transport.bodies[1]["reasoning_effort"])
        XCTAssertTrue(events.contains { if case .status(let s) = $0 { return s.contains("high") } else { return false } }, "the user is told")
        XCTAssertTrue(events.contains { if case .textDelta("Hallo") = $0 { return true } else { return false } })
    }

    func testThoughtsStayOutOfTheAnswer() async throws {
        let lines = [#"data: {"choices":[{"delta":{"content":[{"type":"thinking","thinking":[{"type":"text","text":"geheim"}]}]}}]}"#, "",
                     #"data: {"choices":[{"delta":{"content":[{"type":"text","text":"Ant"}]}}]}"#, "",
                     #"data: {"choices":[{"delta":{"content":"wort"}}]}"#, "", "data: [DONE]", ""]
        let events = try await sent("mistral-small-latest", .mistral, .high, lines: lines).events
        XCTAssertEqual(events.reduce("") { if case .textDelta(let t) = $1 { return $0 + t } else { return $0 } }, "Antwort")
    }

    func testDeepSeekGetsItsThoughtsBackWithToolResults() async throws {
        let lines = [#"data: {"choices":[{"delta":{"reasoning_content":"Ich suche."}}]}"#, "",
                     #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"search","arguments":"{}"}}]}}]}"#, "", "data: [DONE]", ""]
        let events = try await sent("deepseek-v4-pro", .deepseek, .high, lines: lines).events
        let opaque = events.compactMap { e -> ContentPart? in if case .opaque(let p, let j) = e { return .opaque(provider: p, json: j) } else { return nil } }
        XCTAssertEqual(opaque.count, 1)
        let history = [ChatMessage(role: .user, text: "x"),
                       ChatMessage(role: .assistant, parts: opaque + [.toolUse(ToolCall(id: "c1", name: "search", argumentsJSON: "{}"))]),
                       ChatMessage(role: .tool, parts: [.toolResult(callID: "c1", name: "search", output: "ok", isError: false)])]
        let second = try await sent("deepseek-v4-pro", .deepseek, .high, history: history).body
        XCTAssertEqual((second["messages"] as? [[String: Any]])?[1]["reasoning_content"] as? String, "Ich suche.")
        let other = try await sent("grok-4.7", .xai, .high, history: history).body
        XCTAssertNil((other["messages"] as? [[String: Any]])?[1]["reasoning_content"], "never to another provider")
    }

    // MARK: SmartCode's own levels

    private func task(_ text: String) -> TaskProfile { TaskClassifier().classify(messages: [ChatMessage(role: .user, text: text)]) }

    func testTiersChangeRouting() throws {
        let fast = AIModel.test("claude-haiku-5-5", .anthropic, .api), strong = AIModel.test("claude-opus-5-6", .anthropic, .api)
        var prefs = RoutingPreferences(); prefs.apiApprovedProviders = [.anthropic]
        let question = task("Was ist die Hauptstadt von Frankreich?")
        func chosen(_ t: SmartTier) throws -> String {
            try ModelRouter().route(task: question, candidates: [strong, fast], preferences: t.apply(to: prefs), signals: RoutingSignals()).model.slug
        }
        XCTAssertEqual(try chosen(.instant), fast.slug)
        XCTAssertEqual(try chosen(.thinking), strong.slug)
        XCTAssertEqual(try chosen(.max), strong.slug)
        // A level is no consent: without permission for paid usage nothing is chosen.
        XCTAssertThrowsError(try ModelRouter().route(task: question, candidates: [strong, fast], preferences: SmartTier.max.apply(to: RoutingPreferences()), signals: RoutingSignals()))
    }

    func testTiersChangeEffortReviewAndAgents() {
        let t = task("Hallo")
        XCTAssertEqual(SmartTier.allCases.map { $0.effort(for: t) }, [.off, .low, .high, .xhigh, .max])
        XCTAssertEqual(SmartTier.allCases.filter(\.checksAnswer), [.pro, .max])
        XCTAssertEqual(SmartTier.allCases.filter { $0.usesAgents(recommended: .multiAgent) }, [.max])
        XCTAssertFalse(SmartTier.max.usesAgents(recommended: .chat), "only when the task needs it")
        var limits = OrchestratorLimits(); limits.maxTasks = 6; limits.maxParallel = 2; limits.costLimitUSD = 1
        XCTAssertEqual(SmartTier.instant.apply(to: limits).maxTasks, 3)
        XCTAssertEqual(SmartTier.max.apply(to: limits), limits, "never more than the user allows")
    }

    func testAutoFollowsTheTask() {
        XCTAssertEqual(AutoThinking.level(for: task("Hallo")), .low)
        let hard = String(repeating: "Entwirf die Architektur, implementiere den Code und beweise die Komplexität des Algorithmus. ", count: 40)
        XCTAssertGreaterThanOrEqual(AutoThinking.level(for: task(hard)), .medium)
        XCTAssertEqual(AutoThinking.level(for: task("Hallo"), deep: true), .high)
        // Models that only think when asked are not made more expensive by "Auto".
        XCTAssertFalse(ThinkingCatalog.support(provider: .anthropic, slug: "claude-haiku-4-5").autoChooses)
        XCTAssertFalse(ThinkingCatalog.support(provider: .mistral, slug: "mistral-small-latest").autoChooses)
        XCTAssertTrue(ThinkingCatalog.support(provider: .openAI, slug: "gpt-6.3-astra").autoChooses)
    }

    func testReviewKeepsOrReplacesTheDraft() {
        let draft = String(repeating: "Eine Antwort. ", count: 20)
        XCTAssertNil(AnswerReview.corrected("OK", draft: draft))
        XCTAssertNil(AnswerReview.corrected(" ok.\n", draft: draft))
        XCTAssertNil(AnswerReview.corrected("", draft: draft))
        XCTAssertNil(AnswerReview.corrected("Abgeschn", draft: draft), "a cut-off review never replaces an answer")
        let better = String(repeating: "Eine bessere Antwort. ", count: 15).trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(AnswerReview.corrected(better, draft: draft), better)
    }
}
