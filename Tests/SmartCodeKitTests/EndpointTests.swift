import XCTest
@testable import SmartCodeKit

final class EndpointTests: XCTestCase {
    func testTrailingSlashesAreRemovedAndPathsJoinCleanly() throws {
        let url = try XCTUnwrap(EndpointURL.normalize("  https://example.com/v1///  "))
        XCTAssertEqual(url.absoluteString, "https://example.com/v1")
        XCTAssertEqual(url.appendingPathComponent("chat/completions").absoluteString, "https://example.com/v1/chat/completions")
        XCTAssertFalse(url.appendingPathComponent("models").absoluteString.contains("//models"))
    }

    func testEmptyMeansProviderDefault() throws {
        XCTAssertNil(try EndpointURL.normalize("   "))
        XCTAssertEqual(ProviderID.anthropic.defaultAPIBaseURL?.absoluteString, "https://api.anthropic.com/v1")
        XCTAssertEqual(ProviderID.groq.defaultAPIBaseURL, ProviderID.groq.compatibleBaseURL)
        XCTAssertNil(ProviderID.apple.defaultAPIBaseURL)
    }

    func testInsecureAndInvalidURLsAreRejected() {
        XCTAssertThrowsError(try EndpointURL.normalize("http://example.com/v1")) { XCTAssertEqual($0 as? EndpointURL.Problem, .insecure) }
        XCTAssertThrowsError(try EndpointURL.normalize("ftp://example.com"))
        XCTAssertThrowsError(try EndpointURL.normalize("not a url"))
        XCTAssertThrowsError(try EndpointURL.normalize("https://user:pw@example.com/v1"))
        XCTAssertNoThrow(try EndpointURL.normalize("http://192.168.1.20:1234/v1"))
        XCTAssertNoThrow(try EndpointURL.normalize("http://localhost:11434/v1"))
        XCTAssertNoThrow(try EndpointURL.normalize("http://my-pc.local:1234/v1"))
    }

    func testModelIDsParsing() {
        XCTAssertEqual(EndpointURL.modelIDs("gpt-x, my/model\nother;gpt-x , bad id"), ["gpt-x", "my/model", "other"])
    }
}
