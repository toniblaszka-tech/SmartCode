import XCTest
@testable import SmartCodeKit

final class TaskClassifierTests: XCTestCase {
    let c = TaskClassifier()

    func testSimpleQuestionIsLowComplexityChat() {
        let p = c.classify(messages: [ChatMessage(role: .user, text: "Hallo, wie geht's?")])
        XCTAssertEqual(p.dominantKind, .chat)
        XCTAssertLessThan(p.complexity, 0.3)
    }

    func testCodingDetected() {
        let p = c.classify(messages: [ChatMessage(role: .user, text: "Fix this Swift function, it throws an exception:\n```swift\nfunc a() {}\n```")])
        XCTAssertEqual(p.dominantKind, .coding)
    }

    func testImageNeedsVision() {
        let m = ChatMessage(role: .user, parts: [.text("Was ist das?"), .image(data: Data([1]), mimeType: "image/png")])
        XCTAssertTrue(c.classify(messages: [m]).needsVision)
    }

    func testLargeProjectIsComplex() {
        let text = """
        Entwickle eine vollständige Website mit Backend und Frontend als Projekt:
        - Login
        - Dashboard
        - API
        - Datenbank
        - Deploy
        """
        let p = c.classify(messages: [ChatMessage(role: .user, text: text)])
        XCTAssertGreaterThan(p.complexity, 0.5)
        XCTAssertNotEqual(ExecutionPlanner().recommend(for: p).mode, .chat)
    }
}

final class ModelRouterTests: XCTestCase {
    let router = ModelRouter()
    let simple = TaskClassifier().classify(messages: [ChatMessage(role: .user, text: "Hi")])

    func testPrefersSubscriptionOverAPI() throws {
        var prefs = RoutingPreferences()
        prefs.apiApprovedProviders = [.anthropic]
        let sub = AIModel.test("gpt-5", .openAI, .subscription)
        let api = AIModel.test("claude-sonnet-4-5", .anthropic, .api)
        let d = try router.route(task: simple, candidates: [api, sub], preferences: prefs, signals: RoutingSignals())
        XCTAssertEqual(d.model.id, sub.id)
        XCTAssertFalse(d.reasons.isEmpty)
    }

    func testAPIModelsExcludedWithoutConsent() {
        let api = AIModel.test("claude-sonnet-4-5", .anthropic, .api)
        XCTAssertThrowsError(try router.route(task: simple, candidates: [api], preferences: RoutingPreferences(), signals: RoutingSignals()))
    }

    func testCooldownExcludesModel() throws {
        let a = AIModel.test("gpt-5", .openAI, .subscription)
        let b = AIModel.test("gpt-5-mini", .openAI, .subscription)
        var s = RoutingSignals()
        s.coolingDown = [a.id]
        let d = try router.route(task: simple, candidates: [a, b], preferences: RoutingPreferences(), signals: s)
        XCTAssertEqual(d.model.id, b.id)
    }

    func testSimpleTaskPrefersFastModelComplexPrefersStrong() throws {
        let fast = AIModel.test("gpt-5-nano", .openAI, .subscription)
        let strong = AIModel.test("gpt-5-codex", .openAI, .subscription)
        let d1 = try router.route(task: simple, candidates: [fast, strong], preferences: RoutingPreferences(), signals: RoutingSignals())
        XCTAssertEqual(d1.model.id, fast.id)
        let hard = TaskClassifier().classify(messages: [ChatMessage(role: .user, text: String(repeating: "Refactor this Swift class and fix the compile bug in the API. ", count: 20) + "\n```swift\nclass A {}\n```")])
        let d2 = try router.route(task: hard, candidates: [fast, strong], preferences: RoutingPreferences(), signals: RoutingSignals())
        XCTAssertEqual(d2.model.id, strong.id)
    }

    func testContextWindowIsHardFilter() {
        var task = simple
        task.estimatedInputTokens = 1_000_000
        XCTAssertThrowsError(try router.route(task: task, candidates: [.test("gpt-5", .openAI, .subscription)], preferences: RoutingPreferences(), signals: RoutingSignals()))
    }
}

final class CostAndContextTests: XCTestCase {
    func testSubscriptionCostsNothing() {
        XCTAssertEqual(CostManager().estimateCost(model: .test("gpt-5", .openAI, .subscription), inputTokens: 1_000_000, outputTokens: 1_000_000), 0)
    }

    func testBudgetBlocksAndWarns() {
        let cm = CostManager()
        var limits = CostLimits(dailyUSD: 1, monthlyUSD: 10, perProjectUSD: nil, perAgentRunUSD: nil)
        limits.warningThreshold = 0.8
        XCTAssertEqual(cm.check(estimatedCost: 0.5, spentToday: 0.6, spentThisMonth: 1, spentOnProject: nil, limits: limits),
                       .blocked(String(format: "%@ $%.2f / $%.2f", String(localized: "Daily limit"), 0.6, 1.0)))
        if case .warning = cm.check(estimatedCost: 0.1, spentToday: 0.75, spentThisMonth: 1, spentOnProject: nil, limits: limits) {} else { XCTFail() }
        XCTAssertEqual(cm.check(estimatedCost: 0, spentToday: 99, spentThisMonth: 99, spentOnProject: nil, limits: limits), .allowed)
    }

    func testContextFitKeepsRecentAndSystem() {
        var msgs = [ChatMessage(role: .system, text: "sys")]
        for i in 0..<200 { msgs.append(ChatMessage(role: i % 2 == 0 ? .user : .assistant, text: String(repeating: "x", count: 400))) }
        let fitted = ContextManager().fit(msgs, budget: 2_000)
        XCTAssertEqual(fitted.first?.text, "sys")
        XCTAssertLessThanOrEqual(ContextManager.estimateTokens(fitted), 2_200)
        XCTAssertEqual(fitted.last?.id, msgs.last?.id)
    }

    func testContextFitKeepsEarlierUserRequests() {
        var msgs: [ChatMessage] = [ChatMessage(role: .user, text: "Build a habit tracker in SwiftUI. It must work offline and support dark mode.")]
        for i in 0..<120 {
            msgs.append(ChatMessage(role: .assistant, text: String(repeating: "answer \(i) ", count: 60)))
            msgs.append(ChatMessage(role: .user, text: "change number \(i)"))
        }
        let fitted = ContextManager().fit(msgs, budget: 6_000)
        let note = fitted.first { $0.role == .system }?.text ?? ""
        XCTAssertTrue(note.contains("must work offline and support dark mode"), note)
        XCTAssertTrue(note.contains("oldest first"))
        XCTAssertLessThanOrEqual(ContextManager.estimateTokens(fitted), 6_000)
        XCTAssertEqual(fitted.last?.id, msgs.last?.id)
        XCTAssertEqual(fitted.dropFirst().first?.role, .user)
        // A given summary replaces the generated note.
        let summarised = ContextManager().fit(msgs, budget: 6_000, summary: "habit tracker, offline, dark mode")
        XCTAssertEqual(summarised.first?.text, "Summary of earlier conversation: habit tracker, offline, dark mode")
    }

    func testEarlierRequestsNoteRespectsLimit() {
        let omitted = (0..<50).map { ChatMessage(role: .user, text: "request \($0) " + String(repeating: "y", count: 900)) }
        let note = ContextManager.earlierRequestsNote(omitted, maxCharacters: 2_000)
        XCTAssertLessThanOrEqual(note.count, 2_000)
        XCTAssertTrue(note.contains("request 0 "))
        XCTAssertTrue(note.contains("request 49 "))
        XCTAssertEqual(ContextManager.earlierRequestsNote([ChatMessage(role: .assistant, text: "x")], maxCharacters: 500),
                       "Earlier messages were omitted to fit the context window.")
    }

    func testUsageManagerCooldownAndSuccess() async {
        let u = UsageManager()
        await u.markLimitReached(modelID: "m", until: Date().addingTimeInterval(60))
        let cooling = await u.isCoolingDown("m")
        XCTAssertTrue(cooling)
        await u.reportOutcome(modelID: "m", kind: .coding, success: false)
        let rate = await u.successRate(modelID: "m", kind: .coding)!
        XCTAssertLessThan(rate, 0.8)
    }

    func testHealthCircuitBreaker() async {
        let h = ProviderHealthMonitor(failureThreshold: 2, openDuration: 60)
        await h.recordFailure(.openAI)
        await h.recordFailure(.openAI)
        let score = await h.score(.openAI)
        XCTAssertEqual(score, 0)
    }
}

final class MemorySelectorTests: XCTestCase {
    func testSmallMemoryIsSentWhole() {
        let items = [MemorySelector.Item(text: "Prefers Swift", date: Date(timeIntervalSince1970: 1)),
                     MemorySelector.Item(text: "Lives in Berlin", date: Date(timeIntervalSince1970: 2))]
        XCTAssertEqual(MemorySelector.select(items, query: "anything"), items)
    }

    func testLargeMemoryPrefersRelevantItemsWithinBudget() {
        var items = (0..<200).map { MemorySelector.Item(text: "Unrelated note number \($0) " + String(repeating: "z", count: 80),
                                                        date: Date(timeIntervalSince1970: Double($0))) }
        items.insert(MemorySelector.Item(text: "Uses a Contabo server for the backend", date: Date(timeIntervalSince1970: 0)), at: 0)
        let chosen = MemorySelector.select(items, query: "Wie richte ich meinen Contabo Server ein?", maxCharacters: 2_000)
        XCTAssertTrue(chosen.contains { $0.text.contains("Contabo") })
        XCTAssertLessThanOrEqual(chosen.reduce(0) { $0 + $1.text.count + 3 }, 2_000)
        // Original order is kept.
        XCTAssertEqual(chosen.first?.text, "Uses a Contabo server for the backend")
    }
}
