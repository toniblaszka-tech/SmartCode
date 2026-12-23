import XCTest
import SmartCodeKit
@testable import SmartCode

/// Which screen covers the app, and finding the account again after an unusual start.
@MainActor
final class SessionAppTests: XCTestCase {
    private func status(signedIn: Bool = true, role: String? = nil, access: Bool = true, terms: Bool = true, maintenance: Bool = false) -> BetaStatus {
        BetaStatus(phase: "active", maintenance: .init(enabled: maintenance, message: "", until: nil),
                   versions: .init(minimum: nil, recommended: nil, latest: nil, notes: "", critical: false), termsVersion: 1, signedIn: signedIn,
                   role: role, access: nil, hasAccess: access, features: nil, limits: nil, termsAccepted: terms)
    }
    private func screen(_ s: BetaStatus?, _ phase: AuthPhase, asked: Bool = true, unverified: Bool = false) -> BetaGate.Screen {
        BetaGate.screen(status: s, session: phase, needsVerification: unverified, asked: asked)
    }

    func testAStoredSessionNeverShowsTheSignInScreen() {
        for phase in [AuthPhase.checking, .signedIn, .refreshing, .offline] {
            // The answer that caused the bug: 200 "signedIn: false" for an expired access token.
            XCTAssertNotEqual(screen(status(signedIn: false), phase), .signIn, phase.rawValue)
            XCTAssertNotEqual(screen(nil, phase, asked: false), .signIn, phase.rawValue)
            XCTAssertEqual(screen(status(), phase), .open, phase.rawValue)
        }
        XCTAssertEqual(screen(nil, .checking, asked: false), .checking)
        XCTAssertEqual(screen(nil, .initializing, asked: false), .checking)
    }

    func testTheGateStaysClosed() {
        for phase in [AuthPhase.signedOut, .revoked] {
            XCTAssertEqual(screen(status(role: "owner"), phase), .signIn, "an old answer does not open the app without a session")
        }
        XCTAssertEqual(screen(status(), .signedIn, unverified: true), .signIn)
        XCTAssertEqual(screen(status(access: false), .signedIn), .code)
        XCTAssertEqual(screen(status(access: false), .offline), .code, "offline does not open the app either")
        XCTAssertEqual(screen(status(terms: false), .signedIn), .terms)
        XCTAssertEqual(screen(status(maintenance: true), .signedIn), .maintenance(""))
        XCTAssertEqual(screen(status(role: "owner", access: false, maintenance: true), .signedIn), .open)
    }

    func testRepairsTheAccountOnlyForTheSameInstallation() throws {
        let d = UserDefaults.standard
        let keys = ["smartcode.sync.url", "smartcode.sync.email", "smartcode.account.profile"]
        let before = keys.map { d.object(forKey: $0) }
        defer { zip(keys, before).forEach { d.set($1, forKey: $0) } }
        let record = try JSONEncoder().encode(SyncService.SessionRecord(url: "https://api.example.org", email: "a@example.org", profile: nil))
        let read: (String) -> Data? = { $0 == SyncService.refreshKey ? Data("scr_x".utf8) : $0 == "smartcode.session.record" ? record : nil }

        keys.forEach(d.removeObject)
        SyncService.repairStoredSession(sameInstall: false, read: read)
        XCTAssertFalse(SyncService.storedSession().signedIn, "a new installation asks for signing in")
        SyncService.repairStoredSession(sameInstall: true, read: { $0 == SyncService.refreshKey ? nil : read($0) })
        XCTAssertFalse(SyncService.storedSession().signedIn, "no tokens, no session")
        SyncService.repairStoredSession(sameInstall: true, read: read)
        XCTAssertTrue(SyncService.storedSession().signedIn)
    }
}
