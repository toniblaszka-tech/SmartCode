import Foundation
import Observation
import SwiftData
import SmartCodeKit

@Observable
@MainActor
final class ChatViewModel {
    var input = ""
    var pendingAttachments: [PendingAttachment] = []
    var isGenerating = false
    var errorMessage: String?
    var lastRoutingExplanation: String?
    var modeSuggestion: (mode: ExecutionMode, reason: String)?
    var providerSwitchRequest: ProviderSwitchRequest?
    var activeModelName: String?
    var agentProgress: [String] = []
    /// Visible progress of the current answer, e.g. "Searching the web…".
    var statusText: String?
    private(set) var thread: ChatThread?
    var selection: ModelSelection

    private let app: AppState
    private let context: ModelContext
    private var generationTask: Task<Void, Never>?

    struct PendingAttachment: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let part: ContentPart
    }

    struct ProviderSwitchRequest: Identifiable {
        let id = UUID()
        let model: AIModel
        let previous: Set<ProviderID>
    }

    init(app: AppState, context: ModelContext, threadID: UUID?) {
        self.app = app
        self.context = context
        var loaded: ChatThread?
        if let threadID {
            let descriptor = FetchDescriptor<ChatThread>(predicate: #Predicate { $0.id == threadID })
            loaded = try? context.fetch(descriptor).first
        }
        self.thread = loaded
        self.selection = ModelSelection(raw: loaded?.selectionRaw ?? app.settings.data.defaultSelection)
    }

    var messages: [StoredMessage] { thread?.sortedMessages ?? [] }

    var selectionTitle: String {
        switch selection {
        case .auto: return "Auto"
        case .model(let id): return app.model(id: id)?.displayName ?? String(localized: "Model unavailable")
        case .agent: return "Agent"
        case .multiAgent: return "Multi-Agent"
        case .work: return "Work"
        case .deepResearch: return "Deep Research"
        }
    }

    var canSend: Bool {
        !isGenerating && (!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty)
    }

    func setSelection(_ s: ModelSelection) {
        selection = s
        thread?.selectionRaw = s.raw
        if case .model(let id) = s { app.settings.noteRecent(id) }
        try? context.save()
    }

    // MARK: Attachments

    func addImage(_ data: Data, mimeType: String = "image/jpeg") {
        do { pendingAttachments.append(.init(name: String(localized: "Image"), part: try AttachmentValidator.validateImage(data, mimeType: mimeType))) }
        catch { errorMessage = error.localizedDescription }
    }

    func addFile(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            pendingAttachments.append(.init(name: url.lastPathComponent, part: try AttachmentValidator.validateFile(name: url.lastPathComponent, data: data)))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Sending

    func send() {
        guard canSend else { return }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = pendingAttachments.map(\.part)
        input = ""
        pendingAttachments = []
        errorMessage = nil
        modeSuggestion = nil

        let thread = ensureThread()
        let message = StoredMessage(role: .user, text: text, attachments: attachments)
        message.thread = thread
        context.insert(message)
        if thread.title.isEmpty { thread.title = Self.autoTitle(from: text) }
        thread.updatedAt = Date()
        try? context.save()
        Haptics.tap()
        startGeneration()
    }

    func regenerate() {
        guard !isGenerating, let thread else { return }
        if let last = thread.sortedMessages.last, last.role == .assistant {
            DeletedRecord.track(last, in: context)
            context.delete(last)
            try? context.save()
        }
        startGeneration()
    }

    /// Edits a user message: following messages are removed and the answer is regenerated.
    func edit(_ message: StoredMessage, newText: String) {
        guard !isGenerating, let thread else { return }
        for m in thread.sortedMessages where m.createdAt > message.createdAt {
            DeletedRecord.track(m, in: context)
            context.delete(m)
        }
        message.text = newText
        try? context.save()
        startGeneration()
    }

    /// Branch: copies the conversation up to `message` into a new chat.
    func branch(from message: StoredMessage) -> UUID? {
        guard let thread else { return nil }
        let copy = ChatThread(title: thread.displayTitle + " ↳", selection: thread.selectionRaw, projectID: thread.projectID)
        copy.consentedProviders = thread.consentedProviders
        context.insert(copy)
        var offset: TimeInterval = 0
        for m in thread.sortedMessages where m.createdAt <= message.createdAt {
            let c = StoredMessage(role: m.role, text: m.text, attachments: m.attachments, modelName: m.modelName, provider: m.provider)
            c.isComplete = true
            c.createdAt = Date().addingTimeInterval(offset)
            offset += 0.001
            c.thread = copy
            context.insert(c)
        }
        try? context.save()
        return copy.id
    }

    func stop() {
        generationTask?.cancel()
    }

    /// Saves one spoken exchange from the realtime voice mode into this chat.
    func appendVoiceTurn(user: String, assistant: String) {
        let thread = ensureThread()
        if !user.isEmpty {
            let m = StoredMessage(role: .user, text: user)
            m.thread = thread
            context.insert(m)
            if thread.title.isEmpty { thread.title = Self.autoTitle(from: user) }
        }
        let reply = StoredMessage(role: .assistant, text: assistant, modelName: "OpenAI Voice", provider: .openAI)
        reply.createdAt = Date().addingTimeInterval(0.001)
        reply.thread = thread
        context.insert(reply)
        thread.updatedAt = Date()
        try? context.save()
        app.sync.scheduleSync()
    }

    func approveProviderSwitch(_ request: ProviderSwitchRequest) {
        thread?.consentedProviders.insert(request.model.provider)
        try? context.save()
        providerSwitchRequest = nil
        startGeneration()
    }

    func remember(_ text: String) {
        guard app.settings.data.memoryEnabled else {
            errorMessage = String(localized: "Memory is turned off. Enable it in Settings › Memory.")
            return
        }
        guard let safe = MemoryPolicy.sanitize(text) else {
            errorMessage = String(localized: "This looks like sensitive data (password, key or card number) and was not saved.")
            return
        }
        context.insert(MemoryItem(text: safe))
        try? context.save()
        Haptics.success()
    }

    // MARK: Generation

    private func ensureThread() -> ChatThread {
        if let thread { return thread }
        let t = ChatThread(selection: selection.raw)
        context.insert(t)
        thread = t
        app.selectedThreadID = t.id
        return t
    }

    private func startGeneration() {
        guard let thread else { return }
        generationTask?.cancel()
        isGenerating = true
        generationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isGenerating = false; self.activeModelName = nil; self.statusText = nil }
            switch self.selection {
            case .agent, .multiAgent, .work:
                await self.runAgents(thread: thread)
            case .auto, .model, .deepResearch:
                await self.runChat(thread: thread)
            }
        }
    }

    private func systemPrompt(for thread: ChatThread) -> String {
        var parts = ["You are SmartCode, a helpful assistant inside a native iOS app. Answer in the user's language. Use Markdown."]
        let lastUser = thread.sortedMessages.last { $0.role == .user }?.text ?? ""
        let kind = app.engine.classifier.classify(messages: [ChatMessage(role: .user, text: lastUser)]).dominantKind
        if kind == .coding {
            parts.append("""
            Coding guidelines: give complete, runnable code (no placeholders like "..." unless asked); always tag code fences \
            with the language; when several files are involved, start each block with a line `File: path/name.ext`; keep \
            explanations short and focused on decisions; mention edge cases and how to test; prefer current, stable APIs.
            """)
        }
        if let pluginText = app.plugins.instructions(for: lastUser) { parts.append(pluginText) }
        let instructions = app.settings.data.personalInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instructions.isEmpty { parts.append("User instructions:\n\(instructions)") }
        if let projectID = thread.projectID,
           let project = try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == projectID })).first {
            if !project.instructions.isEmpty { parts.append("Project \"\(project.name)\" instructions:\n\(project.instructions)") }
            if !project.memoryNotes.isEmpty { parts.append("Project memory:\n\(project.memoryNotes)") }
        }
        if app.settings.data.memoryEnabled, let items = try? context.fetch(FetchDescriptor<MemoryItem>()), !items.isEmpty {
            parts.append("Things the user asked you to remember:\n" + items.map { "- \($0.text)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    private func runChat(thread: ChatThread) async {
        let history = thread.sortedMessages.filter { $0.isComplete || $0.role == .user }.map(\.asChatMessage)
        guard !history.isEmpty else { return }

        // Pick model
        let model: AIModel
        var decision: RoutingDecision?
        do {
            switch selection {
            case .model(let id):
                guard let m = app.model(id: id) else { throw AIProviderError.modelUnavailable(selectionTitle) }
                if m.accessMode == .api && !app.settings.data.apiApproved.contains(m.provider) {
                    throw AIProviderError.apiCostsNotApproved(m.provider)
                }
                model = m
            case .deepResearch:
                let searchModels = app.usableModels.filter { $0.capabilities.contains(.webSearch) }
                guard !searchModels.isEmpty else {
                    throw AIProviderError.unsupported(String(localized: "Deep Research needs OpenAI (ChatGPT or API key), an Anthropic API key or Perplexity."))
                }
                // Prefer a dedicated deep-research model, then the strongest reasoning model.
                var prefs = app.settings.routingPreferences
                prefs.speedBias = -1
                let plan = try await app.engine.plan(messages: history, candidates: searchModels, preferences: prefs)
                model = searchModels.first { $0.slug.contains("deep-research") } ?? plan.decision.model
                decision = plan.decision
                lastRoutingExplanation = String(localized: "Deep Research with web search.")
            default:
                let plan = try await app.engine.plan(messages: history, candidates: app.usableModels, preferences: app.settings.routingPreferences)
                model = plan.decision.model
                decision = plan.decision
                lastRoutingExplanation = plan.decision.reasons.joined(separator: " ")
                if plan.recommendedMode != .chat { modeSuggestion = (plan.recommendedMode, plan.modeReason) }
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        // Consent before sending existing chat data to a different provider.
        let usedProviders = Set(thread.sortedMessages.compactMap(\.provider))
        if !usedProviders.isEmpty, !usedProviders.contains(model.provider), !thread.consentedProviders.contains(model.provider) {
            providerSwitchRequest = ProviderSwitchRequest(model: model, previous: usedProviders)
            return
        }

        let reply = StoredMessage(role: .assistant, text: "", modelName: model.displayName, provider: model.provider)
        reply.routingReason = lastRoutingExplanation
        reply.thread = thread
        context.insert(reply)

        let deep = selection == .deepResearch
        var prompt = systemPrompt(for: thread)
        if deep {
            prompt += "\n\nDeep Research: search the web thoroughly, compare several sources, separate facts from assumptions and cite your sources inline."
        }
        let request = ChatRequest(model: model, messages: history, systemPrompt: prompt,
                                  maxOutputTokens: deep ? 16_000 : 8_000,
                                  reasoningEffort: model.capabilities.contains(.reasoning) ? (deep ? .high : .medium) : nil,
                                  webSearch: deep)
        let buffer = TextCollector()
        let flusher = Task { @MainActor [weak reply] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000) // ~16 fps UI updates
                let text = await buffer.text
                if let reply, reply.text != text { reply.text = text }
            }
        }
        defer { flusher.cancel() }

        do {
            let result = try await app.engine.execute(request, decision: decision, limits: app.settings.data.costLimits,
                                                      projectID: thread.projectID,
                                                      kind: app.engine.classifier.classify(messages: history).dominantKind,
                                                      onModel: { m in await MainActor.run { [weak self] in
                                                          self?.activeModelName = m.displayName
                                                          reply.modelName = m.displayName
                                                          reply.providerRaw = m.provider.rawValue
                                                      } },
                                                      onEvent: { event in
                                                          switch event {
                                                          case .textDelta(let t):
                                                              await buffer.append(t)
                                                          case .status(let s):
                                                              await MainActor.run { [weak self] in self?.statusText = s }
                                                          case .sources(let list):
                                                              let md = list.prefix(20).enumerated()
                                                                  .map { "\($0.offset + 1). [\($0.element.title)](\($0.element.url))" }
                                                                  .joined(separator: "\n")
                                                              await buffer.append("\n\n**" + String(localized: "Sources") + "**\n" + md)
                                                          default:
                                                              break
                                                          }
                                                      })
            reply.text = await buffer.text
            reply.isComplete = true
            reply.modelName = result.model.displayName
            thread.updatedAt = Date()
            app.sync.scheduleSync()
            if app.settings.data.selectionUsesAutoSpeak { SpeechSynthesizer.shared.speak(reply.text, settings: app.settings.data) }
            Haptics.success()
        } catch {
            reply.text = await buffer.text
            reply.isComplete = true
            if case AIProviderError.cancelled = error {
                reply.errorMessage = String(localized: "Stopped")
            } else {
                reply.errorMessage = error.localizedDescription
                if reply.text.isEmpty { context.delete(reply) }
                errorMessage = error.localizedDescription
                Haptics.warning()
            }
        }
        try? context.save()
    }

    /// Agent / Multi-Agent run inside the chat; Work mode additionally stores a Work session.
    private func runAgents(thread: ChatThread) async {
        guard let goal = thread.sortedMessages.last(where: { $0.role == .user })?.text, !goal.isEmpty else { return }
        agentProgress = []
        let customAgents = ((try? context.fetch(FetchDescriptor<CustomAgent>())) ?? []).compactMap(\.definition)
        let agents = BuiltInAgents.all + customAgents
        let pipeline = WorkPipeline(agents: agents, limits: app.settings.orchestratorLimits)
        let models = app.usableModels
        let executor = SmartEngineAgentExecutor(engine: app.engine, candidates: { models },
                                                preferences: app.settings.routingPreferences,
                                                limits: app.settings.data.costLimits, projectID: thread.projectID)
        let reply = StoredMessage(role: .assistant, text: "", modelName: selectionTitle)
        reply.thread = thread
        context.insert(reply)

        let record: WorkSessionRecord? = selection == .work ? WorkSessionRecord(goal: goal, projectID: thread.projectID) : nil
        if let record { context.insert(record) }

        do {
            let plan: ExecutionPlan
            if selection == .agent {
                let profile = app.engine.classifier.classify(messages: [ChatMessage(role: .user, text: goal)])
                let role = agents.first { $0.kind == profile.dominantKind && $0.role != "manager" }?.role ?? "coding"
                plan = ExecutionPlan.singleTask(goal: goal, role: role)
            } else {
                agentProgress.append(String(localized: "Manager is planning…"))
                plan = try await pipeline.makePlan(goal: goal, executor: executor)
            }
            let orchestrator = AgentOrchestrator(limits: app.settings.orchestratorLimits)
            let titles = Dictionary(uniqueKeysWithValues: plan.tasks.map { ($0.id, $0.title) })
            let progressTask = Task { @MainActor [weak self] in
                for await event in orchestrator.events {
                    guard let self else { return }
                    switch event {
                    case .taskStarted(let id, let agent): self.agentProgress.append("▶︎ \(agent): \(titles[id] ?? id)")
                    case .taskCompleted(let r): self.agentProgress.append("✓ \(r.agentName) · \(r.modelName)")
                    case .taskFailed(let id, let msg): self.agentProgress.append("✕ \(titles[id] ?? id): \(msg)")
                    case .taskRetrying(let id, let n): self.agentProgress.append("↻ \(titles[id] ?? id) (\(n))")
                    case .taskSkipped(let id): self.agentProgress.append("– \(titles[id] ?? id)")
                    case .finished: return
                    default: break
                    }
                }
            }
            let results = try await orchestrator.run(plan: plan, agents: agents, executor: executor)
            progressTask.cancel()
            let final: String
            if results.count > 1 {
                final = try await pipeline.summarize(goal: goal, results: results, executor: executor).output
            } else {
                final = results.first?.output ?? String(localized: "No result.")
            }
            let files = results.flatMap { FileExtractor.extract(from: $0.output) }
            reply.text = final + (files.isEmpty ? "" : "\n\n" + String(localized: "Created files:") + "\n" + files.map { "- `\($0.path)`" }.joined(separator: "\n"))
            if let record {
                record.results = results
                record.files = files
                record.summary = final
                record.statusRaw = "completed"
            }
        } catch {
            reply.text = agentProgress.joined(separator: "\n")
            reply.errorMessage = error.localizedDescription
            record?.statusRaw = "failed"
            record?.errors.append(error.localizedDescription)
            if case AIProviderError.cancelled = error {} else { errorMessage = error.localizedDescription }
        }
        reply.isComplete = true
        try? context.save()
    }

    static func autoTitle(from text: String) -> String {
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? text
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return String(localized: "Attachment") }
        return trimmed.count > 42 ? String(trimmed.prefix(40)) + "…" : trimmed
    }
}

extension SettingsData {
    var selectionUsesAutoSpeak: Bool { autoSpeakResponses }
}
