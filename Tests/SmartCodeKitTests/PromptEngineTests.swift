import XCTest
@testable import SmartCodeKit

/// Test double that answers with a fixed text after an optional delay, or fails.
final class ScriptedProvider: AIProvider, @unchecked Sendable {
    let id: ProviderID
    let answer: String
    let delay: Double
    let error: AIProviderError?
    private let lock = NSLock()
    private(set) var requests: [ChatRequest] = []

    init(_ id: ProviderID = .openAI, answer: String, delay: Double = 0, error: AIProviderError? = nil) {
        self.id = id; self.answer = answer; self.delay = delay; self.error = error
    }

    func connectionStatus() async -> ConnectionStatus { .connected(accountLabel: "test") }
    func availableModels() async throws -> [AIModel] { [] }
    func usageInfo() async -> UsageSnapshot? { nil }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        lock.withLock { requests.append(request) }
        let (answer, delay, error) = (self.answer, self.delay, self.error)
        return AsyncThrowingStream { c in
            let task = Task {
                if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                if Task.isCancelled { c.finish(throwing: AIProviderError.cancelled); return }
                if let error { c.finish(throwing: error); return }
                c.yield(.textDelta(answer))
                c.finish()
            }
            c.onTermination = { _ in task.cancel() }
        }
    }
}

final class PromptEngineTests: XCTestCase {
    static let limits = CostLimits(dailyUSD: nil, monthlyUSD: nil, perProjectUSD: nil, perAgentRunUSD: nil)
    let fast = AIModel.test("gpt-5-mini", .openAI, .subscription)
    let strong = AIModel.test("gpt-5.2", .openAI, .subscription)

    private func engine(_ provider: ScriptedProvider) async -> SmartEngine {
        let registry = ProviderRegistry()
        await registry.register(provider, mode: .subscription)
        return SmartEngine(registry: registry, usage: UsageManager())
    }

    // MARK: Analysis

    func testTrivialMessagesAreNotOptimised() {
        for t in ["Hallo", "danke!", "ok", "👍", "Mach weiter", "Thanks"] {
            XCTAssertTrue(PromptEngine.isTrivial(t), t)
            XCTAssertNil(PromptEngine.resolve(.auto, text: t, context: PromptContext()), t)
        }
        XCTAssertFalse(PromptEngine.isTrivial("mach den button blau"))
    }

    func testAutoPicksModeByComplexityAndContext() {
        // Auto leaves short messages to the answering model (no extra round trip, no rewrite).
        XCTAssertNil(PromptEngine.resolve(.auto, text: "wie sortier ich ne liste in python", context: PromptContext()))
        let withHistory = PromptContext(history: [.init(isUser: true, text: "Bau mir einen Login in SwiftUI")])
        XCTAssertNil(PromptEngine.resolve(.auto, text: "mach das auch mit face id", context: withHistory))
        XCTAssertEqual(PromptEngine.resolve(.smart, text: "mach das auch mit face id", context: withHistory), .smart)
        let long = String(repeating: "Die App braucht Login, Datenbank, API und Tests für jedes Feature. ", count: 8)
        XCTAssertEqual(PromptEngine.resolve(.auto, text: long, context: PromptContext()), .advanced)
        XCTAssertNil(PromptEngine.resolve(.off, text: long, context: PromptContext()))
        XCTAssertEqual(PromptEngine.resolve(.fast, text: long, context: PromptContext()), .fast)
    }

    func testModelGetsOriginalWordsFirst() {
        let original = "bau mir ne app mit login und so"
        let sent = PromptEngine.messageForModel(original: original, optimized: "Goal: an app with sign-in")
        XCTAssertTrue(sent.hasPrefix(original))
        XCTAssertTrue(sent.contains("Goal: an app with sign-in"))
        XCTAssertEqual(PromptEngine.messageForModel(original: original, optimized: original), original)
        XCTAssertEqual(PromptEngine.messageForModel(original: original, optimized: "  "), original)
    }

    // MARK: Protection and validation

    func testCodeIsMaskedAndRestoredExactly() {
        let text = "fix das bitte\n```swift\nlet x = 1\n```\nund das hier\n```\nprint(2)\n```"
        let (masked, blocks) = PromptEngine.protect(text)
        XCTAssertEqual(blocks.count, 2)
        XCTAssertFalse(masked.contains("let x"))
        XCTAssertEqual(PromptEngine.restore(masked, blocks: blocks), text)
        XCTAssertNil(PromptEngine.restore(masked + " ⟦CODE_1⟧", blocks: blocks), "duplicated placeholder")
        XCTAssertNil(PromptEngine.restore("nur text", blocks: blocks), "missing placeholder")
    }

    func testValidationRejectsChangedValues() {
        let original = "erhöhe das timeout in src/net/client.ts auf 30 sekunden und nutze maxRetries"
        let good = "Erhöhe das Timeout in src/net/client.ts auf 30 Sekunden und verwende maxRetries."
        XCTAssertNil(PromptEngine.validate(original: original, optimized: good, blockCount: 0, mode: .fast))
        let changedNumber = "Erhöhe das Timeout in src/net/client.ts auf 60 Sekunden und verwende maxRetries."
        XCTAssertNotNil(PromptEngine.validate(original: original, optimized: changedNumber, blockCount: 0, mode: .fast))
        let changedPath = "Erhöhe das Timeout in src/client.ts auf 30 Sekunden und verwende maxRetries."
        XCTAssertNotNil(PromptEngine.validate(original: original, optimized: changedPath, blockCount: 0, mode: .fast))
        let renamed = "Erhöhe das Timeout in src/net/client.ts auf 30 Sekunden und verwende max_retries."
        XCTAssertNotNil(PromptEngine.validate(original: original, optimized: renamed, blockCount: 0, mode: .fast))
        XCTAssertNotNil(PromptEngine.validate(original: original, optimized: "  ", blockCount: 0, mode: .fast))
        let bloated = good + String(repeating: " Zusätzliche Anforderung.", count: 60)
        XCTAssertNotNil(PromptEngine.validate(original: original, optimized: bloated, blockCount: 0, mode: .fast))
    }

    func testGermanHyphenWordsAreNotTreatedAsFlags() {
        let tokens = PromptEngine.protectedTokens(in: "Bau einen Login-Screen und/oder eine Ein-/Ausgabe, starte mit npm run dev --port 3000")
        XCTAssertFalse(tokens.contains("-Screen"))
        XCTAssertFalse(tokens.contains("und/oder"))
        XCTAssertTrue(tokens.contains("--port"))
        XCTAssertTrue(tokens.contains("3000"))
    }

    func testParse() {
        let p = PromptEngine.parse("noise <intent>Will eine Liste sortieren</intent>\n<prompt>Wie sortiere ich eine Liste in Python?</prompt>")
        XCTAssertEqual(p?.prompt, "Wie sortiere ich eine Liste in Python?")
        XCTAssertEqual(p?.intent, "Will eine Liste sortieren")
        XCTAssertNil(PromptEngine.parse("Here is your prompt: sort a list"))
    }

    func testContextIsLimitedByModeAndHidesCode() {
        let history = (0..<20).map { PromptContext.Turn(isUser: $0 % 2 == 0, text: "Nachricht \($0) ```js\nsecret()\n```") }
        let ctx = PromptContext(history: history, projectName: "Shop", projectFiles: ["a.js", "b.js"])
        let fast = PromptEngine.contextBlock(ctx, mode: .fast)
        let smart = PromptEngine.contextBlock(ctx, mode: .smart)
        XCTAssertLessThan(fast.count, smart.count)
        XCTAssertFalse(smart.contains("secret()"))
        XCTAssertTrue(smart.contains("Nachricht 19"))
        XCTAssertFalse(smart.contains("Nachricht 5 "))
        XCTAssertFalse(fast.contains("a.js"), "fast mode sends no file list")
        XCTAssertTrue(smart.contains("a.js"))
    }

    // MARK: Model choice

    func testChoosesFastModelOfSameProviderOnly() {
        let claudeHaiku = AIModel.test("claude-haiku-4-5", .anthropic, .api)
        let chosen = PromptEngine.chooseModel(for: strong, among: [strong, fast, claudeHaiku])
        XCTAssertEqual(chosen?.slug, "gpt-5-mini")
        let claudeTarget = AIModel.test("claude-opus-4-6", .anthropic, .api)
        XCTAssertEqual(PromptEngine.chooseModel(for: claudeTarget, among: [strong, fast, claudeHaiku, claudeTarget])?.slug, "claude-haiku-4-5")
        XCTAssertNil(PromptEngine.chooseModel(for: AIModel.test("deepseek-reasoner", .deepseek, .api),
                                              among: [AIModel.test("deepseek-reasoner", .deepseek, .api)]))
    }

    // MARK: Whole pipeline

    func testOptimisesAndKeepsCode() async {
        let provider = ScriptedProvider(answer: "<intent>Fehler beheben</intent><prompt>Bitte behebe den Fehler in folgendem Code:\n⟦CODE_1⟧</prompt>")
        let engine = await engine(provider)
        let text = "fix den fehler\n```swift\nlet a = [1,2][5]\n```"
        let r = await PromptEngine.optimize(text, mode: .fast, context: PromptContext(), optimizer: fast, engine: engine, limits: Self.limits)
        XCTAssertEqual(r.outcome, .optimized)
        XCTAssertTrue(r.sent.contains("```swift\nlet a = [1,2][5]\n```"))
        XCTAssertTrue(r.sent.hasPrefix("Bitte behebe den Fehler"))
        XCTAssertEqual(r.original, text)
        let sentToOptimizer = provider.requests.first?.messages.first?.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined() ?? ""
        XCTAssertFalse(sentToOptimizer.contains("[1,2][5]"), "code is never sent to the optimiser")
        XCTAssertEqual(provider.requests.first?.reasoningEffort, .low)
    }

    func testTimeoutFallsBackToOriginal() async {
        let provider = ScriptedProvider(answer: "<prompt>x</prompt>", delay: 3)
        let engine = await engine(provider)
        let started = Date()
        let r = await PromptEngine.optimize("wie mache ich einen http request in swift", mode: .fast, context: PromptContext(),
                                            optimizer: fast, engine: engine, limits: Self.limits, timeout: 0.3)
        XCTAssertEqual(r.outcome, .failed)
        XCTAssertEqual(r.sent, "wie mache ich einen http request in swift")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.5)
    }

    func testProviderErrorFallsBackToOriginal() async {
        let provider = ScriptedProvider(answer: "", error: .http(status: 400, message: "bad"))
        let engine = await engine(provider)
        let r = await PromptEngine.optimize("erklär mir async await in swift", mode: .fast, context: PromptContext(),
                                            optimizer: fast, engine: engine, limits: Self.limits)
        XCTAssertEqual(r.outcome, .failed)
        XCTAssertEqual(r.sent, "erklär mir async await in swift")
    }

    func testChangedMeaningIsRejected() async {
        let provider = ScriptedProvider(answer: "<prompt>Setze den Port in server.js auf 8080.</prompt>")
        let engine = await engine(provider)
        let r = await PromptEngine.optimize("setz den port in server.js auf 3000", mode: .fast, context: PromptContext(),
                                            optimizer: fast, engine: engine, limits: Self.limits)
        XCTAssertEqual(r.outcome, .rejected)
        XCTAssertEqual(r.sent, "setz den port in server.js auf 3000")
        XCTAssertEqual(r.suggestion, "Setze den Port in server.js auf 8080.")
    }

    func testSkipsWithoutCallingTheModel() async {
        let provider = ScriptedProvider(answer: "<prompt>x</prompt>")
        let engine = await engine(provider)
        for text in ["Hallo", "```js\nconsole.log(1)\n```", "TypeError: x is not a function\n    at main (app.js:3:5)"] {
            let r = await PromptEngine.optimize(text, mode: .auto, context: PromptContext(), optimizer: fast, engine: engine, limits: Self.limits)
            XCTAssertEqual(r.outcome, .skipped, text)
            XCTAssertEqual(r.sent, text)
        }
        let off = await PromptEngine.optimize("bau eine todo app", mode: .off, context: PromptContext(), optimizer: fast, engine: engine, limits: Self.limits)
        XCTAssertEqual(off.outcome, .skipped)
        let none = await PromptEngine.optimize("bau eine todo app", mode: .fast, context: PromptContext(), optimizer: nil, engine: engine, limits: Self.limits)
        XCTAssertEqual(none.outcome, .skipped)
        XCTAssertTrue(provider.requests.isEmpty)
    }

    func testUnchangedWhenAlreadyClear() async {
        let provider = ScriptedProvider(answer: "<prompt>Wie sortiere ich eine Liste in Python?</prompt>")
        let engine = await engine(provider)
        let r = await PromptEngine.optimize("Wie sortiere ich eine Liste in Python?", mode: .fast, context: PromptContext(),
                                            optimizer: fast, engine: engine, limits: Self.limits)
        XCTAssertEqual(r.outcome, .unchanged)
    }
}
