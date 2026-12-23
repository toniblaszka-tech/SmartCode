import XCTest
@testable import SmartCode

/// Access help shows only what the server reported.
final class AccessHelpTests: XCTestCase {
    private func tester(_ extra: String, beta: String = #"{"status":"active","grantedAt":"2026-12-01T10:00:00.000Z"}"#) throws -> BetaTester {
        try JSONDecoder().decode(BetaTester.self, from: Data("""
        {"userId":"u1","email":"a@example.org","username":"a","createdAt":"2026-12-01T10:00:00.000Z","role":null,"beta":\(beta),
         "jobs":0,"storageBytes":0,"feedback":0,"signIn":["password"]\(extra)}
        """.utf8))
    }

    func testAnOlderServerIsNotShownAsAProblem() throws {
        let t = try tester("")
        XCTAssertNil(t.emailVerified)
        XCTAssertEqual(t.accessProblems, [])
    }

    func testNamesEveryReason() throws {
        let later = ISO8601DateFormatter().string(from: Date().addingTimeInterval(600)), before = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-600))
        XCTAssertEqual(try tester(#","emailVerified":true,"twoFactor":true,"lockedUntil":null"#).accessProblems, [], "two-factor alone blocks nobody")
        XCTAssertEqual(try tester(#","emailVerified":false,"lockedUntil":"\#(later)""#).accessProblems.count, 2)
        XCTAssertEqual(try tester(#","emailVerified":true,"lockedUntil":"\#(before)""#).accessProblems, [], "an old lock is over")
        XCTAssertEqual(try tester("", beta: "null").accessProblems.count, 1)
        XCTAssertEqual(try tester("", beta: #"{"status":"active","grantedAt":"2026-12-01T10:00:00.000Z","expiresAt":"\#(before)"}"#).accessProblems.count, 1)
    }
}
