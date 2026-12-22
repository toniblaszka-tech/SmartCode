import XCTest

/// Regression tests for the two bugs reported on December 22, 2026: the app looked signed out at launch, and the
/// chat jumped up and down after sending. Both run the real app; server and AI are test doubles (App/TestHooks.swift).
final class SessionStartTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-session-test", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + extra
        app.launch()
    }
    private var composer: XCUIElement { app.descendants(matching: .any)["composerField"] }
    private var signInScreen: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'loginScreen', 'betaGate'}")).firstMatch
    }

    /// The chat is there and no sign-in screen shows up while the app settles.
    private func assertSignedIn(_ step: String, watch: TimeInterval = 2) {
        XCTAssertTrue(composer.waitForExistence(timeout: 30), "\(step): the chat opens")
        let end = Date().addingTimeInterval(watch)
        repeat { XCTAssertFalse(signInScreen.exists, "\(step): the sign-in screen appeared although a session exists") } while Date() < end
        XCTAssertTrue(composer.isHittable, "\(step): nothing covers the chat")
    }

    func testTwentyColdStartsWithExpiredAccessToken() {
        launch(["-session-seed"])
        assertSignedIn("start 1")
        for i in 2...20 {
            app.terminate()
            launch([])
            assertSignedIn("start \(i)")
        }
    }

    func testOfflineAndSlowStartsKeepTheSession() {
        launch(["-session-seed", "-session-offline"])
        assertSignedIn("offline", watch: 5)
        app.terminate()
        launch(["-session-slow"])
        assertSignedIn("slow connection", watch: 12)
        app.terminate()
        launch([])
        assertSignedIn("back online")
    }

    func testReturningFromTheBackgroundKeepsTheSession() {
        launch(["-session-seed"])
        assertSignedIn("start")
        for i in 1...5 {
            XCUIDevice.shared.press(.home)
            app.activate()
            assertSignedIn("return \(i)", watch: 1)
        }
    }

    func testRevokedSessionAsksForSignIn() {
        launch(["-session-seed", "-session-revoked"])
        XCTAssertTrue(signInScreen.waitForExistence(timeout: 30), "a session the server ended must not stay open")
    }
}

final class ChatScrollTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-uitesting", "-seed-demo", "-stream-demo", "-open-long-chat", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
    }

    private var composer: XCUIElement { app.descendants(matching: .any)["composerField"] }
    private var stopButton: XCUIElement { app.buttons["stopButton"] }
    private var downButton: XCUIElement { app.buttons["scrollToBottom"] }

    private struct Probe { var rev = -1, up = -1, dist = -1, off = -1, height = -1 }
    /// The next value of the measurement label (written once per second).
    private func probe() -> Probe {
        let label = app.staticTexts["uiDiagnostics"].label
        guard let r = label.range(of: "scroll=") else { return Probe() }
        var p = Probe()
        for part in label[r.upperBound...].split(separator: " ")[0].split(separator: ",") {
            let kv = part.split(separator: ":")
            guard kv.count == 2, let v = Int(kv[1]) else { continue }
            switch kv[0] { case "rev": p.rev = v; case "up": p.up = v; case "dist": p.dist = v; case "off": p.off = v; case "h": p.height = v; default: break }
        }
        return p
    }
    private func send(_ text: String) {
        XCTAssertTrue(composer.waitForExistence(timeout: 20))
        composer.tap()
        composer.typeText(text)
        app.buttons["sendButton"].tap()
        XCTAssertTrue(stopButton.waitForExistence(timeout: 10), "the answer starts")
    }
    private func waitForEnd() { XCTAssertTrue(stopButton.waitForNonExistence(timeout: 120), "the answer ends") }

    func testChatFollowsTheAnswerWithoutJumping() {
        XCTAssertTrue(composer.waitForExistence(timeout: 20))
        sleep(2)
        let start = probe()
        XCTAssertLessThan(abs(start.dist), 40, "the chat opens at the newest message")
        send("Kurze Frage")
        waitForEnd()
        sleep(2)
        let end = probe()
        print("SCREENSHOT-DEBUG scroll follow start=\(start) end=\(end) \(app.staticTexts["uiDiagnostics"].label)")
        XCTAssertGreaterThan(end.height, start.height + 1_000, "the answer made the chat longer")
        XCTAssertLessThan(abs(end.dist), 40, "the end of the answer is visible")
        // Opening the keyboard, sending and the end of the answer may each move the content back once; more is jumping.
        XCTAssertLessThanOrEqual(end.rev - start.rev, 6, "the chat jumped up and down")
        XCTAssertFalse(downButton.exists)
    }

    func testScrollingUpPausesAndTheArrowReturns() {
        send("Lange Antwort bitte")
        sleep(3)
        let list = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        list.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)))
        XCTAssertTrue(downButton.waitForExistence(timeout: 5), "the arrow appears")
        sleep(2)
        let a = probe()
        sleep(3)
        let b = probe()
        XCTAssertTrue(stopButton.exists, "the answer is still running")
        XCTAssertGreaterThan(b.height, a.height, "the answer keeps growing")
        XCTAssertLessThan(abs(b.off - a.off), 4, "reading older text is not interrupted")
        downButton.tap()
        XCTAssertTrue(downButton.waitForNonExistence(timeout: 5), "back at the newest text")
        sleep(3)
        XCTAssertLessThan(abs(probe().dist), 60, "following continues")
        waitForEnd()
    }

    func testKeyboardDuringAnAnswer() {
        send("Noch eine Frage")
        let before = probe()
        for _ in 0..<3 {
            composer.tap()
            sleep(1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.3)).tap()
            sleep(1)
        }
        sleep(1)
        let after = probe()
        print("SCREENSHOT-DEBUG scroll keyboard before=\(before) after=\(after)")
        XCTAssertLessThan(abs(after.dist), 60, "the newest text stays visible")
        XCTAssertLessThanOrEqual(after.rev - before.rev, 8, "the keyboard made the chat jump")
        waitForEnd()
    }
}
