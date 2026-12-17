import Foundation

/// Custom base URLs (own proxy, gateway, Azure-style endpoint, local server such as LM Studio or Ollama).
public enum EndpointURL {
    public enum Problem: LocalizedError, Equatable {
        case invalid
        case insecure
        public var errorDescription: String? {
            switch self {
            case .invalid: return String(localized: "This is not a valid base URL (example: https://example.com/v1).")
            case .insecure: return String(localized: "Use https. Plain http is only allowed for servers in your local network.")
            }
        }
    }

    /// Keychain key for a provider's custom base URL.
    public static func storageKey(_ provider: ProviderID) -> String { "\(provider.rawValue).base.url" }

    /// Trims spaces and trailing slashes (no "//" when paths are appended). Empty input = provider default (nil).
    public static func normalize(_ raw: String) throws -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(),
              let host = url.host, !host.isEmpty, url.query == nil, url.fragment == nil,
              url.user == nil, url.password == nil else { throw Problem.invalid }
        switch scheme {
        case "https": return url
        case "http": if isLocal(host) { return url } else { throw Problem.insecure }
        default: throw Problem.invalid
        }
    }

    /// localhost, private IPv4 ranges and .local names.
    public static func isLocal(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h == "::1" || h.hasSuffix(".local") { return true }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (127, _), (10, _), (192, 168): return true
        case (172, 16...31): return true
        default: return false
        }
    }

    /// Custom model IDs typed by the user ("gpt-x, my-model\nother").
    public static func modelIDs(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.split { $0 == "," || $0 == "\n" || $0 == ";" }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains(" ") && $0.count <= 200 && seen.insert($0).inserted }
    }
}

extension ProviderID {
    /// The provider's official API base URL (used when no custom URL is set).
    public var defaultAPIBaseURL: URL? {
        switch self {
        case .openAI: return URL(string: "https://api.openai.com/v1")
        case .anthropic: return URL(string: "https://api.anthropic.com/v1")
        default: return compatibleBaseURL
        }
    }
}
