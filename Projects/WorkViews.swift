import SwiftUI
import SwiftData
import UserNotifications
import SmartCodeKit

/// List of Work sessions (sidebar › Work).
struct WorkListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkSessionRecord.createdAt, order: .reverse) private var sessions: [WorkSessionRecord]
    var toggleSidebar: (() -> Void)? = nil

    var body: some View {
        List {
            SCSection {
                NavigationLink { WorkSessionView(project: nil) } label: { Label(String(localized: "New Work task"), systemImage: "plus") }
            }
            SCSection(String(localized: "History")) {
                ForEach(sessions) { s in
                    NavigationLink { WorkSessionDetail(record: s) } label: {
                        VStack(alignment: .leading) {
                            Text(s.goal).lineLimit(2)
                            Text("\(s.statusRaw.capitalized) · \(s.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { idx in idx.map { sessions[$0] }.forEach { context.delete($0) }; try? context.save() }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Work"))
        .toolbar {
            if let toggleSidebar {
                ToolbarItem(placement: .topBarLeading) { Button(action: toggleSidebar) { SidebarGlyph() } }
            }
        }
    }
}

@Observable
@MainActor
final class WorkSessionViewModel {
    enum Status: String { case idle, planning, awaitingApproval, running, paused, summarising, completed, failed, cancelled }

    var goal = ""
    var status: Status = .idle
    var plan: ExecutionPlan?
    var taskStates: [String: AgentTaskState] = [:]
    var activeAgents: [String: String] = [:]   // taskID → agent
    var results: [AgentResult] = []
    var files: [GeneratedFile] = []
    var errors: [String] = []
    var summary = ""
    var filesApplied = false

    private var orchestrator: AgentOrchestrator?
    private var runTask: Task<Void, Never>?
    private var record: WorkSessionRecord?

    var progress: Double {
        guard let plan, !plan.tasks.isEmpty else { return 0 }
        let done = taskStates.values.filter { [.completed, .failed, .skipped].contains($0) }.count
        return Double(done) / Double(plan.tasks.count)
    }

    func makePlan(app: AppState, context: ModelContext, project: Project?) {
        let goal = self.goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty else { return }
        status = .planning
        errors = []
        let record = WorkSessionRecord(goal: goal, projectID: project?.id)
        context.insert(record)
        self.record = record
        runTask = Task {
            do {
                await app.rules.ensure()
                let pipeline = WorkPipeline(agents: agents(context), limits: app.settings.orchestratorLimits)
                let fullGoal = project.map { "Project: \($0.name)\n\($0.instructions)\n\nGoal: \(goal)" } ?? goal
                plan = try await pipeline.makePlan(goal: fullGoal, executor: executor(app: app, project: project))
                plan?.tasks.forEach { taskStates[$0.id] = .pending }
                status = .awaitingApproval   // critical step: user reviews the plan before agents start
            } catch {
                fail(error)
            }
        }
    }

    func run(app: AppState, context: ModelContext, project: Project?) {
        guard let plan else { return }
        status = .running
        let orchestrator = AgentOrchestrator(limits: app.settings.orchestratorLimits)
        self.orchestrator = orchestrator
        let agents = agents(context)
        let executor = executor(app: app, project: project)
        runTask = Task {
            let listener = Task { @MainActor in
                for await event in orchestrator.events {
                    switch event {
                    case .taskStarted(let id, let agent): taskStates[id] = .running; activeAgents[id] = agent
                    case .taskCompleted(let r): taskStates[r.taskID] = .completed; activeAgents[r.taskID] = nil; results.append(r)
                    case .taskFailed(let id, let msg): taskStates[id] = .failed; activeAgents[id] = nil; errors.append(msg)
                    case .taskSkipped(let id): taskStates[id] = .skipped
                    case .paused: status = .paused
                    case .resumed: status = .running
                    case .finished: return
                    default: break
                    }
                }
            }
            do {
                let res = try await orchestrator.run(plan: plan, agents: agents, executor: executor)
                listener.cancel()
                status = .summarising
                files = res.flatMap { FileExtractor.extract(from: $0.output) }
                let pipeline = WorkPipeline(agents: agents, limits: app.settings.orchestratorLimits)
                summary = (try? await pipeline.summarize(goal: plan.goal, results: res, executor: executor).output)
                    ?? res.map(\.output).joined(separator: "\n\n")
                status = .completed
                persist()
                project?.log(String(localized: "Work task completed: \(plan.goal.prefix(60))"))
                await notify(app: app, title: String(localized: "Work task completed"))
            } catch {
                listener.cancel()
                if case AIProviderError.cancelled = error { status = .cancelled; persist() } else { fail(error) }
            }
        }
    }

    func pause() { Task { await orchestrator?.pause() } }
    func resume() { Task { await orchestrator?.resume() } }
    func cancel() { runTask?.cancel(); status = .cancelled; persist() }

    /// Explicit approval: write generated files into the project.
    func applyFiles(to project: Project, context: ModelContext) {
        for file in files {
            project.files.filter { $0.path == file.path }.forEach { context.delete($0) }
            let f = ProjectFile(path: file.path, content: Data(file.content.utf8))
            f.project = project
            context.insert(f)
        }
        project.log(String(localized: "\(files.count) files written by Work"))
        try? context.save()
        filesApplied = true
    }

    private func agents(_ context: ModelContext) -> [AgentDefinition] {
        BuiltInAgents.all + ((try? context.fetch(FetchDescriptor<CustomAgent>())) ?? []).compactMap(\.definition)
    }

    private func executor(app: AppState, project: Project?) -> SmartEngineAgentExecutor {
        let models = app.usableModels
        return SmartEngineAgentExecutor(engine: app.engine, candidates: { models }, preferences: app.settings.routingPreferences,
                                        limits: app.settings.data.costLimits, projectID: project?.id, tier: app.settings.intensity(for: .work).tier)
    }

    private func fail(_ error: Error) {
        status = .failed
        errors.append(error.localizedDescription)
        persist()
    }

    private func persist() {
        guard let record else { return }
        record.statusRaw = status.rawValue
        record.results = results
        record.files = files
        record.summary = summary
        record.errors = errors
    }

    private func notify(app: AppState, title: String) async {
        guard app.settings.data.notificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(goal.prefix(120))
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

struct WorkSessionView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    let project: Project?
    @State private var vm = WorkSessionViewModel()

    var body: some View {
        Form {
            SCSection {
                if let project { LabeledContent(String(localized: "Project"), value: project.name) }
                TextField(String(localized: "What should be done?"), text: $vm.goal, axis: .vertical)
                    .lineLimit(3...10)
                    .disabled(vm.status != .idle && vm.status != .failed)
                if vm.status == .idle || vm.status == .failed {
                    Button(String(localized: "Create plan")) { vm.makePlan(app: app, context: context, project: project) }
                        .disabled(vm.goal.trimmingCharacters(in: .whitespaces).isEmpty || app.usableModels.isEmpty)
                }
                if app.usableModels.isEmpty { Text("Connect an account first.").font(.footnote).foregroundStyle(.secondary) }
            }

            if vm.status != .idle {
                SCSection(String(localized: "Status")) {
                    LabeledContent(String(localized: "Status"), value: vm.status.rawValue.capitalized)
                    ProgressView(value: vm.progress)
                    if !vm.activeAgents.isEmpty {
                        LabeledContent(String(localized: "Active agents"), value: vm.activeAgents.values.sorted().joined(separator: ", "))
                    }
                    if vm.status == .planning || vm.status == .summarising { ProgressView() }
                }
            }

            if let plan = vm.plan {
                SCSection(String(localized: "Plan")) {
                    ForEach(plan.tasks) { t in
                        HStack(alignment: .top) {
                            Image(systemName: icon(vm.taskStates[t.id] ?? .pending))
                            VStack(alignment: .leading) {
                                Text(t.title)
                                Text("\(t.agentRole)\(t.dependsOn.isEmpty ? "" : " · ← " + t.dependsOn.joined(separator: ", "))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if vm.status == .awaitingApproval {
                        Button(String(localized: "Approve & start")) { vm.run(app: app, context: context, project: project) }
                        Button(String(localized: "Discard plan"), role: .destructive) { vm.plan = nil; vm.status = .idle }
                    }
                }
            }

            if vm.status == .running || vm.status == .paused {
                SCSection {
                    if vm.status == .running { Button(String(localized: "Pause after current tasks")) { vm.pause() } }
                    else { Button(String(localized: "Resume")) { vm.resume() } }
                    Button(String(localized: "Cancel"), role: .destructive) { vm.cancel() }
                }
            }

            if !vm.files.isEmpty {
                SCSection(String(localized: "Created files")) {
                    ForEach(vm.files, id: \.path) { f in
                        DisclosureGroup(f.path) { Text(f.content).font(.caption.monospaced()).textSelection(.enabled) }
                    }
                    if let project, !vm.filesApplied {
                        Button(String(localized: "Write files to project")) { vm.applyFiles(to: project, context: context) }
                    }
                    if let url = try? ProjectArchiver.zip(name: project?.name ?? "Work", files: vm.files.map { ($0.path, Data($0.content.utf8)) }) {
                        ShareLink(item: url) { Label(String(localized: "Export ZIP"), systemImage: "doc.zipper") }
                    }
                }
            }

            if !vm.summary.isEmpty {
                SCSection(String(localized: "Result")) { MarkdownView(text: vm.summary) }
            }
            if !vm.errors.isEmpty {
                SCSection(String(localized: "Errors")) { ForEach(vm.errors, id: \.self) { Text($0).foregroundStyle(.red).font(.footnote) } }
            }
            if !vm.results.isEmpty {
                SCSection(String(localized: "Agent results")) {
                    ForEach(vm.results, id: \.taskID) { r in
                        DisclosureGroup("\(r.agentName) · \(r.modelName)") { MarkdownView(text: r.output) }
                    }
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Work"))
    }

    private func icon(_ s: AgentTaskState) -> String {
        switch s {
        case .pending: return "circle"
        case .running: return "circle.dotted"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .skipped: return "minus.circle"
        case .cancelled: return "stop.circle"
        }
    }
}

struct WorkSessionDetail: View {
    let record: WorkSessionRecord
    var body: some View {
        Form {
            SCSection(String(localized: "Goal")) { Text(record.goal) }
            SCSection(String(localized: "Status")) { Text(record.statusRaw.capitalized) }
            if !record.summary.isEmpty { SCSection(String(localized: "Result")) { MarkdownView(text: record.summary) } }
            if !record.files.isEmpty {
                SCSection(String(localized: "Files")) {
                    ForEach(record.files, id: \.path) { f in DisclosureGroup(f.path) { Text(f.content).font(.caption.monospaced()) } }
                    if let url = try? ProjectArchiver.zip(name: "Work", files: record.files.map { ($0.path, Data($0.content.utf8)) }) {
                        ShareLink(item: url) { Label(String(localized: "Export ZIP"), systemImage: "doc.zipper") }
                    }
                }
            }
            if !record.errors.isEmpty { SCSection(String(localized: "Errors")) { ForEach(record.errors, id: \.self) { Text($0).font(.footnote) } } }
        }
        .scScreen()
        .navigationTitle(String(localized: "Work"))
    }
}
