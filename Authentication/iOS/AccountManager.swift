import Foundation
import Observation
import SmartCodeKit

/// One connected account as shown in Settings › Connected Accounts.
struct ConnectedAccount: Identifiable, Equatable {
    var id: String
    var provider: ProviderID
    var mode: AccessMode
    var label: String
    var status: ConnectionStatus
    var isActive: Bool
}

/// Non-secret index of ChatGPT accounts (kept in the Keychain because it contains e-mails).
struct ChatGPTAccountIndexEntry: Codable, Equatable {
    var subject: String
    var label: String
}

/// Central account manager. Uses only officially supported flows; never stores passwords;
/// tokens are kept in the Keychain; real connection status only.
@Observable
@MainActor
final class AccountManager {
    static let indexKey = "openai.siwc.accounts"
    static let activeAccountDefaultsKey = "smartcode.openai.activeAccount"

    private(set) var accounts: [ConnectedAccount] = []
    private(set) var isWorking = false
    var lastError: String?

    private let store: CredentialStore
    private let registry: ProviderRegistry
    private let authClient: ChatGPTAuthClient
    private let coordinator = ChatGPTSignInCoordinator()
    private var chatGPTIndex: [ChatGPTAccountIndexEntry] = []
    var onChange: (() async -> Void)?

    private let defaults: UserDefaults

    init(store: CredentialStore, registry: ProviderRegistry, defaults: UserDefaults = .standard, authClient: ChatGPTAuthClient = ChatGPTAuthClient()) {
        self.store = store
        self.defaults = defaults
        self.registry = registry
        self.authClient = authClient
    }

    private var activeSubject: String? {
        get { defaults.string(forKey: Self.activeAccountDefaultsKey) }
        set { defaults.set(newValue, forKey: Self.activeAccountDefaultsKey) }
    }

    // MARK: Bootstrap

    func bootstrap() async {
        if let data = try? await store.read(Self.indexKey) {
            chatGPTIndex = (try? JSONDecoder().decode([ChatGPTAccountIndexEntry].self, from: data)) ?? []
        }
        await registerProviders()
        await refreshStatuses()
    }

    /// The user's custom base URL for a provider (nil = official endpoint).
    func customBaseURL(for provider: ProviderID) async -> URL? {
        guard let raw = try? await store.readString(EndpointURL.storageKey(provider)) else { return nil }
        return try? EndpointURL.normalize(raw)
    }

    /// Text for the settings field.
    func customBaseURLString(for provider: ProviderID) async -> String {
        await customBaseURL(for: provider)?.absoluteString ?? ""
    }

    private func registerProviders() async {
        let consent = PersistedConsent()
        if let subject = activeSubject ?? chatGPTIndex.first?.subject {
            let manager = ChatGPTTokenManager(store: store, client: authClient, accountSubject: subject)
            await registry.register(OpenAIProvider(credentials: .chatGPTPlan(manager), consent: consent), mode: .subscription)
        } else {
            await registry.remove(.openAI, mode: .subscription)
        }
        if (try? await store.readString(OpenAIProvider.apiKeyStorageKey))?.isEmpty == false {
            await registry.register(OpenAIProvider(credentials: .apiKey(store: store, key: OpenAIProvider.apiKeyStorageKey), consent: consent,
                                                   baseURL: await customBaseURL(for: .openAI) ?? ProviderID.openAI.defaultAPIBaseURL!), mode: .api)
        } else {
            await registry.remove(.openAI, mode: .api)
        }
        if (try? await store.readString(AnthropicProvider.apiKeyStorageKey))?.isEmpty == false {
            await registry.register(AnthropicProvider(store: store, consent: consent,
                                                      baseURL: await customBaseURL(for: .anthropic) ?? ProviderID.anthropic.defaultAPIBaseURL!), mode: .api)
        } else {
            await registry.remove(.anthropic, mode: .api)
        }
        // Apple Intelligence on the device (iOS 26+, eligible devices, can be switched off).
        if AppleIntelligence.isEnabled, let apple = AppleIntelligence.makeProvider() {
            await registry.register(apple, mode: .subscription)
        } else {
            await registry.remove(.apple, mode: .subscription)
        }
        // Gemini, Mistral, DeepSeek, Grok, Perplexity, Groq, OpenRouter …
        for id in ProviderID.allCases where id.compatibleBaseURL != nil {
            if (try? await store.readString(id.apiKeyStorageKey))?.isEmpty == false,
               let provider = CompatibleProvider(id: id, store: store, consent: consent, baseURL: await customBaseURL(for: id)) {
                await registry.register(provider, mode: .api)
            } else {
                await registry.remove(id, mode: .api)
            }
        }
    }

    /// Re-checks every connection (also detects expired sessions and refreshes tokens).
    func refreshStatuses() async {
        var result: [ConnectedAccount] = []
        let consent = PersistedConsent()
        let active = activeSubject ?? chatGPTIndex.first?.subject
        for entry in chatGPTIndex {
            let manager = ChatGPTTokenManager(store: store, client: authClient, accountSubject: entry.subject)
            let status = await OpenAIProvider(credentials: .chatGPTPlan(manager), consent: consent).connectionStatus()
            result.append(ConnectedAccount(id: "chatgpt:\(entry.subject)", provider: .openAI, mode: .subscription,
                                           label: entry.label, status: status, isActive: entry.subject == active))
        }
        for provider in await registry.all() {
            if let p = provider as? OpenAIProvider, p.accessMode == .subscription { continue }
            if provider.id == .apple {
                result.append(ConnectedAccount(id: "apple:device", provider: .apple, mode: .subscription,
                                               label: String(localized: "Apple Intelligence (on device)"),
                                               status: await provider.connectionStatus(), isActive: true))
                continue
            }
            result.append(ConnectedAccount(id: "\(provider.id.rawValue):api", provider: provider.id, mode: .api,
                                           label: String(localized: "\(provider.id.displayName) API key"),
                                           status: await provider.connectionStatus(), isActive: true))
        }
        result.sort { ($0.mode == .subscription ? 0 : 1, $0.provider.displayName) < ($1.mode == .subscription ? 0 : 1, $1.provider.displayName) }
        accounts = result
    }

    // MARK: ChatGPT

    func signInWithChatGPT(reauthenticate subject: String? = nil) async {
        isWorking = true
        lastError = nil
        defer { isWorking = false }
        do {
            let hostID = try await HostIdentity.current(store: store)
            var savedClientID: String?
            if let subject {
                let manager = ChatGPTTokenManager(store: store, client: authClient, accountSubject: subject)
                savedClientID = try await manager.current()?.clientID
            }
            let tokens: ChatGPTTokenSet
            do {
                tokens = try await coordinator.signIn(client: authClient, savedClientID: savedClientID, hostID: hostID)
            } catch ChatGPTAuthError.invalidGrant(let issuedClientID, _) {
                // OpenAI: discard the code and start a fresh authorization with the issued client ID.
                await AuditLog.shared.record("account.retry", "chatgpt invalid_grant")
                tokens = try await coordinator.signIn(client: authClient, savedClientID: issuedClientID, hostID: hostID)
            }
            let manager = ChatGPTTokenManager(store: store, client: authClient, accountSubject: tokens.accountSubject)
            try await manager.save(tokens)
            let label = tokens.accountEmail ?? tokens.accountName ?? "ChatGPT"
            chatGPTIndex.removeAll { $0.subject == tokens.accountSubject }
            chatGPTIndex.append(ChatGPTAccountIndexEntry(subject: tokens.accountSubject, label: label))
            try await saveIndex()
            activeSubject = tokens.accountSubject
            await AuditLog.shared.record("account.connected", "chatgpt")
            if !tokens.canUsePlan {
                lastError = String(localized: "Signed in, but ChatGPT plan usage was not granted. Plan usage requires ChatGPT Plus or Pro and an approved client.")
            }
            await changed()
        } catch AIProviderError.cancelled {
            // User closed the sheet — not an error.
        } catch {
            lastError = error.localizedDescription
        }
    }

    func activate(subject: String) async {
        activeSubject = subject
        await AuditLog.shared.record("account.switched", "chatgpt")
        await changed()
    }

    func removeChatGPT(subject: String) async {
        let manager = ChatGPTTokenManager(store: store, client: authClient, accountSubject: subject)
        try? await manager.clear()
        chatGPTIndex.removeAll { $0.subject == subject }
        try? await saveIndex()
        if activeSubject == subject { activeSubject = chatGPTIndex.first?.subject }
        await AuditLog.shared.record("account.removed", "chatgpt")
        await changed()
    }

    private func saveIndex() async throws {
        try await store.write(try JSONEncoder().encode(chatGPTIndex), for: Self.indexKey)
    }

    // MARK: API keys

    /// Checks a key against the given base URL (custom or official) with a free request.
    private func validate(key: String, provider: ProviderID, baseURL: URL?) async throws {
        let base = baseURL ?? provider.defaultAPIBaseURL
        switch provider {
        case .anthropic:
            try await AnthropicProvider(store: store, consent: PersistedConsent(), baseURL: base!).validate(apiKey: key)
        case .openAI:
            // Validate via the free model list.
            let temp = TemporaryStore(key: key)
            _ = try await OpenAIProvider(credentials: .apiKey(store: temp, key: "k"), consent: AlwaysConsent(), baseURL: base!).availableModels()
        case .apple:
            return
        default:
            try await CompatibleProvider(id: provider, store: store, consent: AlwaysConsent(), baseURL: baseURL)?.validate(apiKey: key)
        }
    }

    /// Validates a key with a free request before storing it in the Keychain.
    /// `baseURL`: optional custom base URL (empty = provider default); the check uses it too.
    func saveAPIKey(_ rawKey: String, for provider: ProviderID, baseURL rawBase: String? = nil) async -> Bool {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // Local servers (LM Studio, Ollama) often accept any key – allow short ones there.
        var base: URL?
        if let rawBase {
            do { base = try EndpointURL.normalize(rawBase) } catch {
                lastError = error.localizedDescription
                return false
            }
        } else {
            base = await customBaseURL(for: provider)
        }
        let isLocal = base.flatMap { $0.host }.map(EndpointURL.isLocal) ?? false
        guard (key.count >= 16 || (isLocal && !key.isEmpty)), !key.contains(" ") else {
            lastError = String(localized: "This does not look like a valid API key.")
            return false
        }
        isWorking = true
        lastError = nil
        defer { isWorking = false }
        do {
            try await validate(key: key, provider: provider, baseURL: base)
            if let rawBase {
                if let base { try await store.writeString(base.absoluteString, for: EndpointURL.storageKey(provider)) }
                else if rawBase.trimmingCharacters(in: .whitespaces).isEmpty { try? await store.delete(EndpointURL.storageKey(provider)) }
            }
            try await store.writeString(key, for: provider.apiKeyStorageKey)
            await AuditLog.shared.record("apikey.saved", provider.rawValue)
            await changed()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Changes only the base URL of a connected provider (checked with the stored key first).
    func saveBaseURL(_ raw: String, for provider: ProviderID) async -> Bool {
        isWorking = true
        lastError = nil
        defer { isWorking = false }
        do {
            let base = try EndpointURL.normalize(raw)
            if let key = try? await store.readString(provider.apiKeyStorageKey), !key.isEmpty {
                try await validate(key: key, provider: provider, baseURL: base)
            }
            if let base { try await store.writeString(base.absoluteString, for: EndpointURL.storageKey(provider)) }
            else { try? await store.delete(EndpointURL.storageKey(provider)) }
            await AuditLog.shared.record("baseurl.saved", provider.rawValue)
            await changed()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Switches the on-device Apple Intelligence provider on or off.
    func setAppleIntelligence(enabled: Bool) async {
        AppleIntelligence.isEnabled = enabled
        await changed()
    }

    func removeAPIKey(for provider: ProviderID) async {
        try? await store.delete(provider.apiKeyStorageKey)
        await AuditLog.shared.record("apikey.removed", provider.rawValue)
        await changed()
    }

    func hasAPIKey(_ provider: ProviderID) -> Bool {
        accounts.contains { $0.provider == provider && $0.mode == .api }
    }

    func removeAll() async {
        for entry in chatGPTIndex { await removeChatGPT(subject: entry.subject) }
        for p in ProviderID.allCases {
            try? await store.delete(p.apiKeyStorageKey)
            try? await store.delete(EndpointURL.storageKey(p))
        }
        await changed()
    }

    private func changed() async {
        await registerProviders()
        await refreshStatuses()
        await onChange?()
    }
}

/// Validation helpers: a key is only used for one free model-list request before it is stored.
private actor TemporaryStore: CredentialStore {
    let key: String
    init(key: String) { self.key = key }
    func read(_ k: String) async throws -> Data? { Data(key.utf8) }
    func write(_ data: Data, for key: String) async throws {}
    func delete(_ key: String) async throws {}
}

private struct AlwaysConsent: APIConsentChecking {
    func isAPIUsageApproved(for provider: ProviderID) async -> Bool { true }
}
