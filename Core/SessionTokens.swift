import Foundation

/// Where the account session stands. The sign-in screen belongs to `signedOut` and `revoked` only –
/// "not checked yet", "being renewed" and "offline" are never shown as signed out.
public enum AuthPhase: String, Sendable, Equatable {
    /// The app starts; the stored session has not been read yet.
    case initializing
    /// A session is stored; the server has not confirmed it in this run yet.
    case checking
    /// Confirmed by the server.
    case signedIn
    /// The access token is being renewed.
    case refreshing
    /// The server cannot be reached; the stored session stays.
    case offline
    /// No session on this device.
    case signedOut
    /// The server ended the session (revoked, expired or replayed).
    case revoked

    public var needsSignIn: Bool { self == .signedOut || self == .revoked }
    public var hasSession: Bool { !needsSignIn && self != .initializing }
}

/// Why no usable access token is available. Only `rejected` ends a session.
public enum SessionFailure: Error, Equatable {
    /// The server refused the refresh token, or this device definitely has none.
    case rejected
    /// The secure storage cannot be read right now (iPhone not unlocked since the restart).
    case storageLocked
    /// The previous renewal is still settling on the server; the next attempt works.
    case busy
}

/// The access and refresh token of the account session: one renewal at a time for the whole app, kept in memory
/// and in the secure storage. A failed read, a timeout or a missing connection never looks like "signed out".
@MainActor
public final class SessionTokens {
    public struct Pair: Equatable, Sendable {
        public var access: String
        public var refresh: String?
        /// Local time after which the access token should be renewed before it is used (nil = unknown).
        public var renewAfter: Date?
        public init(access: String, refresh: String?, renewAfter: Date? = nil) {
            self.access = access; self.refresh = refresh; self.renewAfter = renewAfter
        }
    }
    /// Asks the server for the next pair. Throws `SessionFailure.rejected` / `.busy`, anything else is temporary.
    public typealias Renewal = @MainActor (_ refreshToken: String) async throws -> Pair

    private let store: CredentialStore
    private let accessKey: String, refreshKey: String, renewKey: String
    private let isLocked: @Sendable (Error) -> Bool
    private var memory: Pair?
    private var unsaved = false
    private var running: Task<Pair, Error>?
    /// Changes with every sign-in and sign-out: a renewal that finishes afterwards must not bring old tokens back.
    private var generation = 0

    public init(store: CredentialStore, accessKey: String, refreshKey: String, isLocked: @escaping @Sendable (Error) -> Bool = { _ in true }) {
        self.store = store; self.accessKey = accessKey; self.refreshKey = refreshKey; renewKey = accessKey + ".renewAfter"
        self.isLocked = isLocked
    }

    public var isRenewing: Bool { running != nil }

    /// The stored pair; nil when this device definitely has none. Throws `storageLocked` when it cannot be read now.
    public func current() async throws -> Pair? {
        if let memory { if unsaved { await persist(memory) }; return memory }
        let access: String?, refresh: String?, renew: String?
        do {
            access = try await store.readString(accessKey)
            refresh = try await store.readString(refreshKey)
            renew = try? await store.readString(renewKey)
        } catch { throw isLocked(error) ? SessionFailure.storageLocked : error }
        if let memory { return memory }          // a sign-in finished meanwhile
        guard access != nil || refresh != nil else { return nil }
        let pair = Pair(access: access ?? "", refresh: refresh, renewAfter: renew.flatMap(Double.init).map(Date.init(timeIntervalSince1970:)))
        memory = pair
        return pair
    }

    /// Stores the tokens of a new sign-in. Throws when they cannot be saved (the next start would be signed out).
    public func signIn(_ pair: Pair) async throws {
        generation += 1
        running?.cancel(); running = nil
        memory = pair
        let own = generation
        try await inOrder { if own == self.generation { try await self.write(pair); self.unsaved = false } }
    }

    public func clear() async {
        generation += 1
        running?.cancel(); running = nil
        memory = nil; unsaved = false
        // After a write that is still running, so nothing of it stays behind.
        try? await inOrder { for k in [self.accessKey, self.refreshKey, self.renewKey] { try? await self.store.delete(k) } }
    }

    /// An access token to send now; renewed first when it is about to expire.
    public func access(now: Date = Date(), renewal: @escaping Renewal) async throws -> String {
        guard let pair = try await current() else { throw SessionFailure.rejected }
        guard pair.access.isEmpty || (pair.renewAfter.map { $0 <= now } ?? false) else { return pair.access }
        return try await renew(rejected: pair.access, renewal: renewal)
    }

    /// The server refused `rejected`: returns the token that replaced it, or renews once for all waiting requests.
    public func renew(rejected: String, renewal: @escaping Renewal) async throws -> String {
        guard let pair = try await current() else { throw SessionFailure.rejected }
        if pair.access != rejected { return pair.access }      // another request already renewed it
        if let running { return try await running.value.access }
        guard let refresh = pair.refresh else { throw SessionFailure.rejected }
        let started = generation
        // Its own task: a cancelled request (closed screen) must not interrupt the exchange with the server.
        let task = Task { @MainActor () throws -> Pair in
            let next = try await renewal(refresh)
            guard started == self.generation else { throw CancellationError() }
            let merged = Pair(access: next.access, refresh: next.refresh ?? refresh, renewAfter: next.renewAfter)
            self.memory = merged
            await self.persist(merged)
            return merged
        }
        running = task
        defer { if started == generation { running = nil } }
        return try await task.value.access
    }

    private func persist(_ pair: Pair) async {
        let own = generation
        do {
            try await inOrder { if own == self.generation { try await self.write(pair); self.unsaved = false } }
        } catch { if own == generation { unsaved = true } }   // stays in memory, saved with the next request
    }

    /// Changes of the secure storage run one after the other (a write consists of several steps).
    private var lastChange: Task<Void, Error>?
    private func inOrder(_ change: @escaping @MainActor () async throws -> Void) async throws {
        let before = lastChange
        let task = Task { @MainActor in _ = await before?.result; try await change() }
        lastChange = task
        try await task.value
    }

    /// The refresh token first: if the app ends in between, the newest refresh token is already safe.
    private func write(_ pair: Pair) async throws {
        if let refresh = pair.refresh { try await store.writeString(refresh, for: refreshKey) }
        try await store.writeString(pair.access, for: accessKey)
        if let r = pair.renewAfter { try? await store.writeString(String(r.timeIntervalSince1970), for: renewKey) } else { try? await store.delete(renewKey) }
    }

    /// When to renew a token the server says is valid until `expires`. Unknown when the device clock is clearly wrong.
    public nonisolated static func renewTime(expires: Date?, now: Date = Date()) -> Date? {
        guard let expires else { return nil }
        let life = expires.timeIntervalSince(now)
        guard life > 120, life < 172_800 else { return nil }
        return expires.addingTimeInterval(-60)
    }
}
