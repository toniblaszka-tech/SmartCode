import Foundation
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
    let plugins = PluginStore()
    let connectors = ConnectorStore()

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

    func openThread(_ id: UUID?) {
        selectedThreadID = id
        chatSessionID = UUID()
        sidebarDestination = .chats
    }
    var sidebarDestination: SidebarDestination = .chats

    enum SidebarDestination: Hashable { case chats, projects, agents, work, archived, tools }

    init(inMemory: Bool = false) {
        let settings = AppSettings(defaults: inMemory ? UserDefaults(suiteName: "smartcode.uitests")! : .standard)
        self.settings = settings
        let credentials: CredentialStore = KeychainStore(service: inMemory ? "app.smartcode.uitests" : "app.smartcode.credentials")
        self.credentials = credentials
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let usage = UsageManager(persistURL: inMemory ? nil : support.appendingPathComponent("usage.json"))
        let providers = ProviderRegistry()
        self.providers = providers
        self.usage = usage
        self.engine = SmartEngine(registry: providers, usage: usage)
        self.accounts = AccountManager(store: credentials, registry: providers)
        self.worker = WorkerClient(store: credentials)
        self.sync = SyncService(store: credentials)
        Haptics.enabled = settings.data.hapticsEnabled
        isLocked = settings.data.faceIDEnabled
        accounts.onChange = { [weak self] in await self?.refreshModels() }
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
        models = result.models
        modelErrors = result.failures
    }

    /// Models that may be used right now (API models only with consent).
    var usableModels: [AIModel] {
        models.filter { $0.accessMode == .subscription || settings.data.apiApproved.contains($0.provider) }
    }

    func model(id: String) -> AIModel? { models.first { $0.id == id } }

    var hasAnyConnection: Bool { !models.isEmpty }
}
