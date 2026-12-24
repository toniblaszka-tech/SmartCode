import Observation
import XCTest
@testable import SmartCode
@testable import SmartCodeKit

/// The language chosen in the app decides every text, at once.
@MainActor
final class LanguageTests: XCTestCase {
    private var before: AppLanguage.Code = .en
    private var defaults: UserDefaults!

    override func setUp() async throws {
        before = AppLanguage.current
        UserDefaults().removePersistentDomain(forName: "language-tests")
        defaults = UserDefaults(suiteName: "language-tests")
    }
    override func tearDown() async throws { AppLanguage.shared.choose(before, defaults: defaults) }

    func testEnglishUnlessChosen() {
        XCTAssertEqual(AppLanguage.resolve(choice: nil, system: nil, written: nil), .en, "whatever language the iPhone has")
        XCTAssertEqual(AppLanguage.resolve(choice: "de", system: "de", written: "de"), .de)
        XCTAssertEqual(AppLanguage.resolve(choice: "en", system: "de-DE", written: "en"), .de, "changed later in the iOS Settings")
        XCTAssertEqual(AppLanguage.resolve(choice: "de", system: "fr-FR", written: "de"), .de, "a language the app does not have")
    }

    func testTextsOfAppAndKitSwitchAtOnce() {
        AppLanguage.shared.choose(.de, defaults: defaults)
        XCTAssertEqual(AppTheme.presets.first { $0.id == "ocean" }?.title, "Ozean")
        XCTAssertEqual(AccessHelpAction.password.linkTitle, "Neues Passwort")
        XCTAssertNotEqual(BuiltInAgents.coding.summary, "Writes and edits source code, fixes bugs.")
        XCTAssertTrue(BetaText.date("2026-12-23T10:00:00.000Z").contains("Dez"), BetaText.date("2026-12-23T10:00:00.000Z"))
        AppLanguage.shared.choose(.en, defaults: defaults)
        XCTAssertEqual(AppTheme.presets.first { $0.id == "ocean" }?.title, "Ocean")
        XCTAssertEqual(AccessHelpAction.password.linkTitle, "New password")
        XCTAssertEqual(BuiltInAgents.coding.summary, "Writes and edits source code, fixes bugs.")
        XCTAssertTrue(BetaText.date("2026-12-23T10:00:00.000Z").contains("Dec"), BetaText.date("2026-12-23T10:00:00.000Z"))
    }

    func testValuesInsideTexts() {
        AppLanguage.shared.choose(.en, defaults: defaults)
        XCTAssertEqual(SyncService.providerError("identity_in_use", provider: "github"), "This GitHub account is already linked to another SmartCode account.")
        AppLanguage.shared.choose(.de, defaults: defaults)
        XCTAssertTrue(SyncService.providerError("identity_in_use", provider: "github").contains("GitHub"))
        XCTAssertFalse(SyncService.providerError("identity_in_use", provider: "github").contains("account is"))
    }

    func testReadingATextNoticesTheChange() {
        AppLanguage.shared.choose(.en, defaults: defaults)
        let changed = expectation(description: "views that show a text are drawn again")
        withObservationTracking { _ = AccessHelpAction.password.linkTitle } onChange: { changed.fulfill() }
        AppLanguage.shared.choose(.de, defaults: defaults)
        wait(for: [changed], timeout: 1)
    }

    func testTheChoiceIsStoredForTheNextStart() {
        AppLanguage.shared.choose(.de, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: AppLanguage.choiceKey), "de")
        XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages")?.first, "de")
        XCTAssertTrue(AppLanguage.spoken.hasPrefix("de"), "German was chosen on purpose, so dictation is German too")
    }
}
