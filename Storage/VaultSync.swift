import Foundation
import Observation
import SmartCodeKit

/// SmartCode Secure Vault on the device: keeps the account's API keys (and base URLs, search/3D keys, connector
/// tokens) in step with the server, where they are stored AES-256-GCM encrypted for this account only.
///
/// - Sign-in (new install, new iPhone/iPad, new IPA): the vault's entries are written into this space's Keychain,
///   then the providers are reloaded – keys are entered only once.
/// - A key added, changed or removed in the app is uploaded / removed right away (only while syncing is on).
/// - Keys that so far existed only on this device are uploaded once after the user agreed; entries that already
///   exist in the account are never overwritten by them (the local value is kept as a backup).
/// - "Only on this device" switches syncing off; nothing is uploaded any more.
@Observable
@MainActor
final class VaultSync {
    struct Item: Identifiable, Equatable { var id: String { name }; let name: String; let masked: String; let updatedAt: Date? }

    private(set) var items: [Item] = []
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var isWorking = false
    /// Keys found only on this device, waiting for the user's decision to upload them.
    private(set) var pendingImport: [String] = []

    @ObservationIgnored private let store: VaultedCredentialStore
    @ObservationIgnored private weak var sync: SyncService?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let connectorIDs: () -> [UUID]
    @ObservationIgnored var onRestored: (() async -> Void)?

    static let enabledKey = "smartcode.vault.enabled"
    static let pendingKey = "smartcode.vault.pendingUploads"

    init(store: VaultedCredentialStore, sync: SyncService, defaults: UserDefaults, connectorIDs: @escaping () -> [UUID]) {
        self.store = store
        self.sync = sync
        self.defaults = defaults
        self.connectorIDs = connectorIDs
        store.onChange = { [weak self] name, data in
            Task { @MainActor in await self?.localChange(name, data) }
        }
    }

    /// nil = not decided yet (first sign-in), true = synced with the account, false = only on this device.
    var enabled: Bool? {
        get { defaults.object(forKey: Self.enabledKey) as? Bool }
        set { if let newValue { defaults.set(newValue, forKey: Self.enabledKey) } else { defaults.removeObject(forKey: Self.enabledKey) } }
    }

    private var pendingUploads: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.pendingKey) ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: Self.pendingKey) }
    }

    private var available: Bool { sync?.isSignedIn == true && sync?.profile?.emailVerified == true }

    // MARK: Sign-in / app start

    /// Restores the account's keys into this device's Keychain. Returns the number of entries written.
    @discardableResult
    func restore() async -> Int {
        guard available, enabled != false, let sync else { return 0 }
        isWorking = true
        defer { isWorking = false }
        do {
            let response: SecretsResponse = try JSONDecoder().decode(SecretsResponse.self, from: try await sync.authedData("/v1/vault/secrets"))
            var written = 0
            let pending = pendingUploads
            for item in response.items where VaultNames.isSyncable(item.name) {
                if pending.contains(item.name) { continue }   // a local change not uploaded yet wins
                let local = try? await store.read(item.name)
                let remote = Data(item.value.utf8)
                if local == remote { continue }
                if let local, !local.isEmpty {
                    // Never lose a key: the replaced local value stays as a backup entry (not synchronised).
                    try? await store.writeSilently(local, for: item.name + ".local-backup")
                }
                try await store.writeSilently(remote, for: item.name)
                written += 1
            }
            if !response.items.isEmpty, enabled == nil { enabled = true }   // the account already uses the vault
            await uploadPending()
            await findLocalOnly(remote: Set(response.items.map(\.name)))
            try await reloadList()
            lastSync = Date()
            lastError = response.unreadable > 0
                ? String(localized: "\(response.unreadable) saved keys could not be decrypted on the server. Please enter them again.") : nil
            if written > 0 { await onRestored?() }
            return written
        } catch {
            lastError = Self.describe(error)
            return 0
        }
    }

    /// Returning to the app: picks up keys added on another device (at most every 10 minutes).
    func restoreIfStale() async {
        guard !isWorking, (lastSync ?? .distantPast) < Date().addingTimeInterval(-600) else { return }
        await restore()
    }

    /// Keys on this device that the account doesn't have yet.
    private func findLocalOnly(remote: Set<String>) async {
        var local: [String] = []
        for name in VaultNames.candidates(connectorIDs: connectorIDs()) where !remote.contains(name) {
            if let d = try? await store.read(name), !d.isEmpty { local.append(name) }
        }
        if enabled == true, !local.isEmpty {
            await importLocal(local)
        } else if enabled == nil {
            if local.isEmpty { enabled = true } else { pendingImport = local }
        }
    }

    // MARK: User decisions

    /// "Sync my keys with my account": uploads the local-only keys (never overwriting the account's entries).
    func acceptImport() async {
        enabled = true
        let names = pendingImport
        pendingImport = []
        await importLocal(names)
        try? await reloadList()
    }

    /// "Keep them only on this device": nothing is uploaded, now or later.
    func keepLocalOnly() {
        enabled = false
        pendingImport = []
        pendingUploads = []
    }

    func setEnabled(_ on: Bool) async {
        if on {
            enabled = true
            await restore()
        } else {
            keepLocalOnly()
        }
    }

    /// Removes one entry from the account (the copy on this device stays).
    func removeFromAccount(_ name: String) async {
        guard let sync else { return }
        do {
            _ = try await sync.authedData("/v1/vault/items/\(name)", method: "DELETE")
            items.removeAll { $0.name == name }
        } catch let e as SyncService.ServerError where e.status == 404 {
            items.removeAll { $0.name == name }
        } catch {
            lastError = Self.describe(error)
        }
    }

    /// Removes all entries from the account and switches syncing off.
    func removeAllFromAccount() async {
        for item in items { await removeFromAccount(item.name) }
        keepLocalOnly()
    }

    /// Sign-out: the account's synced keys are removed from this device (they come back with the next sign-in).
    /// Only when everything is uploaded, so nothing can get lost.
    func purgeLocalCopiesForSignOut() async -> Bool {
        guard enabled == true, pendingUploads.isEmpty else { return false }
        for name in VaultNames.candidates(connectorIDs: connectorIDs()) {
            try? await store.deleteSilently(name)
        }
        return true
    }

    // MARK: Uploads

    private func localChange(_ name: String, _ data: Data?) async {
        guard enabled == true, VaultNames.isSyncable(name) else { return }
        var p = pendingUploads; p.insert(name); pendingUploads = p
        guard available else { return }
        await upload(name, data)
    }

    private func upload(_ name: String, _ data: Data?) async {
        guard let sync else { return }
        do {
            if let data, let value = String(data: data, encoding: .utf8), !value.isEmpty {
                let body = try JSONEncoder().encode(["value": value])
                let r = try JSONDecoder().decode(PutResponse.self, from: try await sync.authedData("/v1/vault/items/\(name)", method: "PUT", data: body))
                items.removeAll { $0.name == name }
                items.append(Item(name: name, masked: r.masked, updatedAt: AccountDates.parse(r.updatedAt)))
                items.sort { $0.name < $1.name }
            } else {
                do { _ = try await sync.authedData("/v1/vault/items/\(name)", method: "DELETE") }
                catch let e as SyncService.ServerError where e.status == 404 {}
                items.removeAll { $0.name == name }
            }
            var p = pendingUploads; p.remove(name); pendingUploads = p
            lastSync = Date()
            lastError = nil
        } catch {
            lastError = Self.describe(error)   // stays pending, retried with the next restore/sync
        }
    }

    private func uploadPending() async {
        for name in pendingUploads.sorted() {
            await upload(name, try? await store.read(name))
        }
    }

    private func importLocal(_ names: [String]) async {
        guard let sync, !names.isEmpty else { return }
        var entries: [[String: String]] = []
        for name in names {
            if let d = try? await store.read(name), let v = String(data: d, encoding: .utf8), !v.isEmpty { entries.append(["name": name, "value": v]) }
        }
        guard !entries.isEmpty else { return }
        do {
            let body = try JSONSerialization.data(withJSONObject: ["items": entries])
            _ = try await sync.authedData("/v1/vault/import", method: "POST", data: body)
            lastError = nil
        } catch {
            lastError = Self.describe(error)
        }
    }

    func reloadList() async throws {
        guard available, let sync else { return }
        let r = try JSONDecoder().decode(ListResponse.self, from: try await sync.authedData("/v1/vault"))
        items = r.items.map { Item(name: $0.name, masked: $0.masked, updatedAt: AccountDates.parse($0.updatedAt)) }
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? SyncService.ServerError {
            if e.status == 404 { return String(localized: "Your server doesn't offer the key vault yet (server update needed).") }
            return e.message
        }
        return error.localizedDescription
    }

    private struct SecretsResponse: Decodable { struct E: Decodable { let name: String; let value: String; let updatedAt: String }; let items: [E]; let unreadable: Int }
    private struct ListResponse: Decodable { struct E: Decodable { let name: String; let masked: String; let updatedAt: String }; let items: [E] }
    private struct PutResponse: Decodable { let name: String; let masked: String; let updatedAt: String }
}
