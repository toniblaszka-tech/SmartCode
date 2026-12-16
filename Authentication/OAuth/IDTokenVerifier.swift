import Foundation
import Security

public struct IDTokenClaims: Sendable, Equatable {
    public var subject: String
    public var email: String?
    public var name: String?
}

public protocol IDTokenVerifier: Sendable {
    func verify(_ jwt: String, audience: String, nonce: String?) async throws -> IDTokenClaims
}

/// Verifies an RS256 OpenID Connect ID token: signature against the provider JWKS,
/// issuer (from discovery), audience, expiry and nonce.
public struct JWKSIDTokenVerifier: IDTokenVerifier {
    let discoveryURL: URL
    let transport: HTTPTransport
    let clockSkew: TimeInterval = 120

    public init(discoveryURL: URL, transport: HTTPTransport) {
        self.discoveryURL = discoveryURL
        self.transport = transport
    }

    public func verify(_ jwt: String, audience: String, nonce: String?) async throws -> IDTokenClaims {
        let segments = jwt.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard segments.count == 3,
              let headerData = Data(base64URLEncoded: segments[0]),
              let payloadData = Data(base64URLEncoded: segments[1]),
              let signature = Data(base64URLEncoded: segments[2]),
              let header = JSON.object(headerData),
              let payload = JSON.object(payloadData) else {
            throw AIProviderError.invalidResponse("Malformed ID token")
        }
        guard header["alg"] as? String == "RS256" else {
            throw AIProviderError.invalidResponse("Unsupported ID token algorithm")
        }

        let discovery = try await fetchJSON(discoveryURL)
        guard let issuer = discovery["issuer"] as? String,
              let jwksString = discovery["jwks_uri"] as? String,
              let jwksURL = URL(string: jwksString) else {
            throw AIProviderError.invalidResponse("Invalid OIDC discovery document")
        }
        let jwks = try await fetchJSON(jwksURL)
        let keys = jwks["keys"] as? [[String: Any]] ?? []
        let kid = header["kid"] as? String
        guard let jwk = keys.first(where: { kid == nil || ($0["kid"] as? String) == kid }),
              let n = (jwk["n"] as? String).flatMap({ Data(base64URLEncoded: $0) }),
              let e = (jwk["e"] as? String).flatMap({ Data(base64URLEncoded: $0) }) else {
            throw AIProviderError.invalidResponse("Signing key not found")
        }

        let key = try Self.rsaPublicKey(modulus: n, exponent: e)
        let signedData = Data("\(segments[0]).\(segments[1])".utf8)
        var cfError: Unmanaged<CFError>?
        guard SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, signedData as CFData, signature as CFData, &cfError) else {
            throw AIProviderError.invalidResponse("ID token signature invalid")
        }

        try Self.validateClaims(payload, issuer: issuer, audience: audience, nonce: nonce, skew: clockSkew)
        guard let sub = payload["sub"] as? String else { throw AIProviderError.invalidResponse("ID token without sub") }
        return IDTokenClaims(subject: sub, email: payload["email"] as? String, name: payload["name"] as? String)
    }

    static func validateClaims(_ payload: [String: Any], issuer: String, audience: String, nonce: String?, skew: TimeInterval, now: Date = Date()) throws {
        guard payload["iss"] as? String == issuer else { throw AIProviderError.invalidResponse("ID token issuer mismatch") }
        let audOK: Bool
        if let aud = payload["aud"] as? String { audOK = aud == audience }
        else if let auds = payload["aud"] as? [String] { audOK = auds.contains(audience) }
        else { audOK = false }
        guard audOK else { throw AIProviderError.invalidResponse("ID token audience mismatch") }
        guard let exp = (payload["exp"] as? NSNumber)?.doubleValue,
              Date(timeIntervalSince1970: exp + skew) > now else {
            throw AIProviderError.invalidResponse("ID token expired")
        }
        if let nonce, payload["nonce"] as? String != nonce {
            throw AIProviderError.invalidResponse("ID token nonce mismatch")
        }
    }

    private func fetchJSON(_ url: URL) async throws -> [String: Any] {
        let (data, response) = try await transport.data(for: URLRequest(url: url))
        guard (200..<300).contains(response.statusCode), let json = JSON.object(data) else {
            throw AIProviderError.http(status: response.statusCode, message: "Could not load \(url.lastPathComponent)")
        }
        return json
    }

    /// Builds a SecKey from JWK modulus/exponent by DER-encoding an RSAPublicKey (PKCS#1).
    static func rsaPublicKey(modulus: Data, exponent: Data) throws -> SecKey {
        func derLength(_ length: Int) -> [UInt8] {
            if length < 0x80 { return [UInt8(length)] }
            var bytes: [UInt8] = []
            var l = length
            while l > 0 { bytes.insert(UInt8(l & 0xff), at: 0); l >>= 8 }
            return [0x80 | UInt8(bytes.count)] + bytes
        }
        func derInteger(_ data: Data) -> [UInt8] {
            var bytes = [UInt8](data)
            while bytes.count > 1 && bytes[0] == 0 { bytes.removeFirst() }
            if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
            return [0x02] + derLength(bytes.count) + bytes
        }
        let body = derInteger(modulus) + derInteger(exponent)
        let der = Data([0x30] + derLength(body.count) + body)
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: modulus.count * 8,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(der as CFData, attributes as CFDictionary, &error) else {
            throw AIProviderError.invalidResponse("Invalid RSA key")
        }
        return key
    }
}
