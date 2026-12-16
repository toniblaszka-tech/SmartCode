import Foundation
import CryptoKit
import Observation
import SwiftData
import UIKit
import SmartCodeKit

/// SmartCode account + chat sync with the SmartCode server (Backend/), so the same chats
/// appear on the iPhone and in the web app on a PC.
///
/// - Session token in the Keychain, server URL and e-mail in UserDefaults.
/// - Push: records whose synced fields changed since the last sync (hash comparison) and tombstones.
/// - Pull: changes since a server cursor; remote deletions delete locally.
/// - Text of messages is synced; image/PDF attachments stay on the device.
@Observable
@MainActor
final class SyncService {
    static let tokenKey = "smartcode.session"
    private static let urlKey = "smartcode.sync.url"
    private static let emailKey = "smartcode.sync.email"
    private static let cursorKey = "smartcode.sync.cursor"

    private(set) var email: String? = UserDefaults.standard.string(forKey: SyncService.emailKey)
    private(set) var serverURL: URL? = UserDefaults.standard.string(forKey: SyncService.urlKey).flatMap(URL.init(string:))
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    var lastError: String?

    var isSignedIn: Bool { email != nil && serverURL != nil }

    /// Server built into the app (Info.plist `SmartCodeServerURL`), so users only enter e-mail + password.
    static var builtInServer: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "SmartCodeServerURL") as? String,
              !raw.trimmingCharacters(in: .whitespaces).isEmpty, !raw.hasPrefix("$(") else { return nil }
        return raw
    }

    private let store: CredentialStore
    private let session = URLSession(configuration: .ephemeral)
    private var container: ModelContainer?
    private var pending: Task<Void, Never>?
    private var loop: Task<Void, Never>?

    init(store: CredentialStore) { self.store = store }

    func attach(_ container: ModelContainer) {
        self.container = container
        startLoop()
    }

    // MARK: Account

    struct AuthResponse: Decodable { var token: String; var user: User }
    struct User: Decodable { var id: String; var email: String }
    struct Status: Decodable { var registration: String }

    /// Normalises and validates the server address (HTTPS required in release builds).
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

    func registrationOpen(at raw: String) async -> Bool {
        guard let url = Self.normalizedURL(raw) else { return false }
        let status: Status? = try? await request(url, "/v1/auth/status", token: nil)
        return status?.registration == "open"
    }

    func signIn(server raw: String, email: String, password: String, register: Bool) async -> Bool {
        lastError = nil
        let raw = raw.trimmingCharacters(in: .whitespaces).isEmpty ? (Self.builtInServer ?? "") : raw
        guard let url = Self.normalizedURL(raw) else {
            lastError = String(localized: "Please enter a valid HTTPS server address.")
            return false
        }
        do {
            let body = ["email": email, "password": password, "deviceName": UIDevice.current.name]
            let response: AuthResponse = try await request(url, register ? "/v1/auth/register" : "/v1/auth/login",
                                                           method: "POST", body: body, token: nil)
            try await store.writeString(response.token, for: Self.tokenKey)
            UserDefaults.standard.set(url.absoluteString, forKey: Self.urlKey)
            UserDefaults.standard.set(response.user.email, forKey: Self.emailKey)
            UserDefaults.standard.set(0, forKey: Self.cursorKey)
            serverURL = url
            self.email = response.user.email
            await AuditLog.shared.record("sync.signin", url.host ?? "")
            await syncNow()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func signOut() async {
        if let url = serverURL, let token = try? await store.readString(Self.tokenKey) {
            struct OK: Decodable { var ok: Bool }
            let _: OK? = try? await request(url, "/v1/auth/logout", method: "POST", body: [String: String](), token: token)
        }
        try? await store.delete(Self.tokenKey)
        for key in [Self.urlKey, Self.emailKey, Self.cursorKey] { UserDefaults.standard.removeObject(forKey: key) }
        email = nil
        serverURL = nil
        lastSync = nil
        // Forget sync state so a later sign-in uploads everything again.
        if let context = container?.mainContext {
            (try? context.fetch(FetchDescriptor<ChatThread>()))?.forEach { $0.syncHash = nil }
            (try? context.fetch(FetchDescriptor<StoredMessage>()))?.forEach { $0.syncHash = nil }
            try? context.delete(model: DeletedRecord.self)
            try? context.save()
        }
        await AuditLog.shared.record("sync.signout")
    }

    /// Deletes the account and all synced chats on the server (App Store requirement).
    func deleteAccount() async -> Bool {
        guard let url = serverURL, let token = try? await store.readString(Self.tokenKey) else { return false }
        do {
            struct OK: Decodable { var ok: Bool }
            let _: OK = try await request(url, "/v1/me", method: "DELETE", data: nil, token: token)
            await AuditLog.shared.record("sync.account.deleted")
            await signOut()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    // MARK: Sync

    /// Debounced sync, e.g. after a reply finished.
    func scheduleSync() {
        guard isSignedIn else { return }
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
        guard isSignedIn, !isSyncing, let url = serverURL, let context = container?.mainContext else { return }
        guard let token = try? await store.readString(Self.tokenKey) else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            try await push(url: url, token: token, context: context)
            try await pull(url: url, token: token, context: context)
            try? context.save()
            lastSync = Date()
            lastError = nil
        } catch AIProviderError.http(let status, _) where status == 401 {
            lastError = String(localized: "Your SmartCode session has expired. Please sign in again.")
            await signOut()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Wire format (matches Backend/src/accountRoutes.ts)

    struct WireThread: Codable {
        var id: String; var title: String; var pinned: Bool; var archived: Bool; var selection: String
        var createdAt: String; var updatedAt: String; var deleted: Bool
    }
    struct WireMessage: Codable {
        var id: String; var threadId: String; var role: String; var text: String
        var modelName: String?; var provider: String?
        var createdAt: String; var updatedAt: String; var deleted: Bool
    }
    struct Changes: Decodable { var threads: [WireThread]; var messages: [WireMessage]; var cursor: Int; var hasMore: Bool }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static func date(_ s: String) -> Date? {
        iso.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    static func hash(_ parts: [String]) -> String {
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func hash(_ t: ChatThread) -> String {
        hash([t.title, String(t.isPinned), String(t.isArchived), t.selectionRaw])
    }

    static func hash(_ m: StoredMessage) -> String {
        hash([m.roleRaw, m.text, m.modelName ?? "", m.providerRaw ?? ""])
    }

    private func push(url: URL, token: String, context: ModelContext) async throws {
        let now = Self.iso.string(from: Date())
        let threads = (try? context.fetch(FetchDescriptor<ChatThread>())) ?? []
        var wireThreads: [WireThread] = []
        var wireMessages: [WireMessage] = []
        var syncedThreads: [(ChatThread, String)] = []
        var syncedMessages: [(StoredMessage, String)] = []

        for t in threads where !t.messages.isEmpty {
            let h = Self.hash(t)
            if t.syncHash != h {
                wireThreads.append(WireThread(id: t.id.uuidString.lowercased(), title: t.title, pinned: t.isPinned, archived: t.isArchived,
                                              selection: t.selectionRaw, createdAt: Self.iso.string(from: t.createdAt),
                                              updatedAt: now, deleted: false))
                syncedThreads.append((t, h))
            }
            for m in t.messages where m.isComplete && m.role != .system && m.role != .tool {
                let mh = Self.hash(m)
                guard m.syncHash != mh else { continue }
                // A thread must exist on the server before its messages.
                if t.syncHash == nil && !syncedThreads.contains(where: { $0.0 === t }) {
                    wireThreads.append(WireThread(id: t.id.uuidString.lowercased(), title: t.title, pinned: t.isPinned, archived: t.isArchived,
                                                  selection: t.selectionRaw, createdAt: Self.iso.string(from: t.createdAt),
                                                  updatedAt: now, deleted: false))
                    syncedThreads.append((t, h))
                }
                wireMessages.append(WireMessage(id: m.id.uuidString.lowercased(), threadId: t.id.uuidString.lowercased(), role: m.roleRaw,
                                                text: m.text, modelName: m.modelName, provider: m.providerRaw,
                                                createdAt: Self.iso.string(from: m.createdAt), updatedAt: now, deleted: false))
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

        // Send in batches within the server limits; threads go first.
        var tIndex = 0, mIndex = 0
        while tIndex < wireThreads.count || mIndex < wireMessages.count {
            let tBatch = Array(wireThreads[tIndex..<min(tIndex + 500, wireThreads.count)])
            let mBatch = tIndex + 500 >= wireThreads.count ? Array(wireMessages[mIndex..<min(mIndex + 1_000, wireMessages.count)]) : []
            struct PushBody: Encodable { var threads: [WireThread]; var messages: [WireMessage] }
            struct PushResult: Decodable { var ok: Bool }
            let _: PushResult = try await request(url, "/v1/sync/push", method: "POST",
                                                  encodable: PushBody(threads: tBatch, messages: mBatch), token: token)
            tIndex += tBatch.count
            mIndex += mBatch.count
        }
        for (t, h) in syncedThreads { t.syncHash = h }
        for (m, h) in syncedMessages { m.syncHash = h }
        tombstones.forEach { context.delete($0) }
    }

    private func pull(url: URL, token: String, context: ModelContext) async throws {
        var cursor = UserDefaults.standard.integer(forKey: Self.cursorKey)
        var more = true
        while more {
            let changes: Changes = try await request(url, "/v1/sync/changes?since=\(cursor)", token: token)
            apply(changes, context: context)
            cursor = changes.cursor
            more = changes.hasMore
            UserDefaults.standard.set(cursor, forKey: Self.cursorKey)
        }
    }

    private func apply(_ changes: Changes, context: ModelContext) {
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
            m.text = w.text
            m.modelName = w.modelName
            m.providerRaw = w.provider
            m.syncHash = Self.hash(m)
            if m.createdAt > parent.updatedAt { parent.updatedAt = m.createdAt }
        }
    }

    // MARK: HTTP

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
        guard let url = URL(string: base.absoluteString + path) else { throw AIProviderError.invalidResponse("url") }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 30
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        r.httpBody = data
        let (responseData, response): (Data, URLResponse)
        do {
            (responseData, response) = try await session.data(for: r)
        } catch let e as URLError {
            throw e.code == .notConnectedToInternet ? AIProviderError.offline : AIProviderError.network(e.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONSerialization.jsonObject(with: responseData) as? [String: Any])?["error"] as? String
            throw AIProviderError.http(status: status, message: message ?? HTTPURLResponse.localizedString(forStatusCode: status))
        }
        return try JSONDecoder().decode(T.self, from: responseData)
    }
}
