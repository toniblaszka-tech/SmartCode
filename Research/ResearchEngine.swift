import Foundation

public struct ResearchQuery: Codable, Sendable, Hashable {
    public var text: String
    public var language: String?
    public init(text: String, language: String?) { self.text = text; self.language = language }
}

public struct ResearchConfiguration: Sendable {
    public var mode: ResearchMode
    public var limits: ResearchLimits
    /// Languages for queries, e.g. ["de", "en"].
    public var languages: [String]
    public var followLinks: Bool
    public var maxConcurrentFetches: Int
    /// Minimum pause between two requests to the same host (seconds).
    public var minHostInterval: Double
    public var now: Date
    /// Auto mode: the planner may raise the depth (never lower it) with a stated reason.
    public var autoDepth: Bool
    /// Limits the user set explicitly (kept when the depth changes).
    public var userLimits: Bool
    public var topics: ResearchTopics
    /// Watchdog: searches stop after this long without a new URL or page read.
    public var stallSeconds: TimeInterval = 75

    public init(mode: ResearchMode, limits: ResearchLimits, languages: [String], followLinks: Bool = true,
                maxConcurrentFetches: Int = 6, minHostInterval: Double = 1.0, now: Date = Date(),
                autoDepth: Bool = false, userLimits: Bool = false, topics: ResearchTopics = ResearchTopics()) {
        self.mode = mode; self.limits = limits; self.languages = languages; self.followLinks = followLinks
        self.maxConcurrentFetches = maxConcurrentFetches; self.minHostInterval = minHostInterval; self.now = now
        self.autoDepth = autoDepth; self.userLimits = userLimits; self.topics = topics
    }
}

/// Pause / cancel switch shared between the UI and a running research.
public actor ResearchControl {
    public private(set) var isPaused = false
    public private(set) var isCancelled = false
    public init() {}
    public func pause() { isPaused = true }
    public func resume() { isPaused = false }
    public func cancel() { isCancelled = true; isPaused = false }
    func waitIfPaused() async {
        while isPaused && !isCancelled { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
}

public struct FetchedPage: Sendable {
    public var url: URL
    public var status: Int
    public var contentType: String
    public var data: Data
    public var retryAfter: Double?
    public init(url: URL, status: Int, contentType: String, data: Data, retryAfter: Double? = nil) {
        self.url = url; self.status = status; self.contentType = contentType; self.data = data; self.retryAfter = retryAfter
    }
}

public protocol PageFetcher: Sendable {
    func fetch(_ url: URL) async throws -> FetchedPage
}

/// Fetches public pages with an honest user agent, no cookies, size and type limits.
public struct HTTPPageFetcher: PageFetcher {
    let transport: HTTPTransport
    public static let maxBytes = 6 * 1024 * 1024
    public init(transport: HTTPTransport) { self.transport = transport }

    public func fetch(_ url: URL) async throws -> FetchedPage {
        var r = URLRequest(url: url)
        r.setValue(researchUserAgent, forHTTPHeaderField: "User-Agent")
        r.setValue("text/html,application/xhtml+xml,application/pdf;q=0.9,text/plain;q=0.8", forHTTPHeaderField: "Accept")
        r.setValue("de,en;q=0.8,*;q=0.5", forHTTPHeaderField: "Accept-Language")
        r.httpShouldHandleCookies = false
        r.timeoutInterval = 20
        let (data, response) = try await transport.data(for: r)
        let type = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        return FetchedPage(url: response.url ?? url, status: response.statusCode, contentType: type,
                           data: data.count > Self.maxBytes ? Data() : data,
                           retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap { Double($0) })
    }
}

/// Large researches can run on the Worker Server; the app implements this with WorkerClient.
public protocol RemoteResearchCrawler: Sendable {
    func crawl(_ request: RemoteCrawlRequest, control: ResearchControl,
               onProgress: @escaping @Sendable (RemoteCrawlProgress) -> Void) async throws -> RemoteCrawlResult
}

public struct RemoteCrawlRequest: Codable, Sendable {
    public var question: String
    public var subQuestions: [String]
    public var queries: [ResearchQuery]
    public var maxPages: Int
    public var maxSeconds: Int
    public var maxRounds: Int
    public var linkDepth: Int
    public var minDomains: Int
    public var searchPagesPerQuery: Int
}

public struct RemoteCrawlProgress: Codable, Sendable {
    public var phase: String
    public var discovered: Int
    public var fetched: Int
    public var failed: Int
    public var skipped: Int
    public var duplicates: Int
    public var analyzed: Int
    public var queries: Int
    public var activeWorkers: Int
    public var current: [String]
    public var step: String?
    public var providers: [String]?
    public var providerStatus: [RemoteProviderStatus]?
}

public struct RemoteProviderStatus: Codable, Sendable {
    public var id: String
    public var name: String
    public var state: String
    public var queries: Int
    public var hits: Int
    public var lastHTTPStatus: Int?
    public var lastError: String?
}

public struct RemoteDocument: Codable, Sendable {
    public var url: String
    public var title: String
    public var published: String?
    public var language: String?
    public var kind: String
    public var textLength: Int
    public var passages: [String]
}

public struct RemoteCrawlResult: Codable, Sendable {
    public var documents: [RemoteDocument]
    public var progress: RemoteCrawlProgress
    public var stopReason: String?
}

/// DeepSearch 2.0. A Research Manager plans the task; Search Agents query official search APIs and
/// public databases; Crawler Workers fetch allowed pages in parallel (robots.txt, per-host pacing,
/// retries, size limits, no private networks); the Analysis Agent ranks passages locally (BM25, optional
/// on-device embeddings) and asks for follow-up searches only where coverage is thin; the Source Review
/// Agent rates every source; the Fact-Checking Agent compares statements across independent domains.
/// Only the best passages reach the synthesis model, so cost does not grow with the page count.
public actor ResearchEngine {
    struct Item { var url: URL; var key: String; var host: String; var priority: Double; var depth: Int }

    struct Passage { var text: String; var terms: [String]; var termSet: Set<String> }

    struct Doc {
        var url: URL
        var title: String
        var host: String
        var domain: String
        var published: String?
        var language: String?
        var kind: String
        var assessment: SourceReview.Assessment
        var passages: [Passage]
        var textLength: Int
    }

    enum Next { case item(Item), wait(Double), empty }

    let question: String
    let context: String?
    let providers: [WebSearchProvider]
    let fetcher: PageFetcher
    let llm: ResearchLLM?
    let pdf: DocumentTextExtractor?
    let embedder: TextEmbedder?
    let cache: ResearchContentCache
    let remote: RemoteResearchCrawler?
    public let control: ResearchControl
    var config: ResearchConfiguration
    let onProgress: @Sendable (ResearchProgress) -> Void
    let onDiagnostics: (@Sendable (ResearchDiagnostics) -> Void)?

    var progress: ResearchProgress
    var frontier: [Item] = []
    var seen = Set<String>()
    var docs: [Doc] = []
    var simhashes: [UInt64] = []
    var corpus = TextAnalysis.Corpus()
    var queryTerms: [String] = []
    var subQuestionTerms: [[String]] = []
    var robots: [String: RobotsRules] = [:]
    var hostNext: [String: Date] = [:]
    var hostCount: [String: Int] = [:]
    var concurrency: Int
    var active = 0
    /// Search stage still running (fetch workers wait for more URLs instead of finishing).
    var searching = false
    var stopSearching = false
    var lastProgressAt = Date()
    var watchdogReason: String?
    var lastEmit = Date.distantPast
    var fetchLog: [(at: Date, ok: Bool, seconds: Double)] = []
    var tokensUsed = 0
    var costUsed = 0.0
    var usedQueries = Set<String>()
    var providerStatus: [String: ResearchProviderStatus] = [:]
    var rateLimitedUntil: [String: Date] = [:]
    var fetchFailures: [String: Int] = [:]
    var diag: ResearchDiagnostics
    var recentNovelty: [Bool] = []
    var deadline: Date
    var injectionFlags = 0

    public init(question: String, context: String? = nil, providers: [WebSearchProvider], fetcher: PageFetcher,
                llm: ResearchLLM?, pdf: DocumentTextExtractor? = nil, embedder: TextEmbedder? = nil,
                cache: ResearchContentCache = MemoryResearchCache(), remote: RemoteResearchCrawler? = nil,
                control: ResearchControl = ResearchControl(), config: ResearchConfiguration,
                onDiagnostics: (@Sendable (ResearchDiagnostics) -> Void)? = nil,
                onProgress: @escaping @Sendable (ResearchProgress) -> Void) {
        self.question = question
        self.context = context
        self.providers = providers
        self.fetcher = fetcher
        self.llm = llm
        self.pdf = pdf
        self.embedder = embedder
        self.cache = cache
        self.remote = remote
        self.control = control
        self.config = config
        self.onProgress = onProgress
        self.onDiagnostics = onDiagnostics
        self.diag = ResearchDiagnostics(question: question, mode: config.mode, startedAt: config.now)
        self.concurrency = max(1, min(config.maxConcurrentFetches, 4))
        self.deadline = config.now.addingTimeInterval(TimeInterval(config.limits.maxSeconds))
        var p = ResearchProgress(question: question, mode: config.mode, maxPages: config.limits.maxPages, startedAt: config.now)
        p.runsOnServer = remote != nil
        p.searchProviders = providers.map(\.displayName)
        p.providerStatus = providers.map { ResearchProviderStatus(id: $0.id, name: $0.displayName, role: $0.role) }
        self.progress = p
    }

    // MARK: Run

    public func run() async -> ResearchResult {
        progress.activeAgents = [.manager]
        progress.log(.manager, String(localized: "Research started (\(config.mode.title), up to \(config.limits.maxPages) pages)"))
        let available = providers.map(\.displayName).joined(separator: ", ")
        progress.log(.manager, String(localized: "Search sources: \(available.isEmpty ? "–" : available)"))
        emit(force: true)

        // 1. Research Manager: plan (and, in Auto mode, the depth the question needs).
        let plan = await makePlan()
        progress.subQuestions = plan.subQuestions
        queryTerms = TextAnalysis.tokens(question + " " + plan.subQuestions.joined(separator: " "))
        subQuestionTerms = plan.subQuestions.map(TextAnalysis.tokens).filter { !$0.isEmpty }
        if subQuestionTerms.isEmpty { subQuestionTerms = [TextAnalysis.tokens(question)] }
        progress.log(.manager, String(localized: "Split into \(plan.subQuestions.count) sub-questions, \(plan.queries.count) searches"),
                     detail: plan.subQuestions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        emit(force: true)

        if let remote {
            if !(await runRemote(remote, plan: plan)), !(await control.isCancelled) {
                // Fallback: the Worker Server failed – continue on the iPhone instead of reporting "nothing found".
                progress.log(.manager, String(localized: "Continuing the research on the iPhone"))
                progress.runsOnServer = false
                if config.limits.maxPages > 1_000 { config.limits.maxPages = 1_000; progress.maxPages = 1_000 }
                await runLocal(plan: plan)
            }
        } else {
            await runLocal(plan: plan)
        }
        for id in providerStatus.keys where providerStatus[id]?.state == .waiting { providerStatus[id]?.state = .skipped }
        syncStatus()

        if await control.isCancelled {
            progress.phase = .cancelled
            progress.finishedAt = Date()
            progress.activeAgents = []
            progress.activeWorkers = 0
            progress.log(.manager, String(localized: "Research cancelled"))
            emit(force: true)
            return ResearchResult(progress: progress, passages: [])
        }

        // A technical problem is reported as such – never as "nothing found".
        if let failure = technicalFailure() {
            progress.failure = failure
            progress.phase = .failed
            progress.finishedAt = Date()
            progress.activeAgents = []
            progress.activeWorkers = 0
            progress.log(.manager, failure)
            diag.add(error: failure)
            emit(force: true)
            return ResearchResult(progress: progress, passages: [])
        }

        // 3. Source review + ranking, 4. fact check.
        let passages = await selectEvidence()
        await factCheck(passages)
        progress.phase = .synthesizing
        progress.activeAgents = [.synthesis, .visualization]
        progress.activeWorkers = 0
        progress.current = []
        progress.etaSeconds = nil
        emit(force: true)
        return ResearchResult(progress: progress, passages: passages)
    }

    /// Lets the app add the synthesis step's usage and close the research.
    public func snapshot() -> ResearchProgress { progress }
    public func diagnosticsSnapshot() -> ResearchDiagnostics { diag }

    /// Distinguishes "no information" from technical failures (keys, limits, network, timeouts, page downloads).
    func technicalFailure() -> String? {
        let statuses = providers.compactMap { providerStatus[$0.id] }
        let hits = statuses.reduce(0) { $0 + $1.hits }
        if progress.discovered == 0 && hits == 0 && !progress.runsOnServer {
            let failed = statuses.filter { $0.state.isTechnicalFailure }
            let answered = statuses.filter { $0.state == .ok || $0.state == .noResults }
            if !failed.isEmpty && answered.isEmpty {
                return String(localized: "The research failed for technical reasons, not for lack of information: ")
                    + failed.map { "\($0.name): \($0.state.title)" + ($0.lastHTTPStatus.map { " (HTTP \($0))" } ?? "") }.joined(separator: "; ")
            }
            if statuses.isEmpty { return String(localized: "No search source is available.") }
        }
        if progress.discovered > 0 && progress.fetched == 0 && progress.failed > 0 && docs.isEmpty {
            let reasons = fetchFailures.sorted { $0.value > $1.value }.prefix(4).map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
            return String(localized: "Pages were found but none could be downloaded (\(reasons)). Please check the connection and try again.")
        }
        return nil
    }

    // MARK: Planning (Research Manager + Search Agent)

    struct Plan { var subQuestions: [String]; var queries: [ResearchQuery] }

    func makePlan() async -> Plan {
        progress.phase = .planning
        let languages = config.languages.isEmpty ? ["en"] : config.languages
        let count = config.mode.queriesPerRound
        if let llm, canSpend(tokens: 2_500) {
            let user = ResearchPrompts.planUser(question: question, context: context, languages: languages, queryCount: count,
                                                date: SourceReview.dayString(config.now), currentMode: config.mode, autoDepth: config.autoDepth)
            if let reply = await callLLM(llm, system: ResearchPrompts.planSystem, user: user, maxOutput: 1_400),
               let obj = ResearchPrompts.jsonObject(reply) {
                if let topics = obj["topics"] as? [String] {
                    let t = Set(topics.map { $0.lowercased() })
                    if t.contains("historical") { config.topics.historical = true }
                    if t.contains("scientific") { config.topics.scientific = true }
                    if t.contains("news") { config.topics.news = true }
                    if t.contains("technical") { config.topics.technical = true }
                    if t.contains("local") { config.topics.local = true }
                }
                if let depth = (obj["depth"] as? String).flatMap({ ResearchMode(rawValue: $0.lowercased()) }) {
                    raiseDepth(to: depth, reason: (obj["reason"] as? String).map { String($0.prefix(200)) } ?? String(localized: "assessment of the question"))
                }
                let subs = (obj["subQuestions"] as? [String] ?? []).map { String($0.prefix(300)) }.filter { !$0.isEmpty }.prefix(8)
                var queries: [ResearchQuery] = []
                for any in obj["queries"] as? [Any] ?? [] {
                    if let d = any as? [String: Any], let q = (d["q"] ?? d["query"] ?? d["text"]) as? String, !q.isEmpty {
                        queries.append(ResearchQuery(text: String(q.prefix(300)), language: (d["lang"] ?? d["language"]) as? String))
                    } else if let q = any as? String, !q.isEmpty {
                        queries.append(ResearchQuery(text: String(q.prefix(300)), language: languages.first))
                    }
                }
                if !queries.isEmpty {
                    // Keyword form of the question as a safety net (search APIs and Wikipedia prefer keywords).
                    let kw = TextAnalysis.keywords(question, max: 6).joined(separator: " ")
                    if !kw.isEmpty { queries.append(ResearchQuery(text: kw, language: languages.first)) }
                    return Plan(subQuestions: subs.isEmpty ? [question] : Array(subs), queries: Array(queries.prefix(config.mode.queriesPerRound * 2)))
                }
            }
            progress.log(.manager, String(localized: "Planning by model failed – using built-in planning"))
        }
        return ResearchPrompts.heuristicPlan(question: question, languages: languages, count: config.mode.queriesPerRound)
    }

    /// Auto mode only: raises (never lowers) the research depth and its default limits.
    func raiseDepth(to mode: ResearchMode, reason: String) {
        guard config.autoDepth, mode != .auto, mode.rank > config.mode.rank else { return }
        let old = config.mode
        config.mode = mode
        if !config.userLimits {
            config.limits.maxPages = remote == nil && mode == .ultra ? 1_000 : mode.pageCap
            config.limits.maxSeconds = mode.defaultSeconds
            deadline = config.now.addingTimeInterval(TimeInterval(config.limits.maxSeconds))
        }
        progress.mode = mode
        progress.maxPages = config.limits.maxPages
        progress.log(.manager, String(localized: "Depth raised from \(old.title) to \(mode.title): \(reason)"))
        emit(force: true)
    }

    // MARK: Local crawl

    func runLocal(plan: Plan) async {
        var queries = plan.queries
        var rounds = max(1, config.mode.maxRounds)
        var round = 0
        var extensions = 0
        while round < rounds {
            round += 1
            if await control.isCancelled || Date() > deadline { break }
            let maxPages = config.limits.maxPages
            let target = round >= rounds ? maxPages : max(min(maxPages, 10), maxPages * round / rounds)
            // Search and fetch run in parallel: pages found by the first searches are read while others still run.
            searching = true
            stopSearching = false
            lastProgressAt = Date()
            await withTaskGroup(of: Bool.self) { group in
                group.addTask { await self.search(queries, round: round); await self.searchFinished(); return false }
                group.addTask { await self.crawl(until: target); return true }
                group.addTask { await self.watchdog(); return false }
                // When reading is finished (page target, time limit, or nothing left after the watchdog ended the
                // searches), a still hanging search request is cancelled instead of being waited for.
                for await crawlFinished in group where crawlFinished { group.cancelAll() }
            }
            searching = false
            if let reason = watchdogReason { progress.log(.manager, reason); diag.add(error: reason); watchdogReason = nil }
            if await control.isCancelled { return }
            if progress.fetched >= config.limits.maxPages { progress.stopReason = String(localized: "Page limit reached"); break }
            if Date() > deadline { progress.stopReason = String(localized: "Time limit reached"); break }
            // Analysis Agent: enough reliable coverage?
            let coverage = coverageByQuestion()
            let enough = coverage.allSatisfy { $0 >= config.mode.minDomainsPerQuestion }
            let novelty = recentNovelty.isEmpty ? 1 : Double(recentNovelty.filter { $0 }.count) / Double(recentNovelty.count)
            progress.log(.analysis, String(localized: "Round \(round): \(progress.fetched) pages read, coverage per sub-question: \(coverage.map { String($0) }.joined(separator: " / ")) domains"))
            if enough && (novelty < 0.25 || round >= 2) {
                progress.stopReason = String(localized: "Enough independent sources found")
                progress.log(.manager, String(localized: "Stopping early: the sources answer every sub-question"))
                break
            }
            // Not enough yet: extend the research (more rounds, and in Auto mode more depth) while resources remain.
            if round >= rounds {
                let timeLeft = deadline.timeIntervalSinceNow
                guard extensions < 2, timeLeft > 25, progress.fetched < Int(Double(config.limits.maxPages) * 0.9) else { break }
                extensions += 1
                rounds += 1
                if docs.count < 3 { raiseDepth(to: config.mode == .quick ? .standard : .deep, reason: String(localized: "too few usable sources so far")) }
                progress.log(.manager, String(localized: "Sources are not sufficient yet – research extended (round \(round + 1))"))
            }
            queries = await followUpQueries(coverage: coverage)
            if queries.isEmpty && frontier.isEmpty { progress.stopReason = String(localized: "No further relevant sources"); break }
        }
        if progress.stopReason == nil {
            progress.stopReason = frontier.isEmpty ? String(localized: "All relevant results processed") : String(localized: "Research plan completed")
        }
    }

    // MARK: Search agents with tiered fallback

    /// Providers for a round: web APIs and Wikipedia always; scholarly/archive sources when the topic needs them
    /// or from round 2; the AI provider's web search when no web API exists or the others found too little.
    func searchFinished() {
        searching = false
        progress.phase = .fetching
        progress.activeAgents = [.crawler, .analysis, .sourceReview]
        emit(force: true)
    }

    /// Watchdog: ends the search stage when nothing new was found or read for `stallSeconds`
    /// (hanging provider, slow model search), so the pages already found are processed and an answer is written.
    func watchdog() async {
        while searching || active > 0 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if await control.isCancelled { return }
            if await control.isPaused { lastProgressAt = Date(); continue }
            let idle = Date().timeIntervalSince(lastProgressAt)
            if searching && idle > config.stallSeconds {
                stopSearching = true
                watchdogReason = String(localized: "Watchdog: no new results for \(Int(idle)) s – searches stopped, continuing with \(progress.discovered) pages found")
                searching = false
            }
            if !searching && active == 0 && frontier.isEmpty { return }
            if Date() > deadline { return }
        }
    }

    /// Searches stop at the time limit or when the watchdog ended them.
    func searchMayContinue() -> Bool { !stopSearching && Date() < deadline }

    func sources(_ roles: Set<SearchProviderRole>) -> [WebSearchProvider] {
        providers.filter { roles.contains($0.role) && providerStatus[$0.id]?.state != .invalidKey && (rateLimitedUntil[$0.id] ?? .distantPast) < Date() }
    }

    func search(_ queries: [ResearchQuery], round: Int) async {
        let fresh = queries.filter { usedQueries.insert(($0.language ?? "") + "|" + $0.text.lowercased()).inserted }
        guard !fresh.isEmpty else { return }
        progress.phase = .searching
        progress.activeAgents = [.search]
        progress.log(.search, String(localized: "Round \(round): \(fresh.count) searches"),
                     detail: fresh.map { "• \($0.text)" + ($0.language.map { " [\($0)]" } ?? "") }.joined(separator: "\n"))
        emit(force: true)

        let hasWebAPI = providers.contains { $0.role == .web && providerStatus[$0.id]?.state != .invalidKey }
        var roles: Set<SearchProviderRole> = [.web, .reference]
        if config.topics.scientific || round > 1 { roles.insert(.scholarly) }
        if config.topics.historical || round > 1 { roles.insert(.archive) }
        if !hasWebAPI { roles.insert(.modelFallback) }
        let minNew = config.mode == .quick ? 5 : 10
        let modelQueries = Array(fresh.prefix(config.mode.modelSearchesPerRound))

        var newURLs = 0
        let primary = sources(roles)
        newURLs += await runSearches(fresh, on: primary.filter { $0.role != .modelFallback })
        if roles.contains(.modelFallback) { newURLs += await runSearches(modelQueries, on: primary.filter { $0.role == .modelFallback }) }

        // Fallback tier: other sources when the first ones failed or found too little.
        if newURLs < minNew {
            let others = sources([.scholarly, .archive, .modelFallback]).filter { p in !primary.contains { $0.id == p.id } }
            if !others.isEmpty {
                progress.log(.search, String(localized: "Few results – also searching \(others.map(\.displayName).joined(separator: ", "))"))
                newURLs += await runSearches(fresh, on: others.filter { $0.role != .modelFallback })
                newURLs += await runSearches(modelQueries, on: others.filter { $0.role == .modelFallback })
            }
        }

        // Query expansion: alternative wording, synonyms, spellings, other languages, broader/narrower terms.
        var attempt = 0
        while newURLs < minNew && attempt < 2 {
            if await control.isCancelled || !searchMayContinue() { break }
            attempt += 1
            let alternatives = await alternativeQueries(for: fresh, attempt: attempt)
            if alternatives.isEmpty { continue }
            progress.log(.search, String(localized: "Too few results – trying \(alternatives.count) alternative searches (synonyms, spellings, other languages)"),
                         detail: alternatives.map { "• \($0.text)" + ($0.language.map { " [\($0)]" } ?? "") }.joined(separator: "\n"))
            emit(force: true)
            let all = sources([.web, .reference, .scholarly, .archive])
            newURLs += await runSearches(alternatives, on: all)
            if newURLs < minNew { newURLs += await runSearches(Array(alternatives.prefix(2)), on: sources([.modelFallback])) }
        }
        if newURLs == 0 { progress.log(.search, String(localized: "No new results in this round")) }
    }

    struct SearchRun: Sendable {
        var provider: String
        var query: ResearchQuery
        var page: Int
        var hits: [SearchHit]
        var error: SearchError?
        var milliseconds: Int
    }

    /// Runs queries on providers in parallel (each provider sequentially, respecting its pace).
    /// Updates provider status, diagnostics and the frontier. Returns the number of new URLs.
    func runSearches(_ queries: [ResearchQuery], on list: [WebSearchProvider]) async -> Int {
        guard !queries.isEmpty, !list.isEmpty else { return 0 }
        let pages = config.mode.searchPagesPerQuery
        var added = 0
        await withTaskGroup(of: [SearchRun].self) { group in
            for provider in list {
                group.addTask {
                    var runs: [SearchRun] = []
                    var failuresInARow = 0
                    let interval: UInt64 = provider.id == "brave" ? 1_100_000_000 : provider.role == .modelFallback ? 0 : 250_000_000
                    outer: for q in queries {
                        let pageCount = provider.role == .modelFallback ? 1 : max(1, min(pages, provider.maxPage + 1))
                        for page in 0..<pageCount {
                            if await self.control.isCancelled { break outer }
                            if !(await self.searchMayContinue()) { break outer }
                            await self.control.waitIfPaused()
                            let started = Date()
                            do {
                                let result = try await self.searchWithRetry(provider, q, page: page)
                                runs.append(SearchRun(provider: provider.id, query: q, page: page, hits: result, error: nil,
                                                      milliseconds: Int(Date().timeIntervalSince(started) * 1000)))
                                failuresInARow = 0
                                if result.count < 8 { break }
                            } catch {
                                if error is CancellationError { break outer }
                                let e = SearchError.from(error, provider: provider.displayName)
                                runs.append(SearchRun(provider: provider.id, query: q, page: page, hits: [], error: e,
                                                      milliseconds: Int(Date().timeIntervalSince(started) * 1000)))
                                failuresInARow += 1
                                // Fatal (key, limit) or repeatedly unreachable: the other sources take over.
                                if e.state == .invalidKey || e.state == .rateLimited || failuresInARow >= 2 { break outer }
                                break
                            }
                            try? await Task.sleep(nanoseconds: interval)
                        }
                    }
                    return runs
                }
            }
            for await runs in group {
                for run in runs { added += record(run) }
                emit()
            }
        }
        return added
    }

    /// Books one search: status, query log, URLs. Returns new URLs.
    func record(_ run: SearchRun) -> Int {
        guard let provider = providers.first(where: { $0.id == run.provider }) else { return 0 }
        var status = providerStatus[run.provider] ?? ResearchProviderStatus(id: provider.id, name: provider.displayName, role: provider.role)
        status.queries += 1
        progress.queries += 1
        var executed = progress.executedQueries ?? []
        executed.append("\(provider.displayName): \(run.query.text)" + (run.query.language.map { " [\($0)]" } ?? "") + (run.page > 0 ? " (p. \(run.page + 1))" : ""))
        progress.executedQueries = Array(executed.suffix(120))
        var newURLs = 0
        if let e = run.error {
            status.lastError = e.localizedDescription
            status.lastHTTPStatus = e.httpStatus
            if status.state != .ok { status.state = e.state }
            if e.state == .rateLimited { rateLimitedUntil[run.provider] = Date().addingTimeInterval(30) }
            progress.log(.search, String(localized: "Search problem: \(e.localizedDescription)"))
            diag.add(error: "\(provider.displayName): \(e.localizedDescription)")
        } else {
            status.hits += run.hits.count
            status.lastHTTPStatus = 200
            if !run.hits.isEmpty { status.state = .ok } else if status.state != .ok { status.state = .noResults }
            newURLs = addHits(run.hits)
        }
        providerStatus[run.provider] = status
        diag.queries.append(.init(provider: provider.displayName, query: run.query.text, language: run.query.language, page: run.page,
                                  httpStatus: run.error?.httpStatus ?? (run.error == nil ? 200 : nil), hits: run.hits.count, newURLs: newURLs,
                                  error: run.error?.localizedDescription, milliseconds: run.milliseconds))
        if diag.queries.count > 1_000 { diag.queries.removeFirst() }
        syncStatus()
        return newURLs
    }

    func syncStatus() {
        let list = providers.map { providerStatus[$0.id] ?? ResearchProviderStatus(id: $0.id, name: $0.displayName, role: $0.role) }
        progress.providerStatus = list
        diag.providers = list
    }

    /// Alternative searches when results are thin: model-written (synonyms, spellings, translations) or built-in.
    func alternativeQueries(for failed: [ResearchQuery], attempt: Int) async -> [ResearchQuery] {
        let languages = Array(Set((config.languages.isEmpty ? ["en"] : config.languages) + ["en"])).sorted()
        var out: [ResearchQuery] = []
        if let llm, canSpend(tokens: 1_500), Date() < deadline {
            let user = ResearchPrompts.expansionUser(question: question, failed: failed.map(\.text), languages: languages, attempt: attempt)
            if let reply = await callLLM(llm, system: ResearchPrompts.expansionSystem, user: user, maxOutput: 700),
               let obj = ResearchPrompts.jsonObject(reply), let list = obj["queries"] as? [Any] {
                out = list.compactMap { any -> ResearchQuery? in
                    if let d = any as? [String: Any], let q = (d["q"] ?? d["query"]) as? String, !q.isEmpty { return ResearchQuery(text: q, language: d["lang"] as? String) }
                    return (any as? String).map { ResearchQuery(text: $0, language: languages.first) }
                }
            }
        }
        if out.isEmpty { out = ResearchPrompts.heuristicAlternatives(question: question, subQuestions: progress.subQuestions, failed: failed,
                                                                      languages: languages, attempt: attempt) }
        return out.filter { usedQueries.insert(($0.language ?? "") + "|" + $0.text.lowercased()).inserted }.prefix(10).map { $0 }
    }

    nonisolated func searchWithRetry(_ provider: WebSearchProvider, _ q: ResearchQuery, page: Int) async throws -> [SearchHit] {
        var attempt = 0
        while true {
            do { return try await provider.search(q.text, language: q.language, page: page) }
            catch {
                if error is CancellationError { throw error }
                let e = SearchError.from(error, provider: provider.displayName)
                // Timeouts and network errors already cost time: one quick retry. Rate limits/5xx: two, with back-off.
                let maxAttempts = (e.state == .timeout || e.state == .networkError) ? 1 : 2
                guard e.isTransient, attempt < maxAttempts else { throw e }
                attempt += 1
                var wait = e.state == .timeout || e.state == .networkError ? 1.0 : Double(attempt) * 1.5
                if case .rateLimited(_, let retry) = e { wait = min(10, retry ?? 3) }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    @discardableResult
    func addHits(_ hits: [SearchHit]) -> Int {
        var added = 0
        for hit in hits {
            guard NetworkGuard.isAllowed(hit.url) else { diag.add(filter: .init(url: hit.url.absoluteString, reason: String(localized: "local or private network address"))); continue }
            guard let url = URLNormalizer.normalize(hit.url), let key = URLNormalizer.key(url), let host = url.host else {
                diag.add(filter: .init(url: hit.url.absoluteString, reason: String(localized: "invalid URL"))); continue
            }
            guard !Self.isBinary(url) else { diag.add(filter: .init(url: url.absoluteString, reason: String(localized: "file type (image, video, archive)"))); continue }
            guard seen.insert(key).inserted else { continue }
            progress.discovered += 1
            lastProgressAt = Date()
            added += 1
            diag.add(found: url.absoluteString)
            let terms = TextAnalysis.tokens(hit.title + " " + hit.snippet)
            let tier = SourceReview.assess(url: url, textLength: 1_000, published: nil).tier
            let bonuses: [SourceTier: Double] = [.official: 0.3, .scientific: 0.25, .reputable: 0.15, .general: 0, .low: -0.2]
            let tierBonus = bonuses[tier] ?? 0
            let priority = 1.0 - min(Double(hit.rank), 100) / 200 + TextAnalysis.coverage(query: queryTerms, terms: terms) * 0.8 + tierBonus
            push(Item(url: url, key: key, host: host, priority: priority, depth: 0))
        }
        return added
    }

    func push(_ item: Item) {
        // Binary insertion keeps the frontier sorted by priority (highest first).
        var lo = 0, hi = frontier.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if frontier[mid].priority >= item.priority { lo = mid + 1 } else { hi = mid }
        }
        frontier.insert(item, at: lo)
        if frontier.count > 60_000 { frontier.removeLast(frontier.count - 60_000) }
    }

    static func isBinary(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "gif", "webp", "svg", "mp4", "mov", "mp3", "wav", "zip", "gz", "tar", "dmg", "exe", "apk",
                "ipa", "iso", "woff", "woff2", "ttf", "css", "js", "ico", "xls", "xlsx", "ppt", "pptx", "doc", "docx"].contains(ext)
    }

    var perHostCap: Int { max(8, config.limits.maxPages / 15) }

    func nextItem() -> Next {
        guard !frontier.isEmpty else { return .empty }
        let now = Date()
        var soonest = Double.greatestFiniteMagnitude
        for i in frontier.indices.prefix(400) {
            let item = frontier[i]
            if hostCount[item.host, default: 0] >= perHostCap { continue }
            let next = hostNext[item.host] ?? .distantPast
            if next <= now {
                frontier.remove(at: i)
                let delay = max(config.minHostInterval, min(10, robots[origin(item.url)]?.crawlDelay ?? 0))
                hostNext[item.host] = now.addingTimeInterval(delay)
                hostCount[item.host, default: 0] += 1
                return .item(item)
            }
            soonest = min(soonest, next.timeIntervalSince(now))
        }
        if soonest == .greatestFiniteMagnitude {
            // Only hosts at their cap remain in the scanned window: drop them.
            frontier.removeAll { hostCount[$0.host, default: 0] >= perHostCap }
            return frontier.isEmpty ? .empty : .wait(0.05)
        }
        return .wait(soonest)
    }

    func crawl(until target: Int) async {
        let workers = max(1, config.maxConcurrentFetches)
        await withTaskGroup(of: Void.self) { group in
            for w in 0..<workers {
                group.addTask { await self.worker(w, target: target) }
            }
        }
        progress.activeWorkers = 0
        progress.current = []
        emit(force: true)
    }

    func worker(_ index: Int, target: Int) async {
        while true {
            if Task.isCancelled || Date() > deadline { return }
            if await control.isCancelled { return }
            if await control.isPaused {
                progress.phase = .paused
                emit(force: true)
                await control.waitIfPaused()
                progress.phase = .fetching
            }
            if progress.fetched + active >= target { return }
            if index >= concurrency {
                if frontier.isEmpty && active == 0 && !searching { return }
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            switch nextItem() {
            case .item(let item):
                active += 1
                progress.activeWorkers = active
                progress.current = Array(([item.url.absoluteString] + progress.current).prefix(6))
                emit()
                await process(item)
                active -= 1
                progress.activeWorkers = active
                progress.current.removeAll { $0 == item.url.absoluteString }
                emit()
            case .wait(let seconds):
                try? await Task.sleep(nanoseconds: UInt64(min(1, max(0.05, seconds)) * 1_000_000_000))
            case .empty:
                if active == 0 && !searching { return }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    func origin(_ url: URL) -> String { "\(url.scheme ?? "https")://\(url.host ?? "")" }

    func robotsRules(for url: URL) async -> RobotsRules {
        let key = origin(url)
        if let r = robots[key] { return r }
        guard let robotsURL = URL(string: key + "/robots.txt") else { return .disallowAll }
        let rules: RobotsRules
        do {
            let page = try await fetcher.fetch(robotsURL)
            switch page.status {
            case 200..<300: rules = RobotsRules.parse(String(decoding: page.data.prefix(500_000), as: UTF8.self))
            case 400..<500: rules = .allowAll
            default: rules = .disallowAll
            }
        } catch {
            rules = .disallowAll
        }
        robots[key] = rules
        return rules
    }

    func process(_ item: Item) async {
        let started = Date()
        guard await robotsRules(for: item.url).allows(item.url) else {
            progress.skipped += 1
            diag.add(filter: .init(url: item.url.absoluteString, reason: String(localized: "blocked by the site's robots.txt")))
            return
        }
        var page: CachedPage?
        if let cached = await cache.page(for: item.key), Date().timeIntervalSince(cached.fetchedAt) < 7 * 86_400 {
            page = cached
            diag.add(fetch: .init(url: item.url.absoluteString, status: nil, ok: true, reason: String(localized: "from cache"), milliseconds: 0))
        } else {
            page = await fetchAndExtract(item.url)
            if let page { await cache.store(page, for: item.key) }
        }
        let seconds = Date().timeIntervalSince(started)
        guard let page else {
            record(ok: false, seconds: seconds)
            return
        }
        record(ok: true, seconds: seconds)
        progress.fetched += 1
        lastProgressAt = Date()
        await analyze(page, item: item)
        updateETA()
        emit()
    }

    func noteFetch(_ url: URL, status: Int?, ok: Bool, reason: String?, started: Date) {
        diag.add(fetch: .init(url: url.absoluteString, status: status, ok: ok, reason: reason, milliseconds: Int(Date().timeIntervalSince(started) * 1000)))
        if !ok, let reason { fetchFailures[reason, default: 0] += 1 }
    }

    func fetchAndExtract(_ url: URL) async -> CachedPage? {
        var attempt = 0
        let started = Date()
        while true {
            do {
                let fetched = try await fetcher.fetch(url)
                if [429, 500, 502, 503, 504].contains(fetched.status), attempt < 2 {
                    attempt += 1
                    let wait = min(10, fetched.retryAfter ?? Double(attempt) * 2)
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    continue
                }
                guard (200..<300).contains(fetched.status) else {
                    progress.failed += 1
                    noteFetch(url, status: fetched.status, ok: false, reason: "HTTP \(fetched.status)", started: started)
                    return nil
                }
                guard NetworkGuard.isAllowed(fetched.url) else {
                    progress.skipped += 1
                    noteFetch(url, status: fetched.status, ok: false, reason: String(localized: "redirect to a private address"), started: started)
                    return nil
                }
                guard !fetched.data.isEmpty else {
                    progress.skipped += 1
                    noteFetch(url, status: fetched.status, ok: false, reason: String(localized: "empty or larger than 6 MB"), started: started)
                    return nil
                }
                let pdf = self.pdf
                let result: CachedPage? = await Task.detached(priority: .utility) {
                    Self.extract(fetched, pdf: pdf)
                }.value
                if result == nil {
                    progress.skipped += 1
                    let reason = fetched.contentType.contains("pdf") && pdf == nil ? String(localized: "PDF (cannot be read here)")
                        : (fetched.contentType.contains("html") || fetched.contentType.isEmpty) ? String(localized: "too little readable text")
                        : String(localized: "unsupported type \(fetched.contentType.components(separatedBy: ";").first ?? "")")
                    noteFetch(url, status: fetched.status, ok: false, reason: reason, started: started)
                    diag.add(filter: .init(url: url.absoluteString, reason: reason))
                } else {
                    noteFetch(url, status: fetched.status, ok: true, reason: nil, started: started)
                }
                return result
            } catch {
                if error is CancellationError { return nil }
                let e = SearchError.from(error, provider: url.host ?? "")
                if attempt < 1, e.isTransient {
                    attempt += 1
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    continue
                }
                progress.failed += 1
                noteFetch(url, status: nil, ok: false, reason: e.state == .timeout ? String(localized: "timeout") : String(localized: "network error"), started: started)
                return nil
            }
        }
    }

    static func extract(_ fetched: FetchedPage, pdf: DocumentTextExtractor?) -> CachedPage? {
        let type = fetched.contentType
        let url = fetched.url.absoluteString
        if type.contains("pdf") || fetched.url.pathExtension.lowercased() == "pdf" {
            guard let pdf, let r = pdf.text(fromPDF: fetched.data), r.text.count > 200 else { return nil }
            return CachedPage(url: url, title: r.title ?? fetched.url.lastPathComponent, text: String(r.text.prefix(250_000)),
                              published: nil, language: nil, links: [], kind: "pdf", fetchedAt: Date())
        }
        if type.contains("text/plain") {
            let text = String(decoding: fetched.data.prefix(1_000_000), as: UTF8.self)
            return CachedPage(url: url, title: fetched.url.lastPathComponent, text: text, published: nil, language: nil,
                              links: [], kind: "text", fetchedAt: Date())
        }
        guard type.isEmpty || type.contains("html") || type.contains("xml") else { return nil }
        let html = String(decoding: fetched.data, as: UTF8.self)
        let e = HTMLExtractor.extract(html: html, baseURL: fetched.url)
        guard e.text.count > 200 else { return nil }
        let links = e.links.prefix(300).map { $0.url.absoluteString + "\t" + $0.text }
        return CachedPage(url: url, title: e.title, text: e.text, published: e.published, language: e.language,
                          links: Array(links), kind: "html", fetchedAt: Date())
    }

    func analyze(_ page: CachedPage, item: Item) async {
        progress.phase = .fetching
        let queryTerms = self.queryTerms
        let text = page.text
        let analyzed = await Task.detached(priority: .utility) { () -> (UInt64, [Passage]) in
            let hash = TextAnalysis.simhash(text)
            var passages = TextAnalysis.passages(text).map { p -> Passage in
                let terms = TextAnalysis.tokens(p)
                return Passage(text: p, terms: terms, termSet: Set(terms))
            }
            // Keep the 10 most relevant passages per page (memory stays bounded at 10,000 pages).
            passages.sort { TextAnalysis.coverage(query: queryTerms, terms: $0.terms) > TextAnalysis.coverage(query: queryTerms, terms: $1.terms) }
            return (hash, Array(passages.prefix(10)))
        }.value
        let (hash, passages) = analyzed
        if simhashes.contains(where: { TextAnalysis.hamming($0, hash) <= 3 }) {
            progress.duplicates += 1
            diag.add(filter: .init(url: page.url, reason: String(localized: "same content as an already read page")))
            recentNovelty.append(false)
            return
        }
        simhashes.append(hash)
        guard !passages.isEmpty else { return }
        progress.analyzed += 1
        for p in passages { corpus.add(p.terms) }
        let best = passages.map { TextAnalysis.coverage(query: queryTerms, terms: $0.terms) }.max() ?? 0
        recentNovelty.append(best >= 0.5)
        if recentNovelty.count > 30 { recentNovelty.removeFirst() }
        guard let url = URL(string: page.url) ?? Optional(item.url), let host = url.host else { return }
        let assessment = SourceReview.assess(url: url, textLength: text.count, published: SourceReview.date(page.published), now: config.now)
        docs.append(Doc(url: url, title: page.title, host: host, domain: URLNormalizer.domain(host), published: page.published,
                        language: page.language, kind: page.kind, assessment: assessment, passages: passages, textLength: text.count))

        // Follow relevant links (multi-level research).
        guard config.followLinks, item.depth < config.mode.linkDepth, best >= 0.4 else { return }
        var added = 0
        for line in page.links {
            guard added < 25 else { break }
            let parts = line.components(separatedBy: "\t")
            guard let link = URL(string: parts[0]), NetworkGuard.isAllowed(link), !Self.isBinary(link),
                  let key = URLNormalizer.key(link), !seen.contains(key), let linkHost = link.host else { continue }
            let anchorTerms = TextAnalysis.tokens(parts.count > 1 ? parts[1] + " " + link.path : link.path)
            let cov = TextAnalysis.coverage(query: queryTerms, terms: anchorTerms)
            guard cov >= 0.25 else { continue }
            seen.insert(key)
            progress.discovered += 1
            added += 1
            push(Item(url: link, key: key, host: linkHost, priority: 0.2 + cov * 0.6 + best * 0.3 - Double(item.depth) * 0.1, depth: item.depth + 1))
        }
    }

    func record(ok: Bool, seconds: Double) {
        fetchLog.append((Date(), ok, seconds))
        if fetchLog.count > 60 { fetchLog.removeFirst(fetchLog.count - 60) }
        // Adaptive parallelism: more workers while hosts answer fast, fewer on errors/timeouts.
        guard fetchLog.count >= 12, fetchLog.count % 6 == 0 else { return }
        let window = fetchLog.suffix(24)
        let errorRate = Double(window.filter { !$0.ok }.count) / Double(window.count)
        let latency = window.map(\.seconds).reduce(0, +) / Double(window.count)
        if errorRate > 0.3 || latency > 8 { concurrency = max(2, concurrency - 2) }
        else if errorRate < 0.1 && latency < 4 { concurrency = min(config.maxConcurrentFetches, concurrency + 2) }
    }

    func updateETA() {
        let ok = fetchLog.filter(\.ok)
        guard ok.count >= 10, let first = ok.first?.at, let last = ok.last?.at, last > first else { progress.etaSeconds = nil; return }
        let rate = Double(ok.count - 1) / last.timeIntervalSince(first)
        let remaining = Double(max(0, min(config.limits.maxPages, progress.discovered) - progress.fetched))
        guard rate > 0 else { progress.etaSeconds = nil; return }
        progress.etaSeconds = min(remaining / rate, max(0, deadline.timeIntervalSinceNow))
    }

    func coverageByQuestion() -> [Int] {
        subQuestionTerms.map { terms in
            Set(docs.filter { d in d.passages.contains { TextAnalysis.coverage(query: terms, terms: $0.terms) >= 0.5 } }.map(\.domain)).count
        }
    }

    // MARK: Follow-up searches (Analysis Agent)

    func followUpQueries(coverage: [Int]) async -> [ResearchQuery] {
        progress.phase = .analyzing
        progress.activeAgents = [.analysis, .search]
        emit(force: true)
        let weak = zip(progress.subQuestions.indices, coverage).filter { $0.1 < config.mode.minDomainsPerQuestion }.map(\.0)
        let languages = config.languages.isEmpty ? ["en"] : config.languages
        if let llm, canSpend(tokens: 3_000), Date() < deadline {
            let titles = docs.sorted { $0.assessment.score > $1.assessment.score }.prefix(20).map { "- \($0.title) (\($0.domain))" }
            let user = ResearchPrompts.followUpUser(question: question, subQuestions: progress.subQuestions, coverage: coverage,
                                                    found: titles, languages: languages, count: config.mode.queriesPerRound)
            if let reply = await callLLM(llm, system: ResearchPrompts.followUpSystem, user: user, maxOutput: 800),
               let obj = ResearchPrompts.jsonObject(reply), let list = obj["queries"] as? [Any] {
                let queries = list.compactMap { any -> ResearchQuery? in
                    if let d = any as? [String: Any], let q = (d["q"] ?? d["query"]) as? String { return ResearchQuery(text: q, language: d["lang"] as? String) }
                    return (any as? String).map { ResearchQuery(text: $0, language: languages.first) }
                }
                progress.log(.analysis, String(localized: "\(queries.count) follow-up searches for thin topics"))
                return Array(queries.prefix(config.mode.queriesPerRound))
            }
        }
        // Built-in: pseudo-relevance feedback (frequent terms of the best passages) for weak sub-questions.
        var out: [ResearchQuery] = []
        for i in (weak.isEmpty ? Array(progress.subQuestions.indices) : weak).prefix(config.mode.queriesPerRound) {
            let sub = progress.subQuestions[i]
            let base = Set(TextAnalysis.tokens(sub))
            var freq: [String: Int] = [:]
            for d in docs.suffix(200) { for p in d.passages.prefix(2) where TextAnalysis.coverage(query: Array(base), terms: p.terms) >= 0.5 {
                for t in p.termSet where !base.contains(t) && t.count > 3 && !t.allSatisfy(\.isNumber) { freq[t, default: 0] += 1 }
            } }
            let extra = freq.sorted { $0.value > $1.value }.prefix(3).map(\.key)
            for lang in languages.prefix(2) { out.append(ResearchQuery(text: ([sub] + extra).joined(separator: " "), language: lang)) }
        }
        progress.log(.analysis, String(localized: "\(out.count) follow-up searches for thin topics"))
        return out
    }

    // MARK: Remote crawl (Worker Server)

    @discardableResult
    func runRemote(_ remote: RemoteResearchCrawler, plan: Plan) async -> Bool {
        progress.phase = .searching
        progress.activeAgents = [.search, .crawler]
        progress.log(.manager, String(localized: "Large research runs on your Worker Server"))
        emit(force: true)
        let request = RemoteCrawlRequest(question: question, subQuestions: plan.subQuestions, queries: plan.queries,
                                         maxPages: config.limits.maxPages, maxSeconds: config.limits.maxSeconds,
                                         maxRounds: config.mode.maxRounds, linkDepth: config.followLinks ? config.mode.linkDepth : 0,
                                         minDomains: config.mode.minDomainsPerQuestion, searchPagesPerQuery: config.mode.searchPagesPerQuery)
        do {
            let result = try await remote.crawl(request, control: control) { [weak self] p in
                Task { await self?.applyRemote(p) }
            }
            applyRemote(result.progress)
            progress.stopReason = result.stopReason
            for d in result.documents {
                guard let url = URL(string: d.url), let host = url.host else { continue }
                let passages = d.passages.map { text -> Passage in
                    let (clean, flagged) = TextAnalysis.sanitizeUntrusted(text)
                    if flagged { injectionFlags += 1 }
                    let terms = TextAnalysis.tokens(clean)
                    return Passage(text: clean, terms: terms, termSet: Set(terms))
                }
                for p in passages { corpus.add(p.terms) }
                docs.append(Doc(url: url, title: d.title, host: host, domain: URLNormalizer.domain(host), published: d.published,
                                language: d.language, kind: d.kind,
                                assessment: SourceReview.assess(url: url, textLength: d.textLength, published: SourceReview.date(d.published), now: config.now),
                                passages: passages, textLength: d.textLength))
            }
            if result.documents.isEmpty {
                progress.log(.manager, String(localized: "The Worker Server found no usable pages"))
                return false
            }
            return true
        } catch {
            let message = String(localized: "Worker Server research failed: \(error.localizedDescription)")
            progress.note = message
            progress.log(.manager, message)
            diag.add(error: message)
            return false
        }
    }

    func applyRemote(_ p: RemoteCrawlProgress) {
        progress.discovered = p.discovered
        progress.fetched = p.fetched
        progress.failed = p.failed
        progress.skipped = p.skipped
        progress.duplicates = p.duplicates
        progress.analyzed = p.analyzed
        progress.queries = p.queries
        progress.activeWorkers = p.activeWorkers
        progress.current = Array(p.current.prefix(6))
        if let providers = p.providers, !providers.isEmpty { progress.searchProviders = providers }
        if let list = p.providerStatus, !list.isEmpty {
            progress.providerStatus = list.map { r in
                var st = ResearchProviderStatus(id: "server-" + r.id, name: r.name + " (Server)", role: .web)
                st.state = ProviderState(rawValue: r.state) ?? .waiting
                st.queries = r.queries; st.hits = r.hits; st.lastHTTPStatus = r.lastHTTPStatus; st.lastError = r.lastError
                return st
            }
        }
        progress.phase = ResearchPhase(rawValue: p.phase) ?? progress.phase
        if let step = p.step, progress.steps.last?.title != step { progress.log(.crawler, step) }
        emit()
    }

    // MARK: Evidence selection (Source Review + ranking)

    func selectEvidence() async -> [ResearchPassage] {
        progress.phase = .analyzing
        progress.activeAgents = [.analysis, .sourceReview]
        emit(force: true)
        struct Candidate { var doc: Int; var passage: Int; var score: Double }
        var candidates: [Candidate] = []
        var maxBM25 = 0.0
        var raw: [(Int, Int, Double)] = []
        for (di, d) in docs.enumerated() {
            for (pi, p) in d.passages.enumerated() {
                let s = corpus.score(query: queryTerms, terms: p.terms)
                maxBM25 = max(maxBM25, s)
                raw.append((di, pi, s))
            }
        }
        guard maxBM25 > 0 else {
            progress.log(.sourceReview, String(localized: "No relevant content found"))
            return []
        }
        for (di, pi, s) in raw {
            let d = docs[di]
            let rel = s / maxBM25
            guard rel >= 0.15 else { continue }
            var freshness = 0.5
            if let date = SourceReview.date(d.published) {
                let years = config.now.timeIntervalSince(date) / (365 * 86_400)
                freshness = max(0, 1 - years / 10)
            }
            candidates.append(Candidate(doc: di, passage: pi, score: rel * 0.62 + d.assessment.score * 0.28 + freshness * 0.1))
        }
        candidates.sort { $0.score > $1.score }

        // Optional semantic re-ranking with on-device embeddings.
        if let embedder, let qv = embedder.embed(question, language: config.languages.first) {
            let head = Array(candidates.prefix(300))
            var reranked = head.map { c -> Candidate in
                var c = c
                if let v = embedder.embed(docs[c.doc].passages[c.passage].text, language: docs[c.doc].language) {
                    c.score = c.score * 0.7 + max(0, TextAnalysis.cosine(qv, v)) * 0.3
                }
                return c
            }
            reranked.sort { $0.score > $1.score }
            candidates = reranked + candidates.dropFirst(300)
            progress.log(.analysis, String(localized: "Semantic ranking with on-device embeddings"))
        }

        // Diversity: few passages per page and per domain, no near-identical passages.
        var chosen: [Candidate] = []
        var perDoc: [Int: Int] = [:], perDomain: [String: Int] = [:]
        let limit = config.mode.synthesisPassages
        for c in candidates {
            guard chosen.count < limit else { break }
            let d = docs[c.doc]
            guard perDoc[c.doc, default: 0] < 3, perDomain[d.domain, default: 0] < 6 else { continue }
            let set = d.passages[c.passage].termSet
            if chosen.contains(where: { TextAnalysis.jaccard(docs[$0.doc].passages[$0.passage].termSet, set) > 0.8 }) { continue }
            chosen.append(c)
            perDoc[c.doc, default: 0] += 1
            perDomain[d.domain, default: 0] += 1
        }

        // Source numbering + corroboration across independent domains.
        var sourceIDs: [Int: Int] = [:]
        var sources: [ResearchSource] = []
        var passages: [ResearchPassage] = []
        // Corroboration: statements on other domains that share most content terms (query words excluded,
        // they match by construction).
        let queryTermSet = Set(queryTerms)
        let allTop: [(domain: String, set: Set<String>)] = docs.flatMap { d in
            d.passages.prefix(4).map { (domain: d.domain, set: $0.termSet.subtracting(queryTermSet)) }
        }
        for c in chosen {
            let d = docs[c.doc]
            let id: Int
            if let existing = sourceIDs[c.doc] { id = existing } else {
                id = sources.count + 1
                sourceIDs[c.doc] = id
                sources.append(ResearchSource(id: id, url: d.url.absoluteString, title: d.title, publisher: d.host,
                                              published: SourceReview.date(d.published).map(SourceReview.dayString) ?? d.published.map { String($0.prefix(10)) },
                                              accessed: config.now, quality: d.assessment.score, tier: d.assessment.tier,
                                              relevance: c.score, corroboration: 0, language: d.language, kind: d.kind))
            }
            let mine = d.passages[c.passage].termSet.subtracting(queryTermSet)
            let others = Set(allTop.filter { $0.domain != d.domain && TextAnalysis.jaccard($0.set, mine) >= 0.25 }.map(\.domain))
            if let idx = sources.firstIndex(where: { $0.id == id }) { sources[idx].corroboration = max(sources[idx].corroboration, others.count) }
            let (clean, flagged) = TextAnalysis.sanitizeUntrusted(d.passages[c.passage].text)
            if flagged { injectionFlags += 1 }
            passages.append(ResearchPassage(sourceID: id, text: clean, score: c.score))
        }
        progress.sources = sources
        progress.used = sources.count
        let official = sources.filter { $0.tier == .official || $0.tier == .scientific }.count
        progress.log(.sourceReview, String(localized: "\(sources.count) sources selected (\(official) official or scientific) from \(docs.count) analysed pages"))
        if injectionFlags > 0 {
            progress.log(.sourceReview, String(localized: "\(injectionFlags) passages contained instruction-like text; it was removed and treated as data"))
        }
        emit(force: true)
        return passages
    }

    // MARK: Fact check

    func factCheck(_ passages: [ResearchPassage]) async {
        guard !passages.isEmpty else { return }
        progress.phase = .factChecking
        progress.activeAgents = [.factCheck]
        emit(force: true)
        guard let llm, canSpend(tokens: 9_000) else {
            let single = progress.sources.filter { $0.corroboration == 0 }.count
            progress.log(.factCheck, String(localized: "Cross-check without model: \(progress.sources.count - single) sources confirmed by other domains, \(single) unconfirmed"))
            return
        }
        let user = ResearchPrompts.factCheckUser(question: question, passages: passages, sources: progress.sources)
        guard let reply = await callLLM(llm, system: ResearchPrompts.factCheckSystem, user: user, maxOutput: 2_000),
              let obj = ResearchPrompts.jsonObject(reply), let list = obj["claims"] as? [[String: Any]] else {
            progress.log(.factCheck, String(localized: "Fact check could not be completed"))
            return
        }
        let valid = Set(progress.sources.map(\.id))
        func ids(_ any: Any?) -> [Int] {
            (any as? [Any] ?? []).compactMap { v -> Int? in
                if let i = v as? Int { return i }
                if let s = v as? String { return Int(s.uppercased().replacingOccurrences(of: "S", with: "")) }
                return nil
            }.filter { valid.contains($0) }
        }
        progress.claims = list.prefix(15).enumerated().compactMap { i, c in
            guard let text = c["claim"] as? String ?? c["text"] as? String else { return nil }
            let status = ResearchClaim.Status(rawValue: (c["status"] as? String ?? "unverified").lowercased()) ?? .unverified
            return ResearchClaim(id: i + 1, text: String(text.prefix(400)), status: status, supporting: ids(c["supporting"]),
                                 contradicting: ids(c["contradicting"]), note: (c["note"] as? String).map { String($0.prefix(300)) })
        }
        let confirmed = progress.claims.filter { $0.status == .confirmed }.count
        let disputed = progress.claims.filter { $0.status == .disputed }.count
        progress.log(.factCheck, String(localized: "\(progress.claims.count) key statements checked: \(confirmed) confirmed, \(disputed) disputed"))
        emit(force: true)
    }

    // MARK: Model calls and limits

    func canSpend(tokens: Int) -> Bool {
        if let max = config.limits.maxTokens, tokensUsed + tokens > max { return false }
        if let max = config.limits.maxCostUSD, costUsed >= max * 0.8 { return false }
        return true
    }

    func callLLM(_ llm: ResearchLLM, system: String, user: String, maxOutput: Int) async -> String? {
        // Locked instructions: the built-in rules without a model take over, as for any failed call.
        guard !system.isEmpty else { return nil }
        do {
            let reply = try await llm.complete(system: system, user: user, maxOutputTokens: maxOutput)
            tokensUsed += reply.tokens
            if let c = reply.costUSD { costUsed += c }
            progress.tokens = tokensUsed
            progress.costUSD = costUsed > 0 ? costUsed : progress.costUSD
            emit()
            return reply.text
        } catch {
            progress.log(.manager, String(localized: "Model step failed: \(error.localizedDescription)"))
            return nil
        }
    }

    // MARK: Progress

    func emit(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastEmit) > 0.25 else { return }
        lastEmit = now
        onProgress(progress)
        if let onDiagnostics {
            diag.mode = config.mode
            diag.activeAgents = progress.activeAgents
            diag.activeWorkers = progress.activeWorkers
            diag.tokens = tokensUsed
            diag.costUSD = costUsed
            if !progress.isRunning || progress.phase == .synthesizing { diag.finishedAt = Date() }
            onDiagnostics(diag)
        }
    }
}
