import XCTest

/// Captures every main screen as PNG for visual layout review (CI job "ui-screenshots").
/// Runs only when SCREENSHOT_DIR is set (xcodebuild passes TEST_RUNNER_SCREENSHOT_DIR).
final class ScreenshotTests: XCTestCase {
    private var dir: URL!
    private var device = "iPhone"

    override func setUpWithError() throws {
        continueAfterFailure = true
        guard let path = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("SCREENSHOT_DIR not set")
        }
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.replacingOccurrences(of: " ", with: "") ?? "iPhone"
    }

    func testCaptureAllScreens() {
        for (variant, args) in [("dark", ["-force-dark"]), ("light", ["-force-light"]), ("midnight", ["-force-dark", "-theme", "midnight"])] {
            let app = XCUIApplication()
            app.launchArguments += ["-uitesting", "-seed-demo", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + args
            app.launch()
            sleep(2)
            snap(app, variant, "01-chat-new")

            tapIfExists(app.buttons["sidebarButton"])
            sleep(1)
            snap(app, variant, "02-sidebar")
            if variant == "dark" { dumpHierarchy(app, "after-sidebar-tap") }

            let chat = app.staticTexts["Login-Screen in SwiftUI"]
            if chat.waitForExistence(timeout: 3) { chat.tap() }
            sleep(2)
            snap(app, variant, "03-chat")

            // Native text selection: long-press a word in the answer → blue selection, handles, edit menu.
            if variant == "dark" {
                let answerText = app.textViews.element(boundBy: max(0, app.textViews.count - 1))
                if answerText.waitForExistence(timeout: 2) {
                    answerText.press(forDuration: 0.8)
                    sleep(1)
                    snap(app, variant, "03b-text-selection")
                    print("TEXT-SELECTION copy menu: \(app.menuItems["Kopieren"].exists || app.menuItems["Copy"].exists)")
                    app.tap()
                    sleep(1)
                }
            }

            // Dynamic UI components and the DeepSearch card (UI-test sample chat).
            tapIfExists(app.buttons["sidebarButton"])
            sleep(1)
            let uiChat = app.staticTexts["UI-Test: Komponenten"]
            if uiChat.waitForExistence(timeout: 3) {
                uiChat.tap()
                sleep(2)
                snap(app, variant, "12-dynamic-ui-1")
                for n in 2...4 {
                    app.swipeDown(velocity: .slow)
                    sleep(1)
                    snap(app, variant, "12-dynamic-ui-\(n)")
                }
            }

            if variant == "dark" {
                let field = app.textFields["composerField"].exists ? app.textFields["composerField"] : app.textViews["composerField"]
                if field.waitForExistence(timeout: 2) {
                    field.tap()
                    field.typeText("Wie teste ich das?")
                    sleep(1)
                    snap(app, variant, "04-keyboard")
                    app.swipeDown(velocity: .fast)
                    sleep(1)
                }
                tapIfExists(app.buttons["modelPickerButton"])
                sleep(1)
                snap(app, variant, "05-model-picker")
                app.swipeDown(velocity: .fast)
                sleep(1)
            }

            for (tab, name) in [("tab-projects", "06-projects"), ("tab-agents", "07-agents"), ("tab-tools", "08-tools"), ("tab-settings", "09-settings")] {
                tapIfExists(app.buttons[tab])
                sleep(1)
                snap(app, variant, name)
            }
            if variant != "midnight" {
                let appearance = app.buttons["Darstellung"].exists ? app.buttons["Darstellung"] : app.staticTexts["Darstellung"]
                if appearance.waitForExistence(timeout: 2) {
                    appearance.tap()
                    sleep(1)
                    snap(app, variant, "10-appearance")
                    app.swipeUp()
                    sleep(1)
                    snap(app, variant, "11-appearance-themes")
                }
            }
            app.terminate()
        }
    }

    private func tapIfExists(_ element: XCUIElement) {
        if element.waitForExistence(timeout: 3) { element.tap() }
    }

    private func snap(_ app: XCUIApplication, _ variant: String, _ name: String) {
        let shot = XCUIScreen.main.screenshot()
        // Attachment in the result bundle (exported by CI with xcresulttool) – works inside the simulator sandbox.
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "\(device)-\(variant)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        try? shot.pngRepresentation.write(to: dir.appendingPathComponent("\(device)-\(variant)-\(name).png"))
    }

    /// Diagnostics for CI logs: the accessibility hierarchy, one prefixed line each (the log filter keeps them).
    private func dumpHierarchy(_ app: XCUIApplication, _ label: String) {
        print("SCREENSHOT-DEBUG \(label) sidebarButton exists=\(app.buttons["sidebarButton"].exists) hittable=\(app.buttons["sidebarButton"].exists && app.buttons["sidebarButton"].isHittable)")
        for line in app.debugDescription.split(separator: "\n").prefix(120) {
            print("SCREENSHOT-DEBUG \(label) | \(line)")
        }
    }
}
