import Foundation
import AuthenticationServices
import CryptoKit
import Observation
import SwiftData
import UIKit
import SmartCodeKit

/// SmartCode account + chat sync with the SmartCode server (Backend/).
///
/// - The server address is built into the app (Info.plist `SmartCodeServerURL`) – users never type it.
/// - Short-lived access token + rotating refresh token, both in the Keychain. Expired access tokens are
///   renewed automatically; network problems never sign the user out.
/// - Push: records whose synced fields changed since the last sync (hash comparison) and tombstones.
/// - Pull: changes since a server cursor; remote deletions delete locally.
/// - Text of messages is synced; image/PDF attachments stay on the device.
/// - The session is global; cursors, hashes and the last sync belong to the account space (AccountSpace).
@Observable
@MainActor
final class SyncService {
    static let tokenKey = "smartcode.session"
    static let refreshKey = "smartcode.refresh"
    private static let urlKey = "smartcode.sync.url"
    private static let emailKey = "smartcode.sync.email"
    private static let cursorKey = "smartcode.sync.cursor"
    private static let profileKey = "smartcode.account.profile"

    private static let recordKey = "smartcode.session.record"

    /// Where the session stands (sign-in screens appear only for `needsSignIn`).
    private(set) var phase: AuthPhase
    /// Why the last session ended; shown on the sign-in screen of the next account space.
    private static var endedNotice: String?
    /// The server is reachable again after requests had failed.
    @ObservationIgnored var onRecovered: (() -> Void)?

    private(set) var email: String? = UserDefaults.standard.string(forKey: SyncService.emailKey)
    private(set) var serverURL: URL? = UserDefaults.standard.string(forKey: SyncService.urlKey).flatMap(URL.init(string:))
    private(set) var profile: Profile? = UserDefaults.standard.data(forKey: SyncService.profileKey).flatMap { try? JSONDecoder().decode(Profile.self, from: $0) }
    private(set) var stats: Stats?
    private(set) var recoveryCodesLeft: Int?
    /// Local data found at the first sign-in – the user decides whether it goes into the account.
    var pendingImport: ImportSummary?
    struct ImportSummary: Identifiable, Equatable { let id = UUID(); var chats: Int; var projects: Int; var other: Int }
    /// Result of a sign-in: either signed in, or a second factor is needed.
    enum SignInResult { case signedIn, twoFactor(challenge: String) }
    private(set) var avatar: UIImage?
    private(set) var isSyncing = false
    /// Set while local data is being deleted on purpose (nothing is synced meanwhile).
    var paused = false
    private(set) var lastSync: Date?
    /// What the last sync could not do (shown in the account settings); nil when everything worked.
    private(set) var lastSyncProblem: String?
    private(set) var serverStatus: Status?
    var lastError: String?

    var isSignedIn: Bool { email != nil && serverURL != nil }
    /// Signed in but the e-mail address is not confirmed yet (sync waits until it is).
    var needsVerification: Bool { isSignedIn && profile?.emailVerified == false }

    /// Server built into the app, so users only enter e-mail + password.
    static var builtInServer: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "SmartCodeServerURL") as? String,
              !raw.trimmingCharacters(in: .whitespaces).isEmpty, !raw.hasPrefix("$(") else { return nil }
        return raw
    }
    static var builtInURL: URL? { builtInServer.flatMap(normalizedURL) }

    private let store: CredentialStore
    /// Shared by all account spaces of the app, so a renewal never runs twice.
    private let tokens: SessionTokens
    /// Settings storage and folder of the account space (cursors, hashes, last sync).
    let spaceDefaults: UserDefaults
    let spaceDirectory: URL
    private let syncEnabled: Bool
    private let session = SyncService.makeSession()
    #if DEBUG
    /// Automated tests: a small server inside the app (TestHooks.swift).
    nonisolated(unsafe) static var testProtocol: URLProtocol.Type?
    #endif
    private static func makeSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        #if DEBUG
        if let testProtocol { c.protocolClasses = [testProtocol] }
        #endif
        return URLSession(configuration: c)
    }
    private(set) var container: ModelContainer?
    private var pending: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    /// Settings that follow the account (set by AppState).
    weak var linkedSettings: AppSettings?

    init(store: CredentialStore, tokens: SessionTokens, space: AccountSpace) {
        self.store = store
        self.tokens = tokens
        phase = Self.storedSession().signedIn ? .checking : Self.endedNotice != nil ? .revoked : .signedOut
        lastError = Self.endedNotice
        spaceDefaults = space.defaults
        spaceDirectory = space.directory
        syncEnabled = space.syncsWithServer
        avatar = Self.cachedAvatar()
        lastSync = space.defaults.object(forKey: Self.lastSyncKey) as? Date
    }

    func attach(_ container: ModelContainer) {
        self.container = container
        Task {
            await applyStaySignedInPolicy()
            guard syncEnabled else { return }
            startLoop()
            await restoreSession()
        }
    }

    /// Ends background work (another account's state takes over).
    func stop() {
        loop?.cancel(); loop = nil
        pending?.cancel(); pending = nil
        onEvent = nil
        onRecovered = nil
    }

    // MARK: Session events (AppHost switches the account space)

    enum SessionEvent { case changed(interactive: Bool), removeLocalData, accountDeleted }
    var onEvent: ((SessionEvent) -> Void)?
    private func emit(_ event: SessionEvent) {
        let handler = onEvent
        Task { @MainActor in handler?(event) }   // after the current call finished
    }

    /// The session stored on this device, readable before any state exists.
    static func storedSession() -> (signedIn: Bool, accountID: String?) {
        let d = UserDefaults.standard
        let signedIn = d.string(forKey: emailKey) != nil && d.string(forKey: urlKey) != nil
        let id = d.data(forKey: profileKey).flatMap { try? JSONDecoder().decode(Profile.self, from: $0) }?.id
        return (signedIn, id)
    }

    static let lastSyncKey = "smartcode.sync.lastSync"
    static let fullResyncKey = "smartcode.sync.fullResync"

    // MARK: Wire types (Backend/src/accountRoutes.ts)

    struct Profile: Codable, Equatable {
        var id: String
        var email: String
        var username: String
        var emailVerified: Bool
        var createdAt: String
        var locale: String?
        var avatarUpdatedAt: String?
        var twoFactor: Bool?
        var createdDate: Date? { AccountDates.parse(createdAt) }
    }
    struct Stats: Codable, Equatable { var storageBytes: Int; var threads: Int; var messages: Int; var projects: Int?; var lastSyncAt: String? }
    struct Me: Decodable { var id: String; var email: String; var username: String; var emailVerified: Bool; var createdAt: String
        var locale: String?; var avatarUpdatedAt: String?; var twoFactor: Bool?; var stats: Stats?; var recoveryCodesLeft: Int?
        var profile: Profile { Profile(id: id, email: email, username: username, emailVerified: emailVerified, createdAt: createdAt, locale: locale, avatarUpdatedAt: avatarUpdatedAt, twoFactor: twoFactor) } }
    struct AuthResponse: Decodable {
        var token: String; var expiresAt: String?; var refreshToken: String?; var user: Profile
        var verificationRequired: Bool?; var mailSent: Bool?
    }
    struct Status: Decodable, Equatable {
        struct Providers: Decodable, Equatable {
            var apple: Bool; var google: Bool; var passkeys: Bool
            var github: Bool?; var discord: Bool?
            func offers(_ id: String) -> Bool {
                switch id { case "apple": apple; case "google": google; case "github": github == true; case "discord": discord == true; default: false }
            }
        }
        var registration: String
        var emailVerification: Bool?
        var passwordReset: Bool?
        var providers: Providers?
    }
    struct DeviceSession: Decodable, Identifiable, Equatable {
        var id: String; var label: String; var createdAt: String; var lastUsedAt: String; var current: Bool
        var lastUsed: Date? { AccountDates.parse(lastUsedAt) }
    }
    struct OK: Decodable { var ok: Bool? }

    /// An error the server explained (shown as is), with the field it concerns.
    struct ServerError: LocalizedError {
        var status: Int; var message: String; var field: String?; var reason: String?; var retryAfter: Int?; var canReset: Bool
        var errorDescription: String? { message }
    }

    /// Normalises and validates a server address (HTTPS required in release builds).
    static func normalizedURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), let scheme = url.scheme, url.host != nil else { return nil }
        #if DEBUG
        return (scheme == "https" || url.host == "localhost" || url.host == "127.0.0.1") ? url : nil
        #else
        return scheme == "https" ? url : nil
        #endif
    }

    private var base: URL? { serverURL ?? Self.builtInURL }
    /// UI tests only (`-seed-sign-in-providers`): server status without a server.
    static var demoStatus: Status?

    // MARK: Status

    @discardableResult
    func loadStatus() async -> Status? {
        if let demo = Self.demoStatus { serverStatus = demo; return demo }
        guard let url = base else { return nil }
        if let s: Status = try? await request(url, "/v1/auth/status", token: nil) { serverStatus = s }
        return serverStatus
    }

    func registrationOpen(at raw: String) async -> Bool {
        guard let url = Self.normalizedURL(raw) else { return false }
        let status: Status? = try? await request(url, "/v1/auth/status", token: nil)
        return status?.registration == "open"
    }

    // MARK: Sign in / register

    private func saveSession(_ r: AuthResponse, url: URL) async throws {
        try await tokens.signIn(Self.pair(r))
        Self.endedNotice = nil
        UserDefaults.standard.set(url.absoluteString, forKey: Self.urlKey)
        UserDefaults.standard.set(r.user.email, forKey: Self.emailKey)
        serverURL = url
        email = r.user.email
        setProfile(r.user)
        setPhase(.signedIn)
        await saveRecord()
    }

    /// Who is signed in, kept next to the tokens: the settings storage can come up empty when iOS prepares the app
    /// before the iPhone was unlocked – that must not look like "signed out".
    struct SessionRecord: Codable, Equatable { var url: String; var email: String; var profile: Profile? }

    private func saveRecord() async {
        guard let serverURL, let email, let data = try? JSONEncoder().encode(SessionRecord(url: serverURL.absoluteString, email: email, profile: profile)) else { return }
        try? await store.write(data, for: Self.recordKey)
    }

    /// App start: puts the account back into the settings storage when only that part is missing.
    /// `sameInstall`: false after the app was deleted and installed again (then signing in is required).
    static func repairStoredSession(sameInstall: Bool, read: (String) throws -> Data?) {
        let d = UserDefaults.standard
        guard sameInstall, d.string(forKey: emailKey) == nil,
              let data = try? read(recordKey), let r = try? JSONDecoder().decode(SessionRecord.self, from: data),
              let refresh = try? read(refreshKey), !refresh.isEmpty else { return }
        d.set(r.url, forKey: urlKey)
        d.set(r.email, forKey: emailKey)
        if let p = r.profile, let encoded = try? JSONEncoder().encode(p) { d.set(encoded, forKey: profileKey) }
    }

    private func setProfile(_ p: Profile?) {
        profile = p
        if let p, let data = try? JSONEncoder().encode(p) { UserDefaults.standard.set(data, forKey: Self.profileKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.profileKey) }
    }

    /// Signs in. Throws `ServerError` with the server's explanation (wrong password, locked …).
    struct Challenge: Decodable { var twoFactorRequired: Bool?; var challenge: String? }

    @discardableResult
    func signIn(email: String, password: String, staySignedIn: Bool = true) async throws -> SignInResult {
        lastError = nil
        guard let url = base else { throw ServerError(status: 0, message: String(localized: "The SmartCode server is not set up in this version of the app yet."), canReset: false) }
        let body = ["email": email, "password": password, "deviceName": UIDevice.current.name]
        let data = try await raw(url, "/v1/auth/login", method: "POST", data: try JSONEncoder().encode(body), token: nil)
        UserDefaults.standard.set(!staySignedIn, forKey: Self.ephemeralKey)
        return try await finishSignIn(data, url: url)
    }

    /// Second step with a code from the authenticator app or a recovery code.
    func completeTwoFactor(challenge: String, code: String?, recoveryCode: String?) async throws {
        guard let url = base else { return }
        var body = ["challenge": challenge]
        if let code { body["code"] = code }
        if let recoveryCode { body["recoveryCode"] = recoveryCode }
        let data = try await raw(url, "/v1/auth/2fa", method: "POST", data: try JSONEncoder().encode(body), token: nil)
        _ = try await finishSignIn(data, url: url)
    }

    private func finishSignIn(_ data: Data, url: URL) async throws -> SignInResult {
        if let c = try? JSONDecoder().decode(Challenge.self, from: data), c.twoFactorRequired == true, let challenge = c.challenge {
            return .twoFactor(challenge: challenge)
        }
        let r = try JSONDecoder().decode(AuthResponse.self, from: data)
        try await saveSession(r, url: url)
        await AuditLog.shared.record("account.signin", url.host ?? "")
        await refreshProfile()
        // The signed-in account's own space takes over (its data, keys and settings); it syncs right away.
        emit(.changed(interactive: true))
        return .signedIn
    }

    static let ephemeralKey = "smartcode.session.ephemeral"
    private static var policyChecked = false

    /// "Stay signed in" switched off: the session ends when the app starts the next time.
    func applyStaySignedInPolicy() async {
        // Only at app start – not when the account space is replaced right after signing in.
        guard !Self.policyChecked else { return }
        Self.policyChecked = true
        guard UserDefaults.standard.bool(forKey: Self.ephemeralKey), isSignedIn else { return }
        UserDefaults.standard.set(false, forKey: Self.ephemeralKey)
        // Unsynced changes stay in this account's space and are uploaded at the next sign-in.
        try? await signOut(uploadFirst: false)
    }

    // MARK: Two-factor authentication (account settings)

    struct TwoFactorSetup: Decodable { var secret: String; var otpauthUrl: String }
    func startTwoFactorSetup(password: String) async throws -> TwoFactorSetup {
        try await authed("/v1/me/2fa/setup", method: "POST", body: ["password": password])
    }
    func enableTwoFactor(code: String) async throws -> [String] {
        struct R: Decodable { var recoveryCodes: [String] }
        let r: R = try await authed("/v1/me/2fa/enable", method: "POST", body: ["code": code])
        await refreshProfile()
        return r.recoveryCodes
    }
    func disableTwoFactor(password: String, code: String) async throws {
        let isRecovery = code.contains("-")
        let _: OK = try await authed("/v1/me/2fa/disable", method: "POST",
                                     body: ["password": password, isRecovery ? "recoveryCode" : "code": code])
        await refreshProfile()
    }

    func register(username: String, email: String, password: String) async throws -> AuthResponse {
        lastError = nil
        guard let url = base else { throw ServerError(status: 0, message: String(localized: "The SmartCode server is not set up in this version of the app yet."), canReset: false) }
        struct Body: Encodable { var username: String; var email: String; var password: String; var acceptTerms = true; var locale: String; var deviceName: String }
        let lang = AppLanguage.current.rawValue
        let r: AuthResponse = try await request(url, "/v1/auth/register", method: "POST",
            encodable: Body(username: username, email: email, password: password, locale: lang, deviceName: UIDevice.current.name), token: nil)
        try await saveSession(r, url: url)
        await AuditLog.shared.record("account.register", url.host ?? "")
        emit(.changed(interactive: true))
        return r
    }

    // MARK: Sign-in providers (Google, GitHub, Discord in the system sheet; Apple natively)

    /// Display name of a sign-in provider.
    static func providerName(_ id: String) -> String {
        switch id { case "apple": "Apple"; case "google": "Google"; case "github": "GitHub"; case "discord": "Discord"; default: id }
    }

    /// Message for an error code the server returns to the app after a provider step.
    static func providerError(_ code: String, provider: String) -> String {
        let name = providerName(provider)
        return switch code {
        case "cancelled": String(localized: "Sign-in with \(name) was cancelled.")
        case "registration_closed": String(localized: "Registration is currently closed.")
        case "account_exists": String(localized: "There is already a SmartCode account with the e-mail address of your \(name) account. Sign in as usual and connect \(name) under Settings › Linked Accounts.")
        case "identity_in_use": String(localized: "This \(name) account is already linked to another SmartCode account.")
        case "other_account": String(localized: "A different \(name) account is already linked to your SmartCode account. Remove that link first.")
        case "email_required", "email_unverified": String(localized: "Your \(name) account has no confirmed e-mail address. Confirm it at \(name) or sign in another way.")
        default: String(localized: "Sign-in with \(name) did not work. Please try again.")
        }
    }

    /// Opens the provider's own page in the system sign-in sheet; the SmartCode server talks to the provider
    /// and returns a one-time code via `smartcode://`, exchanged here for a session.
    @discardableResult
    func signIn(with provider: String, using web: WebAuthSession) async throws -> SignInResult {
        lastError = nil
        guard let url = base, var start = URLComponents(url: url.appendingPathComponent("auth/\(provider)/start"), resolvingAgainstBaseURL: false)
        else { throw ServerError(status: 0, message: String(localized: "The SmartCode server is not set up in this version of the app yet."), canReset: false) }
        // The one-time code that comes back only works together with this secret, which never leaves the app.
        let pkce = try PKCEBundle.generate()
        start.queryItems = [URLQueryItem(name: "client", value: "app"), URLQueryItem(name: "challenge", value: pkce.challenge),
                            URLQueryItem(name: "l", value: AppLanguage.current.rawValue)]
        let items = try await webCallback(start.url!, using: web)
        if let error = items.first(where: { $0.name == "error" })?.value {
            throw ServerError(status: 400, message: Self.providerError(error, provider: provider), reason: error, canReset: false)
        }
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            throw ServerError(status: 400, message: Self.providerError("provider", provider: provider), canReset: false)
        }
        let data = try await raw(url, "/v1/auth/\(provider)/exchange", method: "POST",
                                 data: try JSONEncoder().encode(["code": code, "verifier": pkce.verifier, "deviceName": UIDevice.current.name]), token: nil)
        UserDefaults.standard.set(false, forKey: Self.ephemeralKey)
        return try await finishSignIn(data, url: url)
    }

    @discardableResult
    func signInWithGoogle(using web: WebAuthSession) async throws -> SignInResult { try await signIn(with: "google", using: web) }

    /// "Sign in with Apple": Apple's identity token is checked by the server (signature, app, nonce).
    @discardableResult
    func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws -> SignInResult {
        lastError = nil
        guard let url = base else { throw ServerError(status: 0, message: String(localized: "The SmartCode server is not set up in this version of the app yet."), canReset: false) }
        var body = ["identityToken": identityToken, "nonce": nonce, "deviceName": UIDevice.current.name]
        if let fullName, !fullName.isEmpty { body["fullName"] = fullName }
        let data = try await raw(url, "/v1/auth/apple", method: "POST", data: try JSONEncoder().encode(body), token: nil)
        UserDefaults.standard.set(false, forKey: Self.ephemeralKey)
        return try await finishSignIn(data, url: url)
    }

    /// Runs the system sign-in sheet and returns the query items of the `smartcode://` callback.
    func webCallback(_ url: URL, using web: WebAuthSession) async throws -> [URLQueryItem] {
        let callback: URL
        do {
            callback = try await web.start(url: url, callbackScheme: "smartcode")
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            throw CancellationError()
        }
        return URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
    }

    // MARK: E-mail verification

    func verify(code: String) async throws {
        struct R: Decodable { var ok: Bool; var user: Profile? }
        let r: R = try await authed("/v1/auth/verify", method: "POST", body: ["code": code])
        if let u = r.user { setProfile(u) }
        await refreshProfile()
        await syncNow()
    }

    /// Returns seconds until a new code may be requested.
    func resendVerification() async throws -> Int {
        struct R: Decodable { var ok: Bool; var retryAfter: Int?; var alreadyVerified: Bool? }
        let r: R = try await authed("/v1/auth/verify/resend", method: "POST", body: [String: String]())
        if r.alreadyVerified == true { await refreshProfile() }
        return r.retryAfter ?? 60
    }

    // MARK: Forgot password (no sign-in needed)

    func requestPasswordReset(email: String) async throws {
        guard let url = base else { return }
        let _: OK = try await request(url, "/v1/auth/password/forgot", method: "POST", body: ["email": email], token: nil)
    }

    func resetPassword(email: String, code: String, newPassword: String) async throws {
        guard let url = base else { return }
        let _: OK = try await request(url, "/v1/auth/password/reset", method: "POST",
                                      body: ["email": email, "code": code, "password": newPassword], token: nil)
    }

    // MARK: Profile & account management

    /// Loads profile and statistics; keeps the cached profile on network errors.
    func refreshProfile() async {
        guard isSignedIn else { return }
        do {
            let me: Me = try await authed("/v1/me")
            let hadID = profile?.id != nil
            setProfile(me.profile)
            await saveRecord()
            if !hadID { emit(.changed(interactive: false)) }
            stats = me.stats
            statsLoadedAt = Date()
            recoveryCodesLeft = me.recoveryCodesLeft
            if let changed = me.avatarUpdatedAt, changed != UserDefaults.standard.string(forKey: "smartcode.avatar.version") { await loadAvatar(version: changed) }
            if me.avatarUpdatedAt == nil, avatar != nil { setAvatar(nil, version: nil) }
            await syncLanguage()
        } catch { /* offline: keep what we have */ }
    }

    /// E-mails from the server are written in the language of the app.
    func syncLanguage() async {
        let language = AppLanguage.current.rawValue
        guard isSignedIn, let known = profile?.locale, known != language else { return }
        if let p: Profile = try? await authed("/v1/me", method: "PATCH", body: ["locale": language]) { setProfile(p) }
    }

    func updateUsername(_ name: String) async throws {
        let p: Profile = try await authed("/v1/me", method: "PATCH", body: ["username": name])
        setProfile(p)
    }

    func uploadAvatar(_ image: UIImage) async throws {
        // Square crop, 512 px, JPEG – always well below the 1 MB server limit.
        let side = min(image.size.width, image.size.height)
        let crop = CGRect(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2, width: side, height: side)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512))
        let square = renderer.image { _ in image.draw(in: CGRect(x: -crop.minX * 512 / side, y: -crop.minY * 512 / side,
                                                                width: image.size.width * 512 / side, height: image.size.height * 512 / side)) }
        guard let jpeg = square.jpegData(compressionQuality: 0.85) else { throw ServerError(status: 0, message: String(localized: "The image could not be read."), canReset: false) }
        let p: Profile = try await authed("/v1/me/avatar", method: "PUT", data: jpeg, contentType: "image/jpeg")
        setProfile(p)
        setAvatar(square, version: p.avatarUpdatedAt)
    }

    func removeAvatar() async throws {
        let _: OK = try await authed("/v1/me/avatar", method: "DELETE")
        setAvatar(nil, version: nil)
        await refreshProfile()
    }

    func changePassword(current: String, new: String) async throws -> Int {
        struct R: Decodable { var ok: Bool; var revokedSessions: Int? }
        let r: R = try await authed("/v1/me/password", method: "POST", body: ["currentPassword": current, "newPassword": new])
        return r.revokedSessions ?? 0
    }

    func requestEmailChange(to newEmail: String, password: String) async throws {
        let _: OK = try await authed("/v1/me/email", method: "POST", body: ["email": newEmail, "password": password])
    }

    func confirmEmailChange(code: String) async throws {
        let p: Profile = try await authed("/v1/me/email/confirm", method: "POST", body: ["code": code])
        UserDefaults.standard.set(p.email, forKey: Self.emailKey)
        email = p.email
        setProfile(p)
        await saveRecord()
    }

    func sessions() async throws -> [DeviceSession] {
        struct R: Decodable { var sessions: [DeviceSession] }
        let r: R = try await authed("/v1/me/sessions")
        return r.sessions
    }

    func revokeSession(_ id: String) async throws {
        let _: OK = try await authed("/v1/me/sessions/\(id)", method: "DELETE")
    }

    func revokeOtherSessions() async throws -> Int {
        struct R: Decodable { var ok: Bool; var revoked: Int }
        let r: R = try await authed("/v1/me/sessions/revoke-others", method: "POST", body: [String: String]())
        return r.revoked
    }

    /// Downloads all account data as JSON into a temporary file for sharing.
    func exportData() async throws -> URL {
        let data: Data = try await authedData("/v1/me/export")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SmartCode-Export.json")
        try data.write(to: url, options: .atomic)
        return url
    }

    private static var avatarFile: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("smartcode-avatar.jpg")
    }
    private static func cachedAvatar() -> UIImage? { (try? Data(contentsOf: avatarFile)).flatMap(UIImage.init(data:)) }

    private func setAvatar(_ image: UIImage?, version: String?) {
        avatar = image
        if let image, let data = image.jpegData(compressionQuality: 0.9) {
            try? FileManager.default.createDirectory(at: Self.avatarFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: Self.avatarFile, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: Self.avatarFile)
        }
        UserDefaults.standard.set(version, forKey: "smartcode.avatar.version")
    }

    private func loadAvatar(version: String) async {
        guard let data: Data = try? await authedData("/v1/me/avatar"), let image = UIImage(data: data) else { return }
        setAvatar(image, version: version)
    }

    /// Signs out. Uploads what is still waiting first (a short attempt; offline is fine: the data stays in
    /// this account's space on the device and is uploaded at the next sign-in).
    /// `removeLocalData`: afterwards this account's copy is removed from the device – only allowed when the
    /// final upload worked, so nothing that is not on the server is lost by accident.
    func signOut(removeLocalData: Bool = false, uploadFirst: Bool = true) async throws {
        if uploadFirst, syncEnabled, isSignedIn, profile?.emailVerified == true {
            let finished = await withTaskGroup(of: Bool.self) { group -> Bool in
                group.addTask { @MainActor in
                    while self.isSyncing { try? await Task.sleep(nanoseconds: 200_000_000) }
                    await self.syncNow()
                    return self.lastSyncProblem == nil
                }
                group.addTask { try? await Task.sleep(nanoseconds: 15_000_000_000); return false }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            if removeLocalData && !finished {
                throw ServerError(status: 0, message: String(localized: "Not everything could be uploaded, so the data stays on this iPhone. Check the connection and try again, or sign out without removing the data."), canReset: false)
            }
        } else if removeLocalData && syncEnabled && uploadFirst {
            throw ServerError(status: 0, message: String(localized: "Confirm your e-mail address first – until then nothing is stored in your account."), canReset: false)
        }
        if let url = serverURL, let token = try? await tokens.current()?.access {
            let _: OK? = try? await request(url, "/v1/auth/logout", method: "POST", body: [String: String](), token: token)
        }
        await clearLocalSession()
        setPhase(.signedOut)
        await AuditLog.shared.record("account.signout")
        emit(removeLocalData ? .removeLocalData : .changed(interactive: true))
    }

    /// Forgets the session on this device. The account's data stays in its own space (not visible to other accounts).
    private func clearLocalSession() async {
        await tokens.clear()
        try? await store.delete(Self.recordKey)
        for key in [Self.urlKey, Self.emailKey, Self.profileKey, Self.ephemeralKey, "smartcode.avatar.version"] { UserDefaults.standard.removeObject(forKey: key) }
        email = nil
        serverURL = nil
        stats = nil
        pendingImport = nil
        setProfile(nil)
        setAvatar(nil, version: nil)
    }

    /// Deletes the account and all synced data on the server. Needs the password.
    func deleteAccount(password: String) async throws {
        let _: OK = try await authed("/v1/me", method: "DELETE", body: ["password": password])
        await AuditLog.shared.record("account.deleted")
        await clearLocalSession()
        setPhase(.signedOut)
        emit(.accountDeleted)
    }

    // MARK: Tokens

    /// Exchanges the refresh token on the server. Only a clear "no" ends the session; everything else is temporary.
    private func renewOnServer(_ refresh: String) async throws -> SessionTokens.Pair {
        guard let url = serverURL else { throw SessionFailure.rejected }
        setPhase(.refreshing)
        let r: AuthResponse
        do {
            r = try await request(url, "/v1/auth/refresh", method: "POST", body: ["refreshToken": refresh], token: nil)
        } catch let e as ServerError where e.status == 409 {
            throw SessionFailure.busy          // the previous exchange is still settling
        } catch let e as ServerError where e.status == 401 || e.status == 400 {
            throw SessionFailure.rejected
        }
        if isSignedIn { setProfile(r.user) }
        return Self.pair(r)
    }

    private static func pair(_ r: AuthResponse) -> SessionTokens.Pair {
        .init(access: r.token, refresh: r.refreshToken, renewAfter: SessionTokens.renewTime(expires: r.expiresAt.flatMap(AccountDates.parse)))
    }

    private var statsLoadedAt = Date.distantPast

    private func setPhase(_ next: AuthPhase) {
        guard phase != next else { return }
        let old = phase
        phase = next
        if next == .signedIn, old != .signedIn, missedServer { missedServer = false; onRecovered?() }
        if next == .offline { missedServer = true }
    }
    /// The server was unreachable since the last confirmed answer: the account's data is loaded again afterwards.
    private var missedServer = false

    /// The server ended the session: only now the stored tokens are deleted and the sign-in screen appears.
    private func endSession() async {
        guard isSignedIn else { return }
        let message = String(localized: "Your SmartCode session has ended. Please sign in again.")
        await clearLocalSession()
        Self.endedNotice = message
        lastError = message
        setPhase(.revoked)
        emit(.changed(interactive: false))
    }

    /// Confirms the stored session with the server and loads the profile. Never signs out because of the connection.
    func restoreSession() async {
        guard isSignedIn, syncEnabled else { return }
        if phase == .initializing || phase == .offline { setPhase(.checking) }
        await refreshProfile()
    }

    /// Authenticated request. The access token is renewed before it expires, or once when the server refuses it.
    /// Signs out only when the server says the session is gone – never because of the network, a timeout,
    /// a server error or a locked iPhone.
    func authedData(_ path: String, method: String = "GET", data: Data? = nil, contentType: String = "application/json") async throws -> Data {
        guard let url = serverURL else { throw ServerError(status: 401, message: String(localized: "Please sign in."), canReset: false) }
        do {
            var access = try await tokens.access(renewal: renewOnServer)
            do {
                let answer = try await raw(url, path, method: method, data: data, token: access, contentType: contentType)
                setPhase(.signedIn)
                return answer
            } catch let e as ServerError where e.status == 401 {
                access = try await tokens.renew(rejected: access, renewal: renewOnServer)
            }
            let answer = try await raw(url, path, method: method, data: data, token: access, contentType: contentType)
            setPhase(.signedIn)
            return answer
        } catch SessionFailure.rejected {
            await endSession()
            throw ServerError(status: 401, message: String(localized: "Your SmartCode session has ended. Please sign in again."), reason: "expired", canReset: false)
        } catch is SessionFailure {
            setPhase(.offline)
            throw ServerError(status: 0, message: String(localized: "Your session is being restored. Please try again in a moment."), reason: "restoring", canReset: false)
        } catch let e as ServerError {
            // 4xx answers to a valid token come from a signed-in session; 5xx means the server is not available.
            setPhase((400..<500).contains(e.status) ? .signedIn : .offline)
            throw e
        } catch {
            if !(error is CancellationError) { setPhase(.offline) }
            throw error
        }
    }

    private func authed<T: Decodable>(_ path: String, method: String = "GET", body: [String: String]? = nil) async throws -> T {
        let data = try authedBody(body)
        return try JSONDecoder().decode(T.self, from: try await authedData(path, method: method, data: data))
    }

    private func authed<T: Decodable>(_ path: String, method: String, data: Data, contentType: String) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await authedData(path, method: method, data: data, contentType: contentType))
    }

    private func authedBody(_ body: [String: String]?) throws -> Data? { try body.map { try JSONEncoder().encode($0) } }

    // MARK: Sync

    /// Debounced sync, e.g. after a reply finished.
    func scheduleSync() {
        guard isSignedIn, syncEnabled else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    private func startLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.syncNow()
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    func syncNow() async {
        guard syncEnabled, !paused, isSignedIn, !isSyncing, let context = container?.mainContext else { return }
        if profile?.emailVerified == false {
            await refreshProfile()                       // picks up a confirmation made via the e-mail link
            guard profile?.emailVerified == true else { return }
        }
        guard pendingImport == nil else {
            lastSyncProblem = String(localized: "Waiting for your decision about the data from before you signed in.")
            return
        }
        guard backupBeforeFirstSync(container: container) else { return }
        isSyncing = true
        defer { isSyncing = false }
        if spaceDefaults.bool(forKey: Self.fullResyncKey) { resetSyncState(context: context) }
        do {
            try await push(context: context)
            try await pull(context: context)
            do {
                try await pushDocs(context: context)
                try await pullDocs(context: context)
            } catch let e as ServerError where e.status == 404 {
                // Server without document sync (older version): chats still sync.
                try? context.save()
                markSynced()
                lastSyncProblem = String(localized: "Chats are synced. Projects, memory and settings need the server update (run deploy on the server).")
                lastError = lastSyncProblem
                return
            }
            try? context.save()
            markSynced()
            lastSyncProblem = nil
            lastError = nil
            // Storage use and counts in the account settings follow the sync.
            if stats == nil || Date().timeIntervalSince(statsLoadedAt) > 60 { await refreshProfile() }
        } catch let e as ServerError where e.reason == "unverified" {
            await refreshProfile()
        } catch {
            try? context.save()
            // Offline or server briefly unreachable: keep everything, try again on the next round.
            if isSignedIn {
                lastSyncProblem = Self.describe(error)
                lastError = lastSyncProblem
            }
        }
    }

    private func markSynced() {
        let now = Date()
        lastSync = now
        spaceDefaults.set(now, forKey: Self.lastSyncKey)
    }

    /// Readable reason for a failed sync.
    static func describe(_ error: Error) -> String {
        if let e = error as? ServerError {
            switch e.status {
            case 413 where e.reason == "quota": return e.message
            case 413: return String(localized: "A sync package was too large for the server. SmartCode retries with smaller packages.")
            case 429: return String(localized: "Too many requests – the next sync runs in a moment.")
            case 500...599: return String(localized: "The SmartCode server had a problem (\(e.status)). The next sync retries automatically.")
            default: return e.message
            }
        }
        if case AIProviderError.offline = error { return String(localized: "No internet connection – syncs as soon as you are online.") }
        return error.localizedDescription
    }

    /// After the local data was deleted on purpose: the next sync loads everything from the account again
    /// (and never sends the local deletion to the server).
    func forgetLocalSyncState() {
        spaceDefaults.set(0, forKey: Self.cursorKey)
        spaceDefaults.removeObject(forKey: Self.lastSyncKey)
        forgetDocSync()
        lastSync = nil
    }

    /// Uploads everything of this space again (used after data from before accounts was taken over).
    private func resetSyncState(context: ModelContext) {
        (try? context.fetch(FetchDescriptor<ChatThread>()))?.forEach { $0.syncHash = nil }
        (try? context.fetch(FetchDescriptor<StoredMessage>()))?.forEach { $0.syncHash = nil }
        try? context.delete(model: DeletedRecord.self)
        try? context.save()
        spaceDefaults.set(0, forKey: Self.cursorKey)
        forgetDocSync()
        spaceDefaults.removeObject(forKey: Self.fullResyncKey)
    }

    // MARK: Wire format (matches Backend/src/accountRoutes.ts)

    struct WireThread: Codable {
        var id: String; var title: String; var pinned: Bool; var archived: Bool; var selection: String
        var projectId: String? = nil
        var createdAt: String; var updatedAt: String; var deleted: Bool
    }
    struct WireMessage: Codable {
        var id: String; var threadId: String; var role: String; var text: String
        var modelName: String?; var provider: String?
        /// Summary of the work on an answer (`WorkLog.forSync`). Servers before December 23, 2026 ignore it.
        var activity: String? = nil
        var createdAt: String; var updatedAt: String; var deleted: Bool
    }
    struct Changes: Decodable {
        var threads: [WireThread]; var messages: [WireMessage]; var cursor: Int; var hasMore: Bool
        /// What this server can store besides the basics.
        var features: [String]? = nil
    }
    private static let activityFeatureKey = "smartcode.sync.activity"
    /// The server stores work summaries (it says so with every download).
    private var storesActivity: Bool { spaceDefaults.bool(forKey: Self.activityFeatureKey) }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static func date(_ s: String) -> Date? {
        iso.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    static func hash(_ parts: [String]) -> String {
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func hash(_ t: ChatThread) -> String {
        hash([t.title, String(t.isPinned), String(t.isArchived), t.selectionRaw, t.projectID?.uuidString ?? ""])
    }

    static func hash(_ m: StoredMessage) -> String {
        hash([m.roleRaw, m.text, m.modelName ?? "", m.providerRaw ?? ""])
    }

    /// Server limits (Backend/src/accountRoutes.ts): title ≤ 500, selection ≤ 300, text ≤ 400 000 characters,
    /// ≤ 500 threads / 2 000 messages per request. Packages stay well below the 12 MB body limit.
    static let maxTitle = 500, maxSelection = 300, maxText = 400_000
    static let maxBatchBytes = 3_000_000

    private func wire(_ t: ChatThread, now: String, includeProject: Bool = true) -> WireThread {
        WireThread(id: t.id.uuidString.lowercased(), title: String(Self.clean(t.title).prefix(Self.maxTitle)), pinned: t.isPinned,
                   archived: t.isArchived, selection: String(t.selectionRaw.prefix(Self.maxSelection)),
                   projectId: includeProject ? t.projectID?.uuidString.lowercased() : nil,
                   createdAt: Self.iso.string(from: t.createdAt), updatedAt: now, deleted: false)
    }

    /// Text the server's database can store (no NUL characters), within the length limit.
    static func clean(_ s: String) -> String {
        let noNul = s.contains("\u{0}") ? s.replacingOccurrences(of: "\u{0}", with: "") : s
        guard noNul.utf16.count > maxText else { return noNul }
        let note = "\n\n[…]"
        return String(noNul.utf16.prefix(maxText - note.utf16.count)).map { $0 + note } ?? String(noNul.prefix(maxText / 2)) + note
    }

    static func needsPush(_ m: StoredMessage, hash: String, storesActivity: Bool) -> Bool {
        m.syncHash != hash || (storesActivity && m.activityRaw != nil && m.activitySynced != true)
    }

    static func wire(_ m: StoredMessage, threadID: UUID, now: String) -> WireMessage {
        WireMessage(id: m.id.uuidString.lowercased(), threadId: threadID.uuidString.lowercased(), role: m.roleRaw,
                    text: clean(m.text), modelName: m.modelName.map { String($0.prefix(200)) },
                    provider: m.providerRaw.map { String($0.prefix(50)) },
                    activity: m.workLog?.forSync(),
                    createdAt: iso.string(from: m.createdAt), updatedAt: now, deleted: false)
    }

    private func push(context: ModelContext) async throws {
        let now = Self.iso.string(from: Date())
        let threads = (try? context.fetch(FetchDescriptor<ChatThread>())) ?? []
        var wireThreads: [WireThread] = []
        var wireMessages: [WireMessage] = []
        var syncedThreads: [ObjectIdentifier: (ChatThread, String)] = [:]
        var syncedMessages: [(StoredMessage, String)] = []

        for t in threads where !t.messages.isEmpty {
            let h = Self.hash(t)
            if t.syncHash != h {
                wireThreads.append(wire(t, now: now))
                syncedThreads[ObjectIdentifier(t)] = (t, h)
            }
            for m in t.messages where m.isComplete && m.role != .system && m.role != .tool {
                let mh = Self.hash(m)
                // Summaries from before the server could store them follow once.
                guard Self.needsPush(m, hash: mh, storesActivity: storesActivity) else { continue }
                // A thread must exist on the server before its messages.
                if t.syncHash == nil && syncedThreads[ObjectIdentifier(t)] == nil {
                    wireThreads.append(wire(t, now: now))
                    syncedThreads[ObjectIdentifier(t)] = (t, h)
                }
                wireMessages.append(Self.wire(m, threadID: t.id, now: now))
                syncedMessages.append((m, mh))
            }
        }

        let tombstones = (try? context.fetch(FetchDescriptor<DeletedRecord>())) ?? []
        for d in tombstones {
            let id = d.id.uuidString.lowercased()
            if d.kind == "thread" {
                wireThreads.append(WireThread(id: id, title: "", pinned: false, archived: false, selection: "auto",
                                              createdAt: now, updatedAt: now, deleted: true))
            } else if let threadID = d.threadID {
                wireMessages.append(WireMessage(id: id, threadId: threadID.uuidString.lowercased(), role: "user", text: "",
                                                modelName: nil, provider: nil, createdAt: now, updatedAt: now, deleted: true))
            }
        }
        guard !wireThreads.isEmpty || !wireMessages.isEmpty else { return }

        struct PushBody: Encodable { var threads: [WireThread]; var messages: [WireMessage] }
        struct PushResult: Decodable { var ok: Bool }
        func send(_ threads: [WireThread], _ messages: [WireMessage]) async throws {
            let body = try JSONEncoder().encode(PushBody(threads: threads, messages: messages))
            _ = try JSONDecoder().decode(PushResult.self, from: try await authedData("/v1/sync/push", method: "POST", data: body))
        }
        // Threads first (small), then messages in packages limited by count and size.
        for start in stride(from: 0, to: wireThreads.count, by: 500) {
            try await send(Array(wireThreads[start..<min(start + 500, wireThreads.count)]), [])
        }
        var batch: [WireMessage] = []
        var bytes = 0
        for m in wireMessages {
            let size = m.text.utf8.count + (m.activity?.utf8.count ?? 0) + 400
            if !batch.isEmpty && (bytes + size > Self.maxBatchBytes || batch.count >= 1_000) {
                try await send([], batch)
                batch.removeAll()
                bytes = 0
            }
            batch.append(m)
            bytes += size
        }
        if !batch.isEmpty { try await send([], batch) }

        for (t, h) in syncedThreads.values { t.syncHash = h }
        for (m, h) in syncedMessages {
            m.syncHash = h
            if storesActivity, m.activityRaw != nil { m.activitySynced = true }
        }
        tombstones.forEach { context.delete($0) }
    }

    private func pull(context: ModelContext) async throws {
        var cursor = spaceDefaults.integer(forKey: Self.cursorKey)
        var more = true
        while more {
            let changes = try JSONDecoder().decode(Changes.self, from: try await authedData("/v1/sync/changes?since=\(cursor)"))
            spaceDefaults.set(changes.features?.contains("activity") ?? false, forKey: Self.activityFeatureKey)
            Self.apply(changes, context: context)
            cursor = changes.cursor
            more = changes.hasMore
            spaceDefaults.set(cursor, forKey: Self.cursorKey)
        }
    }

    static func apply(_ changes: Changes, context: ModelContext) {
        func thread(_ id: UUID) -> ChatThread? {
            try? context.fetch(FetchDescriptor<ChatThread>(predicate: #Predicate { $0.id == id })).first
        }
        func message(_ id: UUID) -> StoredMessage? {
            try? context.fetch(FetchDescriptor<StoredMessage>(predicate: #Predicate { $0.id == id })).first
        }

        for w in changes.threads {
            guard let id = UUID(uuidString: w.id) else { continue }
            let local = thread(id)
            if w.deleted {
                if let local { context.delete(local) }
                continue
            }
            let t = local ?? {
                let created = ChatThread(title: w.title, selection: w.selection)
                created.id = id
                created.createdAt = Self.date(w.createdAt) ?? Date()
                context.insert(created)
                return created
            }()
            // Local unsynced edits win until they are pushed.
            if local != nil && t.syncHash != nil && t.syncHash != Self.hash(t) { continue }
            t.title = w.title
            t.isPinned = w.pinned
            t.isArchived = w.archived
            t.projectID = w.projectId.flatMap(UUID.init(uuidString:))
            if let updated = Self.date(w.updatedAt), updated > t.updatedAt { t.updatedAt = updated }
            t.syncHash = Self.hash(t)
        }

        for w in changes.messages {
            guard let id = UUID(uuidString: w.id), let threadID = UUID(uuidString: w.threadId) else { continue }
            let local = message(id)
            if w.deleted {
                if let local { context.delete(local) }
                continue
            }
            guard let parent = local?.thread ?? thread(threadID) else { continue }
            let m = local ?? {
                let created = StoredMessage(role: MessageRole(rawValue: w.role) ?? .user, text: w.text,
                                            modelName: w.modelName, provider: w.provider.flatMap(ProviderID.init(rawValue:)))
                created.id = id
                created.createdAt = Self.date(w.createdAt) ?? Date()
                created.isComplete = true
                created.thread = parent
                context.insert(created)
                return created
            }()
            if local != nil && m.syncHash != nil && m.syncHash != Self.hash(m) { continue }
            // This device's own summary has more details; only another text means another answer.
            if let a = w.activity, m.activityRaw == nil || m.text != w.text, WorkLog.decode(Data(a.utf8)) != nil {
                m.activityRaw = Data(a.utf8)
                m.activitySynced = true
            }
            m.text = w.text
            m.modelName = w.modelName
            m.providerRaw = w.provider
            m.syncHash = Self.hash(m)
            if m.createdAt > parent.updatedAt { parent.updatedAt = m.createdAt }
        }
    }

    // MARK: HTTP

    static var appBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }
    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// GET with the session when signed in, otherwise anonymous (public endpoints such as the beta status).
    func optionallyAuthedData(_ path: String) async throws -> Data {
        if isSignedIn { return try await authedData(path) }
        guard let base else { throw ServerError(status: 0, message: String(localized: "No SmartCode server is configured."), canReset: false) }
        return try await raw(base, path, method: "GET", data: nil, token: nil)
    }

    private func request<T: Decodable>(_ base: URL, _ path: String, method: String = "GET",
                                       body: [String: String]? = nil, token: String?) async throws -> T {
        try await request(base, path, method: method, data: try body.map { try JSONEncoder().encode($0) }, token: token)
    }

    private func request<T: Decodable, B: Encodable>(_ base: URL, _ path: String, method: String,
                                                     encodable: B, token: String?) async throws -> T {
        let encoder = JSONEncoder()
        return try await request(base, path, method: method, data: try encoder.encode(encodable), token: token)
    }

    private func request<T: Decodable>(_ base: URL, _ path: String, method: String, data: Data?, token: String?) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await raw(base, path, method: method, data: data, token: token))
    }

    private func raw(_ base: URL, _ path: String, method: String, data: Data?, token: String?, contentType: String = "application/json") async throws -> Data {
        guard let url = URL(string: base.absoluteString + path) else { throw AIProviderError.invalidResponse("url") }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 30
        if data != nil { r.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        // App build and iOS version: lets the server show which version testers use and ask for updates.
        r.setValue(AppLanguage.current.rawValue, forHTTPHeaderField: "Accept-Language")
        r.setValue(Self.appBuild, forHTTPHeaderField: "X-SmartCode-Build")
        r.setValue("iOS \(UIDevice.current.systemVersion)", forHTTPHeaderField: "X-SmartCode-OS")
        r.httpBody = data
        let (responseData, response): (Data, URLResponse)
        do {
            (responseData, response) = try await session.data(for: r)
        } catch let e as URLError {
            throw e.code == .notConnectedToInternet ? AIProviderError.offline : AIProviderError.network(e.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let json = (try? JSONSerialization.jsonObject(with: responseData)) as? [String: Any]
            throw ServerError(status: status,
                              message: json?["error"] as? String ?? HTTPURLResponse.localizedString(forStatusCode: status),
                              field: json?["field"] as? String, reason: json?["reason"] as? String,
                              retryAfter: json?["retryAfter"] as? Int, canReset: json?["canReset"] as? Bool ?? false)
        }
        return responseData
    }
}

/// ISO-8601 parsing for server timestamps (usable outside the main actor).
enum AccountDates {
    static func parse(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }
}
