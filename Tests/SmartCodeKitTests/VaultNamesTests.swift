import XCTest
@testable import SmartCodeKit

final class VaultNamesTests: XCTestCase {
    func testSameAllowlistAsTheServer() {
        // Same cases as Backend/test/vault.test.ts.
        for n in ["openai.api.key", "anthropic.api.key", "openrouter.api.key", "custom-1.api.key", "openai.base.url",
                  "research.search.brave", "scene3d.meshy.apikey", "connector.0F0E2C1A-1234-4ABC-9DEF-0123456789AB.token"] {
            XCTAssertTrue(VaultNames.isSyncable(n), n)
        }
        for n in ["openai.siwc.accounts", "smartcode.sync.token", "connector.0F0E2C1A-1234-4ABC-9DEF-0123456789AB.oauth",
                  "../etc/passwd", "session.api.key", String(repeating: "x", count: 130) + ".api.key", "OpenAI.api.key",
                  "openai.api.key.local-backup", "worker.token"] {
            XCTAssertFalse(VaultNames.isSyncable(n), n)
        }
    }

    func testCandidatesCoverEveryProviderAndNoSignIns() {
        let id = UUID()
        let names = VaultNames.candidates(connectorIDs: [id])
        for p in ProviderID.allCases { XCTAssertTrue(names.contains(p.apiKeyStorageKey), p.rawValue) }
        XCTAssertTrue(names.contains("research.search.brave"))
        XCTAssertTrue(names.contains("scene3d.meshy.apikey"))
        XCTAssertTrue(names.contains("connector.\(id.uuidString).token"))
        XCTAssertTrue(names.allSatisfy(VaultNames.isSyncable))
        XCTAssertFalse(names.contains { $0.contains("siwc") })
        XCTAssertFalse(VaultNames.label("openai.api.key").isEmpty)
    }
}
