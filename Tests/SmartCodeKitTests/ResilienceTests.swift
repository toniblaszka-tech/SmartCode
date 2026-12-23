import XCTest
@testable import SmartCodeKit

/// Test double: fails the first `failures` streams with the given error, then answers.
final class FlakyProvider: AIProvider, @unchecked Sendable {
    let id: ProviderID = .anthropic
    let error: AIProviderError
    let failAfterText: Bool
    /// Starts to answer and never ends by itself.
    var hangs = false
    private let lock = NSLock()
    private var remaining: Int
    private(set) var calls = 0

    init(failures: Int, error: AIProviderError, failAfterText: Bool = false) {
        self.remaining = failures
        self.error = error
        self.failAfterText = failAfterText
    }

    func connectionStatus() async -> ConnectionStatus { .connected(accountLabel: "test") }
    func availableModels() async throws -> [AIModel] { [] }
    func usageInfo() async -> UsageSnapshot? { nil }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        let fail: Bool = lock.withLock {
            calls += 1
            if remaining > 0 { remaining -= 1; return true }
            return false
        }
        let error = self.error
        let afterText = failAfterText, hangs = hangs
        return AsyncThrowingStream { c in
            if fail {
                if afterText { c.yield(.textDelta("Hal")) }
                c.finish(throwing: error)
            } else {
                c.yield(.textDelta("Hallo"))
                if !hangs { c.finish() }
            }
        }
    }
}

final class ResilienceTests: XCTestCase {
    static let noLimits = CostLimits(dailyUSD: nil, monthlyUSD: nil, perProjectUSD: nil, perAgentRunUSD: nil)

    private func engine(with provider: FlakyProvider) async -> SmartEngine {
        let registry = ProviderRegistry()
        await registry.register(provider, mode: .api)
        return SmartEngine(registry: registry, usage: UsageManager())
    }

    private func request() -> ChatRequest {
        ChatRequest(model: .test("claude-sonnet-4-5", .anthropic, .api), messages: [ChatMessage(role: .user, text: "Hi")])
    }

    func testLostConnectionIsRetriedQuietly() async throws {
        let provider = FlakyProvider(failures: 2, error: .network("The network connection was lost."))
        let engine = await engine(with: provider)
        let text = TextBox()
        _ = try await engine.execute(request(), decision: nil, limits: Self.noLimits, onEvent: { event in
            if case .textDelta(let t) = event { await text.append(t) }
        })
        let result = await text.value
        XCTAssertEqual(result, "Hallo")
        XCTAssertEqual(provider.calls, 3)
    }

    /// "Stop" must end as stopped, not as a finished answer.
    func testStoppingAnAnswerIsNoSuccess() async {
        let provider = FlakyProvider(failures: 0, error: .cancelled)
        provider.hangs = true
        let engine = await engine(with: provider)
        let request = request()
        let work = Task { try await engine.execute(request, decision: nil, limits: Self.noLimits, onEvent: { _ in }) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        work.cancel()
        do { _ = try await work.value; XCTFail("a stopped answer is not finished") }
        catch { XCTAssertEqual(error as? AIProviderError, .cancelled) }
    }

    func testNoRetryAfterTextWasShown() async {
        let provider = FlakyProvider(failures: 1, error: .network("lost"), failAfterText: true)
        let engine = await engine(with: provider)
        do {
            _ = try await engine.execute(request(), decision: nil, limits: Self.noLimits, onEvent: { _ in })
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? AIProviderError, .network("lost"))
            XCTAssertEqual(provider.calls, 1, "a half-shown answer must not be duplicated")
        }
    }

    func testPermanentErrorsAreNotRetried() async {
        let provider = FlakyProvider(failures: 1, error: .http(status: 401, message: "bad key"))
        let engine = await engine(with: provider)
        do {
            _ = try await engine.execute(request(), decision: nil, limits: Self.noLimits, onEvent: { _ in })
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(provider.calls, 1)
        }
    }

    func testAgentStepRestartsAfterConnectionDropMidAnswer() async throws {
        let provider = FlakyProvider(failures: 2, error: .network("The network connection was lost."), failAfterText: true)
        let engine = await engine(with: provider)
        let model = AIModel.test("claude-sonnet-4-5", .anthropic, .api)
        let executor = SmartEngineAgentExecutor(engine: engine, candidates: { [model] }, preferences: RoutingPreferences(),
                                                limits: Self.noLimits, projectID: nil)
        let agent = AgentDefinition(name: "Coder", role: "coding", summary: "", systemPrompt: "", preferredModelID: model.id)
        let task = AgentTask(id: "t1", agentRole: "coding", title: "T", instructions: "Do it")
        let result = try await executor.run(agent: agent, task: task, sharedContext: "")
        XCTAssertEqual(result.output, "Hallo", "partial text of failed attempts must not leak into the result")
        XCTAssertEqual(provider.calls, 3)
    }

    func testTransientClassification() {
        XCTAssertTrue(AIProviderError.offline.isTransient)
        XCTAssertTrue(AIProviderError.network("x").isTransient)
        XCTAssertTrue(AIProviderError.http(status: 503, message: "").isTransient)
        XCTAssertFalse(AIProviderError.http(status: 400, message: "").isTransient)
        XCTAssertFalse(AIProviderError.usageLimitReached(nil).isTransient)
        XCTAssertFalse(AIProviderError.cancelled.isTransient)
    }

    func testSocketAbortMapsToNetworkError() {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: 53, userInfo: [NSLocalizedDescriptionKey: "Software caused connection abort"])
        guard case AIProviderError.network = URLSessionTransport.mapOther(posix) else { return XCTFail("not mapped") }
        XCTAssertEqual(URLSessionTransport.map(URLError(.networkConnectionLost)).isTransient, true)
        XCTAssertEqual(URLSessionTransport.map(URLError(.notConnectedToInternet)), .offline)
    }

    func testConsecutiveRolesAreMerged() {
        let merged = CompatibleProvider.mergeConsecutive([
            ["role": "system", "content": "s"],
            ["role": "user", "content": "a"],
            ["role": "user", "content": "b"],
            ["role": "assistant", "content": "c"],
        ])
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged[1]["content"] as? String, "a\n\nb")
    }
}

actor TextBox {
    var value = ""
    func append(_ t: String) { value += t }
}
