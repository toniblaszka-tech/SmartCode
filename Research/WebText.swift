import Foundation

// MARK: - URL normalisation

public enum URLNormalizer {
    static let trackingParameters: Set<String> = [
        "fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid", "igshid", "ref", "ref_src", "ref_url", "spm", "_hsenc",
        "_hsmi", "yclid", "oly_anon_id", "oly_enc_id", "vero_id", "si", "feature",
    ]

    /// http(s) only; lower-case scheme/host, no fragment, default port, tracking parameters or trailing slash.
    public static func normalize(_ url: URL) -> URL? {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = c.host?.lowercased(), !host.isEmpty else { return nil }
        c.scheme = scheme
        c.host = host
        c.fragment = nil
        if (scheme == "http" && c.port == 80) || (scheme == "https" && c.port == 443) { c.port = nil }
        if let items = c.queryItems {
            let kept = items.filter { item in
                let n = item.name.lowercased()
                return !n.hasPrefix("utm_") && !trackingParameters.contains(n)
            }.sorted { $0.name < $1.name }
            c.queryItems = kept.isEmpty ? nil : kept
        }
        if c.path.count > 1, c.path.hasSuffix("/") { c.path = String(c.path.dropLast()) }
        if c.path.isEmpty { c.path = "/" }
        return c.url
    }

    /// Key for duplicate detection: ignores scheme and a leading "www." / "m.".
    public static func key(_ url: URL) -> String? {
        guard let n = normalize(url), var host = n.host else { return nil }
        for prefix in ["www.", "m.", "mobile."] where host.hasPrefix(prefix) { host = String(host.dropFirst(prefix.count)) }
        var path = n.path
        if let q = n.query { path += "?" + q }
        return host + path
    }

    /// Registrable domain ("news.bbc.co.uk" → "bbc.co.uk"); used for source independence.
    public static func domain(_ host: String) -> String {
        let labels = host.lowercased().split(separator: ".").map(String.init)
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let secondLevel: Set<String> = ["co", "com", "ac", "gov", "org", "net", "edu", "gv", "or", "ne", "go", "mil", "nic"]
        let take = secondLevel.contains(labels[labels.count - 2]) && labels.last!.count == 2 ? 3 : 2
        return labels.suffix(take).joined(separator: ".")
    }
}

// MARK: - Network guard

/// Blocks local and private network targets so web content can never make SmartCode reach
/// devices in the user's network (or cloud metadata endpoints on the server).
public enum NetworkGuard {
    public static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if let port = url.port, port != 80, port != 443 { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".internal")
            || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa") || !host.contains(".") && !host.contains(":") {
            return false
        }
        if host.contains(":") || host.hasPrefix("[") { return isPublicIPv6(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) }
        let parts = host.split(separator: ".")
        if parts.count == 4, parts.allSatisfy({ Int($0) != nil }) {
            let o = parts.compactMap { Int($0) }
            guard o.allSatisfy({ (0...255).contains($0) }) else { return false }
            return isPublicIPv4(o)
        }
        return true
    }

    static func isPublicIPv4(_ o: [Int]) -> Bool {
        switch (o[0], o[1]) {
        case (0, _), (10, _), (127, _): return false
        case (169, 254): return false
        case (172, 16...31): return false
        case (192, 168): return false
        case (100, 64...127): return false
        case (198, 18...19): return false
        case (224...255, _): return false
        default: return true
        }
    }

    static func isPublicIPv6(_ h: String) -> Bool {
        let l = h.lowercased()
        if l == "::1" || l == "::" { return false }
        if l.hasPrefix("fc") || l.hasPrefix("fd") || l.hasPrefix("fe8") || l.hasPrefix("fe9") || l.hasPrefix("fea") || l.hasPrefix("feb") { return false }
        if l.hasPrefix("::ffff:") { return false }
        return true
    }
}

// MARK: - HTML extraction

public struct ExtractedPage: Sendable {
    public var title: String
    public var description: String?
    public var text: String
    public var published: String?
    public var language: String?
    public var canonical: URL?
    public var links: [(url: URL, text: String)]
}

public enum HTMLExtractor {
    private static func regex(_ p: String, _ opts: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]) -> NSRegularExpression {
        // Patterns are constants; force-try is safe and keeps call sites short.
        try! NSRegularExpression(pattern: p, options: opts)
    }

    private static let removeBlocks = regex(#"<(script|style|noscript|svg|template|iframe|nav|footer|aside|form|button|select|canvas|object|header)\b[^>]*>.*?</\1\s*>"#)
    private static let comments = regex(#"<!--.*?-->"#)
    private static let blockTags = regex(#"</?(p|div|br|li|h[1-6]|tr|section|article|blockquote|pre|table|ul|ol|dd|dt|figcaption|main|hr)\b[^>]*>"#)
    private static let anyTag = regex(#"<[^>]+>"#)
    private static let titleTag = regex(#"<title[^>]*>(.*?)</title>"#)
    private static let metaTag = regex(#"<meta\b[^>]*>"#)
    private static let linkTag = regex(#"<link\b[^>]*>"#)
    private static let attribute = regex(#"([a-zA-Z:_-]+)\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))"#)
    private static let anchor = regex(#"<a\b([^>]*)>(.*?)</a\s*>"#)
    private static let htmlLang = regex(#"<html\b[^>]*\blang\s*=\s*["']?([a-zA-Z-]{2,12})"#)
    private static let jsonLDDate = regex(#""datePublished"\s*:\s*"([^"]{6,40})""#)
    private static let timeTag = regex(#"<time\b[^>]*\bdatetime\s*=\s*["']([^"']{6,40})["']"#)
    private static let mainContent = regex(#"<(article|main)\b[^>]*>(.*?)</\1\s*>"#)

    static func attributes(_ tag: String) -> [String: String] {
        var out: [String: String] = [:]
        let ns = tag as NSString
        for m in attribute.matches(in: tag, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1)).lowercased()
            var value = ""
            for g in 3...5 where m.range(at: g).location != NSNotFound { value = ns.substring(with: m.range(at: g)); break }
            out[name] = decodeEntities(value)
        }
        return out
    }

    public static func extract(html raw: String, baseURL: URL) -> ExtractedPage {
        let html = raw.count > 3_000_000 ? String(raw.prefix(3_000_000)) : raw
        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)

        var title = titleTag.firstMatch(in: html, range: full).map { clean(ns.substring(with: $0.range(at: 1))) } ?? ""
        var description: String?
        var published: String?
        for m in metaTag.matches(in: html, range: full).prefix(200) {
            let a = attributes(ns.substring(with: m.range))
            let key = (a["property"] ?? a["name"] ?? a["itemprop"] ?? "").lowercased()
            guard let content = a["content"], !content.isEmpty else { continue }
            switch key {
            case "og:title" where title.isEmpty: title = content
            case "description", "og:description": if description == nil { description = content }
            case "article:published_time", "datepublished", "date", "dc.date", "dc.date.issued", "citation_publication_date",
                 "citation_date", "pubdate", "publishdate", "og:published_time", "sailthru.date":
                if published == nil { published = content }
            default: break
            }
        }
        if published == nil, let m = jsonLDDate.firstMatch(in: html, range: full) { published = ns.substring(with: m.range(at: 1)) }
        if published == nil, let m = timeTag.firstMatch(in: html, range: full) { published = ns.substring(with: m.range(at: 1)) }
        var canonical: URL?
        for m in linkTag.matches(in: html, range: full).prefix(100) {
            let a = attributes(ns.substring(with: m.range))
            if a["rel"]?.lowercased() == "canonical", let href = a["href"] { canonical = URL(string: href, relativeTo: baseURL)?.absoluteURL }
        }
        let language = htmlLang.firstMatch(in: html, range: full).map { ns.substring(with: $0.range(at: 1)).lowercased() }

        // Links with anchor text (for following relevant links).
        var links: [(url: URL, text: String)] = []
        var seen = Set<String>()
        for m in anchor.matches(in: html, range: full) {
            guard links.count < 400 else { break }
            let attrs = attributes("<a " + ns.substring(with: m.range(at: 1)) + ">")
            guard let href = attrs["href"], !href.hasPrefix("#"), !href.lowercased().hasPrefix("javascript:"),
                  !href.lowercased().hasPrefix("mailto:"), let url = URL(string: href, relativeTo: baseURL)?.absoluteURL,
                  let n = URLNormalizer.normalize(url), seen.insert(n.absoluteString).inserted else { continue }
            let text = clean(stripTags(ns.substring(with: m.range(at: 2))))
            links.append((url: n, text: String(text.prefix(160))))
        }

        // Main text: <article>/<main> when substantial, else the whole body.
        var body = comments.stringByReplacingMatches(in: html, range: full, withTemplate: " ")
        body = removeBlocks.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: (body as NSString).length), withTemplate: " ")
        let bodyNS = body as NSString
        let mains = mainContent.matches(in: body, range: NSRange(location: 0, length: bodyNS.length))
            .map { bodyNS.substring(with: $0.range(at: 2)) }
        if let best = mains.max(by: { $0.count < $1.count }), stripTags(best).count > 600 { body = best }
        let text = textContent(body)

        return ExtractedPage(title: title.isEmpty ? (baseURL.host ?? "") : String(title.prefix(300)),
                             description: description.map { String($0.prefix(500)) },
                             text: text, published: published, language: language, canonical: canonical, links: links)
    }

    static func stripTags(_ s: String) -> String {
        anyTag.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: " ")
    }

    static func textContent(_ html: String) -> String {
        var s = blockTags.stringByReplacingMatches(in: html, range: NSRange(location: 0, length: (html as NSString).length), withTemplate: "\n")
        s = stripTags(s)
        s = decodeEntities(s)
        var lines: [String] = []
        for line in s.components(separatedBy: "\n") {
            let t = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\u{00A0}" }).joined(separator: " ")
            // Drop menu/footer crumbs: very short lines without sentence punctuation.
            let words = t.split(separator: " ").count
            if words >= 5 || (words >= 3 && t.last.map { ".:!?;)".contains($0) } == true) { lines.append(t) }
        }
        return String(lines.joined(separator: "\n").prefix(250_000))
    }

    static func clean(_ s: String) -> String {
        decodeEntities(s).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "hellip": "…",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß", "euro": "€", "copy": "©",
        "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "laquo": "«", "raquo": "»", "deg": "°", "eacute": "é", "egrave": "è",
    ]
    private static let entityPattern = regex(#"&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z]{2,8});"#, [])

    public static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in entityPattern.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let name = ns.substring(with: m.range(at: 1))
            var replacement: String?
            if name.hasPrefix("#x"), let v = UInt32(name.dropFirst(2), radix: 16), let u = UnicodeScalar(v) { replacement = String(Character(u)) }
            else if name.hasPrefix("#"), let v = UInt32(name.dropFirst()), let u = UnicodeScalar(v) { replacement = String(Character(u)) }
            else { replacement = entities[name] }
            out += replacement ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}

// MARK: - robots.txt

/// Parsed robots.txt rules for SmartCode's crawler (RFC 9309: longest match wins, Allow wins ties).
public struct RobotsRules: Sendable {
    public static let agentToken = "smartcoderesearch"
    public var allow: [String] = []
    public var disallow: [String] = []
    public var crawlDelay: Double?

    public static let allowAll = RobotsRules()
    public static let disallowAll = RobotsRules(allow: [], disallow: ["/"], crawlDelay: nil)

    public init(allow: [String] = [], disallow: [String] = [], crawlDelay: Double? = nil) {
        self.allow = allow; self.disallow = disallow; self.crawlDelay = crawlDelay
    }

    public static func parse(_ text: String) -> RobotsRules {
        struct Group { var agents: [String] = []; var allow: [String] = []; var disallow: [String] = []; var delay: Double?; var hasRules = false }
        var groups: [Group] = []
        var current = Group()
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard let colon = line.firstIndex(of: ":") else { continue }
            let field = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch field {
            case "user-agent":
                if current.hasRules { groups.append(current); current = Group() }
                current.agents.append(value.lowercased())
            case "allow": current.hasRules = true; if !value.isEmpty { current.allow.append(value) }
            case "disallow": current.hasRules = true; if !value.isEmpty { current.disallow.append(value) }
            case "crawl-delay": current.hasRules = true; current.delay = Double(value)
            default: break
            }
        }
        if !current.agents.isEmpty { groups.append(current) }
        // RFC 9309: match our product token (case-insensitive), not arbitrary substrings such as "search".
        let specific = groups.filter { g in g.agents.contains { $0 == agentToken || $0 == "smartcode" || $0.hasPrefix(agentToken + "/") } }
        let chosen = specific.isEmpty ? groups.filter { $0.agents.contains("*") } : specific
        guard !chosen.isEmpty else { return .allowAll }
        return RobotsRules(allow: chosen.flatMap(\.allow), disallow: chosen.flatMap(\.disallow), crawlDelay: chosen.compactMap(\.delay).max())
    }

    public func allows(_ url: URL) -> Bool {
        var path = url.path.isEmpty ? "/" : url.path
        if let q = url.query { path += "?" + q }
        let a = allow.filter { Self.matches($0, path) }.map(\.count).max() ?? -1
        let d = disallow.filter { Self.matches($0, path) }.map(\.count).max() ?? -1
        return d < 0 || a >= d
    }

    static func matches(_ pattern: String, _ path: String) -> Bool {
        var p = pattern
        let anchored = p.hasSuffix("$")
        if anchored { p.removeLast() }
        if !p.contains("*") { return anchored ? path == p : path.hasPrefix(p) }
        let escaped = NSRegularExpression.escapedPattern(for: p).replacingOccurrences(of: "\\*", with: ".*")
        return path.range(of: "^" + escaped + (anchored ? "$" : ""), options: .regularExpression) != nil
    }
}
