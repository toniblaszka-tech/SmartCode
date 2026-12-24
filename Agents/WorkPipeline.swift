import Foundation

/// A file produced by an agent.
public struct GeneratedFile: Codable, Sendable, Hashable {
    public var path: String
    public var content: String
}

/// Extracts files written as "File: <path>" followed by a fenced code block.
/// Paths are sanitised (relative only, no "..") to keep writes inside the project folder.
public enum FileExtractor {
    /// Finds files in an answer. A code block counts as a file when its path is given by
    /// - a label line just before it: `File: src/app.js`, `Datei: …`, `**index.html**`, `` `style.css` ``, `### main.py`
    /// - the fence info: ```` ```js title="src/app.js" ````, ```` ```js path=app.js ````, ```` ```html:index.html ````
    /// - a first-line comment: `// File: app.js`, `<!-- File: index.html -->`, `# File: main.py`
    public static func extract(from text: String) -> [GeneratedFile] {
        var files: [GeneratedFile] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            guard let fence = fenceMarker(trimmed) else { i += 1; continue }
            let info = String(trimmed.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
            // Find the closing fence (same character, at least as long).
            var k = i + 1
            var body: [String] = []
            while k < lines.count {
                let t = lines[k].trimmingCharacters(in: .whitespaces)
                if t.hasPrefix(fence), t.allSatisfy({ $0 == fence.first }) { break }
                body.append(lines[k]); k += 1
            }
            var path = pathFromInfo(info) ?? pathFromLabel(lines, before: i)
            if path == nil, let first = body.first, let p = pathFromComment(first) {
                path = p
                body.removeFirst()
            }
            if let raw = path, let clean = sanitize(raw) {
                files.removeAll { $0.path == clean }
                files.append(GeneratedFile(path: clean, content: body.joined(separator: "\n") + "\n"))
            }
            i = k + 1
        }
        return files
    }

    static func fenceMarker(_ line: String) -> String? {
        for ch in ["`", "~"] {
            let run = line.prefix { String($0) == ch }
            if run.count >= 3 { return String(run) }
        }
        return nil
    }

    static func looksLikePath(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 240, !s.contains(" "), !s.contains("://") else { return false }
        let name = s.split(separator: "/").last.map(String.init) ?? s
        let special = ["Dockerfile", "Makefile", "Procfile", "LICENSE", "Gemfile", "Podfile", ".gitignore", ".env.example", ".editorconfig", ".prettierrc"]
        if special.contains(name) { return true }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let ext = name[name.index(after: dot)...]
        return (1...10).contains(ext.count) && ext.allSatisfy { $0.isLetter || $0.isNumber }
            && !name.allSatisfy { $0.isNumber || $0 == "." }
    }

    static func pathFromInfo(_ info: String) -> String? {
        guard !info.isEmpty else { return nil }
        for key in ["title=", "path=", "file=", "filename=", "name="] {
            if let r = info.range(of: key) {
                let rest = info[r.upperBound...]
                let value: Substring
                if let q = rest.first, q == "\"" || q == "'" {
                    value = rest.dropFirst().prefix { $0 != q }
                } else {
                    value = rest.prefix { !$0.isWhitespace }
                }
                if looksLikePath(String(value)) { return String(value) }
            }
        }
        if let colon = info.firstIndex(of: ":") {   // ```html:index.html
            let candidate = String(info[info.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if looksLikePath(candidate) { return candidate }
        }
        let tokens = info.split(separator: " ").map(String.init)
        if tokens.count >= 2, looksLikePath(tokens[1]) { return tokens[1] }   // ```js src/app.js
        if tokens.count == 1, tokens[0].contains("/") || tokens[0].contains("."), looksLikePath(tokens[0]) { return tokens[0] }
        return nil
    }

    static func pathFromLabel(_ lines: [String], before index: Int) -> String? {
        var j = index - 1
        var checked = 0
        while j >= 0 && checked < 2 {
            let line = lines[j].trimmingCharacters(in: .whitespaces)
            j -= 1
            if line.isEmpty { continue }
            checked += 1
            var candidate = line
            let lower = candidate.lowercased()
            for prefix in ["**file:**", "**datei:**", "file:", "datei:", "**file:", "**datei:", "dateiname:", "filename:", "pfad:", "path:"] where lower.hasPrefix(prefix) {
                candidate = String(candidate.dropFirst(prefix.count))
                break
            }
            candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: " #*`_:>-–—•0123456789.)("))
            if let paren = candidate.range(of: " (") { candidate = String(candidate[..<paren.lowerBound]) }
            candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: " *`_:"))
            if looksLikePath(candidate) { return candidate }
            return nil   // the nearest non-empty line is not a label
        }
        return nil
    }

    static func pathFromComment(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        let lower = t.lowercased()
        for opener in ["//", "#", "<!--", "/*", "--"] where lower.hasPrefix(opener) {
            var rest = String(t.dropFirst(opener.count)).trimmingCharacters(in: .whitespaces)
            let rl = rest.lowercased()
            guard rl.hasPrefix("file:") || rl.hasPrefix("datei:") || rl.hasPrefix("filename:") else { return nil }
            rest = String(rest.drop { $0 != ":" }.dropFirst())
            rest = rest.replacingOccurrences(of: "-->", with: "").replacingOccurrences(of: "*/", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " `"))
            return looksLikePath(rest) ? rest : nil
        }
        return nil
    }

    public static func sanitize(_ path: String) -> String? {
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !p.hasPrefix("/"), !p.hasPrefix("~"), !p.contains("\\"), !p.contains("\0") else { return nil }
        let comps = p.split(separator: "/").map(String.init)
        guard !comps.contains(".."), !comps.contains(where: { $0.hasPrefix(".") && $0 != ".gitignore" && $0 != ".env.example" }) else { return nil }
        guard comps.count <= 12, p.count <= 240 else { return nil }
        return comps.joined(separator: "/")
    }
}

/// Work / Multi-Agent pipeline: Manager plans → team executes → Manager summarises.
public struct WorkPipeline: Sendable {
    public var agents: [AgentDefinition]
    public var limits: OrchestratorLimits

    public init(agents: [AgentDefinition] = BuiltInAgents.all, limits: OrchestratorLimits = OrchestratorLimits()) {
        self.agents = agents
        self.limits = limits
    }

    public func makePlan(goal: String, executor: AgentExecutor) async throws -> ExecutionPlan {
        try ProtectedRules.require()
        let manager = agents.first { $0.role == "manager" } ?? BuiltInAgents.manager
        let planningTask = AgentTask(id: "plan", agentRole: "manager", title: "Plan",
                                     instructions: ExecutionPlan.plannerPrompt(goal: goal, agents: agents, maxTasks: limits.maxTasks))
        let answer = try await executor.run(agent: manager, task: planningTask, sharedContext: "")
        let roles = Set(agents.map(\.role))
        if var plan = ExecutionPlan.parse(from: answer.output) {
            plan.goal = goal
            if (try? plan.validate(knownRoles: roles, maxTasks: limits.maxTasks)) != nil { return plan }
        }
        // Unusable plan → safe single-task fallback instead of looping on re-planning.
        let profile = TaskClassifier().classify(messages: [ChatMessage(role: .user, text: goal)])
        let role = agents.first { $0.kind == profile.dominantKind && $0.role != "manager" }?.role ?? "planning"
        return ExecutionPlan.singleTask(goal: goal, role: roles.contains(role) ? role : agents[0].role)
    }

    public func summarize(goal: String, results: [AgentResult], executor: AgentExecutor) async throws -> AgentResult {
        let manager = agents.first { $0.role == "manager" } ?? BuiltInAgents.manager
        let body = results.map { "## \($0.agentName) (\($0.taskID))\n\($0.output.prefix(8_000))" }.joined(separator: "\n\n")
        let task = AgentTask(id: "summary", agentRole: "manager", title: "Summary",
                             instructions: "Write the final result for the user. Summarise what was done, list created files and open issues. Only state what the results below support.\n\n\(body)")
        return try await executor.run(agent: manager, task: task, sharedContext: "Overall goal:\n\(goal)")
    }
}
