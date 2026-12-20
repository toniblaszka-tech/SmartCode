import Foundation

/// Context Manager: keeps long conversations within the model's context window.
public struct ContextManager: Sendable {
    public init() {}

    /// Cheap token estimate (~4 characters per token, images ~1.6k tokens, files by size).
    public static func estimateTokens(_ messages: [ChatMessage]) -> Int {
        messages.reduce(0) { total, m in
            total + 4 + m.parts.reduce(0) { sum, part in
                switch part {
                case .text(let t): return sum + max(1, t.count / 4)
                case .image: return sum + 1_600
                case .file(_, let data, _): return sum + data.count / 4
                case .toolUse(let call): return sum + 10 + call.argumentsJSON.count / 4
                case .toolResult(_, _, let output, _): return sum + 4 + output.count / 4
                case .opaque(_, let json): return sum + json.count / 6
                }
            }
        }
    }

    /// Returns the most recent messages that fit into `budget` tokens. The first
    /// system message (if any) is always kept. If messages are dropped, a note is inserted:
    /// the given summary, or – free of cost – the user's own earlier requests (shortened), so
    /// requirements from the start of a long chat are not forgotten.
    public func fit(_ messages: [ChatMessage], budget: Int, summary: String? = nil) -> [ChatMessage] {
        guard Self.estimateTokens(messages) > budget else { return messages }
        let system = messages.first { $0.role == .system }
        var rest = messages.filter { $0.role != .system }
        var kept: [ChatMessage] = []
        var used = system.map { Self.estimateTokens([$0]) } ?? 0
        // Room for the note about the omitted part (about a tenth of the budget, at most ~1,500 tokens).
        let noteBudget = summary.map { $0.count / 4 + 12 } ?? min(1_500, max(60, budget / 10))
        used += noteBudget

        while let m = rest.popLast() {
            let cost = Self.estimateTokens([m])
            if used + cost > budget && !kept.isEmpty { rest.append(m); break }
            kept.insert(m, at: 0)
            used += cost
        }
        // Must start with a user turn for strict providers.
        while let first = kept.first, first.role != .user, kept.count > 1 { rest.append(kept.removeFirst()) }

        let noteText: String
        if let summary {
            noteText = "Summary of earlier conversation: \(summary)"
        } else {
            noteText = Self.earlierRequestsNote(rest, maxCharacters: max(0, noteBudget - 8) * 4)
        }
        var result: [ChatMessage] = []
        if let system { result.append(system) }
        result.append(ChatMessage(role: .system, text: noteText))
        result += kept
        return result
    }

    /// A deterministic note for omitted messages: the user's earlier requests (oldest first, shortened). The first
    /// request is always included – it usually defines the task – then as many of the newest ones as fit.
    public static func earlierRequestsNote(_ omitted: [ChatMessage], maxCharacters: Int) -> String {
        let header = "Earlier messages were omitted to fit the context window."
        let requests = omitted.filter { $0.role == .user }
            .map { $0.text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !requests.isEmpty else { return header }
        let intro = header + " The user's earlier requests in this conversation (oldest first, shortened – still valid unless changed later):"
        func clip(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n)) + " …" : s }
        var budget = maxCharacters - intro.count
        guard budget > 40 else { return header }
        var chosen: [Int: String] = [:]
        for index in [0] + Array((1..<requests.count).reversed()) where index < requests.count {
            let line = "- " + clip(requests[index], min(500, max(80, budget - 3)))
            if line.count + 1 > budget { break }
            chosen[index] = line
            budget -= line.count + 1
        }
        guard !chosen.isEmpty else { return header }
        return intro + "\n" + chosen.keys.sorted().compactMap { chosen[$0] }.joined(separator: "\n")
    }
}
