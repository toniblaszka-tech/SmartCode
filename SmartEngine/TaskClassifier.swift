import Foundation

public enum TaskKind: String, Codable, Sendable, CaseIterable {
    case chat, coding, math, research, analysis, writing, vision
}

public enum ExecutionMode: String, Codable, Sendable, CaseIterable {
    case chat, agent, multiAgent, work
}

/// Result of analysing a request. Weights are soft signals, not a fixed mapping.
public struct TaskProfile: Sendable, Equatable {
    /// Weight per task kind, summing to ~1.
    public var weights: [TaskKind: Double]
    /// 0 (trivial) … 1 (very complex).
    public var complexity: Double
    public var estimatedInputTokens: Int
    public var needsVision: Bool
    public var needsFiles: Bool
    public var needsTools: Bool
    /// Number of distinct deliverables/steps detected.
    public var deliverableCount: Int

    public var dominantKind: TaskKind {
        weights.max { $0.value < $1.value }?.key ?? .chat
    }

    public func weight(_ kind: TaskKind) -> Double { weights[kind] ?? 0 }
}

/// Task Classifier: extracts features from the conversation and turns them into a
/// soft `TaskProfile`. Bilingual (de/en). Deterministic and fast (runs on-device,
/// no extra model call, so it costs nothing).
public struct TaskClassifier: Sendable {
    public init() {}

    static let signals: [TaskKind: [String]] = [
        .coding: ["code", "swift", "python", "javascript", "typescript", "function", "funktion", "bug", "compile",
                  "kompilier", "stack trace", "exception", "refactor", "api", "sql", "regex", "class ", "klasse",
                  "programm", "implement", "debug", "fehlermeldung", "xcode", "git ", "unit test", "react", "html", "css"],
        .math: ["beweis", "proof", "integral", "ableitung", "derivative", "equation", "gleichung", "berechne",
                "calculate", "wahrscheinlichkeit", "probability", "matrix", "theorem", "lös", "solve", "∫", "√", "≤", "≥"],
        .research: ["recherch", "research", "quellen", "sources", "aktuell", "current", "latest", "neueste",
                    "vergleich", "compare", "studie", "study", "markt", "market", "news", "nachrichten"],
        .analysis: ["analys", "zusammenfass", "summar", "dokument", "document", "pdf", "bericht", "report",
                    "daten", "data", "auswert", "evaluate", "review", "prüf"],
        .writing: ["schreib", "write", "text", "email", "e-mail", "brief", "letter", "essay", "artikel", "article",
                   "formulier", "rephrase", "übersetz", "translate", "gedicht", "story", "geschichte"],
    ]

    static let projectSignals = ["projekt", "project", "app ", "website", "webseite", "anwendung", "application",
                                 "architektur", "architecture", "vollständig", "complete", "end-to-end", "mehrere dateien",
                                 "multiple files", "repository", "backend", "frontend", "deploy"]

    public func classify(messages: [ChatMessage], hasAttachmentsOverride: Bool = false) -> TaskProfile {
        let last = messages.last { $0.role == .user }
        let text = (last?.text ?? "").lowercased()
        let historyTokens = ContextManager.estimateTokens(messages)

        var raw: [TaskKind: Double] = [:]
        for (kind, words) in Self.signals {
            let hits = words.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
            raw[kind] = Double(hits)
        }
        // Structural signals
        if text.contains("```") || text.range(of: #"[{};]\s*\n"#, options: .regularExpression) != nil { raw[.coding, default: 0] += 2 }
        if text.range(of: #"\d+\s*[\+\-\*/\^=]\s*\d+"#, options: .regularExpression) != nil { raw[.math, default: 0] += 1 }
        let needsVision = last?.hasImages ?? false
        let needsFiles = (last?.hasFiles ?? false) || hasAttachmentsOverride
        if needsVision { raw[.vision, default: 0] += 3 }
        if needsFiles { raw[.analysis, default: 0] += 2 }
        raw[.chat] = 0.75 // baseline so short small-talk stays "chat"

        let total = raw.values.reduce(0, +)
        let weights = raw.mapValues { $0 / max(total, 0.0001) }

        // Complexity
        let words = text.split { $0.isWhitespace || $0.isNewline }.count
        let bulletLines = text.split(separator: "\n").filter {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("-") || t.hasPrefix("*") || t.hasPrefix("•") || t.range(of: #"^\d+[\.\)]"#, options: .regularExpression) != nil
        }.count
        let projectHits = Self.projectSignals.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
        var complexity = 0.1
        complexity += min(Double(words) / 400, 0.35)
        complexity += min(Double(bulletLines) * 0.04, 0.2)
        complexity += min(Double(projectHits) * 0.08, 0.25)
        complexity += (weights[.math] ?? 0) * 0.2 + (weights[.coding] ?? 0) * 0.15
        if historyTokens > 20_000 { complexity += 0.1 }
        complexity = min(max(complexity, 0), 1)

        return TaskProfile(weights: weights,
                           complexity: complexity,
                           estimatedInputTokens: historyTokens,
                           needsVision: needsVision,
                           needsFiles: needsFiles,
                           needsTools: (weights[.research] ?? 0) > 0.3,
                           deliverableCount: max(1, bulletLines + projectHits))
    }
}
