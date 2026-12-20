import XCTest

/// Keyboard ↔ tab bar in a chat WITH messages (the case reported from the iPhone): tapping a message,
/// a free spot between messages or scrolling closes the keyboard, the tab bar returns and works at once,
/// the typed text stays, and native text selection in answers keeps working.
final class KeyboardChatTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uitesting", "-seed-demo", "-open-demo-chat", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
    }

    private var composer: XCUIElement {
        app.textFields["composerField"].exists ? app.textFields["composerField"] : app.textViews["composerField"]
    }
    private var projects: XCUIElement { app.buttons["tab-projects"] }

    private func attach(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "keyboard-chat-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func openKeyboard(_ text: String) throws {
        print("SCREENSHOT-DEBUG keyboard-chat composer exists=\(composer.exists) hittable=\(composer.exists && composer.isHittable) textViews=\(app.textViews.count)")
        for line in app.debugDescription.split(separator: "\n").prefix(80) { print("SCREENSHOT-DEBUG keyboard-chat | \(line)") }
        composer.tap()
        composer.typeText(text)
        guard app.keyboards.firstMatch.waitForExistence(timeout: 4) else {
            throw XCTSkip("The simulator shows no software keyboard (hardware keyboard connected)")
        }
        XCTAssertTrue(projects.waitForNonExistence(timeout: 3), "tab bar hides while the keyboard is open")
    }

    private func assertClosedAndTabBarBack(_ step: String, text: String) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "\(step): keyboard closes")
        XCTAssertTrue(projects.waitForExistence(timeout: 3), "\(step): tab bar is back")
        XCTAssertTrue(projects.isHittable, "\(step): tab bar is tappable")
        XCTAssertTrue(((composer.value as? String) ?? "").contains(text), "\(step): typed text is kept")
        XCTAssertTrue(app.staticTexts["Login-Screen in SwiftUI"].exists || app.textViews.count > 1, "\(step): the chat stays open")
    }

    func testDismissInAChatWithMessages() throws {
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        let answer = app.textViews.containing(NSPredicate(format: "value CONTAINS[c] 'schlanker Login-Screen'")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 5) || app.textViews.count > 1, "the sample chat with messages is open")

        // 1. Tap on the text of an answer.
        try openKeyboard("Eins")
        attach("1-open")
        if answer.exists { answer.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap() }
        assertClosedAndTabBarBack("tap on answer text", text: "Eins")
        attach("1-closed")

        // 2. Tap on a free spot between messages / beside them.
        try openKeyboard("Zwei")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.45)).tap()
        assertClosedAndTabBarBack("tap on a free spot", text: "Zwei")

        // 3. Drag the message list down (interactive dismissal).
        try openKeyboard("Drei")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)))
        assertClosedAndTabBarBack("scroll down", text: "Drei")

        // 4. Tabs work immediately; the chat and its draft come back.
        for tab in ["tab-projects", "tab-agents", "tab-tools", "tab-settings", "tab-chat"] {
            let b = app.buttons[tab]
            XCTAssertTrue(b.waitForExistence(timeout: 3), tab)
            b.tap()
        }
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertTrue(((composer.value as? String) ?? "").contains("Drei"), "draft survives switching tabs")
        attach("4-after-tabs")
    }

    func testTextSelectionStillWorksWithTheDismissGesture() throws {
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        let answer = app.textViews.containing(NSPredicate(format: "value CONTAINS[c] 'schlanker Login-Screen'")).firstMatch
        guard answer.waitForExistence(timeout: 5) else { throw XCTSkip("answer text view not found") }
        try openKeyboard("x")
        answer.press(forDuration: 1.0)
        let copy = app.menuItems["Kopieren"].exists ? app.menuItems["Kopieren"] : app.menuItems["Copy"]
        attach("selection")
        XCTAssertTrue(copy.waitForExistence(timeout: 3), "long-press still selects text and shows the native menu")
    }
}
