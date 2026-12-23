import XCTest

/// The thinking level button: visible beside "send", adapts to the model, opens above itself, and what is chosen reaches the
/// request (the test provider reports the model and level it received).
final class ThinkingTests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = true }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-uitesting", "-seed-demo", "-stream-demo", "-open-demo-chat", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + extra
        app.launch()
        XCTAssertTrue(composer.waitForExistence(timeout: 30))
        sleep(3)     // models of the test provider
    }
    private var composer: XCUIElement { app.descendants(matching: .any)["composerField"] }
    private var button: XCUIElement { app.buttons["thinkingButton"] }
    private var picker: XCUIElement { app.buttons["modelPickerButton"] }
    private var send: XCUIElement { app.buttons.matching(NSPredicate(format: "identifier IN {'sendButton', 'voiceModeButton', 'stopButton'}")).firstMatch }
    private func option(_ id: String) -> XCUIElement { app.buttons["thinking-\(id)"] }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "27-thinking-\(name)"; a.lifetime = .keepAlways
        add(a)
    }

    /// Nothing overlaps, everything stays on the screen.
    private func assertRow(_ step: String) {
        let screen = app.windows.firstMatch.frame, b = button.frame, s = send.frame, f = composer.frame
        XCTAssertTrue(screen.contains(b), "\(step): button on the screen")
        XCTAssertFalse(b.intersects(s), "\(step): button and send")
        XCTAssertFalse(b.intersects(f), "\(step): button and text field")
        XCTAssertLessThan(s.minX - b.maxX, 14, "\(step): directly beside send")
        XCTAssertLessThan(abs(b.midY - s.midY), 3, step)
        XCTAssertTrue(button.isHittable && send.isHittable, step)
        XCTAssertGreaterThan(f.width, 90, "\(step): room to write")
    }

    private func chooseAndSend(_ id: String, expected: String) {
        button.tap()
        XCTAssertTrue(option(id).waitForExistence(timeout: 10), "\(id) is offered")
        XCTAssertLessThanOrEqual(option(id).frame.maxY, button.frame.minY + 2, "the menu opens above the button")
        option(id).tap()
        XCTAssertTrue(option(id).waitForNonExistence(timeout: 10))
        composer.tap()
        composer.typeText("Hallo")
        assertRow("typing")
        app.buttons["sendButton"].tap()
        let arrived = NSPredicate(format: "label CONTAINS %@", "sent=\(expected)")
        expectation(for: arrived, evaluatedWith: app.staticTexts["uiDiagnostics"])
        waitForExpectations(timeout: 25)
        XCTAssertTrue(button.exists, "stays while the answer is written")
    }

    func testLevelsOfAModelReachTheRequest() {
        launch(["-demo-model", "gpt-5"])
        XCTAssertEqual(button.value as? String, "Auto")
        assertRow("start")
        let title = picker.frame
        button.tap()
        for id in ["auto", "minimal", "low", "medium", "high"] { XCTAssertTrue(option(id).waitForExistence(timeout: 5), id) }
        for id in ["none", "xhigh", "max"] { XCTAssertFalse(option(id).exists, "GPT-5 does not have \(id)") }
        XCTAssertTrue(option("auto").isSelected)
        shot("menu-model")
        option("medium").tap()
        XCTAssertTrue(option("medium").waitForNonExistence(timeout: 10))
        chooseAndSend("high", expected: "gpt-5/high")
        XCTAssertEqual(button.value as? String, "Hoch")
        XCTAssertEqual(picker.frame.midX, title.midX, accuracy: 2, "the model button stays where it was")
        XCTAssertEqual(picker.frame.midY, title.midY, accuracy: 2)
    }

    func testAModelWithoutLevelsHasNoButton() {
        launch(["-demo-model", "gpt-4.1"])
        XCTAssertFalse(button.exists)
        XCTAssertTrue(picker.exists)
    }

    func testSmartCodeLevelsReachTheRequest() {
        launch([])
        button.tap()
        for id in ["instant", "auto", "thinking", "pro", "max"] { XCTAssertTrue(option(id).waitForExistence(timeout: 5), id) }
        shot("menu-smartcode")
        option("auto").tap()
        XCTAssertTrue(option("auto").waitForNonExistence(timeout: 10))
        chooseAndSend("thinking", expected: "gpt-5/high")
    }

    func testThemes() {
        for theme in ["frese", "chromium", "standard", "anthracite", "paper", "midnight"] {
            launch(["-theme", theme])
            assertRow(theme)
            composer.tap()                       // with the keyboard open
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
            assertRow("\(theme), keyboard")
            button.tap()
            XCTAssertTrue(option("max").waitForExistence(timeout: 10))
            shot(theme)
            app.terminate()
        }
    }
}
