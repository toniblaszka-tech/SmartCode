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

    public init(mode: ResearchMode, limits: ResearchLimits, languages: [String], followLinks: Bool = true,
                maxConcurrentFetches: Int = 6, minHostInterval: Double = 1.0, now: Date = Date()) {
        self.mode = mode; self.limits = limits; self.languages = languages; self.followLinks = followLinks
        self.maxConcurrentFetches = maxConcurrentFetches; self.minHostInterval = minHostInterval; self.now = now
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
    let config: ResearchConfiguration
    let onProgress: @Sendable (ResearchProgress) -> Void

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
    var lastEmit = Date.distantPast
    var fetchLog: [(at: Date, ok: Bool, seconds: Double)] = []
    var tokensUsed = 0
    var costUsed = 0.0
    var usedQueries = Set<String>()
    var disabledProviders = Set<String>()
    var recentNovelty: [Bool] = []
    var deadline: Date
    var injectionFlags = 0

    public init(question: String, context: String? = nil, providers: [WebSearchProvider], fetcher: PageFetcher,
                llm: ResearchLLM?, pdf: DocumentTextExtractor? = nil, embedder: TextEmbedder? = nil,
                cache: ResearchContentCache = MemoryResearchCache(), remote: RemoteResearchCrawler? = nil,
                control: ResearchControl = ResearchControl(), config: ResearchConfiguration,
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
        self.concurrency = max(1, min(config.maxConcurrentFetches, 4))
        self.deadline = config.now.addingTimeInterval(TimeInterval(config.limits.maxSeconds))
        var p = ResearchProgress(question: question, mode: config.mode, maxPages: config.limits.maxPages, startedAt: config.now)
        p.runsOnServer = remote != nil
        p.searchProviders = providers.map(\.displayName)
        self.progress = p
    }

    // MARK: Run

    public func run() async -> ResearchResult {
        progress.activeAgents = [.manager]
        progress.log(.manager, String(localized: "Research started (\(config.mode.title), up to \(config.limits.maxPages) pages)"))
        emit(force: true)

        // 1. Research Manager: plan.
        let plan = await makePlan()
        progress.subQuestions = plan.subQuestions
        queryTerms = TextAnalysis.tokens(question + " " + plan.subQuestions.joined(separator: " "))
        subQuestionTerms = plan.subQuestions.map(TextAnalysis.tokens).filter { !$0.isEmpty }
        if subQuestionTerms.isEmpty { subQuestionTerms = [TextAnalysis.tokens(question)] }
        progress.log(.manager, String(localized: "Split into \(plan.subQuestions.count) sub-questions, \(plan.queries.count) searches"),
                     detail: plan.subQuestions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        emit(force: true)

        if let remote {
            await runRemote(remote, plan: plan)
        } else {
            await runLocal(plan: plan)
        }

        if await control.isCancelled {
            progress.phase = .cancelled
            progress.finishedAt = Date()
            progress.activeAgents = []
            progress.activeWorkers = 0
            progress.log(.manager, String(localized: "Research cancelled"))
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

    // MARK: Planning (Research Manager + Search Agent)

    struct Plan { var subQuestions: [String]; var queries: [ResearchQuery] }

    func makePlan() async -> Plan {
        progress.phase = .planning
        let languages = config.languages.isEmpty ? ["en"] : config.languages
        let count = config.mode.queriesPerRound
        if let llm, canSpend(tokens: 2_500) {
            let user = ResearchPrompts.planUser(question: question, context: context, languages: languages, queryCount: count,
                                                date: SourceReview.dayString(config.now))
            if let reply = await callLLM(llm, system: ResearchPrompts.planSystem, user: user, maxOutput: 1_200),
               let obj = ResearchPrompts.jsonObject(reply) {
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
                    return Plan(subQuestions: subs.isEmpty ? [question] : Array(subs), queries: Array(queries.prefix(count * 2)))
                }
            }
            progress.log(.manager, String(localized: "Planning by model failed – using built-in planning"))
        }
        return ResearchPrompts.heuristicPlan(question: question, languages: languages, count: count)
    }

    // MARK: Local crawl

    func runLocal(plan: Plan) async {
        var queries = plan.queries
        let maxPages = config.limits.maxPages
        let rounds = max(1, config.mode.maxRounds)
        for round in 1...rounds {
            if await control.isCancelled || Date() > deadline { break }
            await search(queries, round: round)
            if frontier.isEmpty && round == 1 && docs.isEmpty {
                progress.log(.search, String(localized: "No usable search results"))
            }
            let target = round == rounds ? maxPages : max(min(maxPages, 10), maxPages * round / rounds)
            progress.phase = .fetching
            progress.activeAgents = [.crawler, .analysis, .sourceReview]
            emit(force: true)
            await crawl(until: target)
            if await control.isCancelled { return }
            if progress.fetched >= maxPages { progress.stopReason = String(localized: "Page limit reached"); break }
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
            if round == rounds { break }
            queries = await followUpQueries(coverage: coverage)
            if queries.isEmpty && frontier.isEmpty { progress.stopReason = String(localized: "No further relevant sources"); break }
        }
        if progress.stopReason == nil {
            progress.stopReason = frontier.isEmpty ? String(localized: "All relevant results processed") : String(localized: "Research plan completed")
        }
    }

    func search(_ queries: [ResearchQuery], round: Int) async {
        let fresh = queries.filter { usedQueries.insert(($0.language ?? "") + "|" + $0.text.lowercased()).inserted }
        guard !fresh.isEmpty else { return }
        progress.phase = .searching
        progress.activeAgents = [.search]
        progress.log(.search, String(localized: "Round \(round): \(fresh.count) searches"),
                     detail: fresh.map { "• \($0.text)" + ($0.language.map { " [\($0)]" } ?? "") }.joined(separator: "\n"))
        emit(force: true)
        let pages = config.mode.searchPagesPerQuery
        let active = providers.filter { !disabledProviders.contains($0.id) }
        await withTaskGroup(of: (String, [SearchHit], String?).self) { group in
            for provider in active {
                group.addTask {
                    var hits: [SearchHit] = []
                    var errorText: String?
                    let interval: UInt64 = provider.id == "brave" ? 1_100_000_000 : 250_000_000
                    outer: for q in fresh {
                        for page in 0..<max(1, min(pages, provider.maxPage + 1)) {
                            if await self.control.isCancelled { break outer }
                            await self.control.waitIfPaused()
                            do {
                                let result = try await self.searchWithRetry(provider, q, page: page)
                                hits += result
                                await self.countQuery()
                                if result.count < 8 { break }
                            } catch let e as SearchError {
                                errorText = e.localizedDescription
                                if case .unauthorized = e { break outer }
                                break
                            } catch {
                                errorText = error.localizedDescription
                                break
                            }
                            try? await Task.sleep(nanoseconds: interval)
                        }
                    }
                    return (provider.id, hits, errorText)
                }
            }
            for await (id, hits, error) in group {
                addHits(hits)
                if let error {
                    if hits.isEmpty { disabledProviders.insert(id) }
                    progress.log(.search, String(localized: "Search problem: \(error)"))
                }
                emit()
            }
        }
    }

    func countQuery() { progress.queries += 1; emit() }

    nonisolated func searchWithRetry(_ provider: WebSearchProvider, _ q: ResearchQuery, page: Int) async throws -> [SearchHit] {
        var attempt = 0
        while true {
            do { return try await provider.search(q.text, language: q.language, page: page) }
            catch let e as SearchError where e.isTransient && attempt < 2 {
                attempt += 1
                var wait = Double(attempt) * 1.5
                if case .rateLimited(_, let retry) = e, let retry { wait = min(10, retry) }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    func addHits(_ hits: [SearchHit]) {
        for hit in hits {
            guard NetworkGuard.isAllowed(hit.url), let url = URLNormalizer.normalize(hit.url), let key = URLNormalizer.key(url),
                  !Self.isBinary(url), seen.insert(key).inserted, let host = url.host else { continue }
            progress.discovered += 1
            let terms = TextAnalysis.tokens(hit.title + " " + hit.snippet)
            let tier = SourceReview.assess(url: url, textLength: 1_000, published: nil).tier
            let bonuses: [SourceTier: Double] = [.official: 0.3, .scientific: 0.25, .reputable: 0.15, .general: 0, .low: -0.2]
            let tierBonus = bonuses[tier] ?? 0
            let priority = 1.0 - min(Double(hit.rank), 100) / 200 + TextAnalysis.coverage(query: queryTerms, terms: terms) * 0.8 + tierBonus
            push(Item(url: url, key: key, host: host, priority: priority, depth: 0))
        }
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
                if frontier.isEmpty && active == 0 { return }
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
                if active == 0 { return }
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
            return
        }
        var page: CachedPage?
        if let cached = await cache.page(for: item.key), Date().timeIntervalSince(cached.fetchedAt) < 7 * 86_400 {
            page = cached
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
        await analyze(page, item: item)
        updateETA()
        emit()
    }

    func fetchAndExtract(_ url: URL) async -> CachedPage? {
        var attempt = 0
        while true {
            do {
                let fetched = try await fetcher.fetch(url)
                if [429, 500, 502, 503, 504].contains(fetched.status), attempt < 2 {
                    attempt += 1
                    let wait = min(10, fetched.retryAfter ?? Double(attempt) * 2)
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    continue
                }
                guard (200..<300).contains(fetched.status), !fetched.data.isEmpty, NetworkGuard.isAllowed(fetched.url) else {
                    progress.failed += 1
                    return nil
                }
                let pdf = self.pdf
                let result: CachedPage? = await Task.detached(priority: .utility) {
                    Self.extract(fetched, pdf: pdf)
                }.value
                if result == nil { progress.skipped += 1 }
                return result
            } catch {
                if attempt < 1, (error as? AIProviderError)?.isTransient ?? true {
                    attempt += 1
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    continue
                }
                progress.failed += 1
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

    func runRemote(_ remote: RemoteResearchCrawler, plan: Plan) async {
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
        } catch {
            progress.note = String(localized: "Worker Server research failed: \(error.localizedDescription)")
            progress.log(.manager, progress.note!)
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
    }
}
