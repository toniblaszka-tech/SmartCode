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

            print("SCREENSHOT-DEBUG before sidebar tap: \(diagnostics(app))")
            tapIfExists(app.buttons["sidebarButton"])
            sleep(1)
            print("SCREENSHOT-DEBUG after sidebar tap: \(diagnostics(app))")
            if !waitForOpenSidebar(app) {
                // Seen in CI since the account spaces: the first tap is sometimes not taken – one retry.
                print("SCREENSHOT-DEBUG sidebar closed after first tap – retrying once")
                tapIfExists(app.buttons["sidebarButton"])
                print("SCREENSHOT-DEBUG sidebar open after retry=\(waitForOpenSidebar(app))")
            }
            snap(app, variant, "02-sidebar")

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

            // Generative components (file cards, writing block, live calculator chart, quiz).
            if variant == "dark" {
                tapIfExists(app.buttons["sidebarButton"])
                sleep(1)
                let genChat = app.staticTexts["UI-Test: Generative"]
                if !genChat.waitForExistence(timeout: 3) || !genChat.isHittable {
                    tapIfExists(app.buttons["sidebarButton"]); sleep(1)
                }
                if genChat.waitForExistence(timeout: 3) {
                    genChat.tap()
                    sleep(3)
                    snap(app, variant, "13-generative-1")
                    print("SCREENSHOT-DEBUG fileCards=\(app.otherElements.matching(identifier: "fileCard").count + app.buttons.matching(identifier: "fileCard").count) writing=\(app.otherElements["writingBlock"].exists)")
                    for n in 2...4 {
                        app.swipeDown(velocity: .slow)
                        sleep(1)
                        snap(app, variant, "13-generative-\(n)")
                    }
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

    private func diagnostics(_ app: XCUIApplication) -> String {
        let label = app.staticTexts["uiDiagnostics"]
        return label.exists ? label.label : "no diagnostics label"
    }

    /// The generative components, opened directly (no sidebar needed): file cards, writing block,
    /// live calculator chart, quiz.
    func testCaptureGenerativeComponents() {
        // Light first (no scrolling), then dark with scrolling up through the answer.
        let light = XCUIApplication()
        light.launchArguments += ["-uitesting", "-seed-demo", "-open-generative-chat", "-force-light", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        light.launch()
        sleep(3)
        snap(light, "light", "13-generative-1")
        light.terminate()

        let app = XCUIApplication()
        app.launchArguments += ["-uitesting", "-seed-demo", "-open-generative-chat", "-force-dark", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
        sleep(3)
        snap(app, "dark", "13-generative-1")
        for n in 2...3 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
            sleep(1)
            snap(app, "dark", "13-generative-\(n)")
        }
    }

    /// Sidebar: live status next to chats (working, research, unread, failed) and the swipe actions of a row,
    /// in every theme – the actions were white on white in neutral themes.
    func testCaptureSidebarActivityAndSwipeActions() {
        for (variant, args) in [("dark", ["-force-dark"]), ("light", ["-force-light"]), ("midnight", ["-force-dark", "-theme", "midnight"])] {
            let app = XCUIApplication()
            app.launchArguments += ["-uitesting", "-seed-demo", "-seed-activity", "-open-sidebar", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + args
            app.launch()
            sleep(2)
            print("SCREENSHOT-DEBUG \(variant) sidebar open=\(waitForOpenSidebar(app, timeout: 6))")
            sleep(1)   // spinner and pulse are running
            snap(app, variant, "14-sidebar-activity")
            // The status is the row's accessibility value (German UI).
            for (chat, expected) in [("API-Fehler 401 beheben", "Wird bearbeitet"), ("Python-Skript für CSV", "Recherchiert"),
                                     ("Website für Bäckerei", "Neue Antwort"), ("Regex für E-Mail", "Fehlgeschlagen"),
                                     ("Datenbank-Schema planen", "")] {
                let row = app.buttons[chat]
                let value = row.waitForExistence(timeout: 3) ? (row.value as? String ?? "") : "<missing>"
                print("SCREENSHOT-DEBUG \(variant) status \(chat)=\(value)")
                XCTAssertEqual(value, expected, "\(variant): \(chat)")
            }
            let row = app.buttons["Regex für E-Mail"]
            if row.waitForExistence(timeout: 3), row.isHittable {
                row.swipeLeft()
                sleep(1)
                snap(app, variant, "15-sidebar-swipe")
                print("SCREENSHOT-DEBUG \(variant) swipe delete exists=\(app.buttons["Löschen"].exists) archive exists=\(app.buttons["Archivieren"].exists)")
            } else {
                print("SCREENSHOT-DEBUG \(variant) swipe skipped – row not hittable")
            }
            app.terminate()
        }
    }

    /// Sidebar colours follow a theme change at runtime: the header and the chat list must have the same colour
    /// – the theme's sidebar colour (the list used to stay black from a UIKit appearance colour).
    func testThemeSwitchWithOpenSidebar() {
        let app = XCUIApplication()
        app.launchArguments += ["-uitesting", "-seed-demo", "-seed-activity", "-open-sidebar", "-force-dark", "-theme", "standard",
                                "-theme-cycle", "frese,chromium,graphite", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
        // (theme, expected sidebar colour in dark mode)
        let steps: [(String, (Int, Int, Int))] = [("standard", (28, 28, 30)), ("frese", (23, 23, 23)),
                                                  ("chromium", (16, 16, 16)), ("graphite", (23, 24, 27))]
        let diag = app.staticTexts["uiDiagnostics"]
        for (theme, expected) in steps {
            // 1. Wait until the app uses this theme (the diagnostics label reports it).
            let modelDeadline = Date().addingTimeInterval(40)
            var label = ""
            repeat {
                label = diag.exists ? diag.label : "no diagnostics"
                if label.contains("theme=\(theme) ") || label.hasSuffix("theme=\(theme)") { break }
                usleep(300_000)
            } while Date() < modelDeadline
            print("SCREENSHOT-DEBUG theme \(theme) model: \(label)")
            // 2. The screen must follow within a few seconds (animation included).
            var header = (0, 0, 0), list = (0, 0, 0)
            let deadline = Date().addingTimeInterval(4)
            repeat {
                let shot = XCUIScreen.main.screenshot().image
                header = pixel(shot, x: 10, y: 100)
                list = pixel(shot, x: 10, y: shot.size.height * 0.45)
                if close(header, expected) && close(list, expected) { break }
                usleep(250_000)
            } while Date() < deadline
            let shot = XCUIScreen.main.screenshot()
            let a = XCTAttachment(screenshot: shot)
            a.name = "\(device)-dark-16-theme-\(theme)"
            a.lifetime = .keepAlways
            add(a)
            print("SCREENSHOT-DEBUG theme \(theme) header=\(header) list=\(list) expected=\(expected) diag=\(diag.exists ? diag.label : "-")")
            XCTAssertTrue(close(header, list), "\(theme): sidebar header \(header) and list \(list) differ")
            XCTAssertTrue(close(list, expected), "\(theme): list \(list), expected \(expected)")
        }
        app.terminate()

        // Frese also has a light variant.
        let light = XCUIApplication()
        light.launchArguments += ["-uitesting", "-seed-demo", "-open-sidebar", "-force-light", "-theme", "frese",
                                  "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        light.launch()
        sleep(3)
        let shot = XCUIScreen.main.screenshot()
        let header = pixel(shot.image, x: 10, y: 100), list = pixel(shot.image, x: 10, y: shot.image.size.height * 0.45)
        let a = XCTAttachment(screenshot: shot)
        a.name = "\(device)-light-16-theme-frese"
        a.lifetime = .keepAlways
        add(a)
        print("SCREENSHOT-DEBUG theme frese-light header=\(header) list=\(list)")
        XCTAssertTrue(close(header, list) && close(list, (249, 249, 249)), "frese light: \(header) \(list)")
        light.terminate()
    }

    /// Settings › Linked Accounts (sample data) and the sign-in screen with the providers, in several themes.
    func testCaptureLinkedAccountsAndSignIn() {
        for (variant, args) in [("frese-dark", ["-force-dark", "-theme", "frese"]), ("frese-light", ["-force-light", "-theme", "frese"]),
                                ("chromium", ["-force-dark", "-theme", "chromium"]), ("standard-light", ["-force-light", "-theme", "standard"])] {
            let app = XCUIApplication()
            app.launchArguments += ["-uitesting", "-seed-demo", "-seed-linked-accounts", "-seed-sign-in-providers", "-open-linked-accounts",
                                    "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + args
            app.launch()
            let github = app.descendants(matching: .any)["linked-github"]
            XCTAssertTrue(github.waitForExistence(timeout: 15), "linked accounts list")
            XCTAssertTrue(app.descendants(matching: .any)["linked-password"].exists)
            XCTAssertTrue(app.buttons["connect-discord"].exists, "connect button for an unlinked provider")
            sleep(1)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = "\(device)-\(variant)-19-linked-accounts"
            a.lifetime = .keepAlways
            add(a)
            app.terminate()

            let signIn = XCUIApplication()
            signIn.launchArguments += ["-uitesting", "-seed-sign-in-providers", "-open-sign-in", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + args
            signIn.launch()
            XCTAssertTrue(signIn.buttons["githubButton"].waitForExistence(timeout: 15), "GitHub sign-in button")
            XCTAssertTrue(signIn.buttons["googleButton"].exists && signIn.buttons["discordButton"].exists)
            // Without the Sign in with Apple capability the Apple button stays hidden.
            XCTAssertFalse(signIn.descendants(matching: .any)["appleButton"].exists)
            sleep(1)
            let b = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            b.name = "\(device)-\(variant)-20-sign-in-providers"
            b.lifetime = .keepAlways
            add(b)
            signIn.terminate()
        }
    }

    /// Closed beta: the invitation screen (code formatting) and the owner's code list with the e-mail that used each code.
    func testCaptureBetaGateAndCodes() {
        for (variant, args) in [("frese-dark", ["-force-dark", "-theme", "frese"]), ("standard-light", ["-force-light", "-theme", "standard"])] {
            let app = XCUIApplication()
            app.launchArguments += ["-uitesting", "-beta-gate", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + args
            app.launch()
            let field = app.textFields["betaCodeField"]
            XCTAssertTrue(field.waitForExistence(timeout: 15), "beta gate with code field")
            field.tap()
            field.typeText("scbeta 7kq4m2xdp9rtabcd")
            XCTAssertEqual(field.value as? String, "SC-BETA-7KQ4-M2XD-P9RT-ABCD", "live formatting")
            XCTAssertTrue(app.buttons["betaActivateButton"].isEnabled)
            sleep(1)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = "\(device)-\(variant)-21-beta-gate"
            a.lifetime = .keepAlways
            add(a)
            app.terminate()

            let admin = XCUIApplication()
            admin.launchArguments += ["-uitesting", "-beta-admin", "-open-beta-codes", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + args
            admin.launch()
            let email = admin.staticTexts["lena.beispiel@example.org"]
            XCTAssertTrue(email.waitForExistence(timeout: 15), "the e-mail that used the code is shown")
            XCTAssertTrue(admin.staticTexts["max.muster@example.org"].exists && admin.staticTexts["sara@example.org"].exists)
            sleep(1)
            let b = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            b.name = "\(device)-\(variant)-22-beta-codes"
            b.lifetime = .keepAlways
            add(b)
            // Rename and delete are offered on every code.
            let row = admin.cells.containing(.staticText, identifier: "lena.beispiel@example.org").firstMatch
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)))
            XCTAssertTrue(admin.buttons["Umbenennen"].waitForExistence(timeout: 5) || admin.buttons["Rename"].exists, "rename action")
            XCTAssertTrue(admin.buttons["Löschen"].waitForExistence(timeout: 5), "delete action")
            let c = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            c.name = "\(device)-\(variant)-23-beta-code-actions"
            c.lifetime = .keepAlways
            add(c)
            admin.terminate()
        }
    }

    /// Language: English from the start, two flags before signing in and above the terms, a page in Settings; no restart needed.
    func testCaptureLanguage() {
        func shot(_ name: String) {
            sleep(1)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = "\(device)-30-\(name)"
            a.lifetime = .keepAlways
            add(a)
        }
        // The iPhone speaks German and nothing was chosen yet.
        let app = XCUIApplication()
        app.launchArguments = ["-uitesting", "-show-login", "-force-light", "-theme", "standard", "-AppleLocale", "de_DE"]
        app.launch()
        XCTAssertTrue(app.buttons["language-de"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Welcome back"].exists, "English is the default")
        shot("language-1-login-en")
        app.buttons["language-de"].tap()
        XCTAssertTrue(app.staticTexts["Willkommen zurück"].waitForExistence(timeout: 5), "German at once, without a restart")
        shot("language-2-login-de")
        app.terminate()

        // The choice survives a restart; the terms have the flags as well.
        let terms = XCUIApplication()
        terms.launchArguments = ["-uitesting", "-beta-terms", "-force-dark", "-theme", "frese"]
        terms.launch()
        XCTAssertTrue(terms.staticTexts["Nutzungsbedingungen für die Beta"].waitForExistence(timeout: 20), "the choice is kept")
        terms.buttons["language-en"].tap()
        XCTAssertTrue(terms.staticTexts["Terms of use for the beta"].waitForExistence(timeout: 5))
        XCTAssertTrue(terms.staticTexts["What the beta is for"].exists || terms.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'What the beta is for'")).firstMatch.exists)
        shot("language-3-terms-en")
        terms.terminate()

        // Everybody finds it in Settings, also without beta administration.
        let settings = XCUIApplication()
        settings.launchArguments = ["-uitesting", "-open-settings", "-force-dark", "-theme", "frese"]
        settings.launch()
        let link = settings.descendants(matching: .any)["languageLink"].firstMatch
        for _ in 0..<5 where !link.isHittable { settings.swipeUp() }
        shot("language-4-settings-en")
        link.tap()
        XCTAssertTrue(settings.buttons["settings-language-de"].waitForExistence(timeout: 5))
        settings.buttons["settings-language-de"].tap()
        XCTAssertTrue(settings.navigationBars["Sprache"].waitForExistence(timeout: 5))
        shot("language-5-settings-de")
        settings.buttons["settings-language-en"].tap()
        XCTAssertTrue(settings.navigationBars["Language"].waitForExistence(timeout: 5))
    }

    /// Access help: the owner sees who is stuck and creates a one-time link for that person.
    func testCaptureAccessHelp() {
        func shot(_ name: String) {
            sleep(1)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = "\(device)-29-\(name)"
            a.lifetime = .keepAlways
            add(a)
        }
        let app = XCUIApplication()
        app.launchArguments += ["-uitesting", "-beta-admin", "-open-access-help", "-force-dark", "-theme", "frese", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
        XCTAssertTrue(app.staticTexts["sara@example.org"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["E-Mail nicht bestätigt"].exists && app.staticTexts["Anmeldung gesperrt"].exists, "shows what blocks access")
        shot("access-help-1-list")
        app.staticTexts["max.muster@example.org"].tap()
        XCTAssertTrue(app.buttons["helpPasswordLink"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["helpEmailLink"].exists)
        shot("access-help-2-person")
        app.buttons["helpPasswordLink"].tap()
        XCTAssertTrue(app.staticTexts["helpLinkText"].waitForExistence(timeout: 5), "the link is shown once")
        XCTAssertTrue(app.staticTexts["https://demo.invalid/auth/reset?t=demo"].exists || (app.staticTexts["helpLinkText"].label.contains("/auth/reset?t=")))
        shot("access-help-3-link")
        app.buttons["Fertig"].firstMatch.tap()
        XCTAssertTrue(app.buttons["helpPasswordLink"].waitForExistence(timeout: 5))
        app.terminate()

        // The terms before the first start: nothing continues without agreeing.
        let terms = XCUIApplication()
        terms.launchArguments += ["-uitesting", "-beta-terms", "-force-light", "-theme", "standard", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        terms.launch()
        XCTAssertTrue(terms.staticTexts["Nutzungsbedingungen für die Beta"].waitForExistence(timeout: 15))
        shot("terms-1")
        for _ in 0..<6 where !terms.switches["betaTermsToggle"].isHittable { terms.swipeUp() }
        XCTAssertFalse(terms.buttons["Fortsetzen"].isEnabled, "nothing continues without agreeing")
        shot("terms-2")
        terms.terminate()

        let settings = XCUIApplication()
        settings.launchArguments += ["-uitesting", "-beta-admin", "-open-settings", "-force-dark", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        settings.launch()
        for _ in 0..<4 where !settings.descendants(matching: .any)["accessHelpLink"].firstMatch.isHittable { settings.swipeUp() }
        XCTAssertTrue(settings.descendants(matching: .any)["accessHelpLink"].firstMatch.exists, "the owner finds the new menu in Settings")
        shot("access-help-0-settings")
    }

    /// Security Center: measured values, and "not available" where nothing was measured.
    func testCaptureSecurityCenter() {
        let app = XCUIApplication()
        app.launchArguments += ["-uitesting", "-beta-admin", "-open-security-center", "-force-dark", "-theme", "frese", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
        XCTAssertTrue(app.staticTexts["1 Sicherheitsupdates sind verfügbar."].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["runSecurityCheck"].waitForExistence(timeout: 5), "owner can start the check")
        XCTAssertTrue(app.staticTexts["Nicht verfügbar"].exists, "missing scan is shown as missing")
        for n in 1...2 {
            sleep(1)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = "\(device)-24-security-center-\(n)"
            a.lifetime = .keepAlways
            add(a)
            app.swipeUp()
        }
    }

    /// The native Server Connect form (credentials never go into the chat).
    func testCaptureServerConnectForm() {
        for (variant, args) in [("frese-dark", ["-force-dark", "-theme", "frese"]), ("standard-light", ["-force-light", "-theme", "standard"])] {
            let app = XCUIApplication()
            app.launchArguments += ["-uitesting", "-open-server-form", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + args
            app.launch()
            XCTAssertTrue(app.buttons["serverTest"].waitForExistence(timeout: 15), "server form")
            XCTAssertFalse(app.buttons["serverTest"].isEnabled, "test needs address and user first")
            XCTAssertFalse(app.buttons["serverSave"].isEnabled, "saving needs a successful test")
            sleep(1)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = "\(device)-\(variant)-21-server-connect-form"
            a.lifetime = .keepAlways
            add(a)
            app.terminate()
        }
    }

    /// Theme picker with preview cards (Frese and Chromium among the existing themes), in Frese and Chromium.
    func testCaptureThemePicker() {
        for (variant, args) in [("frese-dark", ["-force-dark", "-theme", "frese"]), ("frese-light", ["-force-light", "-theme", "frese"]),
                                ("chromium", ["-force-dark", "-theme", "chromium"])] {
            let app = XCUIApplication()
            app.launchArguments += ["-uitesting", "-seed-demo", "-open-theme-picker", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + args
            app.launch()
            sleep(4)
            let shot = XCUIScreen.main.screenshot()
            let a = XCTAttachment(screenshot: shot)
            a.name = "\(device)-\(variant)-17-theme-picker"
            a.lifetime = .keepAlways
            add(a)
            app.swipeUp()
            sleep(2)
            let shot2 = XCUIScreen.main.screenshot()
            let b = XCTAttachment(screenshot: shot2)
            b.name = "\(device)-\(variant)-18-theme-picker-more"
            b.lifetime = .keepAlways
            add(b)
            app.terminate()
        }
    }

    private func close(_ a: (Int, Int, Int), _ b: (Int, Int, Int), _ tolerance: Int = 2) -> Bool {
        abs(a.0 - b.0) <= tolerance && abs(a.1 - b.1) <= tolerance && abs(a.2 - b.2) <= tolerance
    }

    /// RGB of one point of a screenshot (points, top-left origin).
    private func pixel(_ image: UIImage, x: CGFloat, y: CGFloat) -> (Int, Int, Int) {
        guard let cg = image.cgImage else { return (0, 0, 0) }
        let scale = CGFloat(cg.width) / image.size.width
        let px = Int(x * scale), py = Int(y * scale)
        var data = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (0, 0, 0) }
        ctx.draw(cg, in: CGRect(x: -CGFloat(px), y: -CGFloat(cg.height - py - 1), width: CGFloat(cg.width), height: CGFloat(cg.height)))
        return (Int(data[0]), Int(data[1]), Int(data[2]))
    }

    /// The drawer is open when a chat row is on screen and tappable.
    private func waitForOpenSidebar(_ app: XCUIApplication, timeout: TimeInterval = 4) -> Bool {
        let cell = app.buttons["Login-Screen in SwiftUI"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if cell.exists, cell.isHittable, cell.frame.minX >= -1 { return true }
            usleep(250_000)
        }
        return false
    }
}
