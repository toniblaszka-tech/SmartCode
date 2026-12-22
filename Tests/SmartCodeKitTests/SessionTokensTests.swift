import XCTest
@testable import SmartCodeKit

private struct Locked: Error {}
private struct Timeout: Error {}

/// Storage that can be locked like the Keychain before the first unlock.
private actor LockableStore: CredentialStore {
    var values: [String: Data] = [:]
    var locked = false
    var writeFails = false
    var writes: [String] = []
    func lock(_ v: Bool) { locked = v }
    func failWrites(_ v: Bool) { writeFails = v }
    func read(_ key: String) async throws -> Data? { if locked { throw Locked() }; return values[key] }
    func write(_ data: Data, for key: String) async throws { if locked || writeFails { throw Locked() }; values[key] = data; writes.append(key) }
    func delete(_ key: String) async throws { values[key] = nil }
    func string(_ key: String) -> String? { values[key].flatMap { String(data: $0, encoding: .utf8) } }
}

/// Rotating server like Backend/src/accounts.ts.
@MainActor
private final class RotatingServer {
    var valid = "R0", n = 0, calls = 0
    var failure: Error?
    func renew(_ refresh: String) async throws -> SessionTokens.Pair {
        calls += 1
        try? await Task.sleep(nanoseconds: 5_000_000)
        if let failure { throw failure }
        guard refresh == valid else { throw SessionFailure.rejected }
        n += 1; valid = "R\(n)"
        return .init(access: "A\(n)", refresh: valid, renewAfter: Date().addingTimeInterval(3_000))
    }
}

@MainActor
final class SessionTokensTests: XCTestCase {
    private func make(_ store: LockableStore) -> SessionTokens { SessionTokens(store: store, accessKey: "a", refreshKey: "r") }

    func testTwentyColdStartsWithAnExpiredTokenStaySignedIn() async throws {
        let store = LockableStore(), server = RotatingServer()
        try await make(store).signIn(.init(access: "old", refresh: "R0", renewAfter: Date().addingTimeInterval(-1)))
        for i in 1...20 {
            let tokens = make(store)                                  // a new process
            let a = try await tokens.access(now: Date().addingTimeInterval(TimeInterval(i) * 4_000), renewal: server.renew)
            XCTAssertEqual(a, "A\(i)")
            let saved = await store.string("r")
            XCTAssertEqual(saved, "R\(i)")
        }
    }

    func testParallelRequestsRenewOnce() async throws {
        let store = LockableStore(), server = RotatingServer(), tokens = make(store)
        try await tokens.signIn(.init(access: "old", refresh: "R0"))
        let all = try await withThrowingTaskGroup(of: String.self) { g in
            for _ in 0..<12 { g.addTask { try await tokens.renew(rejected: "old", renewal: server.renew) } }
            return try await g.reduce(into: Set<String>()) { $0.insert($1) }
        }
        XCTAssertEqual(all, ["A1"])
        XCTAssertEqual(server.calls, 1)
        // A late answer for the old token does not renew again.
        let late = try await tokens.renew(rejected: "old", renewal: server.renew)
        XCTAssertEqual(late, "A1")
        XCTAssertEqual(server.calls, 1)
    }

    func testNetworkErrorKeepsEverything() async throws {
        let store = LockableStore(), server = RotatingServer(), tokens = make(store)
        try await tokens.signIn(.init(access: "old", refresh: "R0"))
        for failure in [Timeout() as Error, SessionFailure.busy] {
            server.failure = failure
            do { _ = try await tokens.renew(rejected: "old", renewal: server.renew); XCTFail("must fail") }
            catch { XCTAssertNotEqual(error as? SessionFailure, .rejected) }
            let saved = await store.string("r")
            XCTAssertEqual(saved, "R0")
        }
        server.failure = nil
        let a = try await tokens.renew(rejected: "old", renewal: server.renew)
        XCTAssertEqual(a, "A1")
    }

    func testLockedStorageIsNotSignedOut() async throws {
        let store = LockableStore(), server = RotatingServer()
        try await make(store).signIn(.init(access: "A", refresh: "R0"))
        await store.lock(true)
        let tokens = make(store)
        do { _ = try await tokens.access(renewal: server.renew); XCTFail("must fail") }
        catch { XCTAssertEqual(error as? SessionFailure, .storageLocked) }
        await store.lock(false)
        let a = try await tokens.access(renewal: server.renew)
        XCTAssertEqual(a, "A")
    }

    func testTokensSurviveAFailedWrite() async throws {
        let store = LockableStore(), server = RotatingServer(), tokens = make(store)
        try await tokens.signIn(.init(access: "old", refresh: "R0"))
        await store.failWrites(true)
        _ = try await tokens.renew(rejected: "old", renewal: server.renew)
        await store.failWrites(false)
        _ = try await tokens.current()                                // the next request saves them
        let saved = await store.string("r")
        XCTAssertEqual(saved, "R1")
    }

    func testRefreshTokenIsSavedFirst() async throws {
        let store = LockableStore()
        try await make(store).signIn(.init(access: "A", refresh: "R"))
        let writes = await store.writes
        XCTAssertEqual(writes.first, "r", "if the app ends in between, the newest refresh token must be there")
    }

    func testRejectedAndMissingTokensEndTheSession() async throws {
        let store = LockableStore(), server = RotatingServer(), tokens = make(store)
        do { _ = try await tokens.access(renewal: server.renew); XCTFail("must fail") }
        catch { XCTAssertEqual(error as? SessionFailure, .rejected) }
        try await tokens.signIn(.init(access: "old", refresh: "stolen-and-replaced"))
        do { _ = try await tokens.renew(rejected: "old", renewal: server.renew); XCTFail("must fail") }
        catch { XCTAssertEqual(error as? SessionFailure, .rejected) }
    }

    func testSignOutDuringARenewalWins() async throws {
        // At every moment of the renewal, including while its result is being saved.
        for step in 0..<60 {
            let store = LockableStore(), server = RotatingServer(), tokens = make(store)
            try await tokens.signIn(.init(access: "old", refresh: "R0"))
            let renewing = Task { try await tokens.renew(rejected: "old", renewal: server.renew) }
            try await Task.sleep(nanoseconds: UInt64(step) * 150_000)
            await tokens.clear()
            _ = try? await renewing.value
            let pair = try await tokens.current()
            XCTAssertNil(pair, "a renewal that finishes after signing out must not sign in again (step \(step))")
            let left = await store.values
            XCTAssertTrue(left.isEmpty, "no token stays on the device")
        }
    }

    func testRenewTimeIgnoresAWrongClock() {
        let now = Date()
        XCTAssertEqual(SessionTokens.renewTime(expires: now.addingTimeInterval(3_600), now: now)!.timeIntervalSince(now), 3_540, accuracy: 1)
        XCTAssertNil(SessionTokens.renewTime(expires: now.addingTimeInterval(-86_400), now: now))
        XCTAssertNil(SessionTokens.renewTime(expires: now.addingTimeInterval(400 * 86_400), now: now))
        XCTAssertNil(SessionTokens.renewTime(expires: nil))
    }

    func testOnlyTwoPhasesNeedSignIn() {
        for p in [AuthPhase.initializing, .checking, .signedIn, .refreshing, .offline] { XCTAssertFalse(p.needsSignIn, p.rawValue) }
        for p in [AuthPhase.signedOut, .revoked] { XCTAssertTrue(p.needsSignIn, p.rawValue) }
    }
}
