import Foundation

/// Research depth. Page numbers are configurable upper limits, never targets: the engine stops
/// earlier as soon as the sources answer the question reliably.
public enum ResearchMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case auto, quick, standard, deep, ultra
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return String(localized: "Auto")
        case .quick: return String(localized: "Quick Search")
        case .standard: return String(localized: "Standard Search")
        case .deep: return String(localized: "DeepSearch")
        case .ultra: return String(localized: "Ultra DeepSearch")
        }
    }

    public var icon: String {
        switch self {
        case .auto: return "wand.and.stars"
        case .quick: return "hare"
        case .standard: return "magnifyingglass"
        case .deep: return "globe.europe.africa"
        case .ultra: return "network"
        }
    }

    /// Default upper limit of web pages per research task.
    public var pageCap: Int {
        switch self {
        case .quick: return 20
        case .standard, .auto: return 100
        case .deep: return 1_000
        case .ultra: return 10_000
        }
    }

    public var maxRounds: Int {
        switch self { case .quick: return 1; case .standard, .auto: return 2; case .deep: return 4; case .ultra: return 6 }
    }

    public var queriesPerRound: Int {
        switch self { case .quick: return 3; case .standard, .auto: return 6; case .deep: return 12; case .ultra: return 24 }
    }

    /// How many result pages to request per query (provider page size × pages).
    public var searchPagesPerQuery: Int {
        switch self { case .quick: return 1; case .standard, .auto: return 1; case .deep: return 3; case .ultra: return 6 }
    }

    public var linkDepth: Int {
        switch self { case .quick: return 0; case .standard, .auto: return 1; case .deep: return 2; case .ultra: return 3 }
    }

    /// Passages handed to the synthesis model (keeps token use bounded regardless of page count).
    public var synthesisPassages: Int {
        switch self { case .quick: return 14; case .standard, .auto: return 32; case .deep: return 60; case .ultra: return 90 }
    }

    /// Independent domains per sub-question that count as "enough" for an early finish.
    public var minDomainsPerQuestion: Int {
        switch self { case .quick: return 2; case .standard, .auto: return 3; case .deep: return 4; case .ultra: return 6 }
    }

    /// Default time limit in seconds.
    public var defaultSeconds: Int {
        switch self { case .quick: return 90; case .standard, .auto: return 300; case .deep: return 1_200; case .ultra: return 3_600 }
    }

    /// Order of depth (auto counts as standard).
    public var rank: Int {
        switch self { case .quick: return 0; case .standard, .auto: return 1; case .deep: return 2; case .ultra: return 3 }
    }

    /// Searches per round through the AI provider's own web search tool (each one is a model request).
    public var modelSearchesPerRound: Int {
        switch self { case .quick: return 2; case .standard, .auto: return 3; case .deep: return 5; case .ultra: return 8 }
    }

    /// Whether this mode should run on the Worker Server when one is connected.
    public var prefersServer: Bool { self == .deep || self == .ultra }
}

public struct ResearchLimits: Codable, Sendable, Equatable {
    public var maxPages: Int
    public var maxSeconds: Int
    /// Upper limit for model tokens used by planning, analysis and fact-checking (synthesis is limited separately).
    public var maxTokens: Int?
    public var maxCostUSD: Double?

    public init(maxPages: Int, maxSeconds: Int, maxTokens: Int? = nil, maxCostUSD: Double? = nil) {
        self.maxPages = maxPages; self.maxSeconds = maxSeconds; self.maxTokens = maxTokens; self.maxCostUSD = maxCostUSD
    }

    public static func defaults(for mode: ResearchMode) -> ResearchLimits {
        ResearchLimits(maxPages: mode.pageCap, maxSeconds: mode.defaultSeconds)
    }
}

public enum ResearchPhase: String, Codable, Sendable {
    case planning, searching, fetching, analyzing, factChecking, synthesizing, done, paused, cancelled, failed

    public var title: String {
        switch self {
        case .planning: return String(localized: "Planning research")
        case .searching: return String(localized: "Searching the web")
        case .fetching: return String(localized: "Reading pages")
        case .analyzing: return String(localized: "Analysing content")
        case .factChecking: return String(localized: "Checking facts")
        case .synthesizing: return String(localized: "Writing the answer")
        case .done: return String(localized: "Research finished")
        case .paused: return String(localized: "Paused")
        case .cancelled: return String(localized: "Cancelled")
        case .failed: return String(localized: "Research failed")
        }
    }
}

public enum ResearchAgentRole: String, Codable, Sendable, CaseIterable {
    case manager, search, crawler, analysis, factCheck, sourceReview, synthesis, visualization

    public var title: String {
        switch self {
        case .manager: return String(localized: "Research Manager")
        case .search: return String(localized: "Search Agent")
        case .crawler: return String(localized: "Crawler Workers")
        case .analysis: return String(localized: "Analysis Agent")
        case .factCheck: return String(localized: "Fact-Checking Agent")
        case .sourceReview: return String(localized: "Source Review Agent")
        case .synthesis: return String(localized: "Synthesis Agent")
        case .visualization: return String(localized: "Visualization Agent")
        }
    }

    public var icon: String {
        switch self {
        case .manager: return "person.crop.rectangle.stack"
        case .search: return "magnifyingglass"
        case .crawler: return "arrow.down.doc"
        case .analysis: return "chart.bar.doc.horizontal"
        case .factCheck: return "checkmark.seal"
        case .sourceReview: return "star.leadinghalf.filled"
        case .synthesis: return "text.alignleft"
        case .visualization: return "chart.pie"
        }
    }
}

public enum SourceTier: String, Codable, Sendable, CaseIterable {
    case official, scientific, reputable, general, low

    public var title: String {
        switch self {
        case .official: return String(localized: "Official")
        case .scientific: return String(localized: "Scientific")
        case .reputable: return String(localized: "Reputable")
        case .general: return String(localized: "General")
        case .low: return String(localized: "Low reliability")
        }
    }
}

public struct ResearchSource: Codable, Sendable, Identifiable, Hashable {
    /// Citation number: the answer cites it as [S<id>].
    public var id: Int
    public var url: String
    public var title: String
    public var publisher: String
    public var published: String?
    public var accessed: Date
    public var quality: Double
    public var tier: SourceTier
    public var relevance: Double
    /// Number of independent domains with matching statements.
    public var corroboration: Int
    public var language: String?
    public var kind: String

    public init(id: Int, url: String, title: String, publisher: String, published: String?, accessed: Date, quality: Double,
                tier: SourceTier, relevance: Double, corroboration: Int, language: String?, kind: String) {
        self.id = id; self.url = url; self.title = title; self.publisher = publisher; self.published = published
        self.accessed = accessed; self.quality = quality; self.tier = tier; self.relevance = relevance
        self.corroboration = corroboration; self.language = language; self.kind = kind
    }
}

public struct ResearchPassage: Codable, Sendable, Hashable {
    public var sourceID: Int
    public var text: String
    public var score: Double
    public init(sourceID: Int, text: String, score: Double) { self.sourceID = sourceID; self.text = text; self.score = score }
}

public struct ResearchClaim: Codable, Sendable, Hashable, Identifiable {
    public enum Status: String, Codable, Sendable { case confirmed, single, disputed, outdated, unverified }
    public var id: Int
    public var text: String
    public var status: Status
    public var supporting: [Int]
    public var contradicting: [Int]
    public var note: String?
}

public struct ResearchStep: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var agent: ResearchAgentRole
    public var title: String
    public var detail: String?
    public var at: Date
    public var done: Bool

    public init(agent: ResearchAgentRole, title: String, detail: String? = nil, done: Bool = true, at: Date = Date()) {
        self.id = UUID(); self.agent = agent; self.title = title; self.detail = detail; self.at = at; self.done = done
    }
}

/// Live state shown in the chat. Every number comes from real work done by the engine/backend.
public struct ResearchProgress: Codable, Sendable, Equatable {
    public var question: String
    public var mode: ResearchMode
    public var phase: ResearchPhase
    public var startedAt: Date
    public var finishedAt: Date?
    public var maxPages: Int
    public var discovered = 0
    public var fetched = 0
    public var failed = 0
    public var skipped = 0
    public var duplicates = 0
    public var analyzed = 0
    public var used = 0
    public var queries = 0
    public var activeWorkers = 0
    public var activeAgents: [ResearchAgentRole] = []
    public var etaSeconds: Double?
    public var tokens: Int?
    public var costUSD: Double?
    public var current: [String] = []
    public var steps: [ResearchStep] = []
    public var subQuestions: [String] = []
    public var sources: [ResearchSource] = []
    public var claims: [ResearchClaim] = []
    public var runsOnServer = false
    public var searchProviders: [String] = []
    public var note: String?
    public var stopReason: String?
    /// Status per search source (optional so answers from older builds still decode).
    public var providerStatus: [ResearchProviderStatus]?
    /// Searches that were actually sent ("provider: query").
    public var executedQueries: [String]?
    /// Set when the research failed for a technical reason (never shown as "nothing found").
    public var failure: String?
    /// The answering model searched the web itself (original Deep Research); engine counters are not used.
    public var nativeSearch: Bool?

    public init(question: String, mode: ResearchMode, maxPages: Int, startedAt: Date = Date()) {
        self.question = question; self.mode = mode; self.maxPages = maxPages; self.startedAt = startedAt; self.phase = .planning
    }

    public var elapsed: TimeInterval { (finishedAt ?? Date()).timeIntervalSince(startedAt) }
    public var isRunning: Bool { ![.done, .cancelled, .failed].contains(phase) }

    public mutating func log(_ agent: ResearchAgentRole, _ title: String, detail: String? = nil) {
        steps.append(ResearchStep(agent: agent, title: title, detail: detail))
        if steps.count > 300 { steps.removeFirst(steps.count - 300) }
    }

    public func encoded() -> String? {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    public static func decode(_ raw: String?) -> ResearchProgress? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try? d.decode(ResearchProgress.self, from: data)
    }
}

/// Final evidence for the synthesis step.
public struct ResearchResult: Sendable {
    public var progress: ResearchProgress
    public var passages: [ResearchPassage]
    public var sources: [ResearchSource] { progress.sources }
}

/// Model access for the research agents (planning, gap analysis, fact-checking).
/// The app routes these calls through the normal provider stack, cost limits included.
public protocol ResearchLLM: Sendable {
    func complete(system: String, user: String, maxOutputTokens: Int) async throws -> ResearchLLMReply
}

public struct ResearchLLMReply: Sendable {
    public var text: String
    public var tokens: Int
    public var costUSD: Double?
    public init(text: String, tokens: Int, costUSD: Double?) { self.text = text; self.tokens = tokens; self.costUSD = costUSD }
}

/// Optional on-device helpers supplied by the app.
public protocol DocumentTextExtractor: Sendable {
    func text(fromPDF data: Data) -> (text: String, title: String?)?
}

public protocol TextEmbedder: Sendable {
    func embed(_ text: String, language: String?) -> [Double]?
}

public struct CachedPage: Codable, Sendable {
    public var url: String
    public var title: String
    public var text: String
    public var published: String?
    public var language: String?
    public var links: [String]
    public var kind: String
    public var fetchedAt: Date
    public init(url: String, title: String, text: String, published: String?, language: String?, links: [String], kind: String, fetchedAt: Date) {
        self.url = url; self.title = title; self.text = text; self.published = published; self.language = language
        self.links = links; self.kind = kind; self.fetchedAt = fetchedAt
    }
}

public protocol ResearchContentCache: Sendable {
    func page(for key: String) async -> CachedPage?
    func store(_ page: CachedPage, for key: String) async
}

public actor MemoryResearchCache: ResearchContentCache {
    private var pages: [String: CachedPage] = [:]
    private var order: [String] = []
    private let limit: Int
    public init(limit: Int = 2_000) { self.limit = limit }
    public func page(for key: String) async -> CachedPage? { pages[key] }
    public func store(_ page: CachedPage, for key: String) async {
        if pages[key] == nil { order.append(key) }
        pages[key] = page
        if order.count > limit { pages[order.removeFirst()] = nil }
    }
}


/// One search source during a research: real counters and the last error category.
public struct ResearchProviderStatus: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var role: SearchProviderRole
    public var state: ProviderState
    public var queries: Int
    public var hits: Int
    public var lastHTTPStatus: Int?
    public var lastError: String?
    public init(id: String, name: String, role: SearchProviderRole) {
        self.id = id; self.name = name; self.role = role; self.state = .waiting; self.queries = 0; self.hits = 0
    }
}

/// What kind of research a question needs (detected from the wording, refined by the planner).
public struct ResearchTopics: Codable, Sendable, Equatable {
    public var historical = false
    public var scientific = false
    public var news = false
    public var technical = false
    public var local = false
    public init() {}
}

/// Detailed technical log of one research for Developer Tools › DeepSearch diagnostics.
/// Contains URLs, queries and status codes – never API keys or other credentials.
public struct ResearchDiagnostics: Codable, Sendable, Equatable, Identifiable {
    public struct QueryLog: Codable, Sendable, Equatable {
        public var provider: String
        public var query: String
        public var language: String?
        public var page: Int
        public var httpStatus: Int?
        public var hits: Int
        public var newURLs: Int
        public var error: String?
        public var milliseconds: Int
    }
    public struct FetchLog: Codable, Sendable, Equatable {
        public var url: String
        public var status: Int?
        public var ok: Bool
        public var reason: String?
        public var milliseconds: Int
    }
    public struct FilterLog: Codable, Sendable, Equatable {
        public var url: String
        public var reason: String
    }

    public var id: UUID
    public var question: String
    public var mode: ResearchMode
    public var startedAt: Date
    public var finishedAt: Date?
    public var providers: [ResearchProviderStatus] = []
    public var queries: [QueryLog] = []
    public var found: [String] = []
    public var fetches: [FetchLog] = []
    public var filtered: [FilterLog] = []
    public var errors: [String] = []
    public var activeAgents: [ResearchAgentRole] = []
    public var activeWorkers = 0
    public var tokens = 0
    public var costUSD = 0.0

    public init(question: String, mode: ResearchMode, startedAt: Date) {
        self.id = UUID(); self.question = question; self.mode = mode; self.startedAt = startedAt
    }

    mutating func add(fetch: FetchLog) { fetches.append(fetch); if fetches.count > 1_500 { fetches.removeFirst(fetches.count - 1_500) } }
    mutating func add(filter: FilterLog) { filtered.append(filter); if filtered.count > 1_500 { filtered.removeFirst(filtered.count - 1_500) } }
    mutating func add(found url: String) { if found.count < 2_000 { found.append(url) } }
    mutating func add(error: String) { errors.append(error); if errors.count > 300 { errors.removeFirst() } }
}
