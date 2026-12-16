import Foundation

/// A file produced by an agent.
public struct GeneratedFile: Codable, Sendable, Hashable {
    public var path: String
    public var content: String
}

/// Extracts files written as "File: <path>" followed by a fenced code block.
/// Paths are sanitised (relative only, no "..") to keep writes inside the project folder.
public enum FileExtractor {
    public static func extract(from text: String) -> [GeneratedFile] {
        var files: [GeneratedFile] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            if lower.hasPrefix("file:") || lower.hasPrefix("**file:") || lower.hasPrefix("datei:") {
                let raw = line.drop { $0 != ":" }.dropFirst()
                    .trimmingCharacters(in: CharacterSet(charactersIn: " *`"))
                var j = i + 1
                while j < lines.count && lines[j].trimmingCharacters(in: .whitespaces).isEmpty { j += 1 }
                if j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).hasPrefix("```"),
                   let path = sanitize(raw) {
                    var body: [String] = []
                    var k = j + 1
                    while k < lines.count && !lines[k].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        body.append(lines[k]); k += 1
                    }
                    files.removeAll { $0.path == path }
                    files.append(GeneratedFile(path: path, content: body.joined(separator: "\n") + "\n"))
                    i = k + 1
                    continue
                }
            }
            i += 1
        }
        return files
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
