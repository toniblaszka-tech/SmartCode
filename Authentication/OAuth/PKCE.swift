import Foundation
import CryptoKit
import Security

/// PKCE (RFC 7636) plus state and nonce, generated fresh for every sign-in.
public struct PKCEBundle: Sendable, Equatable {
    public let verifier: String
    public let challenge: String
    public let state: String
    public let nonce: String

    public static func generate() throws -> PKCEBundle {
        let verifier = try randomURLSafeString(byteCount: 48) // 64 chars, within 43…128
        return PKCEBundle(verifier: verifier,
                          challenge: challenge(for: verifier),
                          state: try randomURLSafeString(byteCount: 24),
                          nonce: try randomURLSafeString(byteCount: 24))
    }

    /// S256 challenge: BASE64URL(SHA256(ASCII(verifier))).
    public static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    public static func randomURLSafeString(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        guard status == errSecSuccess else {
            throw AIProviderError.unsupported("Secure random generator unavailable (\(status))")
        }
        return Data(bytes).base64URLEncodedString()
    }
}

public extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded string: String) {
        var s = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s.append("=") }
        self.init(base64Encoded: s)
    }
}
