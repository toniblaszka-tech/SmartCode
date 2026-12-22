import XCTest
import SmartCodeKit
@testable import SmartCode

@MainActor
final class ThinkingAppTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "test.thinking.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testTheChoiceBelongsToTheModelAndSurvivesARestart() {
        let d = defaults()
        let s = AppSettings(defaults: d)
        s.setThinkingChoice(.high, for: "openai:api:gpt-6.3-astra")
        s.setThinkingChoice(.off, for: "gemini:api:gemini-2.5-flash")
        s.smartTier = .pro
        let again = AppSettings(defaults: d)
        XCTAssertEqual(again.intensity(for: .model("openai:api:gpt-6.3-astra")), RunIntensity(tier: nil, choice: .high))
        XCTAssertEqual(again.intensity(for: .model("gemini:api:gemini-2.5-flash")).choice, .off)
        XCTAssertNil(again.intensity(for: .model("xai:api:grok-4.7")).choice, "other models stay on Auto")
        XCTAssertEqual(again.intensity(for: .auto).tier, .pro)
        XCTAssertEqual(again.intensity(for: .multiAgent).tier, .pro)
        again.setThinkingChoice(nil, for: "openai:api:gpt-6.3-astra")
        XCTAssertNil(AppSettings(defaults: d).intensity(for: .model("openai:api:gpt-6.3-astra")).choice)
    }

    func testTheEarlierSettingForAllModelsIsKept() {
        let s = AppSettings(defaults: defaults())
        XCTAssertEqual(s.smartTier, .auto)
        s.data.reasoningEffortRaw = "high"
        XCTAssertEqual(s.intensity(for: .model("m")).choice, .high)
        XCTAssertEqual(s.smartTier, .thinking)
        s.setThinkingChoice(nil, for: "m")
        XCTAssertNil(s.intensity(for: .model("m")).choice, "an explicit Auto wins")
    }

    func testTheChoiceFollowsTheAccount() {
        for key in ["thinkingByModel", "smartTierRaw", "thinkingOverrides"] { XCTAssertTrue(SyncService.syncedSettingKeys.contains(key), key) }
    }

    func testLevelOfARequest() {
        let task = TaskClassifier().classify(messages: [ChatMessage(role: .user, text: "Hallo")])
        let gpt = CapabilityRegistry.shared.model(slug: "gpt-6.3-astra", displayName: "A", provider: .openAI, accessMode: .api)
        let haiku = CapabilityRegistry.shared.model(slug: "claude-haiku-4-5", displayName: "H", provider: .anthropic, accessMode: .api)
        XCTAssertEqual(RunIntensity(tier: nil, choice: .max).effort(for: gpt, task: task, deep: false), .max)
        XCTAssertEqual(RunIntensity(tier: nil, choice: nil).effort(for: gpt, task: task, deep: false), .low)
        XCTAssertNil(RunIntensity(tier: nil, choice: nil).effort(for: haiku, task: task, deep: false), "Auto never adds costs on its own")
        XCTAssertEqual(RunIntensity(tier: .pro, choice: nil).effort(for: gpt, task: task, deep: false), .xhigh)
    }
}
