import XCTest
@testable import SmartCodeKit

/// The summary of the work: only real events, in order, each with its state and time.
final class WorkLogTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    private func stages(_ w: WorkLog) -> [String] { w.steps.map { $0.stage!.rawValue } }

    func testASimpleQuestionHasOnlyWhatHappened() {
        var w = WorkLog(startedAt: t0)
        w.start(.write, now: at(0))
        XCTAssertNil(w.currentStep?.key)
        w.start(.write, now: at(1)); w.writing("text")
        XCTAssertEqual(w.steps.count, 1)
        w.close(.done, now: at(3))
        XCTAssertEqual(stages(w), ["write"])
        XCTAssertEqual(w.steps[0].current, .done)
        XCTAssertEqual(w.elapsed(at: at(99)), 3, "the time stands still after the end")
    }

    func testTheOrderOfALongerAnswer() {
        var w = WorkLog(startedAt: t0)
        w.start(.model, now: at(0)); w.finish(.model, note: "GPT", now: at(0.1))
        w.mark(.level, note: "Hoch", now: at(0.1))
        w.start(.think, now: at(0.2))
        XCTAssertEqual(w.currentStep?.stage, .think)
        w.start(.search, now: at(5))
        w.start(.search, now: at(6))
        w.start(.write, now: at(9)); w.writing("text")
        w.mark(.sources, note: "3", now: at(12))
        w.mark(.file, title: "a.swift", path: "a.swift", now: at(13))
        w.close(.done, now: at(14))
        XCTAssertEqual(stages(w), ["model", "level", "think", "search", "sources", "file", "write"], "the answer comes last")
        XCTAssertEqual(w.steps[2].seconds!, 4.8, accuracy: 0.01)
        XCTAssertTrue(w.steps.allSatisfy { $0.current == .done })
    }

    func testTextBetweenToolsAndABlinkOfThoughtAreNoSteps() {
        var w = WorkLog(startedAt: t0)
        w.start(.think, now: at(0))
        w.start(.write, now: at(0.3))
        let tool = w.start(.tool, title: "GitHub", now: at(1))
        XCTAssertEqual(stages(w), ["tool"])
        w.finish(tool, failed: true, detail: "x", now: at(2))
        w.start(.write, now: at(2))
        w.start(.check, now: at(5))
        w.close(.done, now: at(8))
        XCTAssertEqual(stages(w), ["tool", "write", "check"])
        XCTAssertEqual(w.steps[0].current, .failed)
        XCTAssertEqual(w.steps[1].seconds, 3)
    }

    func testApprovalIsAStateOfTheRunningStep() {
        var w = WorkLog(startedAt: t0)
        w.start(.tool, title: "Server", now: at(0))
        w.needsApproval(true)
        XCTAssertEqual(w.currentStep?.current, .approval)
        w.needsApproval(false)
        XCTAssertEqual(w.currentStep?.current, .running)
    }

    func testAgentsWaitRunFailAndAreSkipped() {
        var w = WorkLog(startedAt: t0)
        w.start(.plan, now: at(0)); w.finish(.plan, now: at(1))
        for k in ["a", "b", "c"] { w.start(.agent, title: k, key: k, state: .waiting, now: at(1)) }
        XCTAssertEqual(w.steps.map(\.current), [.done, .waiting, .waiting, .waiting])
        w.start(.agent, note: "Coder", key: "a", now: at(4))
        w.start(.agent, key: "b", now: at(4))
        XCTAssertEqual(w.agents.done, 0); XCTAssertEqual(w.agents.total, 3)
        w.finish(.agent, key: "a", note: "Coder · GPT", now: at(6))
        w.finish(.agent, key: "b", failed: true, detail: "Zeit", now: at(7))
        w.skip(agent: "c", now: at(7))
        XCTAssertEqual(w.steps.map(\.current), [.done, .done, .failed, .cancelled])
        XCTAssertEqual(w.steps[1].seconds, 2, "waiting is not working time")
        XCTAssertEqual(w.steps[3].seconds, 0, "never began")
        XCTAssertEqual(w.agents.done, 3)
    }

    func testResearchPhasesKeepOneLineEach() {
        var w = WorkLog(startedAt: t0)
        w.start(.research, key: "searching", now: at(0))
        w.start(.research, key: "fetching", now: at(4))
        w.start(.research, key: "searching", now: at(10))
        w.start(.research, note: "5 von 9", key: "fetching", now: at(12))
        w.pauseResearch(now: at(13))
        XCTAssertNil(w.currentStep)
        w.start(.research, key: "fetching", now: at(20))
        w.start(.write, now: at(21))
        XCTAssertEqual(stages(w), ["research", "research", "write"])
        var again = w
        again.start(.research, key: "searching", now: at(22))
        XCTAssertEqual(again.steps.map(\.current), [.running, .done], "the same line goes on")
        XCTAssertEqual(w.steps[0].seconds, 6); XCTAssertEqual(w.steps[1].seconds, 8, "without the pause")
        XCTAssertEqual(w.steps[1].note, "5 von 9")
    }

    func testFailureAndCancellation() {
        var w = WorkLog(startedAt: t0)
        w.start(.search, now: at(0))
        var c = w
        w.close(.failed, error: "Limit", now: at(2))
        XCTAssertEqual(w.steps[0].current, .failed); XCTAssertEqual(w.steps[0].detail, "Limit"); XCTAssertEqual(w.outcome, .failed)
        w.close(.done, now: at(9))
        XCTAssertEqual(w.outcome, .failed, "the first result counts")
        c.close(.cancelled, now: at(2))
        XCTAssertEqual(c.steps[0].current, .cancelled)
    }

    func testTheTimerGoesOnAfterARestart() {
        var w = WorkLog(startedAt: t0)
        w.start(.think, now: at(0))
        w.aliveAt = at(10)
        w = WorkLog.decode(w.encoded())!                      // app ended, opened again after 100 s
        w.close(.interrupted, now: w.aliveAt)
        var server = w
        server.resume(serverJob: true, now: at(110))
        XCTAssertEqual(server.elapsed(at: at(120)), 120, "the job kept running on the provider's server")
        XCTAssertEqual(server.currentStep?.stage, .think, "and so does its step")
        w.resume(serverJob: false, now: at(110))
        XCTAssertEqual(w.elapsed(at: at(120)), 20, "only time in which something worked")
        w.start(.write, now: at(110)); w.close(.done, now: at(125))
        XCTAssertEqual(w.elapsed(), 25)
        XCTAssertEqual(stages(w), ["write"])
    }

    func testStorageKeepsEverythingAndReadsOldAnswers() throws {
        var w = WorkLog(startedAt: t0)
        w.start(.tool, title: "T", detail: "geheim", now: at(0)); w.close(.done, now: at(1))
        XCTAssertEqual(WorkLog.decode(w.encoded()), w)
        let sync = try XCTUnwrap(w.forSync())
        XCTAssertFalse(sync.contains("geheim"), "arguments and results of tools stay on the device")
        XCTAssertEqual(WorkLog.decode(Data(sync.utf8))?.steps[0].title, "T")
        // Before December 23, 2026: a plain list without states.
        let old = #"[{"id":"\#(UUID())","kind":"update","title":"Denkt nach","failed":false,"date":100},{"id":"\#(UUID())","kind":"tool","title":"X","failed":true,"date":107}]"#
        let read = try XCTUnwrap(WorkLog.decode(Data(old.utf8)))
        XCTAssertEqual(read.steps.map(\.current), [.done, .failed]); XCTAssertEqual(read.elapsed(), 7); XCTAssertEqual(read.outcome, .done)
        // A newer version may know more stages.
        let newer = String(data: w.encoded()!, encoding: .utf8)!.replacingOccurrences(of: #""stage":"tool""#, with: #""stage":"teleport""#)
        XCTAssertEqual(WorkLog.decode(Data(newer.utf8))?.steps.first?.title, "T")
        XCTAssertNil(WorkLog.decode(Data("kaputt".utf8)))
    }

    func testAVeryLongLogStaysSmall() {
        var w = WorkLog(startedAt: t0)
        for i in 0..<400 { w.finish(w.start(.agent, title: "Schritt \(i)", detail: String(repeating: "x", count: 500), key: "\(i)", now: at(Double(i)))) }
        XCTAssertEqual(w.steps.count, 300)
        if let s = w.forSync() { XCTAssertLessThanOrEqual(s.utf8.count, 60_000) }
    }

    func testWhatIsBeingWritten() {
        XCTAssertEqual(StreamingText.current("Hallo"), "text")
        XCTAssertEqual(StreamingText.current("Hallo\n```swift\nlet a"), "code")
        XCTAssertEqual(StreamingText.current("File: a/b.swift\n```swift\nlet a"), "file")
        XCTAssertEqual(StreamingText.current("**Datei: b.py**\n\n```\nx"), "file")
        XCTAssertEqual(StreamingText.current("File: a\n```\nx\n```\nfertig"), "text")
        XCTAssertEqual(StreamingText.finishedPart("File: a\n```\nx"), "File: a\n")
        XCTAssertEqual(StreamingText.finishedPart("a\n```\nx\n```\n"), "a\n```\nx\n```\n")
    }

    func testOpeningASummaryKeepsTheChatWhereItIs() {
        var f = ChatFollow(); f.jumpToEnd(); f.isLive = true
        f.hold()
        XCTAssertNil(f.next(offset: 100, end: 600, viewport: 700, elapsed: 1 / 60))
        f.released(distance: 300)
        XCTAssertFalse(f.isFollowing, "the summary pushed the end out of view")
        f.released(distance: 5)
        XCTAssertTrue(f.isFollowing, "the end is still in view: a growing answer is followed again")
    }
}
