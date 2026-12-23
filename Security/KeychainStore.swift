import Foundation
import Security
import SmartCodeKit

/// Keychain-backed credential store. Items are device-only (not synced to iCloud)
/// and only accessible after first unlock.
struct KeychainStore: CredentialStore {
    let service: String

    init(service: String = "app.smartcode.credentials") {
        self.service = service
    }

    private func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: service,
         kSecAttrAccount: key]
    }

    func read(_ key: String) async throws -> Data? { try readNow(key) }

    /// Synchronous read (Keychain calls are synchronous; used during app start).
    func readNow(_ key: String) throws -> Data? {
        var q = query(key)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        switch status {
        case errSecSuccess: return item as? Data
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    func write(_ data: Data, for key: String) async throws { try writeNow(data, for: key) }

    func writeNow(_ data: Data, for key: String) throws {
        let attrs: [CFString: Any] = [kSecValueData: data,
                                      kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query(key) as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(key)
            q.merge(attrs) { $1 }
            let add = SecItemAdd(q as CFDictionary, nil)
            guard add == errSecSuccess else { throw KeychainError(status: add) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    func delete(_ key: String) async throws { try deleteNow(key) }

    func deleteNow(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    func deleteAll() async throws { try deleteAllNow() }

    func deleteAllNow() throws {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service]
        let status = SecItemDelete(q as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

struct KeychainError: LocalizedError {
    let status: OSStatus
    /// The iPhone was not unlocked since it started: the entry exists, it only cannot be read yet.
    var isLocked: Bool { status == errSecInteractionNotAllowed }
    var errorDescription: String? {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
    }
}

/// Stable, opaque per-installation host id for SIWC (`ext_agent_host_id`).
/// A random UUIDv4 — never an email or user id.
enum HostIdentity {
    static let key = "openai.siwc.hostid"

    static func current(store: CredentialStore) async throws -> String {
        if let existing = try await store.readString(key) { return existing }
        let id = "urn:uuid:\(UUID().uuidString.lowercased())"
        try await store.writeString(id, for: key)
        return id
    }
}
