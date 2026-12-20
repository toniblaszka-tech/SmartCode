import SwiftUI
import SwiftData
import SmartCodeKit

/// Sidebar › Agents: browse agents and start a chat with one.
struct AgentsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query private var custom: [CustomAgent]
    let toggleSidebar: () -> Void

    var body: some View {
        List {
            SCSection(String(localized: "Built-in")) { ForEach(BuiltInAgents.all) { agentRow($0) } }
            SCSection(String(localized: "Your agents")) {
                ForEach(custom.compactMap(\.definition)) { a in
                    NavigationLink { AgentEditor(agent: a) } label: { agentLabel(a) }
                }
                NavigationLink { AgentEditor(agent: nil) } label: { Label(String(localized: "Create agent"), systemImage: "plus") }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Agents"))
        .toolbar { ToolbarItem(placement: .topBarLeading) { Button(action: toggleSidebar) { SidebarGlyph() } } }
    }

    private func agentRow(_ a: AgentDefinition) -> some View {
        Button {
            let t = ChatThread(title: a.name, selection: "agent")
            context.insert(t); try? context.save()
            app.openThread(t.id)
            app.sidebarDestination = .chats
        } label: { agentLabel(a) }
        .foregroundStyle(.primary)
    }

    private func agentLabel(_ a: AgentDefinition) -> some View {
        VStack(alignment: .leading) {
            Text(a.name)
            Text(a.summary).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Settings › Agents & Workers.
struct AgentsSettingsView: View {
    @Environment(AppState.self) private var app
    @Query private var custom: [CustomAgent]
    @Environment(\.modelContext) private var context

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection(String(localized: "Custom agents")) {
                ForEach(custom) { c in
                    if let a = c.definition { NavigationLink(a.name) { AgentEditor(agent: a) } }
                }
                .onDelete { idx in idx.map { custom[$0] }.forEach { context.delete($0) }; try? context.save() }
                NavigationLink { AgentEditor(agent: nil) } label: { Label(String(localized: "Create agent"), systemImage: "plus") }
            }
            SCSection {
                Stepper(String(localized: "Parallel agents: \(settings.data.maxParallelAgents)"), value: $settings.data.maxParallelAgents, in: 1...6)
                Stepper(String(localized: "Max tasks per plan: \(settings.data.maxAgentTasks)"), value: $settings.data.maxAgentTasks, in: 2...30)
            } header: { Text("Limits") } footer: {
                Text("Plans are validated (no cycles, bounded size). Runs stop at the time and cost limits.")
            }
            SCSection(String(localized: "Workers")) {
                NavigationLink(String(localized: "Worker Server")) { WorkerServerSettingsView() }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Agents & Workers"))
    }
}

struct AgentEditor: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AgentDefinition
    private let isNew: Bool

    init(agent: AgentDefinition?) {
        isNew = agent == nil
        _draft = State(initialValue: agent ?? AgentDefinition(name: "", role: "custom-\(UUID().uuidString.prefix(6).lowercased())",
                                                              summary: "", systemPrompt: "", kind: .chat))
    }

    var body: some View {
        Form {
            SCSection(String(localized: "Agent")) {
                TextField(String(localized: "Name"), text: $draft.name)
                TextField(String(localized: "Description"), text: $draft.summary, axis: .vertical)
            }
            SCSection(String(localized: "System instructions")) {
                TextEditor(text: $draft.systemPrompt).frame(minHeight: 140)
            }
            SCSection(String(localized: "Model")) {
                Picker(String(localized: "Model"), selection: $draft.preferredModelID) {
                    Text("Auto (Smart Engine)").tag(String?.none)
                    ForEach(app.models) { Text($0.displayName).tag(Optional($0.id)) }
                }
                Picker(String(localized: "Specialty"), selection: $draft.kind) {
                    ForEach(TaskKind.allCases, id: \.self) { Text($0.localizedName.capitalized).tag($0) }
                }
            }
            SCSection {
                ForEach(AgentTool.allCases, id: \.self) { tool in
                    Toggle(tool.title, isOn: Binding(get: { draft.tools.contains(tool) }, set: { on in
                        if on { draft.tools.append(tool) } else { draft.tools.removeAll { $0 == tool } }
                    }))
                }
            } header: { Text("Tools & permissions") } footer: {
                Text("Tools that write files or run code always ask for your approval.")
            }
            SCSection(String(localized: "Limits")) {
                Stepper(String(localized: "Max runtime: \(Int(draft.maxRuntimeSeconds)) s"), value: $draft.maxRuntimeSeconds, in: 30...1800, step: 30)
                Stepper(String(localized: "Max output: \(draft.maxOutputTokens) tokens"), value: $draft.maxOutputTokens, in: 500...32000, step: 500)
                HStack {
                    Text("Cost limit")
                    Spacer()
                    TextField("", value: $draft.costLimitUSD, format: .currency(code: "USD")).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
            }
            if !isNew {
                SCSection { Button(String(localized: "Delete agent"), role: .destructive) { delete() } }
            }
        }
        .scScreen()
        .navigationTitle(isNew ? String(localized: "New agent") : draft.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Save")) { save() }.disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func existing() -> CustomAgent? {
        let id = draft.id
        return try? context.fetch(FetchDescriptor<CustomAgent>(predicate: #Predicate { $0.id == id })).first
    }

    private func save() {
        if let e = existing() { e.definition = draft } else { context.insert(CustomAgent(definition: draft)) }
        try? context.save()
        dismiss()
    }

    private func delete() {
        if let e = existing() { context.delete(e); try? context.save() }
        dismiss()
    }
}

extension AgentTool {
    var title: String {
        switch self {
        case .readProjectFiles: return String(localized: "Read project files")
        case .writeProjectFiles: return String(localized: "Write project files")
        case .webResearch: return String(localized: "Web research")
        case .runTestsOnWorker: return String(localized: "Run tests on worker")
        case .runCodeOnWorker: return String(localized: "Run code on worker")
        }
    }
}

struct WorkerServerSettingsView: View {
    @Environment(AppState.self) private var app
    @State private var url = ""
    @State private var token = ""
    @State private var jobs: [WorkerClient.Job] = []

    var body: some View {
        let worker = app.worker
        Form {
            SCSection {
                TextField("https://worker.example.com", text: $url)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField(String(localized: "Access token"), text: $token)
                Button(String(localized: "Connect")) { Task { if await worker.configure(url: url, token: token) { token = ""; await loadJobs() } } }
                    .disabled(url.isEmpty || token.isEmpty)
            } header: { Text("Server") } footer: {
                Text("Optional. Normal chats work without a server. The Worker Server runs long jobs and isolated code execution in Docker. Setup: Documentation/WORKERS.md")
            }
            SCSection(String(localized: "Status")) {
                if let h = worker.health {
                    LabeledContent(String(localized: "Status"), value: h.status)
                    LabeledContent(String(localized: "Version"), value: h.version)
                    if let q = h.queue {
                        LabeledContent(String(localized: "Queue"), value: String(localized: "\(q.active) active · \(q.waiting) waiting · \(q.failed) failed"))
                    }
                } else {
                    Text(worker.lastError ?? String(localized: "Not connected")).foregroundStyle(.secondary)
                }
                Button(String(localized: "Check")) { Task { await worker.checkHealth(); await loadJobs() } }
                if worker.isConnected {
                    Button(String(localized: "Disconnect"), role: .destructive) { Task { try? await worker.disconnect(); jobs = [] } }
                }
            }
            if !jobs.isEmpty {
                SCSection(String(localized: "Recent jobs")) {
                    ForEach(jobs) { j in
                        VStack(alignment: .leading) {
                            Text("\(j.type) · \(j.status)").font(.subheadline)
                            if let e = j.error { Text(e).font(.caption).foregroundStyle(.red) }
                        }
                        .swipeActions {
                            if j.status == "active" || j.status == "waiting" {
                                Button(String(localized: "Cancel")) { Task { try? await worker.cancel(j.id); await loadJobs() } }
                                    .tint(.orange)
                            }
                        }
                    }
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Worker Server"))
        .task { if url.isEmpty { url = worker.baseURL?.absoluteString ?? "" }; if worker.baseURL != nil { await worker.checkHealth(); await loadJobs() } }
    }

    private func loadJobs() async { jobs = (try? await app.worker.jobs()) ?? [] }
}
