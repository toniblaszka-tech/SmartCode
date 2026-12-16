import XCTest

/// UI tests run with `-uitesting` (in-memory store, separate Keychain service, no real accounts).
final class SmartCodeUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uitesting"]
        app.launch()
    }

    func testMainScreenShowsCoreControls() {
        XCTAssertTrue(app.staticTexts["SmartCode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["sidebarButton"].exists)
        XCTAssertTrue(app.buttons["newChatButton"].exists)
        XCTAssertTrue(app.textFields["composerField"].exists || app.textViews["composerField"].exists)
        XCTAssertTrue(app.buttons["modelPickerButton"].exists)
    }

    func testEmptyComposerOffersVoiceModeThenSend() {
        XCTAssertTrue(app.buttons["voiceModeButton"].waitForExistence(timeout: 5))
        let field = app.textFields["composerField"].exists ? app.textFields["composerField"] : app.textViews["composerField"]
        field.tap()
        field.typeText("Hallo")
        XCTAssertTrue(app.buttons["sendButton"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["sendButton"].isEnabled)
    }

    func testModelPickerOpens() {
        app.buttons["modelPickerButton"].tap()
        XCTAssertTrue(app.staticTexts["Auto"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Multi-Agent"].exists)
    }

    func testOpenSettingsViaSidebarProfile() {
        app.buttons["sidebarButton"].tap()
        let profile = app.buttons["profileButton"]
        XCTAssertTrue(profile.waitForExistence(timeout: 3))
        profile.tap()
        let accounts = app.buttons["connectedAccountsLink"]
        XCTAssertTrue(accounts.waitForExistence(timeout: 3))
        accounts.tap()
        XCTAssertTrue(app.buttons["signInWithChatGPT"].waitForExistence(timeout: 3))
    }

    func testDarkModeLaunch() {
        // Smoke check that the app renders in dark appearance too.
        app.terminate()
        app.launchArguments += ["-AppleInterfaceStyle", "Dark"]
        app.launch()
        XCTAssertTrue(app.buttons["newChatButton"].waitForExistence(timeout: 5))
    }
}
