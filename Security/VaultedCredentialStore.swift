import Foundation
import SmartCodeKit

/// The account space's Keychain, reporting every change of an entry the Secure Vault synchronises
/// (API keys, base URLs, search/3D keys). The value itself goes only to `onChange` (→ VaultSync, over TLS).
final class VaultedCredentialStore: CredentialStore, @unchecked Sendable {
    let inner: KeychainStore
    private let lock = NSLock()
    private var handler: (@Sendable (String, Data?) -> Void)?

    init(inner: KeychainStore) { self.inner = inner }

    var onChange: (@Sendable (String, Data?) -> Void)? {
        get { lock.withLock { handler } }
        set { lock.withLock { handler = newValue } }
    }

    func read(_ key: String) async throws -> Data? { try await inner.read(key) }

    func write(_ data: Data, for key: String) async throws {
        try await inner.write(data, for: key)
        report(key, data)
    }

    func delete(_ key: String) async throws {
        try await inner.delete(key)
        report(key, nil)
    }

    /// Writes without reporting (values that came from the vault).
    func writeSilently(_ data: Data, for key: String) async throws {
        try await inner.write(data, for: key)
    }

    func deleteSilently(_ key: String) async throws {
        try await inner.delete(key)
    }

    /// A change made through another Keychain handle of the same space (connector tokens).
    func notify(_ key: String, _ data: Data?) { report(key, data) }

    private func report(_ key: String, _ data: Data?) {
        guard VaultNames.isSyncable(key) else { return }
        let h = lock.withLock { handler }
        h?(key, data)
    }
}
