import Foundation

/// Configuration for "Sign in with ChatGPT" (SIWC) with ChatGPT plan usage.
///
/// Source: https://developers.openai.com/siwc/token-sharing-open-source/sign-in
/// (checked 2026-12-16). Endpoints and parameters are configurable because the
/// programme is a limited trial and may change.
public struct ChatGPTAuthConfiguration: Sendable, Equatable, Codable {
    public var authorizeURL: URL
    public var tokenURL: URL
    /// OIDC discovery document; used to obtain `issuer` and `jwks_uri` for ID-token checks.
    public var discoveryURL: URL
    public var scope: String
    public var resource: String
    /// Open-source flow: loopback URI (`http://127.0.0.1:<port>/auth/callback`).
    /// Approved partner flow: an HTTPS Universal Link.
    public var redirectURI: URL
    public var agentNameHint: String
    /// Initial client id for first-time dynamic registration.
    public var registrationClientID: String

    public static let openSourceDefault = ChatGPTAuthConfiguration(
        authorizeURL: URL(string: "https://auth.openai.com/api/accounts/authorize")!,
        tokenURL: URL(string: "https://auth.openai.com/api/accounts/oauth/token")!,
        discoveryURL: URL(string: "https://auth.openai.com/.well-known/openid-configuration")!,
        scope: "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
        resource: "https://api.openai.com/v1",
        redirectURI: URL(string: "http://127.0.0.1:1455/auth/callback")!,
        agentNameHint: "SmartCode",
        registrationClientID: "dynamic_agent_client"
    )
}

/// Tokens returned by the token endpoint. Stored only in the Keychain.
public struct ChatGPTTokenSet: Codable, Sendable, Equatable {
    public var clientID: String
    public var accessToken: String
    public var refreshToken: String?
    public var idToken: String?
    public var expiresAt: Date
    public var grantedScopes: [String]
    public var accountSubject: String
    public var accountEmail: String?
    public var accountName: String?

    public var canUsePlan: Bool { grantedScopes.contains("chatgpt.tokens.use.direct") }

    public func isExpired(leeway: TimeInterval = 60, now: Date = Date()) -> Bool {
        now.addingTimeInterval(leeway) >= expiresAt
    }
}

/// Errors of the SIWC flow that callers must handle specifically.
public enum ChatGPTAuthError: Error, LocalizedError, Equatable {
    /// The authorization code was rejected. Per OpenAI: discard the code and start a fresh
    /// authorization, keeping the issued client ID.
    case invalidGrant(issuedClientID: String, detail: String?)

    public var errorDescription: String? {
        switch self {
        case .invalidGrant(_, let detail):
            return String(localized: "Sign-in could not be completed (invalid_grant). Please try again.") + (detail.map { " (\($0))" } ?? "")
        }
    }
}

/// A pending authorization: everything needed to validate the callback.
public struct PendingAuthorization: Sendable {
    public let url: URL
    public let pkce: PKCEBundle
    public let clientID: String
    public let hostID: String
}

/// Pure logic of the SIWC flow (URL building, code exchange, refresh, ID token checks).
/// UI presentation (ASWebAuthenticationSession) lives in the app target.
public struct ChatGPTAuthClient: Sendable {
    public let configuration: ChatGPTAuthConfiguration
    private let transport: HTTPTransport
    private let verifier: IDTokenVerifier

    public init(configuration: ChatGPTAuthConfiguration = .openSourceDefault,
                transport: HTTPTransport = URLSessionTransport(),
                verifier: IDTokenVerifier? = nil) {
        self.configuration = configuration
        self.transport = transport
        self.verifier = verifier ?? JWKSIDTokenVerifier(discoveryURL: configuration.discoveryURL, transport: transport)
    }

    /// - Parameters:
    ///   - savedClientID: the issued `oaiapp_…` id from an earlier registration, if any.
    ///   - hostID: stable, opaque per-device id (`urn:uuid:<uuidv4>`), never an email/user id.
    public func beginAuthorization(savedClientID: String?, hostID: String, loginHint: String? = nil) throws -> PendingAuthorization {
        let pkce = try PKCEBundle.generate()
        let clientID = savedClientID ?? configuration.registrationClientID
        var c = URLComponents(url: configuration.authorizeURL, resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: configuration.redirectURI.absoluteString),
            .init(name: "scope", value: configuration.scope),
            .init(name: "resource", value: configuration.resource),
            .init(name: "state", value: pkce.state),
            .init(name: "nonce", value: pkce.nonce),
            .init(name: "code_challenge", value: pkce.challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "ext_agent_host_id", value: hostID),
        ]
        if savedClientID == nil {
            items.append(.init(name: "agent_name_hint", value: configuration.agentNameHint))
        }
        if let loginHint { items.append(.init(name: "login_hint", value: loginHint)) }
        c.queryItems = items
        guard let url = c.url else { throw AIProviderError.invalidResponse("Could not build authorize URL") }
        return PendingAuthorization(url: url, pkce: pkce, clientID: clientID, hostID: hostID)
    }

    /// Validates the callback URL and exchanges the code for tokens.
    public func completeAuthorization(callback: URL, pending: PendingAuthorization) async throws -> ChatGPTTokenSet {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ n: String) -> String? { items.first { $0.name == n }?.value }

        if let error = q("error") {
            throw AIProviderError.providerApprovalMissing(q("error_description") ?? error)
        }
        guard let state = q("state"), state == pending.pkce.state else {
            throw AIProviderError.invalidResponse("OAuth state mismatch")
        }
        guard let code = q("code") else {
            throw AIProviderError.invalidResponse("Missing authorization code")
        }
        // On first registration OpenAI returns the issued client id in the callback.
        let issuedClientID = q("client_id").flatMap { $0 == configuration.registrationClientID ? nil : $0 } ?? pending.clientID
        guard issuedClientID != configuration.registrationClientID else {
            throw AIProviderError.invalidResponse("No issued client id returned")
        }

        let body = [
            "grant_type": "authorization_code",
            "client_id": issuedClientID,
            "code": code,
            "code_verifier": pending.pkce.verifier,
            "redirect_uri": configuration.redirectURI.absoluteString,
            "resource": configuration.resource,
        ]
        let json = try await postForm(body)
        return try await makeTokenSet(from: json, clientID: issuedClientID, expectedNonce: pending.pkce.nonce, previous: nil)
    }

    /// Refreshes tokens. The SIWC docs require replacing access token, expiry, scopes and the
    /// rotating refresh token together. The request uses the standard OAuth 2.0
    /// `refresh_token` grant (RFC 6749 §6); the SIWC page does not spell out the format.
    public func refresh(_ tokens: ChatGPTTokenSet) async throws -> ChatGPTTokenSet {
        guard let refreshToken = tokens.refreshToken else { throw AIProviderError.sessionExpired(.openAI) }
        let json: [String: Any]
        do {
            json = try await postForm([
                "grant_type": "refresh_token",
                "client_id": tokens.clientID,
                "refresh_token": refreshToken,
                "resource": configuration.resource,
            ])
        } catch AIProviderError.http(let status, _) where status == 400 || status == 401 {
            throw AIProviderError.sessionExpired(.openAI)
        } catch is ChatGPTAuthError {
            throw AIProviderError.sessionExpired(.openAI)
        }
        return try await makeTokenSet(from: json, clientID: tokens.clientID, expectedNonce: nil, previous: tokens)
    }

    // MARK: Private

    private func postForm(_ fields: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: configuration.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Self.formEncode(fields).data(using: .utf8)
        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            let body = JSON.object(data)
            let code = body?["error"] as? String
            let description = body?["error_description"] as? String
            if code == "invalid_grant", let clientID = fields["client_id"] {
                throw ChatGPTAuthError.invalidGrant(issuedClientID: clientID, detail: description)
            }
            let msg = [code, description].compactMap { $0 }.joined(separator: ": ")
            throw AIProviderError.http(status: response.statusCode, message: msg.isEmpty ? "Token request failed" : msg)
        }
        guard let json = JSON.object(data) else { throw AIProviderError.invalidResponse("Token response is not JSON") }
        return json
    }

    private func makeTokenSet(from json: [String: Any], clientID: String, expectedNonce: String?, previous: ChatGPTTokenSet?) async throws -> ChatGPTTokenSet {
        guard let access = json["access_token"] as? String else {
            throw AIProviderError.invalidResponse("Missing access_token")
        }
        let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        let scopes = (json["scope"] as? String)?.split(separator: " ").map(String.init) ?? previous?.grantedScopes ?? []
        let idToken = json["id_token"] as? String ?? previous?.idToken

        var subject = previous?.accountSubject
        var email = previous?.accountEmail
        var name = previous?.accountName
        if let idToken, json["id_token"] != nil {
            let claims = try await verifier.verify(idToken, audience: clientID, nonce: expectedNonce)
            subject = claims.subject
            email = claims.email ?? email
            name = claims.name ?? name
        }
        guard let subject else { throw AIProviderError.invalidResponse("Missing ID token") }

        return ChatGPTTokenSet(clientID: clientID,
                               accessToken: access,
                               refreshToken: json["refresh_token"] as? String ?? previous?.refreshToken,
                               idToken: idToken,
                               expiresAt: Date().addingTimeInterval(expiresIn),
                               grantedScopes: scopes,
                               accountSubject: subject,
                               accountEmail: email,
                               accountName: name)
    }

    static func formEncode(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }
}

/// Persists tokens in the credential store and refreshes them on demand.
/// Concurrent callers share a single refresh.
public actor ChatGPTTokenManager {
    public static let storageKeyPrefix = "openai.siwc.tokens."
    public nonisolated let storageKey: String
    private let store: CredentialStore
    private let client: ChatGPTAuthClient
    private var refreshTask: Task<ChatGPTTokenSet, Error>?

    /// - Parameter accountSubject: one token set per ChatGPT account (enables account switching).
    public init(store: CredentialStore, client: ChatGPTAuthClient, accountSubject: String) {
        self.store = store
        self.client = client
        self.storageKey = Self.storageKeyPrefix + accountSubject
    }

    public func current() async throws -> ChatGPTTokenSet? {
        guard let data = try await store.read(storageKey) else { return nil }
        return try JSONDecoder().decode(ChatGPTTokenSet.self, from: data)
    }

    public func save(_ tokens: ChatGPTTokenSet) async throws {
        try await store.write(try JSONEncoder().encode(tokens), for: storageKey)
    }

    public func clear() async throws {
        try await store.delete(storageKey)
    }

    /// Returns a valid access token, refreshing if needed.
    public func validAccessToken() async throws -> String {
        guard let tokens = try await current() else { throw AIProviderError.notConnected(.openAI) }
        if !tokens.isExpired() { return tokens.accessToken }
        return try await forceRefresh(tokens).accessToken
    }

    @discardableResult
    public func forceRefresh(_ tokens: ChatGPTTokenSet? = nil) async throws -> ChatGPTTokenSet {
        if let refreshTask { return try await refreshTask.value }
        let stored = try await current()
        guard let base = tokens ?? stored else { throw AIProviderError.notConnected(.openAI) }
        let task = Task { try await client.refresh(base) }
        refreshTask = task
        defer { refreshTask = nil }
        let fresh = try await task.value
        try await save(fresh)
        return fresh
    }
}
