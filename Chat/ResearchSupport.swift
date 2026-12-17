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
        return URLSessionTransport(session: URLSession(configuration: config))
    }()

    /// Search providers the user configured, plus free public databases.
    static func providers(settings: SettingsData, credentials: CredentialStore) async -> [WebSearchProvider] {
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
        return list
    }

    static func hasGeneralWebSearch(_ providers: [WebSearchProvider]) -> Bool {
        providers.contains { ["brave", "tavily", "searxng"].contains($0.id) }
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
