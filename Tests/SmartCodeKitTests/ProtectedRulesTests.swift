import XCTest
@testable import SmartCodeKit

/// The internal instructions: complete, and in a release build only readable with the key from the server.
final class ProtectedRulesTests: XCTestCase {
    /// Made with the code of `.github/scripts/seal_rules.mjs` and a fixed key (32 × 7).
    private let file = Data(#"{"v":1,"id":"0123456789abcdef0123456789abcdef","kid":"r1","wrappedKey":"AAAA","sealed":"CQkJCQkJCQkJCQkJXKfl89uetSLPD6ZXiMiZ/aCKApRRgIODAMMrybtWLViygoKtlh9Lfh7UwGRmDsGgRjX58Xzg4y8LDmbyJDRWrA0Y7WD9ZYPHsY6uVoXL8M98jq5430Sr2RTRMaRzpWwFZh+gwawu7mhQov8qUsU4LcppaBbpx6ubMrOtiSUkbNTh/3oFA/o4nyYKpaMfx3yAae0BDJc9oBw1RMPx1dJoszdLiDkB7w7e0GGtIG2zTzbPw8CmRPQ2QumNj0oAZiQawC1PQQx0WmQSdLqkwKaSbOcXaBwiX4pWITkxgtAQSHMkmGdxuKFbRKJqqfiCj85UJ3K36/ZhYmS+w8RWnFOx5Vvdj8zNvPzVtZuvsa5hkQMvFrH109HQeYOmQLAUiZnnU5q1X6DBuMBsSP0ppVCj0BMdRjP4bdsQZebz0IR7blL5A2eD3TYbCtAE5t0EVSLgsmAlNSc7QkaLOZZ+wVhOdh9w+gZQsGR/PO7bUYv2kMrY3hkyXhVumN6KTjFDhaiEXlk1qiJ/kGMWWIVP/qXNt4Izg7JVVP0cHJyQWpoBbF6e+Dcec3l9Uol/pWHw/uDcgQNDJSeqGZoZjZjq89NlefRB0URHJe6CbGHgWamsTDl8+JUK6ONm4pG3gbenH0UluvZPM0ii9SMAuqyIUGtMXNny36AaCuRITmTGs1CDa80WXQ7s2mwb4u/twXLggzyV4v/rQUgs/RIwg52e4/L9Y/TSghYkDzLTeiRNWtXCJw1UEq3fV0GbVWs2aBDnt8QgvX3mYbZIVA2vVx8fh1mSksAJois0l+LZB/IvAvAzl+DABTLrvOlaO5aP0Gez9vLnRB38IefjifeucxyUnvV5RdtSGp7WOOHaODqEj/VgKoqha6ACZq0PN5/3NHFmR0CymlKBw3U9F8kFjPuEyWu2AZBMVWHyeXUwp5ymkAy6OLeOje8NIZxYm5Ir1ESG5/cqM5YHnb4cExPCdERyZAgCM9DiDkWJpF199a/r/CJTRMdMxUEr4CjNZJwPwY2L1NdDK1a37OAFh7Qe9XDua9nuCbkenpZSutI26yoLvTZIiovxZ7A3HShTYq3MSg9Y1DDLE3IDRlo5OgtOn4y6KqXYUhxWDsAPkcdoOEGdsiLMVob35ndK9WjCvklbTHYsk1GR029g+cwo6MDFnhp8OSChG/TgAqhXuarrzWUGaIpwtPftUcRgJyGGSXU7ERs0fH3cneqyqekk48JCkLYS6uO73GETJADhfU5l2kGYY8XwFOs1FlytBaA9UaeWOAQLMoWuT2eLf3Ts4c4oyY1COT4tiZKmHZjECoEUYSrEPmKZKK2zlF6J35p7hPJDjCP8XokKyL1Ly7g+inrPG/OhSiV+6YvQmtWSUgRyw7v/bIfwiH+KMyjbbgR8WorcvWuDEsuJeQ=="}"#.utf8)
    private let key = Data(repeating: 7, count: 32)

    func testEveryTextIsThere() {
        XCTAssertTrue(ProtectedRules.shared.isReady)
        for k in ProtectedRules.Key.allCases { XCTAssertGreaterThan(ProtectedRules.text(k).count, 40, k.rawValue) }
        XCTAssertNoThrow(try ProtectedRules.require())
    }

    func testOpensWhatTheReleaseBuildSealed() throws {
        let rules = ProtectedRules()
        try rules.load(file)
        XCTAssertFalse(rules.isReady)
        XCTAssertEqual(rules.text(.scene3d), "", "nothing is readable before the key arrives")
        try rules.open(contentKey: key)
        XCTAssertEqual(rules.text(.scene3d), "t:scene3d")
        rules.close()
        XCTAssertFalse(rules.isReady, "access ended")
        XCTAssertEqual(rules.text(.scene3d), "")
    }

    func testRefusesOtherKeysAndChangedFiles() throws {
        let rules = ProtectedRules()
        try rules.load(file)
        XCTAssertThrowsError(try rules.open(contentKey: Data(repeating: 8, count: 32)))
        XCTAssertThrowsError(try rules.open(contentKey: Data(repeating: 7, count: 16)), "only 256-bit keys")
        let good = try JSONDecoder().decode(ProtectedRules.Sealed.self, from: file)
        var bytes = good.sealed
        bytes[40] ^= 1
        func json(id: String, _ sealed: Data) -> Data {
            Data(#"{"v":1,"id":"\#(id)","kid":"r1","wrappedKey":"AAAA","sealed":"\#(sealed.base64EncodedString())"}"#.utf8)
        }
        for changed in [json(id: good.id, bytes), json(id: String(repeating: "f", count: 32), good.sealed), json(id: good.id, good.sealed.dropLast())] {
            let r = ProtectedRules()
            try r.load(changed)
            XCTAssertThrowsError(try r.open(contentKey: key)) { XCTAssertEqual($0 as? ProtectedRules.Problem, .wrongKey) }
            XCTAssertFalse(r.isReady)
        }
        XCTAssertThrowsError(try ProtectedRules().load(Data(#"{"chatAnswer":"plain text"}"#.utf8)), "plain text is not accepted in place of the sealed file")
        XCTAssertThrowsError(try ProtectedRules().open(contentKey: key))
    }

    func testThePlannerPutsTheGoalInUnchanged() {
        let p = ExecutionPlan.plannerPrompt(goal: "Use {MAX} and {AGENTS}", agents: [BuiltInAgents.coding], maxTasks: 5)
        XCTAssertTrue(p.contains("Use {MAX} and {AGENTS}"))
        XCTAssertTrue(p.contains("at most 5 tasks"))
        XCTAssertFalse(p.contains("{GOAL}"))
    }
}
