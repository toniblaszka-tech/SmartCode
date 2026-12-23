import UIKit
import XCTest
@testable import SmartCode

/// A chat at rest whose position changes without a finger: the keyboard closing is not "the user scrolled up".
@MainActor
final class ChatScrollRoomTests: XCTestCase {
    private var window: UIWindow!
    private var view: UIScrollView!
    private var scroll: ChatScroll!

    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        view = UIScrollView(frame: window.bounds)
        view.contentInsetAdjustmentBehavior = .never
        view.contentSize = CGSize(width: 390, height: 4000)
        view.contentInset.bottom = 300
        window.rootViewController = UIViewController()
        window.isHidden = false
        window.rootViewController!.view.addSubview(view)
        scroll = ChatScroll()
        scroll.isLive = true
        scroll.attach(view)
        // Long enough for the first position and for the display frames to stop: the state in which it went wrong.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(view.contentOffset.y, 3500, accuracy: 1)
    }

    override func tearDown() async throws { scroll.detach(); window.isHidden = true; window = nil }

    func testClosingTheKeyboardWhileTheAnswerPausesKeepsFollowing() async throws {
        view.contentOffset.y = 3200          // the system moves the text first …
        view.contentInset.bottom = 0         // … and gives the room back right after
        try await Task.sleep(nanoseconds: 600_000_000)
        view.contentSize.height = 4600       // the answer goes on
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertEqual(view.contentOffset.y, 3800, accuracy: 2, "the newest text is visible")
        XCTAssertFalse(scroll.showsArrow)
    }

    func testMovingAwayWithoutAFingerStillPauses() async throws {
        view.contentOffset.y = 1000          // VoiceOver
        try await Task.sleep(nanoseconds: 600_000_000)
        view.contentSize.height = 4600
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(view.contentOffset.y, 1000, accuracy: 1, "the chat stays where the person reads")
        XCTAssertTrue(scroll.showsArrow)
    }
}
