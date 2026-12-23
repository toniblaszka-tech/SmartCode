import Foundation
import Observation
import SmartCodeKit

enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return String(localized: "Automatic")
        case .light: return String(localized: "Light")
        case .dark: return String(localized: "Dark")
        }
    }
}

/// All user settings. Persisted as JSON in UserDefaults (no secrets — those live in the Keychain).
struct SettingsData: Codable, Equatable {
    // Account / profile
    var profileName = ""
    // Look (optional so older saved settings still decode)
    var themeID: String? = nil
    var customTheme: AppTheme? = nil
    var completedTutorials: [String]? = nil
    // Prompt Intelligence (optional so older saved settings still decode; default Auto)
    var promptModeRaw: String? = nil
    var promptCustomInstructions: String? = nil
    var promptConfirm: Bool? = nil
    /// Own model IDs per provider (raw value → "id1, id2"), added to the model list.
    var customModelIDs: [String: String]? = nil
    /// Serif reading font for answers. nil = off (calm sans, as in Claude).
    var readingSerif: Bool? = nil

    var promptMode: PromptMode {
        get { promptModeRaw.flatMap(PromptMode.init(rawValue:)) ?? .auto }
        set { promptModeRaw = newValue.rawValue }
    }
    // AI
    var apiApproved: Set<ProviderID> = []        // explicit consent for paid API usage
    var excludedProviders: Set<ProviderID> = []
    var preferSubscription = true
    var speedBias = 0.0
    var showRoutingExplanation = true
    var costLimits = CostLimits()
    var maxParallelAgents = 3
    var maxAgentTasks = 12
    var memoryEnabled = false                     // opt-in
    var personalInstructions = ""
    var favoriteModelIDs: [String] = []
    var recentModelIDs: [String] = []
    var defaultSelection = "auto"
    // Application
    var appearance: AppearanceMode = .system
    var hapticsEnabled = true
    var speechRate: Float = 0.5
    var voiceIdentifier: String?
    var autoSpeakResponses = false
    /// "realtime" (natural OpenAI voice, needs API key) or "device" (iPhone voice). Optional so older
    /// saved settings still decode.
    var voiceEngine: String?
    var realtimeVoice: String?
    /// Thinking effort ("low" … "max"); nil = Auto (SmartCode decides). Optional for older saved settings.
    /// Since the level is chosen per model: the starting value for models without a choice of their own.
    var reasoningEffortRaw: String?
    /// Thinking level per model (model ID → level or "auto").
    var thinkingByModel: [String: String]? = nil
    /// Performance level of SmartCode's automatic selection (`SmartTier`).
    var smartTierRaw: String? = nil
    /// Levels the user says an own model supports (model ID → levels).
    var thinkingOverrides: [String: [String]]? = nil
    var notificationsEnabled = false
    /// Notification kinds the user turned off ("answer", "research", "file", "coding").
    var notificationsOff: [String]? = nil
    /// Run OpenAI API answers as server-side background jobs (resumable). nil = on.
    var backgroundJobs: Bool? = nil
    // Security
    var faceIDEnabled = false
    // Dynamic UI (charts, tables … in answers). nil = on.
    var dynamicUIEnabled: Bool? = nil
    // DeepSearch (all optional so older saved settings still decode)
    var researchModeRaw: String? = nil
    var researchProvider: String? = nil
    var researchSearXNGURL: String? = nil
    /// Explicit consent that searches with the user's Brave/Tavily key are billed by that provider.
    var researchPaidSearchApproved: Bool? = nil
    var researchPublicDatabases: Bool? = nil
    /// Internet Archive (historical documents). nil = on.
    var researchArchives: Bool? = nil
    /// The AI provider's own web search as a source. nil = on.
    var researchModelSearch: Bool? = nil
    /// Normal chat: the model may use its provider's native web search tool on its own (as before DeepSearch 2.0
    /// for Deep Research). nil = on for plan/subscription access.
    var autoWebSearch: Bool? = nil
    /// Explicit consent that automatic web searches with an API key are billed per search by the provider. nil = off.
    var autoWebSearchAPI: Bool? = nil
    /// Run SmartCode's own multi-step research engine in addition to the model's web search (experimental). nil = off.
    var researchEngineSupplement: Bool? = nil
    /// 3D Studio: geometry detail (low/medium/high). nil = medium.
    var scene3DQuality: String? = nil
    /// External 3D services the user allowed to bill their own key (explicit consent per provider).
    var scene3DPaidApproved: [String]? = nil
    /// Blender AI: model that writes the scripts (nil = Auto), quality (draft/standard/high), time limit per run.
    var blenderModelID: String? = nil
    var blenderQuality: String? = nil
    var blenderRenderQuality: String? = nil
    var blenderMaxSeconds: Int? = nil
    var researchUseServer: Bool? = nil
    var researchFollowLinks: Bool? = nil
    var researchMaxMinutes: Int? = nil
    var researchMaxPages: [String: Int]? = nil
    var researchMaxTokens: Int? = nil
    var researchMaxCostUSD: Double? = nil
    var researchConcurrency: Int? = nil
    // Advanced
    var workerServerURL = ""
    var developerMode = false
    var hasCompletedOnboarding = false
}

@Observable
@MainActor
final class AppSettings {
    static let defaultsKey = "smartcode.settings.v1"
    private let defaults: UserDefaults

    var data: SettingsData {
        didSet { save() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        data = Self.load(from: defaults)
    }

    nonisolated static func load(from defaults: UserDefaults) -> SettingsData {
        guard let raw = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(SettingsData.self, from: raw) else { return SettingsData() }
        return decoded
    }

    private func save() {
        if let raw = try? JSONEncoder().encode(data) { defaults.set(raw, forKey: Self.defaultsKey) }
    }

    func reset() {
        data = SettingsData()
    }

    var routingPreferences: RoutingPreferences {
        var p = RoutingPreferences()
        p.preferSubscription = data.preferSubscription
        p.apiApprovedProviders = data.apiApproved
        p.excludedProviders = data.excludedProviders
        p.speedBias = data.speedBias
        return p
    }

    var orchestratorLimits: OrchestratorLimits {
        var l = OrchestratorLimits()
        l.maxParallel = data.maxParallelAgents
        l.maxTasks = data.maxAgentTasks
        l.costLimitUSD = data.costLimits.perAgentRunUSD ?? 2
        return l
    }

    func noteRecent(_ modelID: String) {
        var r = data.recentModelIDs.filter { $0 != modelID }
        r.insert(modelID, at: 0)
        data.recentModelIDs = Array(r.prefix(6))
    }

    func toggleFavorite(_ modelID: String) {
        if data.favoriteModelIDs.contains(modelID) { data.favoriteModelIDs.removeAll { $0 == modelID } }
        else { data.favoriteModelIDs.append(modelID) }
    }
}

/// Thread-safe consent check used by providers (reads persisted settings).
struct PersistedConsent: APIConsentChecking {
    func isAPIUsageApproved(for provider: ProviderID) async -> Bool {
        AppSettings.load(from: .standard).apiApproved.contains(provider)
    }
}
