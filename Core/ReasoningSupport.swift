import Foundation

/// Maps SmartCode's effort levels onto what each provider/model officially accepts.
/// Unknown or newer models get the requested level; if a model rejects it, providers
/// retry one level lower (see `isEffortRejection`).
public enum ReasoningSupport {

    // MARK: OpenAI (Responses API `reasoning.effort`)

    /// Effort to send for an OpenAI model, or nil when the model has no reasoning control.
    public static func openAI(_ effort: ReasoningEffort, slug: String) -> ReasoningEffort? {
        let s = slug.lowercased()
        if s.hasPrefix("o1") || s.hasPrefix("o3") || s.hasPrefix("o4") {
            return min(effort, .high)
        }
        guard s.hasPrefix("gpt-") else { return nil }
        guard let version = version(after: "gpt-", in: s) else { return nil }
        switch version.major {
        case ..<5: return nil                                   // gpt-4.x: no reasoning
        case 5: return version.minor >= 2 ? min(effort, .xhigh) : min(effort, .high)
        default: return effort                                   // gpt-6+ (Astra, Sol, Luna …)
        }
    }

    // MARK: Anthropic (`output_config.effort` + adaptive thinking)

    /// Effort to send for a Claude model, or nil when effort/adaptive thinking isn't supported.
    public static func anthropic(_ effort: ReasoningEffort, slug: String) -> ReasoningEffort? {
        guard let v = claudeVersion(slug) else { return nil }
        if v.major < 4 || (v.major == 4 && v.minor < 6) { return nil }
        if v.major == 4 && v.minor == 6 && effort == .xhigh { return .high }  // 4.6 has max but no xhigh
        return effort
    }

    /// "claude-opus-4-6", "claude-sonnet-4-5-20250929", "claude-fable-5-2" → (4,6), (4,5), (5,2).
    public static func claudeVersion(_ slug: String) -> (major: Int, minor: Int)? {
        let parts = slug.lowercased().split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "claude", Int(parts[1]) == nil,
              let major = Int(parts[2]) else { return nil }
        var minor = 0
        if parts.count >= 4, parts[3].count <= 2, let m = Int(parts[3]) { minor = m }
        return (major, minor)
    }

    // MARK: Compatible providers (`reasoning_effort`)

    public static func compatible(_ effort: ReasoningEffort) -> String {
        min(effort, .high).rawValue
    }

    /// True for a 400 response that complains about the effort/thinking settings.
    public static func isEffortRejection(status: Int, body: String) -> Bool {
        guard status == 400 else { return false }
        let b = body.lowercased()
        return ["effort", "reasoning", "thinking", "output_config"].contains { b.contains($0) }
    }

    static func version(after prefix: String, in s: String) -> (major: Int, minor: Int)? {
        let rest = s.dropFirst(prefix.count)
        let numberPart = rest.prefix { $0.isNumber || $0 == "." }
        let comps = numberPart.split(separator: ".")
        guard let major = comps.first.flatMap({ Int($0) }) else { return nil }
        return (major, comps.count > 1 ? Int(comps[1]) ?? 0 : 0)
    }
}

extension ReasoningEffort: Comparable {
    private var rank: Int { ReasoningEffort.allCases.firstIndex(of: self) ?? 0 }
    public static func < (a: ReasoningEffort, b: ReasoningEffort) -> Bool { a.rank < b.rank }
}
