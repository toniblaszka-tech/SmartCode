import XCTest

/// Keyboard ↔ bottom tab bar: tapping a free spot closes the keyboard, the tab bar comes back and
/// every tab works – without opening a new chat. Repeated several times.
final class KeyboardNavigationTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uitesting"]
        app.launch()
    }

    private var composer: XCUIElement {
        app.textFields["composerField"].exists ? app.textFields["composerField"] : app.textViews["composerField"]
    }

    func testTapOutsideClosesKeyboardAndRestoresTabBar() throws {
        XCTAssertTrue(composer.waitForExistence(timeout: 8))
        let projects = app.buttons["tab-projects"]
        XCTAssertTrue(projects.waitForExistence(timeout: 5), "tab bar visible at start")
        for round in 1...3 {
            composer.tap()
            composer.typeText(" Test\(round)")
            guard app.keyboards.firstMatch.waitForExistence(timeout: 4) else {
                throw XCTSkip("The simulator shows no software keyboard (hardware keyboard connected)")
            }
            XCTAssertTrue(projects.waitForNonExistence(timeout: 3), "round \(round): tab bar hides while the keyboard is open")
            // A free spot above the composer (the headline of the empty chat).
            let headline = app.staticTexts.element(matching: NSPredicate(format: "label CONTAINS[c] 'help' OR label CONTAINS[c] 'Connect' OR label CONTAINS[c] 'helfen' OR label CONTAINS[c] 'Verbinde'")).firstMatch
            if headline.exists { headline.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap() }
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "round \(round): keyboard closes on tap outside")
            XCTAssertTrue(projects.waitForExistence(timeout: 3), "round \(round): tab bar is back")
            XCTAssertTrue(projects.isHittable, "round \(round): tab bar is tappable")
            let value = (composer.value as? String) ?? ""
            XCTAssertTrue(value.contains("Test\(round)"), "round \(round): the typed text is kept (\(value))")
        }
        // Every tab works right away, and the chat with its draft is still there afterwards.
        for tab in ["tab-projects", "tab-agents", "tab-tools", "tab-settings", "tab-chat"] {
            let b = app.buttons[tab]
            XCTAssertTrue(b.waitForExistence(timeout: 3), tab)
            b.tap()
        }
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertTrue(((composer.value as? String) ?? "").contains("Test3"), "draft survives switching tabs")
    }

    func testTapOnComposerAreaKeepsKeyboardOpen() throws {
        XCTAssertTrue(composer.waitForExistence(timeout: 8))
        composer.tap()
        composer.typeText("Hallo")
        guard app.keyboards.firstMatch.waitForExistence(timeout: 4) else { throw XCTSkip("no software keyboard") }
        composer.tap()
        XCTAssertTrue(app.keyboards.firstMatch.exists, "tapping into the composer keeps editing")
    }
}
