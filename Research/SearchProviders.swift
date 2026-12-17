import Foundation

public struct SearchHit: Sendable, Hashable {
    public var url: URL
    public var title: String
    public var snippet: String
    public var published: String?
    public var provider: String
    public var rank: Int
    public init(url: URL, title: String, snippet: String, published: String?, provider: String, rank: Int) {
        self.url = url; self.title = title; self.snippet = snippet; self.published = published; self.provider = provider; self.rank = rank
    }
}

public enum SearchError: Error, LocalizedError, Equatable {
    case unauthorized(String)
    case rateLimited(String, retryAfter: Double?)
    case server(String, Int)
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized(let p): return String(localized: "\(p): the API key was rejected.")
        case .rateLimited(let p, _): return String(localized: "\(p): rate limit reached.")
        case .server(let p, let code): return String(localized: "\(p): server error \(code).")
        case .invalid(let p): return String(localized: "\(p): unexpected response.")
        }
    }

    var isTransient: Bool {
        switch self { case .rateLimited, .server: return true; default: return false }
    }
}

/// Official search APIs only (no scraping of search engine result pages).
public protocol WebSearchProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    /// Highest result page index this provider supports (0-based).
    var maxPage: Int { get }
    func search(_ query: String, language: String?, page: Int) async throws -> [SearchHit]
}

public enum SearchProviderKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case brave, tavily, searxng
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .brave: return "Brave Search API"
        case .tavily: return "Tavily"
        case .searxng: return "SearXNG"
        }
    }
    public var keychainKey: String { "research.search.\(rawValue)" }
    public var needsKey: Bool { self != .searxng }
    public var needsURL: Bool { self == .searxng }
    public var signupURL: URL? {
        switch self {
        case .brave: return URL(string: "https://brave.com/search/api/")
        case .tavily: return URL(string: "https://tavily.com")
        case .searxng: return URL(string: "https://docs.searxng.org")
        }
    }
}

let researchUserAgent = "SmartCodeResearch/1.0 (+https://github.com/toniblaszka-tech/SmartCode)"

private func check(_ response: HTTPURLResponse, provider: String) throws {
    switch response.statusCode {
    case 200..<300: return
    case 401, 403: throw SearchError.unauthorized(provider)
    case 429:
        let retry = response.value(forHTTPHeaderField: "Retry-After").flatMap { Double($0) }
        throw SearchError.rateLimited(provider, retryAfter: retry)
    default: throw SearchError.server(provider, response.statusCode)
    }
}

private func json(_ data: Data, provider: String) throws -> [String: Any] {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SearchError.invalid(provider) }
    return obj
}

/// Brave Search API (https://api.search.brave.com). Billed per query by Brave to the key owner.
public struct BraveSearchProvider: WebSearchProvider {
    public let id = "brave"
    public let displayName = "Brave Search"
    public let maxPage = 9
    let apiKey: String
    let transport: HTTPTransport

    public init(apiKey: String, transport: HTTPTransport) { self.apiKey = apiKey; self.transport = transport }

    public func search(_ query: String, language: String?, page: Int) async throws -> [SearchHit] {
        var c = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")!
        c.queryItems = [URLQueryItem(name: "q", value: String(query.prefix(380))), URLQueryItem(name: "count", value: "20"),
                        URLQueryItem(name: "offset", value: String(min(page, maxPage))), URLQueryItem(name: "safesearch", value: "moderate")]
        if let language, language.count == 2 { c.queryItems?.append(URLQueryItem(name: "search_lang", value: language)) }
        var r = URLRequest(url: c.url!)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue(apiKey, forHTTPHeaderField: "X-Subscription-Token")
        r.timeoutInterval = 20
        let (data, response) = try await transport.data(for: r)
        try check(response, provider: displayName)
        let results = ((try json(data, provider: displayName))["web"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
        return results.enumerated().compactMap { i, item in
            guard let raw = item["url"] as? String, let url = URL(string: raw) else { return nil }
            return SearchHit(url: url, title: HTMLExtractor.clean(HTMLExtractor.stripTags(item["title"] as? String ?? raw)),
                             snippet: HTMLExtractor.clean(HTMLExtractor.stripTags(item["description"] as? String ?? "")),
                             published: item["page_age"] as? String ?? item["age"] as? String, provider: id, rank: page * 20 + i)
        }
    }
}

/// Tavily Search API (https://tavily.com). Billed per request by Tavily to the key owner.
public struct TavilySearchProvider: WebSearchProvider {
    public let id = "tavily"
    public let displayName = "Tavily"
    public let maxPage = 0
    let apiKey: String
    let transport: HTTPTransport

    public init(apiKey: String, transport: HTTPTransport) { self.apiKey = apiKey; self.transport = transport }

    public func search(_ query: String, language: String?, page: Int) async throws -> [SearchHit] {
        guard page == 0 else { return [] }
        var r = URLRequest(url: URL(string: "https://api.tavily.com/search")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        r.timeoutInterval = 30
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "query": String(query.prefix(380)), "max_results": 20, "search_depth": "basic", "include_answer": false,
        ] as [String: Any])
        let (data, response) = try await transport.data(for: r)
        try check(response, provider: displayName)
        let results = (try json(data, provider: displayName))["results"] as? [[String: Any]] ?? []
        return results.enumerated().compactMap { i, item in
            guard let raw = item["url"] as? String, let url = URL(string: raw) else { return nil }
            return SearchHit(url: url, title: item["title"] as? String ?? raw, snippet: String((item["content"] as? String ?? "").prefix(400)),
                             published: item["published_date"] as? String, provider: id, rank: i)
        }
    }
}

/// A SearXNG instance the user runs or trusts (JSON output must be enabled on the instance).
public struct SearXNGSearchProvider: WebSearchProvider {
    public let id = "searxng"
    public let displayName = "SearXNG"
    public let maxPage = 4
    let baseURL: URL
    let transport: HTTPTransport

    public init(baseURL: URL, transport: HTTPTransport) { self.baseURL = baseURL; self.transport = transport }

    public func search(_ query: String, language: String?, page: Int) async throws -> [SearchHit] {
        guard var c = URLComponents(url: baseURL.appendingPathComponent("search"), resolvingAgainstBaseURL: false) else {
            throw SearchError.invalid(displayName)
        }
        c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "format", value: "json"),
                        URLQueryItem(name: "pageno", value: String(page + 1))]
        if let language { c.queryItems?.append(URLQueryItem(name: "language", value: language)) }
        guard let url = c.url else { throw SearchError.invalid(displayName) }
        var r = URLRequest(url: url)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue(researchUserAgent, forHTTPHeaderField: "User-Agent")
        r.timeoutInterval = 20
        let (data, response) = try await transport.data(for: r)
        try check(response, provider: displayName)
        let results = (try json(data, provider: displayName))["results"] as? [[String: Any]] ?? []
        return results.enumerated().compactMap { i, item in
            guard let raw = item["url"] as? String, let url = URL(string: raw) else { return nil }
            return SearchHit(url: url, title: item["title"] as? String ?? raw, snippet: item["content"] as? String ?? "",
                             published: item["publishedDate"] as? String, provider: id, rank: page * 20 + i)
        }
    }
}

/// Wikipedia's official MediaWiki search API (free, no key). Public reference database.
public struct WikipediaSearchProvider: WebSearchProvider {
    public let id = "wikipedia"
    public let displayName = "Wikipedia"
    public let maxPage = 2
    let transport: HTTPTransport

    public init(transport: HTTPTransport) { self.transport = transport }

    public func search(_ query: String, language: String?, page: Int) async throws -> [SearchHit] {
        let lang = (language?.count == 2 ? language! : "en").lowercased()
        var c = URLComponents(string: "https://\(lang).wikipedia.org/w/api.php")!
        c.queryItems = [URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "list", value: "search"),
                        URLQueryItem(name: "srsearch", value: String(query.prefix(300))), URLQueryItem(name: "srlimit", value: "10"),
                        URLQueryItem(name: "sroffset", value: String(page * 10)), URLQueryItem(name: "format", value: "json"),
                        URLQueryItem(name: "utf8", value: "1")]
        var r = URLRequest(url: c.url!)
        r.setValue(researchUserAgent, forHTTPHeaderField: "User-Agent")
        r.timeoutInterval = 15
        let (data, response) = try await transport.data(for: r)
        try check(response, provider: displayName)
        let results = ((try json(data, provider: displayName))["query"] as? [String: Any])?["search"] as? [[String: Any]] ?? []
        return results.enumerated().compactMap { i, item in
            guard let title = item["title"] as? String,
                  let path = title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "https://\(lang).wikipedia.org/wiki/\(path)") else { return nil }
            return SearchHit(url: url, title: title, snippet: HTMLExtractor.clean(HTMLExtractor.stripTags(item["snippet"] as? String ?? "")),
                             published: item["timestamp"] as? String, provider: id, rank: page * 10 + i)
        }
    }
}

/// OpenAlex (https://openalex.org): free, open index of scholarly works. Only open-access full texts are followed.
public struct OpenAlexSearchProvider: WebSearchProvider {
    public let id = "openalex"
    public let displayName = "OpenAlex"
    public let maxPage = 3
    let transport: HTTPTransport

    public init(transport: HTTPTransport) { self.transport = transport }

    public func search(_ query: String, language: String?, page: Int) async throws -> [SearchHit] {
        var c = URLComponents(string: "https://api.openalex.org/works")!
        c.queryItems = [URLQueryItem(name: "search", value: String(query.prefix(300))), URLQueryItem(name: "per-page", value: "15"),
                        URLQueryItem(name: "page", value: String(page + 1)), URLQueryItem(name: "filter", value: "is_oa:true"),
                        URLQueryItem(name: "select", value: "display_name,publication_date,open_access,doi,primary_location")]
        var r = URLRequest(url: c.url!)
        r.setValue(researchUserAgent, forHTTPHeaderField: "User-Agent")
        r.timeoutInterval = 20
        let (data, response) = try await transport.data(for: r)
        try check(response, provider: displayName)
        let results = (try json(data, provider: displayName))["results"] as? [[String: Any]] ?? []
        return results.enumerated().compactMap { i, item in
            let oa = (item["open_access"] as? [String: Any])?["oa_url"] as? String
            let landing = ((item["primary_location"] as? [String: Any])?["landing_page_url"]) as? String
            guard let raw = oa ?? landing ?? item["doi"] as? String, let url = URL(string: raw) else { return nil }
            return SearchHit(url: url, title: item["display_name"] as? String ?? raw, snippet: "",
                             published: item["publication_date"] as? String, provider: id, rank: page * 15 + i)
        }
    }
}
