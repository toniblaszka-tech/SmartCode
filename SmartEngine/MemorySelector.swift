import Foundation

/// Picks which remembered items go into a request. Small memories are sent whole; large ones are limited to a
/// character budget, preferring items that share words with the current message, then newer items.
public enum MemorySelector {
    public struct Item: Sendable, Equatable {
        public var text: String
        public var date: Date
        public init(text: String, date: Date) { self.text = text; self.date = date }
    }

    public static func select(_ items: [Item], query: String, maxCharacters: Int = 6_000) -> [Item] {
        let total = items.reduce(0) { $0 + $1.text.count + 3 }
        guard total > maxCharacters else { return items }
        let queryWords = words(query)
        let newest = items.map(\.date).max() ?? Date()
        let oldest = items.map(\.date).min() ?? newest
        let span = max(1, newest.timeIntervalSince(oldest))
        let ranked = items.enumerated().map { index, item -> (Int, Double) in
            let overlap = Double(words(item.text).intersection(queryWords).count)
            let recency = item.date.timeIntervalSince(oldest) / span   // 0 … 1
            return (index, overlap * 2 + recency)
        }.sorted { $0.1 > $1.1 }
        var used = 0
        var chosen = Set<Int>()
        for (index, _) in ranked {
            let cost = items[index].text.count + 3
            if used + cost > maxCharacters { continue }
            chosen.insert(index)
            used += cost
        }
        return items.enumerated().filter { chosen.contains($0.offset) }.map(\.element)
    }

    /// Lower-cased words with at least 4 letters (skips short filler words in any language).
    static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count >= 4 }.map(String.init))
    }
}
