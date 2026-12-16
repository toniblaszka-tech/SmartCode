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
