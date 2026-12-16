import Foundation

/// Discovered authorization server (RFC 8414 / OpenID Connect discovery).
public struct MCPOAuthServer: Codable, Sendable, Equatable {
    public var issuer: String
    public var authorizationEndpoint: URL
    public var tokenEndpoint: URL
    public var registrationEndpoint: URL?
    public var issParameterSupported: Bool
    public var scopesSupported: [String]?
}

/// A registered OAuth client for one connector. Contains no secrets except an optional
/// client secret some servers issue on registration; store it in the Keychain.
public struct MCPOAuthClient: Codable, Sendable, Equatable {
    public var server: MCPOAuthServer
    public var clientID: String
    public var clientSecret: String?
    public var resource: String
    public var scope: String?
    public var redirectURI: String
}

public struct MCPTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?

    public var needsRefresh: Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSinceNow < 60
    }
}

public struct MCPPendingAuthorization: Sendable {
    public let url: URL
    public let state: String
    public let verifier: String
    public let client: MCPOAuthClient
}

/// MCP authorization (OAuth 2.1 + PKCE, RFC 9728 resource metadata, RFC 8707 resource
/// indicators, RFC 7591 dynamic client registration, RFC 9207 issuer check).
/// UI-free: the app presents `MCPPendingAuthorization.url` in ASWebAuthenticationSession.
public enum MCPOAuth {
    public static let defaultRedirectURI = "smartcode://oauth/mcp"

    public enum OAuthError: Error, LocalizedError, Sendable {
        case discoveryFailed
        case registrationUnsupported
        case registrationFailed(String)
        case pkceUnsupported
        case callback(String)
        case stateMismatch
        case issuerMismatch
        case tokenFailed(String)

        public var errorDescription: String? {
            switch self {
            case .discoveryFailed: return String(localized: "The service does not publish an OAuth sign-in for apps.")
            case .registrationUnsupported: return String(localized: "This service only allows pre-approved apps to sign in. Use an access token if the service offers one.")
            case .registrationFailed(let m): return String(localized: "App registration was rejected: \(m)")
            case .pkceUnsupported: return String(localized: "The service does not support secure sign-in (PKCE).")
            case .callback(let m): return String(localized: "Sign-in failed: \(m)")
            case .stateMismatch, .issuerMismatch: return String(localized: "Sign-in response could not be verified and was discarded.")
            case .tokenFailed(let m): return String(localized: "Token request failed: \(m)")
            }
        }
    }

    // MARK: Discovery + registration

    public static func prepare(endpoint: URL, challenge: MCPAuthChallenge?, redirectURI: String = defaultRedirectURI,
                               transport: HTTPTransport = URLSessionTransport()) async throws -> MCPOAuthClient {
        // 1. Protected resource metadata (RFC 9728)
        var prm: [String: Any]?
        var candidates: [URL] = []
        if let url = challenge?.resourceMetadata { candidates.append(url) }
        candidates += wellKnown("oauth-protected-resource", for: endpoint)
        for url in candidates {
            if let json = try? await getJSON(url, transport: transport), json["authorization_servers"] != nil || json["resource"] != nil {
                prm = json; break
            }
        }
        let origin = Self.origin(of: endpoint)
        let issuerString = (prm?["authorization_servers"] as? [String])?.first ?? origin.absoluteString
        guard let issuerURL = URL(string: issuerString) else { throw OAuthError.discoveryFailed }

        // 2. Authorization server metadata
        var asMeta: [String: Any]?
        for url in authorizationServerMetadataURLs(issuer: issuerURL) {
            if let json = try? await getJSON(url, transport: transport), json["authorization_endpoint"] != nil, json["token_endpoint"] != nil {
                asMeta = json; break
            }
        }
        guard let meta = asMeta,
              let authorize = (meta["authorization_endpoint"] as? String).flatMap(URL.init(string:)),
              let token = (meta["token_endpoint"] as? String).flatMap(URL.init(string:)) else {
            throw OAuthError.discoveryFailed
        }
        if let methods = meta["code_challenge_methods_supported"] as? [String], !methods.contains("S256") {
            throw OAuthError.pkceUnsupported
        }
        let server = MCPOAuthServer(issuer: meta["issuer"] as? String ?? issuerString,
                                    authorizationEndpoint: authorize, tokenEndpoint: token,
                                    registrationEndpoint: (meta["registration_endpoint"] as? String).flatMap(URL.init(string:)),
                                    issParameterSupported: meta["authorization_response_iss_parameter_supported"] as? Bool ?? false,
                                    scopesSupported: meta["scopes_supported"] as? [String])

        // 3. Dynamic client registration (RFC 7591)
        guard let registration = server.registrationEndpoint else { throw OAuthError.registrationUnsupported }
        var request = URLRequest(url: registration)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSON.data([
            "client_name": "SmartCode",
            "redirect_uris": [redirectURI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
        ])
        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode), let reg = JSON.object(data), let clientID = reg["client_id"] as? String else {
            let body = String(data: data, encoding: .utf8) ?? ""
            let message = (JSON.object(body)?["error_description"] as? String) ?? (JSON.object(body)?["error"] as? String) ?? "HTTP \(response.statusCode)"
            throw OAuthError.registrationFailed(message)
        }

        // Scope selection: challenge scope first, else resource scopes_supported.
        var scopes = challenge?.scope?.split(separator: " ").map(String.init)
            ?? (prm?["scopes_supported"] as? [String]) ?? []
        if server.scopesSupported?.contains("offline_access") == true, !scopes.contains("offline_access") {
            scopes.append("offline_access")
        }
        return MCPOAuthClient(server: server, clientID: clientID, clientSecret: reg["client_secret"] as? String,
                              resource: prm?["resource"] as? String ?? canonicalResource(endpoint),
                              scope: scopes.isEmpty ? nil : scopes.joined(separator: " "),
                              redirectURI: redirectURI)
    }

    // MARK: Authorization code flow

    public static func begin(_ client: MCPOAuthClient) throws -> MCPPendingAuthorization {
        let pkce = try PKCEBundle.generate()
        var components = URLComponents(url: client.server.authorizationEndpoint, resolvingAgainstBaseURL: false)
        var items = components?.queryItems ?? []
        items += [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: client.clientID),
            URLQueryItem(name: "redirect_uri", value: client.redirectURI),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: pkce.state),
            URLQueryItem(name: "resource", value: client.resource),
        ]
        if let scope = client.scope { items.append(URLQueryItem(name: "scope", value: scope)) }
        components?.queryItems = items
        guard let url = components?.url else { throw OAuthError.discoveryFailed }
        return MCPPendingAuthorization(url: url, state: pkce.state, verifier: pkce.verifier, client: client)
    }

    public static func complete(callback: URL, pending: MCPPendingAuthorization,
                                transport: HTTPTransport = URLSessionTransport()) async throws -> MCPTokens {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        // RFC 9207: check `iss` before acting on anything else (also on errors).
        if let iss = value("iss") {
            guard iss == pending.client.server.issuer else { throw OAuthError.issuerMismatch }
        } else if pending.client.server.issParameterSupported {
            throw OAuthError.issuerMismatch
        }
        guard value("state") == pending.state else { throw OAuthError.stateMismatch }
        if let error = value("error") { throw OAuthError.callback(value("error_description") ?? error) }
        guard let code = value("code") else { throw OAuthError.callback("no code") }

        var form = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": pending.client.redirectURI,
            "client_id": pending.client.clientID,
            "code_verifier": pending.verifier,
            "resource": pending.client.resource,
        ]
        if let secret = pending.client.clientSecret { form["client_secret"] = secret }
        return try await tokenRequest(form, client: pending.client, previous: nil, transport: transport)
    }

    public static func refresh(_ tokens: MCPTokens, client: MCPOAuthClient,
                               transport: HTTPTransport = URLSessionTransport()) async throws -> MCPTokens {
        guard let refresh = tokens.refreshToken else { throw OAuthError.tokenFailed("no refresh token") }
        var form = [
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": client.clientID,
            "resource": client.resource,
        ]
        if let secret = client.clientSecret { form["client_secret"] = secret }
        return try await tokenRequest(form, client: client, previous: tokens, transport: transport)
    }

    static func tokenRequest(_ form: [String: String], client: MCPOAuthClient, previous: MCPTokens?,
                             transport: HTTPTransport) async throws -> MCPTokens {
        var request = URLRequest(url: client.server.tokenEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(formEncode(form).utf8)
        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode), let json = JSON.object(data),
              let access = json["access_token"] as? String else {
            let body = JSON.object(data)
            throw OAuthError.tokenFailed((body?["error_description"] as? String) ?? (body?["error"] as? String) ?? "HTTP \(response.statusCode)")
        }
        let expires = (json["expires_in"] as? Double) ?? (json["expires_in"] as? Int).map(Double.init)
        return MCPTokens(accessToken: access,
                         refreshToken: json["refresh_token"] as? String ?? previous?.refreshToken,
                         expiresAt: expires.map { Date().addingTimeInterval($0) })
    }

    // MARK: URL helpers

    static func origin(of url: URL) -> URL {
        var c = URLComponents()
        c.scheme = url.scheme
        c.host = url.host
        c.port = url.port
        return c.url ?? url
    }

    /// RFC 9728 well-known locations: path-specific first, then root.
    static func wellKnown(_ name: String, for endpoint: URL) -> [URL] {
        let origin = origin(of: endpoint).absoluteString
        let path = endpoint.path.hasSuffix("/") ? String(endpoint.path.dropLast()) : endpoint.path
        var urls: [URL] = []
        if !path.isEmpty, let u = URL(string: "\(origin)/.well-known/\(name)\(path)") { urls.append(u) }
        if let u = URL(string: "\(origin)/.well-known/\(name)") { urls.append(u) }
        return urls
    }

    /// RFC 8414 + OpenID Connect discovery order from the MCP spec.
    static func authorizationServerMetadataURLs(issuer: URL) -> [URL] {
        let origin = origin(of: issuer).absoluteString
        let path = issuer.path.hasSuffix("/") ? String(issuer.path.dropLast()) : issuer.path
        let strings: [String]
        if path.isEmpty {
            strings = ["\(origin)/.well-known/oauth-authorization-server", "\(origin)/.well-known/openid-configuration"]
        } else {
            strings = ["\(origin)/.well-known/oauth-authorization-server\(path)",
                       "\(origin)/.well-known/openid-configuration\(path)",
                       "\(origin)\(path)/.well-known/openid-configuration"]
        }
        return strings.compactMap(URL.init(string:))
    }

    static func canonicalResource(_ endpoint: URL) -> String {
        guard var c = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return endpoint.absoluteString }
        c.fragment = nil
        c.query = nil
        let scheme = c.scheme?.lowercased()
        let host = c.host?.lowercased()
        c.scheme = scheme
        c.host = host
        return c.string ?? endpoint.absoluteString
    }

    static func formEncode(_ form: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return form.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&")
    }

    static func getJSON(_ url: URL, transport: HTTPTransport) async throws -> [String: Any]? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(MCPClient.modernVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else { return nil }
        return JSON.object(data)
    }
}
