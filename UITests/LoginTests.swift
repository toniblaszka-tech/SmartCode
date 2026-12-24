import XCTest

/// The app opens with the SmartCode sign-in (no "continue without account", no server field) and talks to
/// the real server built into the app: a wrong password shows the server's message and the reset offer.
final class LoginTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testLoginScreenAtStartAndRealServerAnswer() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uitesting", "-show-login", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()

        XCTAssertTrue(app.otherElements["loginScreen"].waitForExistence(timeout: 15) || app.scrollViews["loginScreen"].exists,
                      "Sign-in screen must be shown at start")
        XCTAssertFalse(app.buttons["continueWithoutAccount"].exists, "No way around the sign-in")
        XCTAssertFalse(app.textFields["smartcode.example.com"].exists, "No server field")
        attach(app, "login")

        // Registration is reachable from the sign-in screen
        let showRegister = app.buttons["showRegisterButton"]
        XCTAssertTrue(showRegister.waitForExistence(timeout: 5))
        showRegister.tap()
        // Slow test machines: a tap during the first screen change can get lost.
        if !app.buttons["registerButton"].waitForExistence(timeout: 20) {
            print("SCREENSHOT-DEBUG login: first tap lost, button still there=\(showRegister.exists)")
            attach(app, "29-register-tap-lost")
            showRegister.tap()
        }
        XCTAssertTrue(app.buttons["registerButton"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["acceptTermsToggle"].exists || app.switches["acceptTermsToggle"].exists)
        XCTAssertTrue(app.textFields["Benutzername"].exists)
        attach(app, "29-register")
        // The terms can be read before agreeing, and closing them leads back to the form.
        app.buttons["readTermsButton"].tap()
        XCTAssertTrue(app.staticTexts["Stand: 23. Dezember 2026 · Version 2"].waitForExistence(timeout: 10), "the terms open")
        attach(app, "29-register-terms")
        app.buttons["Fertig"].firstMatch.tap()
        XCTAssertTrue(app.buttons["registerButton"].waitForExistence(timeout: 10))
        app.buttons["Ich habe schon ein Konto"].tap()

        // Real round trip to the server: unknown account → German error from the server
        let email = app.textFields["E-Mail"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        focus(email, in: app)
        email.typeText("uitest-nobody@example.org")
        let password = app.secureTextFields["Passwort"]
        focus(password, in: app)
        password.typeText("Falsches-Passwort-1")
        app.buttons["signInButton"].tap()
        let error = app.staticTexts["authError"]
        XCTAssertTrue(error.waitForExistence(timeout: 20), "The server answer must be shown")
        XCTAssertTrue(error.label.contains("E-Mail-Adresse oder das Passwort ist falsch") || error.label.contains("Zu viele"), error.label)
        attach(app, "wrong-password")
    }

    /// Slow test machines: a tap during the screen change can get lost. Taps again until the keyboard is there.
    private func focus(_ field: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 {
            field.tap()
            let focused = NSPredicate(format: "hasKeyboardFocus == true")
            if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)], timeout: 6) == .completed { return }
        }
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
