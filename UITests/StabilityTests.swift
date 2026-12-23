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
        launch(["-session-seed"])
        assertSignedIn("start")
        app.terminate()
        launch(["-session-offline"])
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

    override func setUp() { continueAfterFailure = true }

    private func launch(_ chat: [String] = ["-open-long-chat"], long: Bool = false) {
        app = XCUIApplication()
        app.launchArguments = ["-uitesting", "-seed-demo", "-stream-demo", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + chat + (long ? ["-stream-long"] : [])
        app.launch()
    }

    private var composer: XCUIElement { app.descendants(matching: .any)["composerField"] }
    private var stopButton: XCUIElement { app.buttons["stopButton"] }
    private var downButton: XCUIElement { app.buttons["scrollToBottom"] }

    private struct Probe { var rev = -1, up = -1, jump = -1, swing = -1, worst = -1, gaps = -1, dist = -1, off = -1, height = -1, side = -1, chat = -1 }
    /// The next value of the measurement label (written once per second).
    private func probe() -> Probe {
        let label = app.staticTexts["uiDiagnostics"].label
        guard let r = label.range(of: "scroll=") else { return Probe() }
        var p = Probe()
        for part in label[r.upperBound...].split(separator: " ")[0].split(separator: ",") {
            let kv = part.split(separator: ":")
            guard kv.count == 2, let v = Int(kv[1]) else { continue }
            switch kv[0] {
            case "rev": p.rev = v; case "up": p.up = v; case "jump": p.jump = v; case "swing": p.swing = v; case "worst": p.worst = v
            case "gaps": p.gaps = v; case "dist": p.dist = v; case "off": p.off = v; case "h": p.height = v; case "side": p.side = v; case "chat": p.chat = v; default: break
            }
        }
        return p
    }
    /// Sends and leaves the app alone: every look at the screen stops the app for a moment.
    private func send(_ text: String) {
        XCTAssertTrue(composer.waitForExistence(timeout: 20))
        composer.tap()
        composer.typeText(text)
        app.buttons["sendButton"].tap()
    }
    private func text(_ s: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", s, s)).firstMatch
    }

    /// What a person sees as jumping, measured on every frame since the message was sent.
    private func assertCalm(_ p: Probe, _ step: String, reversals: Int, up: Int = 90) {
        XCTAssertGreaterThanOrEqual(p.rev, 0, "\(step): no measurement")
        XCTAssertLessThanOrEqual(p.rev, reversals, "\(step): the chat moved up and down")
        XCTAssertLessThanOrEqual(p.up, up, "\(step): sudden move upwards")
        XCTAssertLessThanOrEqual(p.jump, 200, "\(step): sudden move")
        XCTAssertLessThanOrEqual(p.swing, 700, "\(step): the length of the chat was only an estimate")
    }

    func testFirstMessagesOfANewChat() {
        launch([])
        for i in 1...2 {
            send("Frage \(i)")
            sleep(25)
            let p = probe()
            print("SCREENSHOT-DEBUG scroll new-chat \(i) \(p)")
            XCTAssertLessThan(abs(p.dist), 40, "the end of the answer is visible")
            assertCalm(p, "message \(i)", reversals: 2, up: 130)
        }
        XCTAssertTrue(text("Streaming-Ende erreicht").exists, "the whole answer is there")
    }

    func testALongChatFollowsTheAnswer() {
        launch()
        XCTAssertTrue(composer.waitForExistence(timeout: 20))
        sleep(2)
        XCTAssertLessThan(abs(probe().dist), 40, "the chat opens at the newest message")
        send("Kurze Frage")
        sleep(25)
        let p = probe()
        print("SCREENSHOT-DEBUG scroll follow \(p) \(app.staticTexts["uiDiagnostics"].label)")
        XCTAssertLessThan(abs(p.dist), 40, "the end of the answer is visible")
        // At the end the status row closes; on a slow machine within one or two frames.
        assertCalm(p, "follow", reversals: 2, up: 130)
        // About 190 pieces of text arrived. The chat list and the screen around the messages must not follow them
        // (the list once wrote every chat to a file with each piece).
        XCTAssertLessThan(p.side, 25, "the chat list is rebuilt with the text")
        XCTAssertLessThan(p.chat, 40, "the whole screen is rebuilt with the text")
        XCTAssertFalse(downButton.exists)
    }

    func testVeryLongPrompt() {
        launch(["-open-demo-chat", "-long-prompt"])
        XCTAssertTrue(composer.waitForExistence(timeout: 20))
        app.buttons["sendButton"].tap()
        sleep(25)
        let p = probe()
        print("SCREENSHOT-DEBUG scroll long-prompt \(p)")
        XCTAssertLessThan(abs(p.dist), 40)
        XCTAssertLessThanOrEqual(p.rev, 2)
        XCTAssertLessThanOrEqual(p.up, 130)
    }

    func testScrollingUpPausesAndTheArrowReturns() {
        launch(["-open-demo-chat"], long: true)
        send("Lange Antwort bitte")
        sleep(6)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        XCTAssertTrue(downButton.waitForExistence(timeout: 5), "the arrow appears")
        sleep(2)
        let a = probe()
        sleep(4)
        let b = probe()
        XCTAssertGreaterThan(b.height, a.height, "the answer keeps growing")
        XCTAssertLessThan(abs(b.off - a.off), 4, "reading older text is not interrupted")
        downButton.tap()
        sleep(5)
        let c = probe()
        print("SCREENSHOT-DEBUG scroll pause reading=\(a) later=\(b) back=\(c)")
        XCTAssertGreaterThan(c.off, b.off + 300, "back at the newest text")
        XCTAssertLessThan(abs(c.dist), 300, "following continues")
        XCTAssertLessThanOrEqual(c.swing, 700, "the length of the chat was only an estimate")
        XCTAssertFalse(downButton.exists)
    }

    func testSwitchingBetweenChatsThatAreAllAnswering() {
        launch(["-switch-chats"])
        sleep(55)
        let label = app.staticTexts["uiDiagnostics"].label
        XCTAssertTrue(label.contains("switched=3 done=3"), "all three answers are complete: \(label)")
        let p = probe()
        print("SCREENSHOT-DEBUG scroll switching \(p)")
        XCTAssertLessThan(abs(p.dist), 40, "the chat shows its newest text")
        XCTAssertFalse(downButton.exists)
    }

    func testEveryThemeWhileAnswering() {
        for theme in ["anthracite", "standard", "ocean", "forest", "sunset", "lavender", "midnight", "graphite", "paper", "frese", "chromium"] {
            launch(["-open-demo-chat", "-theme", theme])
            send("Kurz")
            sleep(5)
            let p = probe()
            let a = XCTAttachment(screenshot: app.screenshot())
            a.name = "26-stream-\(theme)"
            a.lifetime = .keepAlways
            add(a)
            print("SCREENSHOT-DEBUG scroll theme \(theme) \(p)")
            assertCalm(p, theme, reversals: 2)
            XCTAssertLessThan(abs(p.dist), 450, "\(theme): the chat stays with the growing answer")
            app.terminate()
        }
    }

    func testKeyboardDuringAnAnswer() {
        launch(["-open-demo-chat"], long: true)
        send("Noch eine Frage")
        for _ in 0..<3 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.3)).tap()   // closes the keyboard
            sleep(3)
            composer.tap()
            sleep(3)
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.3)).tap()
        sleep(3)
        let p = probe()
        print("SCREENSHOT-DEBUG scroll keyboard \(p)")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertLessThan(abs(p.dist), 300, "the newest text stays visible")
        // Opening moves the text up once, closing moves it back once: two changes of direction per round.
        // On a slow machine the way back (height of the keyboard) can fall into a single frame.
        assertCalm(p, "keyboard", reversals: 9, up: 360)
    }
}
