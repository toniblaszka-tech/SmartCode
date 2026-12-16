import Foundation

public struct AgentTask: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var agentRole: String
    public var title: String
    public var instructions: String
    public var dependsOn: [String]

    public init(id: String, agentRole: String, title: String, instructions: String, dependsOn: [String] = []) {
        self.id = id
        self.agentRole = agentRole
        self.title = title
        self.instructions = instructions
        self.dependsOn = dependsOn
    }
}

public struct ExecutionPlan: Codable, Sendable, Equatable {
    public var goal: String
    public var tasks: [AgentTask]

    public enum ValidationError: Error, LocalizedError, Equatable {
        case empty, tooManyTasks(Int), duplicateID(String), unknownDependency(String), unknownAgent(String), cycle

        public var errorDescription: String? {
            switch self {
            case .empty: return String(localized: "The plan contains no tasks.")
            case .tooManyTasks(let n): return String(localized: "The plan has too many tasks (\(n)).")
            case .duplicateID(let id): return String(localized: "Duplicate task id \(id).")
            case .unknownDependency(let id): return String(localized: "Unknown dependency \(id).")
            case .unknownAgent(let r): return String(localized: "Unknown agent \(r).")
            case .cycle: return String(localized: "The plan contains a dependency cycle.")
            }
        }
    }

    /// Guards against infinite loops: bounded size, known agents, acyclic dependencies.
    public func validate(knownRoles: Set<String>, maxTasks: Int) throws {
        guard !tasks.isEmpty else { throw ValidationError.empty }
        guard tasks.count <= maxTasks else { throw ValidationError.tooManyTasks(tasks.count) }
        var ids = Set<String>()
        for t in tasks {
            guard ids.insert(t.id).inserted else { throw ValidationError.duplicateID(t.id) }
            guard knownRoles.contains(t.agentRole) else { throw ValidationError.unknownAgent(t.agentRole) }
        }
        for t in tasks {
            for d in t.dependsOn where !ids.contains(d) { throw ValidationError.unknownDependency(d) }
        }
        _ = try topologicalOrder()
    }

    /// Kahn's algorithm; throws on cycles.
    public func topologicalOrder() throws -> [AgentTask] {
        var indegree = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.dependsOn.count) })
        var dependents: [String: [String]] = [:]
        for t in tasks { for d in t.dependsOn { dependents[d, default: []].append(t.id) } }
        var queue = tasks.filter { $0.dependsOn.isEmpty }.map(\.id)
        var order: [AgentTask] = []
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        while !queue.isEmpty {
            let id = queue.removeFirst()
            order.append(byID[id]!)
            for dep in dependents[id] ?? [] {
                indegree[dep]! -= 1
                if indegree[dep] == 0 { queue.append(dep) }
            }
        }
        guard order.count == tasks.count else { throw ValidationError.cycle }
        return order
    }

    /// Parses a plan from a model answer (first JSON object found, fenced or not).
    public static func parse(from text: String) -> ExecutionPlan? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        let json = String(text[start...end])
        return try? JSONDecoder().decode(ExecutionPlan.self, from: Data(json.utf8))
    }

    public static func plannerPrompt(goal: String, agents: [AgentDefinition], maxTasks: Int) -> String {
        let list = agents.filter { $0.role != "manager" }.map { "- \($0.role): \($0.summary)" }.joined(separator: "\n")
        return """
        Create an execution plan for this goal:
        \(goal)

        Available agents:
        \(list)

        Reply with JSON only, matching:
        {"goal": "...", "tasks": [{"id": "t1", "agentRole": "planning", "title": "...", "instructions": "...", "dependsOn": []}]}
        Rules: at most \(maxTasks) tasks, ids unique, dependsOn only references earlier ids, no cycles. \
        Use as few tasks as the goal really needs. Tasks without mutual dependencies run in parallel.
        """
    }

    /// Fallback when the manager's plan is unusable: one task for the most fitting agent.
    public static func singleTask(goal: String, role: String) -> ExecutionPlan {
        ExecutionPlan(goal: goal, tasks: [AgentTask(id: "t1", agentRole: role, title: goal.prefix(60).description, instructions: goal)])
    }
}
