import Foundation

public enum AgentTool: String, Codable, Sendable, CaseIterable {
    case readProjectFiles, writeProjectFiles, webResearch, runTestsOnWorker, runCodeOnWorker

    /// Tools that change something outside the conversation need explicit approval.
    public var requiresApproval: Bool {
        switch self {
        case .writeProjectFiles, .runCodeOnWorker, .runTestsOnWorker: return true
        case .readProjectFiles, .webResearch: return false
        }
    }
}

public struct AgentDefinition: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var name: String
    public var role: String
    public var summary: String
    public var systemPrompt: String
    /// nil = let the Smart Engine choose.
    public var preferredModelID: String?
    public var tools: [AgentTool]
    public var maxRuntimeSeconds: Double
    public var maxOutputTokens: Int
    public var costLimitUSD: Double
    public var isBuiltIn: Bool
    /// Task kind hint for the router.
    public var kind: TaskKind

    public init(id: UUID = UUID(), name: String, role: String, summary: String, systemPrompt: String,
                preferredModelID: String? = nil, tools: [AgentTool] = [], maxRuntimeSeconds: Double = 300,
                maxOutputTokens: Int = 8_000, costLimitUSD: Double = 1, isBuiltIn: Bool = false, kind: TaskKind = .chat) {
        self.id = id
        self.name = name
        self.role = role
        self.summary = summary
        self.systemPrompt = systemPrompt
        self.preferredModelID = preferredModelID
        self.tools = tools
        self.maxRuntimeSeconds = maxRuntimeSeconds
        self.maxOutputTokens = maxOutputTokens
        self.costLimitUSD = costLimitUSD
        self.isBuiltIn = isBuiltIn
        self.kind = kind
    }
}

public enum BuiltInAgents {
    // Stable ids so plans and user settings can reference them.
    static func uuid(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    private static var common: String { ProtectedRules.text(.agentCommon) }

    public static var manager: AgentDefinition { AgentDefinition(id: uuid(1), name: "Manager", role: "manager",
        summary: String(localized: "Analyses the goal, plans, delegates and summarises."),
        systemPrompt: common + ProtectedRules.text(.agentManager),
        maxOutputTokens: 4_000, isBuiltIn: true, kind: .analysis) }
    public static var coding: AgentDefinition { AgentDefinition(id: uuid(2), name: "Coding", role: "coding",
        summary: String(localized: "Writes and edits source code, fixes bugs."),
        systemPrompt: common + ProtectedRules.text(.agentCoding),
        tools: [.readProjectFiles, .writeProjectFiles], isBuiltIn: true, kind: .coding) }
    public static var research: AgentDefinition { AgentDefinition(id: uuid(3), name: "Research", role: "research",
        summary: String(localized: "Researches, checks and compares sources."),
        systemPrompt: common + ProtectedRules.text(.agentResearch),
        tools: [.webResearch], isBuiltIn: true, kind: .research) }
    public static var planning: AgentDefinition { AgentDefinition(id: uuid(4), name: "Planning", role: "planning",
        summary: String(localized: "Defines requirements and breaks work down."),
        systemPrompt: common + ProtectedRules.text(.agentPlanning),
        isBuiltIn: true, kind: .analysis) }
    public static var review: AgentDefinition { AgentDefinition(id: uuid(5), name: "Review", role: "review",
        summary: String(localized: "Reviews results and improves quality."),
        systemPrompt: common + ProtectedRules.text(.agentReview),
        tools: [.readProjectFiles], isBuiltIn: true, kind: .coding) }
    public static var testing: AgentDefinition { AgentDefinition(id: uuid(6), name: "Testing", role: "testing",
        summary: String(localized: "Writes tests and runs approved tests on a worker."),
        systemPrompt: common + ProtectedRules.text(.agentTesting),
        tools: [.readProjectFiles, .writeProjectFiles, .runTestsOnWorker], isBuiltIn: true, kind: .coding) }
    public static var security: AgentDefinition { AgentDefinition(id: uuid(7), name: "Security", role: "security",
        summary: String(localized: "Finds security issues and checks permissions."),
        systemPrompt: common + ProtectedRules.text(.agentSecurity),
        tools: [.readProjectFiles], isBuiltIn: true, kind: .coding) }
    public static var worker: AgentDefinition { AgentDefinition(id: uuid(8), name: "Worker", role: "worker",
        summary: String(localized: "Executes delegated jobs in an isolated worker environment."),
        systemPrompt: common + ProtectedRules.text(.agentWorker),
        tools: [.runCodeOnWorker], isBuiltIn: true, kind: .coding) }

    public static var all: [AgentDefinition] { [manager, planning, coding, research, review, testing, security, worker] }
}
