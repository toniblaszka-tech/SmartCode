import Foundation

/// Source Review Agent: rates credibility, type and freshness of a source with transparent rules.
public enum SourceReview {
    static let officialSuffixes = [".gov", ".gov.uk", ".gv.at", ".admin.ch", ".bund.de", ".mil", ".int", ".gouv.fr", ".gob.es",
                                   ".gov.au", ".gc.ca", ".govt.nz", ".europa.eu"]
    static let officialDomains: Set<String> = [
        "europa.eu", "un.org", "who.int", "oecd.org", "worldbank.org", "imf.org", "destatis.de", "bundesregierung.de",
        "bundestag.de", "bundesbank.de", "ecb.europa.eu", "statistik.at", "bfs.admin.ch", "rki.de", "bsi.bund.de",
        "census.gov", "bls.gov", "nasa.gov", "noaa.gov", "ons.gov.uk", "gesetze-im-internet.de", "eur-lex.europa.eu",
        "iso.org", "w3.org", "ietf.org", "rfc-editor.org", "unesco.org", "unicef.org", "wto.org", "iea.org",
    ]
    static let scientificDomains: Set<String> = [
        "doi.org", "arxiv.org", "nature.com", "science.org", "sciencedirect.com", "springer.com", "link.springer.com",
        "wiley.com", "onlinelibrary.wiley.com", "ncbi.nlm.nih.gov", "pubmed.ncbi.nlm.nih.gov", "nih.gov", "plos.org",
        "frontiersin.org", "cell.com", "thelancet.com", "nejm.org", "bmj.com", "jamanetwork.com", "acm.org", "ieee.org",
        "jstor.org", "openalex.org", "semanticscholar.org", "biorxiv.org", "medrxiv.org", "mpg.de", "fraunhofer.de",
        "helmholtz.de", "cochranelibrary.com", "pnas.org", "royalsocietypublishing.org", "mdpi.com", "tandfonline.com",
        "sagepub.com", "oup.com", "academic.oup.com", "cambridge.org",
    ]
    static let reputableDomains: Set<String> = [
        "wikipedia.org", "britannica.com", "reuters.com", "apnews.com", "bbc.com", "bbc.co.uk", "tagesschau.de", "zdf.de",
        "deutschlandfunk.de", "zeit.de", "faz.net", "sueddeutsche.de", "spiegel.de", "handelsblatt.com", "nytimes.com",
        "theguardian.com", "economist.com", "ft.com", "wsj.com", "washingtonpost.com", "heise.de", "golem.de", "statista.com",
        "nzz.ch", "derstandard.at", "orf.at", "srf.ch", "lemonde.fr", "elpais.com", "bloomberg.com", "npr.org", "pbs.org",
        "nationalgeographic.com", "scientificamerican.com", "newscientist.com", "arstechnica.com", "developer.apple.com",
        "developer.mozilla.org", "learn.microsoft.com", "docs.python.org", "github.com", "stackoverflow.com", "dw.com",
        "verbraucherzentrale.de", "stiftung-warentest.de", "test.de", "ourworldindata.org", "pewresearch.org",
    ]
    static let lowDomains: Set<String> = [
        "pinterest.com", "pinterest.de", "facebook.com", "instagram.com", "tiktok.com", "x.com", "twitter.com", "quora.com",
        "answers.com", "blogspot.com", "wordpress.com", "tumblr.com", "gutefrage.net", "yahoo.com", "linkedin.com",
        "scribd.com", "slideshare.net", "medium.com", "substack.com", "reddit.com", "youtube.com",
    ]

    public struct Assessment: Sendable, Equatable {
        public var tier: SourceTier
        public var score: Double
        public var reasons: [String]
    }

    public static func assess(url: URL, textLength: Int, published: Date?, now: Date = Date()) -> Assessment {
        let host = (url.host ?? "").lowercased()
        let domain = URLNormalizer.domain(host)
        var reasons: [String] = []
        let tier: SourceTier
        if officialDomains.contains(domain) || officialDomains.contains(host) || officialSuffixes.contains(where: { host.hasSuffix($0) }) {
            tier = .official; reasons.append(String(localized: "official source"))
        } else if scientificDomains.contains(domain) || scientificDomains.contains(host) || host.hasSuffix(".edu")
                    || host.contains(".ac.") || host.hasPrefix("uni-") || host.contains(".uni-") || domain.hasPrefix("uni-") {
            tier = .scientific; reasons.append(String(localized: "scientific source"))
        } else if reputableDomains.contains(domain) || reputableDomains.contains(host) {
            tier = .reputable; reasons.append(String(localized: "established publisher"))
        } else if lowDomains.contains(domain) {
            tier = .low; reasons.append(String(localized: "user-generated or social content"))
        } else {
            tier = .general
        }
        var score: Double
        switch tier {
        case .official: score = 0.95
        case .scientific: score = 0.9
        case .reputable: score = 0.75
        case .general: score = 0.55
        case .low: score = 0.3
        }
        if url.scheme == "https" { score += 0.02 } else { reasons.append(String(localized: "no HTTPS")) }
        if let published {
            let years = now.timeIntervalSince(published) / (365 * 86_400)
            if years > 5 { score -= 0.05; reasons.append(String(localized: "older than 5 years")) }
            else { score += 0.03 }
        }
        if textLength < 600 { score -= 0.1; reasons.append(String(localized: "little content")) }
        return Assessment(tier: tier, score: max(0, min(1, score)), reasons: reasons)
    }

    /// Parses common publication date formats ("2024-05-01", ISO 8601, "May 1, 2024", "01.05.2024").
    public static func date(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), raw.count >= 4 else { return nil }
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds], [.withFullDate]] {
            iso.formatOptions = options
            if let d = iso.date(from: raw) { return d }
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "dd.MM.yyyy", "MMMM d, yyyy", "MMM d, yyyy",
                       "d MMMM yyyy", "yyyy/MM/dd", "EEE, dd MMM yyyy HH:mm:ss zzz", "yyyy"] {
            f.dateFormat = format
            if let d = f.date(from: String(raw.prefix(40))) { return d }
        }
        if let r = raw.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
            f.dateFormat = "yyyy-MM-dd"
            return f.date(from: String(raw[r]))
        }
        return nil
    }

    /// Short display form "2024-05-01".
    public static func dayString(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}
