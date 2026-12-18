import XCTest
@testable import SmartCodeKit

/// Real searches against the public APIs and real page downloads (CI only: LIVE_RESEARCH=1).
/// Prints "LIVE-RESEARCH" lines with the actual numbers for the report.
final class LiveResearchTests: XCTestCase {
    private var live: Bool { ProcessInfo.processInfo.environment["LIVE_RESEARCH"] == "1" }

    private func transport(timeout: TimeInterval = 20) -> HTTPTransport {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = max(timeout, 60)
        return ResearchHTTPTransport(session: URLSession(configuration: c))
    }

    private func freeProviders() -> [WebSearchProvider] {
        let t = transport()
        return [WikipediaSearchProvider(transport: t), OpenAlexSearchProvider(transport: t), InternetArchiveSearchProvider(transport: t)]
    }

    func testLiveProvidersAnswerRealQueries() async throws {
        try XCTSkipUnless(live, "LIVE_RESEARCH not set")
        let cases: [(WebSearchProvider, String, String)] = [
            (WikipediaSearchProvider(transport: transport()), "Wann wurde der Kölner Dom fertiggestellt?", "de"),
            (WikipediaSearchProvider(transport: transport()), "Eiffel Tower construction Gustave Eiffel", "en"),
            (WikipediaSearchProvider(transport: transport()), "Tour Eiffel construction", "fr"),
            (OpenAlexSearchProvider(transport: transport()), "CRISPR Cas9 off-target effects", "en"),
            (InternetArchiveSearchProvider(transport: transport()), "Titanic 1912 disaster", "en"),
        ]
        var working = 0
        for (provider, query, lang) in cases {
            do {
                let hits = try await provider.search(query, language: lang, page: 0)
                print("LIVE-RESEARCH provider=\(provider.displayName) lang=\(lang) query=\"\(query)\" hits=\(hits.count) first=\(hits.first?.url.absoluteString ?? "-")")
                if !hits.isEmpty { working += 1 }
            } catch {
                let e = SearchError.from(error, provider: provider.displayName)
                print("LIVE-RESEARCH provider=\(provider.displayName) query=\"\(query)\" error=\(e.state.rawValue) \(e.localizedDescription)")
            }
        }
        XCTAssertGreaterThanOrEqual(working, 4, "at least four of five real searches must return results")
    }

    func testLiveEngineResearchesDifferentTopics() async throws {
        try XCTSkipUnless(live, "LIVE_RESEARCH not set")
        let questions: [(String, String, [String])] = [
            ("historical", "Wann wurde der Kölner Dom fertiggestellt und wie lange dauerte der Bau?", ["de", "en"]),
            ("scientific", "Welche Off-Target-Effekte hat CRISPR-Cas9?", ["de", "en"]),
            ("news", "Ergebnis der Bundestagswahl 2025", ["de", "en"]),
            ("technical", "SwiftUI NavigationStack programmatic navigation", ["en"]),
            ("archive", "Untergang der Titanic 1912 zeitgenössische Berichte", ["de", "en"]),
            ("multilingual", "Bauzeit des Eiffelturms und Gustave Eiffel", ["de", "fr", "en"]),
        ]
        let results = await withTaskGroup(of: (String, ResearchProgress).self) { group -> [(String, ResearchProgress)] in
            for (name, question, langs) in questions {
                group.addTask {
                    var config = ResearchConfiguration(mode: .standard, limits: ResearchLimits(maxPages: 20, maxSeconds: 120), languages: langs,
                                                       maxConcurrentFetches: 6, minHostInterval: 1)
                    config.topics = ResearchPrompts.topics(for: question)
                    let engine = ResearchEngine(question: question, providers: self.freeProviders(),
                                                fetcher: HTTPPageFetcher(transport: self.transport()), llm: nil, config: config, onProgress: { _ in })
                    return (name, await engine.run().progress)
                }
            }
            var out: [(String, ResearchProgress)] = []
            for await r in group { out.append(r) }
            return out
        }
        var good = 0
        for (name, p) in results.sorted(by: { $0.0 < $1.0 }) {
            let providers = (p.providerStatus ?? []).map { "\($0.name):\($0.state.rawValue)/\($0.hits)" }.joined(separator: ",")
            print("LIVE-RESEARCH topic=\(name) phase=\(p.phase.rawValue) searches=\(p.queries) discovered=\(p.discovered) fetched=\(p.fetched) analysed=\(p.analyzed) failed=\(p.failed) skipped=\(p.skipped) duplicates=\(p.duplicates) sources=\(p.sources.count) seconds=\(Int(p.elapsed)) providers=[\(providers)] failure=\(p.failure ?? "-")")
            for s in p.sources.prefix(3) { print("LIVE-RESEARCH   source \(s.url)") }
            if p.fetched > 0 && !p.sources.isEmpty { good += 1 }
        }
        XCTAssertGreaterThanOrEqual(good, 5, "at least five of six real research tasks must read pages and find sources")
    }

    /// The user's own regression queries (fallback engine with the free sources only – no AI model in CI).
    /// Records when the first page was read: reading must start while searches still run.
    func testLiveUserRegressionQueries() async throws {
        try XCTSkipUnless(live, "LIVE_RESEARCH not set")
        let questions: [(String, String, [String])] = [
            ("kowal-history", "Historische Informationen über die Stadt Kowal in Polen", ["pl", "de", "en"]),
            ("polish-archives", "Öffentlich zugängliche historische Archive aus Polen", ["pl", "de", "en"]),
            ("nvidia-news", "Aktuelle NVIDIA Nachrichten", ["en", "de"]),
            ("swiftui-docs", "Aktuelle SwiftUI Dokumentation", ["en"]),
            ("oled-science", "Wissenschaftliche Informationen zu OLED-Technologie", ["en", "de"]),
        ]
        final class FirstFetch: @unchecked Sendable {
            let lock = NSLock(); var at: Date?; var searchesAtFirstFetch = 0
            func note(_ p: ResearchProgress) { lock.withLock { if at == nil && p.fetched > 0 { at = Date(); searchesAtFirstFetch = p.queries } } }
        }
        let results = await withTaskGroup(of: (String, ResearchProgress, Double?, Int).self) { group -> [(String, ResearchProgress, Double?, Int)] in
            for (name, question, langs) in questions {
                group.addTask {
                    var config = ResearchConfiguration(mode: .standard, limits: ResearchLimits(maxPages: 20, maxSeconds: 150), languages: langs,
                                                       maxConcurrentFetches: 6, minHostInterval: 1)
                    config.topics = ResearchPrompts.topics(for: question)
                    let first = FirstFetch()
                    let started = Date()
                    let engine = ResearchEngine(question: question, providers: self.freeProviders(),
                                                fetcher: HTTPPageFetcher(transport: self.transport()), llm: nil, config: config,
                                                onProgress: { first.note($0) })
                    let p = await engine.run().progress
                    return (name, p, first.at.map { $0.timeIntervalSince(started) }, first.searchesAtFirstFetch)
                }
            }
            var out: [(String, ResearchProgress, Double?, Int)] = []
            for await r in group { out.append(r) }
            return out
        }
        var good = 0
        for (name, p, firstFetch, searchesThen) in results.sorted(by: { $0.0 < $1.0 }) {
            let providers = (p.providerStatus ?? []).map { "\($0.name):\($0.state.rawValue)/\($0.hits)" }.joined(separator: ",")
            print("LIVE-RESEARCH user=\(name) phase=\(p.phase.rawValue) searches=\(p.queries) discovered=\(p.discovered) fetched=\(p.fetched) analysed=\(p.analyzed) failed=\(p.failed) sources=\(p.sources.count) seconds=\(Int(p.elapsed)) firstFetch=\(firstFetch.map { String(format: "%.1f", $0) } ?? "-")s searchesAtFirstFetch=\(searchesThen) providers=[\(providers)] stop=\(p.stopReason ?? "-") failure=\(p.failure ?? "-")")
            for q in (p.executedQueries ?? []).prefix(6) { print("LIVE-RESEARCH   query \(q)") }
            for src in p.sources.prefix(4) { print("LIVE-RESEARCH   source \(src.url)") }
            if p.fetched > 0 && !p.sources.isEmpty { good += 1 }
            XCTAssertLessThan(p.elapsed, 200, "\(name): the research must end within its time limit")
        }
        XCTAssertGreaterThanOrEqual(good, 3, "at least three of five real research tasks must read pages and find sources")
    }

    func testLiveFailuresAreClassifiedNotReportedAsEmpty() async throws {
        try XCTSkipUnless(live, "LIVE_RESEARCH not set")
        // Invalid key against the real Brave API.
        do {
            _ = try await BraveSearchProvider(apiKey: "invalid-key-smartcode-test", transport: transport()).search("test", language: "en", page: 0)
            XCTFail("an invalid key must not succeed")
        } catch {
            let e = SearchError.from(error, provider: "Brave")
            print("LIVE-RESEARCH invalid-key state=\(e.state.rawValue) status=\(e.httpStatus.map(String.init) ?? "-")")
            XCTAssertEqual(e.state, .invalidKey)
        }
        // Real timeout: a non-routable address never answers.
        do {
            _ = try await SearXNGSearchProvider(baseURL: URL(string: "https://10.255.255.1")!, transport: transport(timeout: 3)).search("Köln", language: "de", page: 0)
            XCTFail("an unreachable host must not succeed")
        } catch {
            let e = SearchError.from(error, provider: "SearXNG")
            print("LIVE-RESEARCH timeout state=\(e.state.rawValue)")
            XCTAssertTrue(e.state == .timeout || e.state == .networkError)
        }
        // Empty result: a nonsense term returns no results, which is not a technical failure.
        let hits = try await WikipediaSearchProvider(transport: transport()).search("xqzvwkjhgfdsapoiuy", language: "de", page: 0)
        print("LIVE-RESEARCH empty hits=\(hits.count)")
        XCTAssertTrue(hits.isEmpty)
    }
}
