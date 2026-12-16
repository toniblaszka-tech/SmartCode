import XCTest
@testable import SmartCodeKit

/// Mock executor (tests only).
actor RecordingExecutor: AgentExecutor {
    var order: [String] = []
    var concurrent = 0
    var maxConcurrent = 0
    let failing: Set<String>
    let cost: Double
    let delayNs: UInt64

    init(failing: Set<String> = [], cost: Double = 0, delayNs: UInt64 = 20_000_000) {
        self.failing = failing
        self.cost = cost
        self.delayNs = delayNs
    }

    nonisolated func run(agent: AgentDefinition, task: AgentTask, sharedContext: String) async throws -> AgentResult {
        await begin(task.id)
        try await Task.sleep(nanoseconds: delayNs)
        await end()
        if failing.contains(task.id) { throw AIProviderError.server("boom") }
        return AgentResult(taskID: task.id, agentName: agent.name, output: "done \(task.id)\n\(sharedContext.count)",
                           modelName: "mock", usage: TokenUsage(), estimatedCostUSD: cost, durationSeconds: 0)
    }

    func begin(_ id: String) { order.append(id); concurrent += 1; maxConcurrent = max(maxConcurrent, concurrent) }
    func end() { concurrent -= 1 }
}

final class ExecutionPlanTests: XCTestCase {
    func testDetectsCycle() {
        let plan = ExecutionPlan(goal: "g", tasks: [
            AgentTask(id: "a", agentRole: "coding", title: "a", instructions: "", dependsOn: ["b"]),
            AgentTask(id: "b", agentRole: "coding", title: "b", instructions: "", dependsOn: ["a"]),
        ])
        XCTAssertThrowsError(try plan.validate(knownRoles: ["coding"], maxTasks: 10)) { e in
            XCTAssertEqual(e as? ExecutionPlan.ValidationError, .cycle)
        }
    }

    func testRejectsTooManyTasksAndUnknownAgents() {
        let many = ExecutionPlan(goal: "g", tasks: (0..<30).map { AgentTask(id: "\($0)", agentRole: "coding", title: "", instructions: "") })
        XCTAssertThrowsError(try many.validate(knownRoles: ["coding"], maxTasks: 12))
        let unknown = ExecutionPlan(goal: "g", tasks: [AgentTask(id: "a", agentRole: "hacker", title: "", instructions: "")])
        XCTAssertThrowsError(try unknown.validate(knownRoles: ["coding"], maxTasks: 12))
    }

    func testParsesFencedJSON() {
        let text = "Here:\n```json\n{\"goal\":\"x\",\"tasks\":[{\"id\":\"t1\",\"agentRole\":\"coding\",\"title\":\"T\",\"instructions\":\"I\",\"dependsOn\":[]}]}\n```"
        XCTAssertEqual(ExecutionPlan.parse(from: text)?.tasks.count, 1)
    }
}

final class OrchestratorTests: XCTestCase {
    func plan() -> ExecutionPlan {
        ExecutionPlan(goal: "Website", tasks: [
            AgentTask(id: "plan", agentRole: "planning", title: "Plan", instructions: ""),
            AgentTask(id: "code", agentRole: "coding", title: "Code", instructions: "", dependsOn: ["plan"]),
            AgentTask(id: "research", agentRole: "research", title: "Research", instructions: "", dependsOn: ["plan"]),
            AgentTask(id: "review", agentRole: "review", title: "Review", instructions: "", dependsOn: ["code", "research"]),
        ])
    }

    func testRespectsDependenciesAndRunsInParallel() async throws {
        let exec = RecordingExecutor()
        let results = try await AgentOrchestrator().run(plan: plan(), agents: BuiltInAgents.all, executor: exec)
        XCTAssertEqual(results.map(\.taskID), ["plan", "code", "research", "review"])
        let order = await exec.order
        XCTAssertEqual(order.first, "plan")
        XCTAssertEqual(order.last, "review")
        let maxC = await exec.maxConcurrent
        XCTAssertEqual(maxC, 2)
    }

    func testFailureSkipsDependents() async throws {
        let orchestrator = AgentOrchestrator()
        let results = try await orchestrator.run(plan: plan(), agents: BuiltInAgents.all, executor: RecordingExecutor(failing: ["code"]))
        XCTAssertFalse(results.contains { $0.taskID == "review" })
        let reviewState = await orchestrator.state(of: "review")
        XCTAssertEqual(reviewState, .skipped)
    }

    func testCostLimitStopsRun() async {
        var limits = OrchestratorLimits()
        limits.costLimitUSD = 0.5
        do {
            _ = try await AgentOrchestrator(limits: limits).run(plan: plan(), agents: BuiltInAgents.all, executor: RecordingExecutor(cost: 0.4))
            XCTFail("expected budget stop")
        } catch let e as AIProviderError {
            if case .budgetExceeded = e {} else { XCTFail("\(e)") }
        } catch { XCTFail("\(error)") }
    }

    func testCancellation() async {
        let task = Task {
            try await AgentOrchestrator().run(plan: plan(), agents: BuiltInAgents.all, executor: RecordingExecutor(delayNs: 2_000_000_000))
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        let result = await task.result
        if case .success = result { XCTFail("should be cancelled") }
    }

    func testTimeout() async {
        do {
            _ = try await withTimeout(seconds: 0.05) { try await Task.sleep(nanoseconds: 1_000_000_000); return 1 }
            XCTFail()
        } catch {}
    }
}

final class FileExtractorTests: XCTestCase {
    func testExtractsFiles() {
        let out = "File: src/index.html\n```html\n<h1>Hi</h1>\n```\n\nFile: ../etc/passwd\n```\nx\n```"
        let files = FileExtractor.extract(from: out)
        XCTAssertEqual(files.map(\.path), ["src/index.html"])
        XCTAssertEqual(files.first?.content, "<h1>Hi</h1>\n")
    }

    func testSanitize() {
        XCTAssertNil(FileExtractor.sanitize("/abs"))
        XCTAssertNil(FileExtractor.sanitize("a/../b"))
        XCTAssertNil(FileExtractor.sanitize(".ssh/id_rsa"))
        XCTAssertEqual(FileExtractor.sanitize("a/b.swift"), "a/b.swift")
    }
}
