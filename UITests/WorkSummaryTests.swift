import XCTest

/// The working line above an answer: one line while the AI works, the summary on demand, the result afterwards.
/// The steps come from the events of the test provider (App/TestHooks.swift), through the same code as with a real one.
final class WorkSummaryTests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = true }

    private func launch(_ extra: [String], chat: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = ["-uitesting", "-seed-demo", "-stream-demo", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + (chat ? ["-open-demo-chat"] : []) + extra
        app.launch()
        XCTAssertTrue(composer.waitForExistence(timeout: 30))
        sleep(3)     // models of the test provider
    }
    private var composer: XCUIElement { app.descendants(matching: .any)["composerField"] }
    private var live: XCUIElement { app.buttons["workingStatus"] }
    private var finished: XCUIElementQuery { app.buttons.matching(identifier: "summaryChip") }
    private var summary: XCUIElement { app.descendants(matching: .any)["workSummary"] }
    private func step(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'workStep' AND label CONTAINS %@", text)).firstMatch
    }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "28-work-\(name)"; a.lifetime = .keepAlways
        add(a)
    }
    private func send(_ text: String = "Hallo") {
        composer.tap()
        composer.typeText(text)
        app.buttons["sendButton"].tap()
    }
    private func value(_ key: String) -> Int? {
        let label = app.staticTexts["uiDiagnostics"].label
        guard let r = label.range(of: key + ":") else { return nil }
        return Int(label[r.upperBound...].prefix { $0.isNumber || $0 == "-" })
    }
    private func waitForEnd(_ timeout: TimeInterval) {
        XCTAssertTrue(live.waitForNonExistence(timeout: timeout), "the work ends")
    }

    func testFromSendingToTheFinishedAnswer() {
        launch(["-demo-think", "-demo-search"], chat: false)
        app.buttons["thinkingButton"].tap()
        app.buttons["thinking-thinking"].tap()
        send()
        XCTAssertTrue(live.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "workingStatus").count, 1, "one line only")
        XCTAssertFalse(summary.exists, "closed by default")
        XCTAssertTrue(app.buttons["cancelWorkButton"].isHittable)
        shot("live")
        let y = live.frame.minY
        live.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Zusammenfassung"].exists)
        XCTAssertTrue(step("Geeignetes Modell ausgewählt").waitForExistence(timeout: 5))
        XCTAssertTrue(step("Leistungsstufe angewendet").exists)
        XCTAssertEqual(live.frame.minY, y, accuracy: 3, "opening the summary does not move the line")
        XCTAssertTrue(step("Recherchiert im Internet").waitForExistence(timeout: 10), "the running step")
        shot("live-open")
        waitForEnd(60)
        let done = finished.firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(done.label.contains("abgeschlossen"), done.label)
        XCTAssertTrue(done.label.contains("Sekunde") || done.label.contains("Minute"), done.label)
        XCTAssertFalse(summary.exists, "closes when the work is done")
        // Open it again after the answer; everything that happened is there, nothing else.
        for _ in 0..<12 where !done.isHittable { app.swipeDown(velocity: .fast) }
        sleep(1)
        XCTAssertTrue(done.isHittable)
        done.tap()
        for s in ["Geeignetes Modell ausgewählt", "Leistungsstufe angewendet", "Nachgedacht", "Websuche durchgeführt", "Quellen ausgewertet", "Antwort erstellt"] {
            XCTAssertTrue(step(s).waitForExistence(timeout: 5), s)
        }
        for s in ["Aufgaben", "Kontext", "Ergebnisse überprüft", "KI-Agent"] { XCTAssertFalse(step(s).exists, "\(s) did not happen") }
        XCTAssertTrue(step("Quellen: 2").exists)
        shot("finished-open")
    }

    func testOpeningAndClosingWhileTheAnswerGrows() {
        // In a chat that already fills the screen, so the summary opens at its lower edge.
        launch(["-stream-slow", "-demo-think"])
        send("Lange Antwort")
        XCTAssertTrue(live.waitForExistence(timeout: 10))
        live.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        sleep(2)
        let screen = app.windows.firstMatch.frame
        XCTAssertLessThan(summary.frame.maxY, composer.frame.minY + 20, "the whole summary comes into view")
        XCTAssertGreaterThan(live.frame.minY, screen.minY + 60, "and its line stays visible")
        shot("opened-at-the-end")
        // Close and open again while the text grows below: nothing jumps.
        live.tap()
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Abschnitt 1'")).firstMatch.waitForExistence(timeout: 40))
        sleep(6)
        live.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        sleep(2)
        let off = value("off"), top = live.frame.minY
        sleep(4)
        XCTAssertEqual(value("off") ?? -1, off ?? -2, accuracy: 4, "the open summary stays where it is while the text grows")
        XCTAssertEqual(live.frame.minY, top, accuracy: 3)
        live.tap()
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(live.isHittable, "the line stays on the screen")
        if app.buttons["scrollToBottom"].exists { app.buttons["scrollToBottom"].tap() }
        sleep(3)
        XCTAssertLessThan(abs(value("dist") ?? 9_999), 300, "the arrow leads back to the newest text")
    }

    func testCancelling() {
        launch(["-demo-think"])
        send()
        let cancel = app.buttons["cancelWorkButton"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        sleep(1)
        cancel.tap()
        waitForEnd(10)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'summaryChip' AND label CONTAINS 'abgebrochen'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Gestoppt"].exists, "said once, not twice")
    }

    func testAFailureIsExplained() {
        launch(["-demo-fail", "-demo-think"])
        send()
        let failed = app.buttons.matching(NSPredicate(format: "identifier == 'summaryChip' AND label CONTAINS 'fehlgeschlagen'")).firstMatch
        XCTAssertTrue(failed.waitForExistence(timeout: 60))
        if app.keyboards.firstMatch.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.3)).tap() }
        sleep(1)
        failed.tap()
        XCTAssertTrue(step("Test-Limit erreicht").waitForExistence(timeout: 5))
        shot("failed")
    }

    func testAgentsHaveTheirOwnSteps() {
        launch(["-demo-agents"])
        send("Baue eine Webseite")
        XCTAssertTrue(live.waitForExistence(timeout: 10))
        live.tap()
        XCTAssertTrue(step("Seite bauen").waitForExistence(timeout: 20))
        XCTAssertTrue(step("Aufbau planen").exists)
        XCTAssertEqual(step("Seite bauen").value as? String, "Wartet", "depends on the first task")
        shot("agents")
        waitForEnd(60)
        app.buttons.matching(NSPredicate(format: "identifier == 'summaryChip' AND label CONTAINS 'abgeschlossen'")).allElementsBoundByIndex.last?.tap()
        for s in ["Aufgaben geplant", "Aufbau planen", "Seite bauen", "Ergebnisse zusammengeführt"] {
            XCTAssertTrue(step(s).waitForExistence(timeout: 5), s)
            XCTAssertEqual(step(s).value as? String, "Abgeschlossen", s)
        }
    }

    func testThemes() {
        for theme in ["anthracite", "standard", "ocean", "forest", "sunset", "lavender", "midnight", "graphite", "paper", "frese", "chromium"] {
            launch(["-demo-work-states", "-open-summary", "-theme", theme] + (theme == "frese" ? ["-force-dark"] : []))
            XCTAssertTrue(summary.waitForExistence(timeout: 10), theme)
            app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast)
            sleep(1)
            XCTAssertTrue(step("Websuche durchgeführt").exists, theme)
            shot("theme-\(theme)")
            app.terminate()
        }
    }

    /// The marks of the menu follow a theme change while the app runs.
    func testThinkingMenuFollowsTheThemeWithoutARestart() {
        launch(["-theme", "ocean", "-theme-cycle", "sunset,chromium"])
        for theme in ["sunset", "chromium"] {
            let shown = NSPredicate(format: "label CONTAINS %@", "theme=\(theme)")
            expectation(for: shown, evaluatedWith: app.staticTexts["uiDiagnostics"]); waitForExpectations(timeout: 25)
            app.buttons["thinkingButton"].tap()
            XCTAssertTrue(app.buttons["thinking-max"].waitForExistence(timeout: 5))
            shot("menu-after-\(theme)")
            app.buttons["thinking-auto"].tap()
        }
    }
}
