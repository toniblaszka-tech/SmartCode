import Foundation
import SwiftUI
import Observation
import SwiftData
import SmartCodeKit

/// Model selection at the composer.
enum ModelSelection: Hashable {
    case auto
    case model(String)
    case agent
    case multiAgent
    case work
    case deepResearch

    init(raw: String) {
        switch raw {
        case "deepResearch": self = .deepResearch
        case "agent": self = .agent
        case "multiAgent": self = .multiAgent
        case "work": self = .work
        default:
            if raw.hasPrefix("model:") { self = .model(String(raw.dropFirst(6))) } else { self = .auto }
        }
    }

    var raw: String {
        switch self {
        case .auto: return "auto"
        case .model(let id): return "model:\(id)"
        case .agent: return "agent"
        case .multiAgent: return "multiAgent"
        case .work: return "work"
        case .deepResearch: return "deepResearch"
        }
    }
}

/// Dependency container + app-wide state (dependency injection root).
@Observable
@MainActor
final class AppState {
    let settings: AppSettings
    let credentials: CredentialStore
    let providers: ProviderRegistry
    let usage: UsageManager
    let engine: SmartEngine
    let accounts: AccountManager
    let worker: WorkerClient
    let sync: SyncService
    let plugins: PluginStore
    let connectors: ConnectorStore
    /// SmartCode's own tools for the models (Server Connect …), each backed by a real backend call.
    let tools = SmartCodeTools()
    /// Closed beta: access, role, features, maintenance (checked by the server).
    let beta: BetaGate
    /// SmartCode's internal instructions: encrypted in the app, opened with a key from the server.
    let rules: RulesUnlocker
    /// The account's API keys on the server (Secure Vault).
    let vault: VaultSync
    /// The account space this state belongs to (see AccountSpace).
    let space: AccountSpace
    /// Replaces this state when the signed-in account changes.
    @ObservationIgnored weak var host: AppHost?

    private(set) var models: [AIModel] = []
    private(set) var modelErrors: [ProviderID: String] = [:]
    private(set) var isLoadingModels = false
    var isLocked = false
    var showSettings = false
    /// Highlighted chat in the sidebar. Set by the chat itself when it creates its thread.
    var selectedThreadID: UUID?
    /// Identity of the chat screen. Changes only when the user opens another chat, so creating
    /// a thread while sending does not rebuild the screen mid-generation.
    private(set) var chatSessionID = UUID()

    // MARK: Chats that keep running while you switch

    /// One view model per chat, so an answer keeps streaming when you open another chat
    /// and the chat shows it live when you come back.
    @ObservationIgnored private var chatModels: [UUID: ChatViewModel] = [:]
    @ObservationIgnored private var chatOrder: [UUID] = []

    func chatViewModel(threadID: UUID?, context: ModelContext) -> ChatViewModel {
        if let threadID, let vm = chatModels[threadID] {
            touch(threadID)
            return vm
        }
        let vm = ChatViewModel(app: self, context: context, threadID: threadID)
        if let threadID { registerChat(vm, id: threadID) }
        return vm
    }

    func registerChat(_ vm: ChatViewModel, id: UUID) {
        chatModels[id] = vm
        touch(id)
        // Keep memory small: drop idle chats beyond the 8 most recent.
        while chatOrder.count > 8, let victim = chatOrder.first(where: { chatModels[$0]?.isGenerating != true }) {
            chatOrder.removeAll { $0 == victim }
            chatModels[victim] = nil
        }
    }

    private func touch(_ id: UUID) {
        chatOrder.removeAll { $0 == id }
        chatOrder.append(id)
    }

    /// Stops and forgets a chat before it is deleted.
    func discardChat(_ id: UUID) {
        chatModels[id]?.stop()
        chatModels[id] = nil
        chatOrder.removeAll { $0 == id }
    }

    func discardAllChats() {
        chatModels.values.forEach { $0.stop() }
        chatModels = [:]
        chatOrder = []
    }

    /// Continues answers that were cut off (app was suspended or the connection dropped).
    func resumeInterruptedChats() {
        for vm in chatModels.values { vm.resumeInterruptedIfNeeded() }
    }

    /// When the app went to the background (nil while active).
    var backgroundSince: Date?

    /// On return: running answers without any real event for a long time lost their connection → reconnect.
    func checkStalledChats() {
        guard let since = backgroundSince else { return }
        backgroundSince = nil
        for vm in chatModels.values { vm.checkStalled(backgroundSince: since) }
    }

    /// After a restart: reopen chats whose answer was still running (or interrupted) in the last hours,
    /// so server-side jobs reconnect and cut-off answers continue without the user opening each chat.
    func restoreRunningWork(context: ModelContext) {
        let since = Date().addingTimeInterval(-6 * 3600)
        let descriptor = FetchDescriptor<StoredMessage>(predicate: #Predicate { $0.createdAt > since })
        guard let recent = try? context.fetch(descriptor) else { return }
        let pending = recent.filter { $0.role == .assistant && (!$0.isComplete || $0.interruptedAt != nil || $0.backgroundCheckpointRaw != nil) }
        // Nothing runs right after a launch: an answer still marked as running was cut off when the app ended.
        // Show it as interrupted (no "AI is working", no running timer) and continue it from there.
        for m in pending where !m.isComplete {
            m.markCutOff()
            if var r = m.research, r.isRunning {
                r.phase = .paused
                r.finishedAt = r.steps.last?.at ?? Date()
                r.log(.manager, String(localized: "Interrupted – continues when SmartCode is open"))
                m.researchRaw = r.encoded()
            }
        }
        try? context.save()
        for threadID in Set(pending.compactMap { $0.thread?.id }) {
            let vm = chatViewModel(threadID: threadID, context: context)
            vm.resumeInterruptedIfNeeded()
        }
    }

    var isAnyChatGenerating: Bool { chatModels.values.contains { $0.isGenerating } }
    var streamingChatCount: Int { chatModels.values.filter { $0.isGenerating }.count }

    /// A question from Siri / Shortcuts, sent by the next new chat.
    var pendingPrompt: String?

    /// Runs an action requested by Siri, Shortcuts or Spotlight.
    func handle(_ action: IntentInbox.Action) {
        switch action {
        case .newChat:
            openThread(nil)
        case .ask(let text):
            pendingPrompt = text
            openThread(nil)
        case .open(let destination):
            sidebarDestination = destination
        }
    }

    func openThread(_ id: UUID?) {
        // New chat / other chat: a quick cross-fade instead of a hard cut.
        withAnimation(AnimationManager.animation(.page)) {
            selectedThreadID = id
            chatSessionID = UUID()
            sidebarDestination = .chats
        }
        BackgroundTaskManager.shared.markRead(id)
    }
    var sidebarDestination: SidebarDestination = .chats

    enum SidebarDestination: Hashable { case chats, projects, agents, work, archived, tools, settings }

    init(space: AccountSpace) {
        self.space = space
        let settings = AppSettings(defaults: space.defaults)
        self.settings = settings
        // The Keychain of this account space; changes of API keys are reported to the Secure Vault.
        let vaulted = VaultedCredentialStore(inner: KeychainStore(service: space.keychainService))
        let credentials: CredentialStore = vaulted
        self.credentials = credentials
        try? FileManager.default.createDirectory(at: space.directory, withIntermediateDirectories: true)
        let usage = UsageManager(persistURL: space.persistsUsage ? space.directory.appendingPathComponent("usage.json") : nil)
        let providers = ProviderRegistry()
        self.providers = providers
        self.usage = usage
        self.engine = SmartEngine(registry: providers, usage: usage)
        self.accounts = AccountManager(store: credentials, registry: providers, defaults: space.defaults)
        self.worker = WorkerClient(store: credentials, defaults: space.defaults)
        let sessionStore = KeychainStore(service: space.kind == .uiTests ? space.keychainService : AccountSpace.sessionKeychainService)
        #if DEBUG
        let sync = SyncService(store: TestHooks.sessionTest ? FileCredentialStore.session : sessionStore,
                               tokens: Self.sessionTokens(sessionStore), space: space)
        #else
        let sync = SyncService(store: sessionStore, tokens: Self.sessionTokens(sessionStore), space: space)
        #endif
        self.sync = sync
        self.beta = BetaGate(sync: sync)
        self.rules = RulesUnlocker(sync: sync)
        self.plugins = PluginStore(directory: space.directory)
        let connectors = ConnectorStore(directory: space.directory, keychainService: space.keychainService)
        self.connectors = connectors
        self.vault = VaultSync(store: vaulted, sync: sync, defaults: space.defaults,
                               connectorIDs: { [weak connectors] in connectors?.connectors.map(\.id) ?? [] })
        connectors.onTokenChange = { [weak vaulted] name, data in vaulted?.notify(name, data) }
        self.sync.linkedSettings = settings
        // Back online after failed requests: load what the account needs again (chats sync by themselves).
        sync.onRecovered = { [weak self] in Task { await self?.reloadAccountData() } }
        Haptics.enabled = settings.data.hapticsEnabled
        isLocked = settings.data.faceIDEnabled
        accounts.onChange = { [weak self] in await self?.refreshModels() }
        // An answer that finishes in the chat on screen is already read (no "unread" dot).
        BackgroundTaskManager.shared.isVisible = { [weak self] id in
            guard let self else { return false }
            return self.selectedThreadID == id && self.sidebarDestination == .chats
                && UIApplication.shared.applicationState == .active
        }
    }

    /// One token holder per Keychain service for the whole app: switching the account space must not renew twice.
    private static var tokenHolders: [String: SessionTokens] = [:]
    private static func sessionTokens(_ keychain: KeychainStore) -> SessionTokens {
        if let t = tokenHolders[keychain.service] { return t }
        var store: CredentialStore = keychain
        #if DEBUG
        if TestHooks.sessionTest { store = FileCredentialStore.session }
        #endif
        let t = SessionTokens(store: store, accessKey: SyncService.tokenKey, refreshKey: SyncService.refreshKey,
                              isLocked: { ($0 as? KeychainError)?.isLocked == true })
        tokenHolders[keychain.service] = t
        return t
    }

    /// Beta access and role, API keys, provider connections and running work of the account.
    func reloadAccountData() async {
        await beta.refresh()
        await vault.restoreIfStale()
        await accounts.refreshStatuses()
        resumeInterruptedChats()
    }

    /// Stops everything of this state before another account's state takes over.
    func shutdown() {
        (credentials as? VaultedCredentialStore)?.onChange = nil
        connectors.onTokenChange = nil
        discardAllChats()
        sync.stop()
        accounts.onChange = nil
    }

    func bootstrap() async {
        await accounts.bootstrap()
        await refreshModels()
    }

    /// Loads the models actually available from all connected providers.
    func refreshModels() async {
        isLoadingModels = true
        defer { isLoadingModels = false }
        let result = await providers.discoverModels()
        var all = result.models
        // Own model IDs: available for every connected mode of that provider, even if the
        // (custom) endpoint has no model list.
        let connected = accounts.accounts.filter { if case .connected = $0.status { return true } else { return false } }
        for (raw, ids) in settings.data.customModelIDs ?? [:] {
            guard let provider = ProviderID(rawValue: raw) else { continue }
            let modes = Set(connected.filter { $0.provider == provider }.map(\.mode))
            for mode in modes {
                for slug in EndpointURL.modelIDs(ids) where !all.contains(where: { $0.provider == provider && $0.accessMode == mode && $0.slug == slug }) {
                    all.append(CapabilityRegistry.shared.model(slug: slug, displayName: slug, provider: provider, accessMode: mode))
                }
            }
        }
        // Thinking levels the user entered for a model of their own server.
        for i in all.indices {
            if let levels = settings.data.thinkingOverrides?[all[i].id] { all[i].thinking = ThinkingSupport(levels.compactMap(ReasoningEffort.init(rawValue:))) }
        }
        models = all
        modelErrors = result.failures
    }

    /// Models that may be used right now (API models only with consent).
    var usableModels: [AIModel] {
        models.filter { $0.accessMode == .subscription || settings.data.apiApproved.contains($0.provider) }
    }

    func model(id: String) -> AIModel? { models.first { $0.id == id } }

    var hasAnyConnection: Bool { !models.isEmpty }
}
