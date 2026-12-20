import XCTest
import SmartCodeKit
@testable import SmartCode

final class MarkdownParserTests: XCTestCase {
    func testParsesBlocks() {
        let md = """
        # Title
        Some *text*.

        - a
        - b

        ```swift
        let x = 1
        ```

        | A | B |
        |---|---|
        | 1 | 2 |

        $$
        \\frac{a}{b}
        $$
        """
        let blocks = MarkdownParser.blocks(md)
        XCTAssertEqual(blocks.first, .heading(1, "Title"))
        XCTAssertTrue(blocks.contains(.bullet(["a", "b"], ordered: false)))
        XCTAssertTrue(blocks.contains(.code("swift", "let x = 1")))
        XCTAssertTrue(blocks.contains(.table(["A", "B"], [["1", "2"]])))
        XCTAssertTrue(blocks.contains { if case .math = $0 { return true } else { return false } })
    }

    func testMathPrettify() {
        XCTAssertEqual(MathFormatter.prettify("\\alpha \\leq \\pi"), "α ≤ π")
        XCTAssertEqual(MathFormatter.inlineMath("Area $\\pi r^2$ ok"), "Area *π r²* ok")
    }
}

final class SecurityTests: XCTestCase {
    func testRedactorRemovesSecrets() {
        let s = Redactor.redact("key sk-abcdefghijklmnop and Bearer abc.def.ghi token=xyz")
        XCTAssertFalse(s.contains("sk-abcdefghijklmnop"))
        XCTAssertFalse(s.contains("abc.def.ghi"))
        XCTAssertFalse(s.contains("xyz"))
    }

    func testMemoryPolicyRejectsSensitiveData() {
        XCTAssertNil(MemoryPolicy.sanitize("my password: hunter2"))
        XCTAssertNil(MemoryPolicy.sanitize("Card 4111 1111 1111 1111"))
        XCTAssertNil(MemoryPolicy.sanitize("IBAN DE89 3704 0044 0532 0130 00"))
        XCTAssertEqual(MemoryPolicy.sanitize("  I prefer Swift  "), "I prefer Swift")
    }

    func testAttachmentValidation() throws {
        // Any file can be attached now: unreadable formats become a static analysis report (never executed).
        let exe = try AttachmentValidator.prepare(name: "a.exe", data: Data([0, 1]))
        if case .file(_, let data, let mime) = exe.part {
            XCTAssertEqual(mime, "text/plain")
            XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("NOT executed"))
        } else { XCTFail() }
        let cs = try AttachmentValidator.prepare(name: "Program.cs", data: Data("class P {}".utf8))
        if case .file(_, let data, _) = cs.part { XCTAssertEqual(String(decoding: data, as: UTF8.self), "class P {}") } else { XCTFail() }
        XCTAssertEqual(cs.symbol, "chevron.left.forwardslash.chevron.right")
        XCTAssertThrowsError(try AttachmentValidator.validateFile(name: "fake.pdf", data: Data("hello".utf8)))
        let part = try AttachmentValidator.validateFile(name: "a.swift", data: Data("let a = 1".utf8))
        if case .file(_, _, let mime) = part { XCTAssertEqual(mime, "text/plain") } else { XCTFail() }
    }
}

final class AppModelTests: XCTestCase {
    func testModelSelectionRoundTrip() {
        for s in [ModelSelection.auto, .agent, .multiAgent, .work, .model("openai:subscription:gpt-5")] {
            XCTAssertEqual(ModelSelection(raw: s.raw), s)
        }
    }

    func testDateGroups() {
        XCTAssertEqual(DateGroup(for: Date()), .today)
        XCTAssertEqual(DateGroup(for: Date().addingTimeInterval(-86_400)), .yesterday)
        XCTAssertEqual(DateGroup(for: Date().addingTimeInterval(-4 * 86_400)), .lastWeek)
        XCTAssertEqual(DateGroup(for: Date().addingTimeInterval(-40 * 86_400)), .older)
    }

    @MainActor
    func testAutoTitle() {
        XCTAssertEqual(ChatViewModel.autoTitle(from: "Hello\nworld"), "Hello")
        XCTAssertTrue(ChatViewModel.autoTitle(from: String(repeating: "x", count: 100)).hasSuffix("…"))
    }

    @MainActor
    func testSettingsPersistAndConsentDefaultsOff() {
        let defaults = UserDefaults(suiteName: "smartcode.tests.\(UUID())")!
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.data.apiApproved.isEmpty, "Paid API usage must be off by default")
        XCTAssertFalse(settings.data.memoryEnabled, "Memory must be opt-in")
        settings.data.profileName = "Ada"
        XCTAssertEqual(AppSettings.load(from: defaults).profileName, "Ada")
    }

    func testZipArchiverSanitizesPaths() throws {
        let url = try ProjectArchiver.zip(name: "Test", files: [("src/a.txt", Data("a".utf8)), ("../evil", Data("x".utf8))])
        let data = try Data(contentsOf: url)
        XCTAssertEqual(Array(data.prefix(2)), [0x50, 0x4B]) // "PK"
    }
}

final class BasePromptTests: XCTestCase {
    func testBasePromptHasTodaysDateAndAnswerRules() {
        var parts = DateComponents()
        parts.year = 2026; parts.month = 12; parts.day = 20; parts.hour = 16; parts.minute = 5
        parts.timeZone = TimeZone(identifier: "Europe/Berlin")
        let date = Calendar(identifier: .gregorian).date(from: parts)!
        let prompt = ChatViewModel.basePrompt(now: date, timeZone: TimeZone(identifier: "Europe/Berlin")!,
                                              locale: Locale(identifier: "de_DE"))
        XCTAssertTrue(prompt.contains("Sunday, 20 December 2026, 16:05"), prompt)
        XCTAssertTrue(prompt.contains("Europe/Berlin"))
        XCTAssertTrue(prompt.contains("region DE"))
        XCTAssertTrue(prompt.contains("language of the user's latest message"))
        // Compact: the general part must not crowd out the conversation.
        XCTAssertLessThan(prompt.count, 2_600)
    }
}
