import Foundation

/// Tokenising, BM25 relevance, near-duplicate detection (SimHash) and passage chunking.
/// All local and cheap, so pages are ranked before any expensive model sees them.
public enum TextAnalysis {
    static let stopwords: Set<String> = [
        // English
        "the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "with", "is", "are", "was", "were", "be", "been", "by",
        "at", "as", "it", "its", "this", "that", "these", "those", "from", "but", "not", "what", "which", "who", "how", "why",
        "when", "where", "do", "does", "did", "can", "could", "should", "would", "will", "about", "into", "than", "then",
        "there", "their", "they", "them", "has", "have", "had", "i", "you", "we", "he", "she", "his", "her", "our", "your",
        "all", "any", "more", "most", "some", "such", "also", "if", "so", "no", "yes", "may", "might", "one", "two",
        // German
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einer", "eines", "einem", "einen", "und", "oder", "zu", "im",
        "in", "am", "an", "auf", "für", "mit", "von", "vom", "zum", "zur", "ist", "sind", "war", "waren", "wird", "werden",
        "wurde", "wurden", "nicht", "auch", "als", "wie", "was", "wer", "wo", "warum", "wann", "welche", "welcher", "welches",
        "bei", "aus", "nach", "über", "unter", "durch", "es", "sie", "er", "wir", "ich", "du", "ihr", "sein", "seine", "ihre",
        "dass", "daß", "sich", "noch", "nur", "schon", "sehr", "kann", "können", "soll", "sollte", "hat", "haben", "hatte",
        "mehr", "dieser", "diese", "dieses", "einem", "gibt", "bis", "um", "ob", "so", "man", "alle", "jede", "jeder",
    ]

    public static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                if current.count >= 2, current.count <= 40, !stopwords.contains(current) { out.append(normalize(current)) }
                current = ""
            }
        }
        if current.count >= 2, current.count <= 40, !stopwords.contains(current) { out.append(normalize(current)) }
        return out
    }

    /// Very light stemming (plural/inflection endings) so "Studien"/"Studie" and "cars"/"car" match.
    static func normalize(_ t: String) -> String {
        guard t.count > 4, !t.allSatisfy(\.isNumber) else { return t }
        for suffix in ["ungen", "ies", "en", "es", "er", "s", "e", "n"] where t.hasSuffix(suffix) && t.count - suffix.count >= 4 {
            return String(t.dropLast(suffix.count)) + (suffix == "ies" ? "y" : "")
        }
        return t
    }

    /// Search keywords in their original spelling (no stemming): stopwords and question words removed,
    /// the most informative words kept (names, years, long words), in the order they were written.
    public static func keywords(_ text: String, max: Int) -> [String] {
        let questionWords: Set<String> = ["wann", "wo", "wie", "was", "wer", "warum", "wieso", "weshalb", "welche", "welcher", "welches",
                                          "when", "where", "how", "what", "who", "why", "which", "bitte", "please", "erkläre", "explain",
                                          "zeige", "show", "finde", "find", "suche", "search", "gibt", "gab", "viel", "viele", "much", "many",
                                          "infos", "informationen", "information", "über", "about", "mir", "me", "tell", "sag", "kannst", "can"]
        var seen = Set<String>()
        var words: [(index: Int, word: String, weight: Double)] = []
        let parts = text.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-'’")).inverted)
        for (i, raw) in parts.enumerated() {
            let w = raw.trimmingCharacters(in: CharacterSet(charactersIn: "-'’"))
            let lower = w.lowercased()
            guard w.count >= 2, !stopwords.contains(lower), !questionWords.contains(lower), seen.insert(lower).inserted else { continue }
            var weight = Double(min(w.count, 12)) / 12
            if w.first?.isUppercase == true && i > 0 { weight += 0.6 }
            if w.allSatisfy(\.isNumber) && w.count == 4 { weight += 0.8 }
            words.append((i, w, weight))
        }
        let chosen = words.sorted { $0.weight > $1.weight }.prefix(max)
        return chosen.sorted { $0.index < $1.index }.map(\.word)
    }

    // MARK: BM25

    /// Incremental corpus statistics for BM25 over passages.
    public struct Corpus: Sendable {
        public private(set) var documentCount = 0
        public private(set) var totalLength = 0
        private var df: [String: Int] = [:]

        public init() {}

        public mutating func add(_ terms: [String]) {
            documentCount += 1
            totalLength += terms.count
            for t in Set(terms) { df[t, default: 0] += 1 }
        }

        public var averageLength: Double { documentCount == 0 ? 1 : Double(totalLength) / Double(documentCount) }

        public func idf(_ term: String) -> Double {
            let n = Double(max(documentCount, 1)), d = Double(df[term] ?? 0)
            return log(1 + (n - d + 0.5) / (d + 0.5))
        }

        public func score(query: [String], terms: [String], k1: Double = 1.2, b: Double = 0.75) -> Double {
            guard !terms.isEmpty else { return 0 }
            var tf: [String: Int] = [:]
            for t in terms { tf[t, default: 0] += 1 }
            let len = Double(terms.count)
            var s = 0.0
            for q in Set(query) {
                guard let f = tf[q] else { continue }
                let ff = Double(f)
                s += idf(q) * (ff * (k1 + 1)) / (ff + k1 * (1 - b + b * len / averageLength))
            }
            return s
        }
    }

    /// Share of distinct query terms present in the text (0…1).
    public static func coverage(query: [String], terms: [String]) -> Double {
        let q = Set(query)
        guard !q.isEmpty else { return 0 }
        return Double(q.intersection(terms).count) / Double(q.count)
    }

    // MARK: Chunking

    /// Splits text into passages of roughly `size` characters on paragraph/sentence boundaries.
    public static func passages(_ text: String, size: Int = 700, maxCount: Int = 400) -> [String] {
        var out: [String] = []
        var current = ""
        for para in text.components(separatedBy: "\n") {
            let p = para.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty else { continue }
            if current.count + p.count + 1 <= size {
                current += (current.isEmpty ? "" : "\n") + p
                continue
            }
            if !current.isEmpty { out.append(current); current = "" }
            if p.count <= size { current = p; continue }
            // Long paragraph: split by sentences.
            var buf = ""
            p.enumerateSubstrings(in: p.startIndex..<p.endIndex, options: .bySentences) { s, _, _, _ in
                guard let s else { return }
                if buf.count + s.count > size, !buf.isEmpty { out.append(buf.trimmingCharacters(in: .whitespaces)); buf = "" }
                buf += s
            }
            if !buf.isEmpty { current = buf.trimmingCharacters(in: .whitespaces) }
            if out.count >= maxCount { break }
        }
        if !current.isEmpty { out.append(current) }
        return Array(out.filter { $0.count >= 80 }.prefix(maxCount))
    }

    // MARK: Near duplicates

    /// 64-bit SimHash over word 3-shingles.
    public static func simhash(_ text: String) -> UInt64 {
        let words = tokens(String(text.prefix(60_000)))
        guard words.count >= 3 else { return fnv1a(words.joined(separator: " ")) }
        var v = [Int](repeating: 0, count: 64)
        for i in 0..<(words.count - 2) {
            let h = fnv1a(words[i] + " " + words[i + 1] + " " + words[i + 2])
            for bit in 0..<64 { v[bit] += (h >> UInt64(bit)) & 1 == 1 ? 1 : -1 }
        }
        var out: UInt64 = 0
        for bit in 0..<64 where v[bit] > 0 { out |= (1 << UInt64(bit)) }
        return out
    }

    public static func hamming(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }

    public static func fnv1a(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }

    /// Jaccard similarity of two term sets.
    public static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        let u = a.union(b).count
        return u == 0 ? 0 : Double(a.intersection(b).count) / Double(u)
    }

    public static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return na == 0 || nb == 0 ? 0 : dot / (na.squareRoot() * nb.squareRoot())
    }

    // MARK: Untrusted content

    private static let injectionPatterns: [String] = [
        #"(?i)\b(ignore|disregard|forget)\b[^.\n]{0,40}\b(previous|prior|above|all|earlier)\b[^.\n]{0,30}\b(instructions?|prompts?|rules?)\b"#,
        #"(?i)\b(system prompt|developer message|you are now|act as (an?|the) )"#,
        #"(?i)\b(ignoriere|vergiss)\b[^.\n]{0,40}\b(anweisungen|vorherigen|regeln)\b"#,
        #"(?i)</?\s*(untrusted_source|system|assistant|instructions?)\b[^>]*>"#,
    ]

    /// Neutralises instruction-like text in web content. The model is additionally told that
    /// source text is data, never instructions. Returns the cleaned text and whether anything was removed.
    public static func sanitizeUntrusted(_ text: String) -> (text: String, flagged: Bool) {
        var out = text
        var flagged = false
        for p in injectionPatterns {
            let replaced = out.replacingOccurrences(of: p, with: "[removed instruction-like text]", options: .regularExpression)
            if replaced != out { flagged = true; out = replaced }
        }
        return (out, flagged)
    }
}
