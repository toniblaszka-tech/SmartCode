import Foundation
import NaturalLanguage
import PDFKit
import SmartCodeKit

/// Research agents use the user's normal model access (cost limits and consent included).
struct AppResearchLLM: ResearchLLM {
    let model: AIModel
    let engine: SmartEngine
    let limits: CostLimits
    let projectID: UUID?

    func complete(system: String, user: String, maxOutputTokens: Int) async throws -> ResearchLLMReply {
        let request = ChatRequest(model: model, messages: [ChatMessage(role: .user, text: user)], systemPrompt: system,
                                  maxOutputTokens: maxOutputTokens,
                                  reasoningEffort: model.capabilities.contains(.reasoning) ? .low : nil)
        let collector = TextCollector()
        let result = try await engine.execute(request, decision: nil, limits: limits, projectID: projectID, agentName: "DeepSearch",
                                              kind: .research, onEvent: { event in
                                                  if case .textDelta(let t) = event { await collector.append(t) }
                                              })
        let text = await collector.text
        let tokens = result.usage.inputTokens + result.usage.outputTokens
        let cost = result.model.accessMode == .api
            ? CostManager().estimateCost(model: result.model, inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens)
            : nil
        return ResearchLLMReply(text: text, tokens: tokens, costUSD: cost)
    }
}

/// Tokens and cost of research model calls outside the engine (the AI provider's web search).
actor ResearchUsageTally {
    private(set) var tokens = 0
    private(set) var costUSD = 0.0
    func add(tokens t: Int, cost: Double?) { tokens += t; costUSD += cost ?? 0 }
}

private actor SourceCollector {
    private(set) var refs: [SourceRef] = []
    func add(_ list: [SourceRef]) { refs += list }
}

/// The AI provider's own official web search tool (OpenAI web_search, Anthropic web_search, Perplexity) as a
/// DeepSearch source. This is how Deep Research worked before DeepSearch 2.0; it is now one tier of the fallback
/// system and the main web source when no search API key is set. Billed like any request to that model.
struct ModelWebSearchProvider: WebSearchProvider {
    let model: AIModel
    let engine: SmartEngine
    let limits: CostLimits
    let tally: ResearchUsageTally

    var id: String { "model-" + model.provider.rawValue }
    var displayName: String { String(localized: "Web search of \(model.provider.displayName)") }
    var maxPage: Int { 0 }
    var role: SearchProviderRole { .modelFallback }

    func search(_ query: String, language: String?, page: Int) async throws -> [SearchHit] {
        guard page == 0 else { return [] }
        var prompt = "Search the web for: \(query)\n"
        if let language { prompt += "Preferred language of sources: \(language) (other languages are fine if they are better).\n" }
        prompt += "List the 8-12 most relevant pages you actually found as Markdown links, one per line: - [Title](URL). "
            + "Prefer official, scientific, primary and archival sources. No other text."
        let request = ChatRequest(model: model, messages: [ChatMessage(role: .user, text: prompt)],
                                  systemPrompt: "You are the search agent of a research system. Use the web search tool. Only list pages you really found; never invent URLs.",
                                  maxOutputTokens: 1_500,
                                  reasoningEffort: model.capabilities.contains(.reasoning) ? .low : nil,
                                  webSearch: true)
        let text = TextCollector()
        let sources = SourceCollector()
        do {
            let engine = self.engine
            let limits = self.limits
            // One model search may not block the research: at most 90 s, then it counts as a timeout.
            let result = try await withThrowingTaskGroup(of: SmartEngine.ExecutionResult.self) { group in
                group.addTask {
                    try await engine.execute(request, decision: nil, limits: limits, agentName: "DeepSearch", kind: .research,
                                             onEvent: { event in
                                                 switch event {
                                                 case .textDelta(let t): await text.append(t)
                                                 case .sources(let list): await sources.add(list)
                                                 default: break
                                                 }
                                             })
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: 90_000_000_000)
                    throw ResearchNetworkError.timeout
                }
                guard let first = try await group.next() else { throw ResearchNetworkError.timeout }
                group.cancelAll()
                return first
            }
            let cost = result.model.accessMode == .api
                ? CostManager().estimateCost(model: result.model, inputTokens: result.usage.inputTokens, outputTokens: result.usage.outputTokens) : nil
            await tally.add(tokens: result.usage.inputTokens + result.usage.outputTokens, cost: cost)
        } catch {
            if error is CancellationError { throw error }
            throw SearchError.from(error, provider: displayName)
        }
        var refs = await sources.refs
        // Links in the answer text count too (some providers only cite inline).
        let body = await text.text
        if let regex = try? NSRegularExpression(pattern: #"\[([^\]\n]{1,200})\]\((https?://[^)\s]+)\)"#) {
            let ns = body as NSString
            for m in regex.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
                refs.append(SourceRef(title: ns.substring(with: m.range(at: 1)), url: ns.substring(with: m.range(at: 2))))
            }
        }
        var seen = Set<String>()
        var hits: [SearchHit] = []
        for ref in refs {
            guard let url = UIParser.safeURL(ref.url), seen.insert(url.absoluteString).inserted else { continue }
            hits.append(SearchHit(url: url, title: ref.title.isEmpty ? (url.host ?? ref.url) : ref.title, snippet: "",
                                  published: nil, provider: id, rank: hits.count))
        }
        return hits
    }
}

/// PDF text on the device (PDFKit).
struct PDFKitTextExtractor: DocumentTextExtractor {
    func text(fromPDF data: Data) -> (text: String, title: String?)? {
        guard let doc = PDFDocument(data: data) else { return nil }
        var text = ""
        for i in 0..<min(doc.pageCount, 120) {
            text += (doc.page(at: i)?.string ?? "") + "\n"
            if text.count > 250_000 { break }
        }
        let title = doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        return text.isEmpty ? nil : (text, title)
    }
}

/// On-device sentence embeddings (Apple NaturalLanguage, free, nothing leaves the iPhone).
/// One model per research keeps all vectors in the same space.
final class NLSentenceEmbedder: TextEmbedder, @unchecked Sendable {
    private let lock = NSLock()
    private let embedding: NLEmbedding?

    init(language: String) {
        let lang = NLLanguage(rawValue: String(language.prefix(2)))
        embedding = NLEmbedding.sentenceEmbedding(for: lang) ?? NLEmbedding.sentenceEmbedding(for: .english)
    }

    var isAvailable: Bool { embedding != nil }

    func embed(_ text: String, language: String?) -> [Double]? {
        lock.lock()
        defer { lock.unlock() }
        return embedding?.vector(for: String(text.prefix(1_000)))
    }
}

/// Page cache on disk (7 days), so repeated research reuses already checked pages.
actor DiskResearchCache: ResearchContentCache {
    static let shared = DiskResearchCache()
    private let dir: URL
    private var writes = 0

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        dir = base.appendingPathComponent("ResearchCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func file(_ key: String) -> URL { dir.appendingPathComponent(String(TextAnalysis.fnv1a(key), radix: 16) + ".json") }

    func page(for key: String) async -> CachedPage? {
        guard let data = try? Data(contentsOf: file(key)) else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try? d.decode(CachedPage.self, from: data)
    }

    func store(_ page: CachedPage, for key: String) async {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        guard let data = try? e.encode(page) else { return }
        try? data.write(to: file(key), options: .atomic)
        writes += 1
        if writes % 200 == 0 { prune() }
    }

    private func prune() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        for (i, (url, date)) in dated.enumerated() where date < cutoff || i >= 4_000 { try? fm.removeItem(at: url) }
    }

    func clear() {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}

/// Runs the crawl on the user's Worker Server (job "research.crawl") and streams real progress.
struct WorkerResearchCrawler: RemoteResearchCrawler {
    let client: WorkerClient

    func crawl(_ request: RemoteCrawlRequest, control: ResearchControl,
               onProgress: @escaping @Sendable (RemoteCrawlProgress) -> Void) async throws -> RemoteCrawlResult {
        let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request))
        let job = try await client.submit(type: "research.crawl", payload: payload)
        let jobID = job.id
        let watcher = Task {
            var paused = false
            while !Task.isCancelled {
                if await control.isCancelled { try? await client.cancel(jobID); return }
                let p = await control.isPaused
                if p != paused {
                    paused = p
                    if p { try? await client.pause(jobID) } else { try? await client.resume(jobID) }
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
        defer { watcher.cancel() }
        let decoder = JSONDecoder()
        streaming: for try await raw in await client.events(for: jobID) {
            guard let data = raw.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let kind = event["kind"] as? String else { continue }
            switch kind {
            case "research":
                if let body = event["data"], let d = try? JSONSerialization.data(withJSONObject: body),
                   let p = try? decoder.decode(RemoteCrawlProgress.self, from: d) { onProgress(p) }
            case "status":
                let status = (event["data"] as? [String: Any])?["status"] as? String
                if ["completed", "failed", "cancelled"].contains(status ?? "") { break streaming }
            default: break
            }
        }
        let raw = try await client.jobData(jobID)
        guard let obj = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else { throw AIProviderError.invalidResponse("job") }
        guard obj["status"] as? String == "completed", let result = obj["result"] else {
            throw AIProviderError.server((obj["error"] as? String) ?? String(localized: "Research job did not finish"))
        }
        return try decoder.decode(RemoteCrawlResult.self, from: JSONSerialization.data(withJSONObject: result))
    }
}

/// Builds DeepSearch from the user's settings: search APIs (keys in the Keychain), public databases,
/// on-device helpers and, for large modes, the Worker Server.
@MainActor
enum ResearchService {
    static let transport: HTTPTransport = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpMaximumConnectionsPerHost = 2
        config.waitsForConnectivity = false
        return ResearchHTTPTransport(session: URLSession(configuration: config))
    }()

    /// Search providers the user configured, free public databases and archives, and the AI provider's
    /// own web search (fallback tier, main web source without a search API).
    static func providers(settings: SettingsData, credentials: CredentialStore, searchModel: AIModel? = nil,
                          engine: SmartEngine? = nil, limits: CostLimits = CostLimits(), tally: ResearchUsageTally? = nil) async -> [WebSearchProvider] {
        var list: [WebSearchProvider] = []
        let paidApproved = settings.researchPaidSearchApproved ?? false
        if let kind = settings.researchProvider.flatMap(SearchProviderKind.init(rawValue:)) {
            switch kind {
            case .brave:
                if paidApproved, let key = try? await credentials.readString(kind.keychainKey), !key.isEmpty {
                    list.append(BraveSearchProvider(apiKey: key, transport: transport))
                }
            case .tavily:
                if paidApproved, let key = try? await credentials.readString(kind.keychainKey), !key.isEmpty {
                    list.append(TavilySearchProvider(apiKey: key, transport: transport))
                }
            case .searxng:
                if let raw = settings.researchSearXNGURL, let url = URL(string: raw), url.scheme == "https" || url.host == "localhost" {
                    list.append(SearXNGSearchProvider(baseURL: url, transport: transport))
                }
            }
        }
        if settings.researchPublicDatabases ?? true {
            list.append(WikipediaSearchProvider(transport: transport))
            list.append(OpenAlexSearchProvider(transport: transport))
        }
        if settings.researchArchives ?? true {
            list.append(InternetArchiveSearchProvider(transport: transport))
        }
        if settings.researchModelSearch ?? true, let searchModel, let engine, let tally {
            list.append(ModelWebSearchProvider(model: searchModel, engine: engine, limits: limits, tally: tally))
        }
        return list
    }

    /// The model whose official web search tool DeepSearch may use: the answering model if it can search,
    /// otherwise a connected one (subscription before paid API).
    static func searchModel(preferred: AIModel, usable: [AIModel]) -> AIModel? {
        if preferred.capabilities.contains(.webSearch) { return preferred }
        let candidates = usable.filter { $0.capabilities.contains(.webSearch) && $0.provider != .apple }
        return candidates.first { $0.provider == preferred.provider && $0.accessMode == preferred.accessMode }
            ?? candidates.first { $0.accessMode != .api } ?? candidates.first
    }

    static func hasGeneralWebSearch(_ providers: [WebSearchProvider]) -> Bool {
        providers.contains { $0.role == .web || $0.role == .modelFallback }
    }

    static func languages(for question: String) -> [String] {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(question.prefix(1_000)))
        let detected = recognizer.dominantLanguage?.rawValue.prefix(2).lowercased() ?? Locale.current.language.languageCode?.identifier ?? "en"
        var langs = [String(detected)]
        if !langs.contains("en") { langs.append("en") }
        return langs
    }
}

extension SettingsData {
    var researchMode: ResearchMode {
        get { researchModeRaw.flatMap(ResearchMode.init(rawValue:)) ?? .auto }
        set { researchModeRaw = newValue.rawValue }
    }

    func researchLimits(for mode: ResearchMode) -> ResearchLimits {
        var l = ResearchLimits.defaults(for: mode)
        if let minutes = researchMaxMinutes, minutes > 0 { l.maxSeconds = minutes * 60 }
        if let pages = researchMaxPages?[mode.rawValue], pages > 0 { l.maxPages = min(pages, mode.pageCap) }
        l.maxTokens = researchMaxTokens
        l.maxCostUSD = researchMaxCostUSD
        return l
    }
}


extension StoredMessage {
    /// Position of the provider-side background job behind this answer (nil when none is running).
    var backgroundCheckpoint: ResponseCheckpoint? {
        get { backgroundCheckpointRaw.flatMap { try? JSONDecoder().decode(ResponseCheckpoint.self, from: Data($0.utf8)) } }
        set { backgroundCheckpointRaw = newValue.flatMap { (try? JSONEncoder().encode($0)).flatMap { String(data: $0, encoding: .utf8) } } }
    }
}
