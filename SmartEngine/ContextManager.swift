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
    /// system message (if any) is always kept. If messages are dropped, a short
    /// note is inserted so the model knows earlier context exists.
    public func fit(_ messages: [ChatMessage], budget: Int, summary: String? = nil) -> [ChatMessage] {
        guard Self.estimateTokens(messages) > budget else { return messages }
        let system = messages.first { $0.role == .system }
        var rest = messages.filter { $0.role != .system }
        var kept: [ChatMessage] = []
        var used = system.map { Self.estimateTokens([$0]) } ?? 0
        let noteText = summary.map { "Summary of earlier conversation: \($0)" } ?? "Earlier messages were omitted to fit the context window."
        used += noteText.count / 4 + 4

        while let m = rest.popLast() {
            let cost = Self.estimateTokens([m])
            if used + cost > budget && !kept.isEmpty { break }
            kept.insert(m, at: 0)
            used += cost
        }
        // Must start with a user turn for strict providers.
        while let first = kept.first, first.role != .user, kept.count > 1 { kept.removeFirst() }

        var result: [ChatMessage] = []
        if let system { result.append(system) }
        result.append(ChatMessage(role: .system, text: noteText))
        result += kept
        return result
    }
}
