import XCTest
@testable import SmartCodeKit

final class ChatFollowTests: XCTestCase {
    /// Runs the chat for `frames` display frames; `end(frame)` is the position of the newest text.
    private func run(_ f: ChatFollow, from: CGFloat, frames: Int, fps: Double = 60, end: (Int) -> CGFloat) -> [CGFloat] {
        var y = from, out = [from]
        for i in 0..<frames {
            if let n = f.next(offset: y, end: end(i), viewport: 700, elapsed: 1 / fps) { y = n }
            out.append(y)
        }
        return out
    }
    private func largestStepBack(_ p: [CGFloat]) -> CGFloat { zip(p, p.dropFirst()).map { $0 - $1 }.max() ?? 0 }

    private func live() -> ChatFollow { var f = ChatFollow(); f.jumpToEnd(); f.isLive = true; return f }

    func testFollowsAGrowingAnswerWithoutEverMovingBack() {
        for fps in [60.0, 120.0] {
            // A new line about 12 times a second, with Markdown that shrinks a little now and then.
            let end: (Int) -> CGFloat = { i in let t = Int(Double(i) / fps * 12); return 1_000 + CGFloat(t) * 23 - (t % 7 == 3 ? 40 : 0) }
            let p = run(live(), from: 1_000, frames: Int(fps * 20), fps: fps, end: end)
            XCTAssertLessThanOrEqual(largestStepBack(p), 0, "never upwards while the answer grows")
            XCTAssertLessThan(abs(p.last! - end(Int(fps * 20) - 1)), 80, "stays with the newest text")
            XCTAssertLessThan(zip(p, p.dropFirst()).map { $1 - $0 }.max()!, 40, "no jumps downwards either")
        }
    }

    func testReachesTheEndExactlyAndRests() {
        var f = ChatFollow(); f.jumpToEnd()
        let p = run(f, from: 0, frames: 240) { _ in 500 }
        XCTAssertEqual(p.last!, 500, accuracy: 0.5)
        XCTAssertNil(f.next(offset: p.last!, end: 500, viewport: 700, elapsed: 1 / 60))
        XCTAssertLessThanOrEqual(p.max()!, 500.01, "no overshooting")
    }

    func testKeyboardClosingMovesOnceInOneDirection() {
        var f = live(); f.roomChanged()
        let p = run(f, from: 1_300, frames: 120) { _ in 1_000 }      // 300 pt more room
        XCTAssertEqual(p.last!, 1_000, accuracy: 0.5)
        XCTAssertTrue(zip(p, p.dropFirst()).allSatisfy { $1 <= $0 })
    }

    func testAShortShrinkOfTheTextDoesNotMoveTheChat() {
        XCTAssertNil(live().next(offset: 1_040, end: 1_000, viewport: 700, elapsed: 1 / 60))
        var finished = live(); finished.isLive = false
        XCTAssertNotNil(finished.next(offset: 1_040, end: 1_000, viewport: 700, elapsed: 1 / 60))
    }

    func testScrollingUpPausesUntilTheEndIsReachedAgain() {
        var f = live()
        f.touchBegan()
        XCTAssertNil(f.next(offset: 0, end: 900, viewport: 700, elapsed: 1 / 60), "never moves under the finger")
        f.userScrolled(distance: 200)
        f.touchEnded(distance: 200)
        XCTAssertFalse(f.isFollowing)
        XCTAssertTrue(f.showsArrow(distance: 200))
        XCTAssertNil(f.next(offset: 0, end: 5_000, viewport: 700, elapsed: 1 / 60), "a growing answer does not interrupt reading")
        f.touchBegan(); f.userScrolled(distance: 10); f.touchEnded(distance: 10)
        XCTAssertTrue(f.isFollowing)
        XCTAssertFalse(f.showsArrow(distance: 10))
    }

    func testArrowAndSendingReturnToTheEnd() {
        var f = live()
        f.touchBegan(); f.userScrolled(distance: 3_000); f.touchEnded(distance: 3_000)
        f.jumpToEnd()
        let p = run(f, from: 0, frames: 180) { _ in 9_000 }
        XCTAssertEqual(p.last!, 9_000, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(p[1], 8_300, "starts one screen before the end")
    }

    func testATouchWithoutScrollingDoesNotPause() {
        var f = live()
        f.touchBegan(); f.touchEnded(distance: 5)
        XCTAssertTrue(f.isFollowing)
    }

    func testOpeningIsNotAnimated() {
        var f = ChatFollow()
        XCTAssertEqual(f.next(offset: 0, end: 4_000, viewport: 700, elapsed: 1 / 60), 4_000)
        f.opened()
        XCTAssertNotEqual(f.next(offset: 0, end: 400, viewport: 700, elapsed: 1 / 60), 400)
        XCTAssertEqual(f.next(offset: 0, end: 400, viewport: 700, elapsed: 1 / 60, reduceMotion: true), 400)
    }
}
