import SwiftUI
import SwiftData
import AVFoundation
import UserNotifications
import SmartCodeKit

// MARK: - Artificial Intelligence

struct ModelsSettingsView: View {
    @Environment(AppState.self) private var app
    var body: some View {
        Form {
            ForEach(ProviderID.allCases, id: \.self) { p in
                let models = app.models.filter { $0.provider == p }
                if !models.isEmpty {
                    SCSection(p.displayName) {
                        ForEach(models) { m in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(m.displayName)
                                    Spacer()
                                    Button { app.settings.toggleFavorite(m.id) } label: {
                                        Image(systemName: app.settings.data.favoriteModelIDs.contains(m.id) ? "star.fill" : "star")
                                    }.buttonStyle(.plain)
                                }
                                Text(m.slug).font(.caption.monospaced()).foregroundStyle(.secondary)
                                HStack { ForEach(m.capabilities.labels, id: \.self) { Tag(text: $0) } }
                                if let ctx = m.contextWindow { Text(String(localized: "Context ≈ \(ctx / 1000)k tokens")).font(.caption2).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }
            if app.models.isEmpty { Text("No models available yet.").foregroundStyle(.secondary) }
            SCSection {
                Button(String(localized: "Reload models")) { Task { await app.refreshModels() } }
            } footer: {
                Text("Models are loaded live from your connected providers. Capabilities are derived from the model family and may be approximate.")
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Models"))
    }
}

struct AutoEngineSettingsView: View {
    @Environment(AppState.self) private var app
    @State private var testPrompt = ""
    @State private var testResult: String?

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection {
                Toggle(String(localized: "Prefer included subscription usage"), isOn: $settings.data.preferSubscription)
                Toggle(String(localized: "Explain model choice"), isOn: $settings.data.showRoutingExplanation)
                VStack(alignment: .leading) {
                    Text("Quality ↔ Speed")
                    Slider(value: $settings.data.speedBias, in: -1...1)
                }
            }
            SCSection(String(localized: "Privacy")) {
                ForEach(ProviderID.allCases, id: \.self) { p in
                    Toggle(String(localized: "Allow \(p.displayName) in Auto mode"), isOn: Binding(
                        get: { !settings.data.excludedProviders.contains(p) },
                        set: { if $0 { settings.data.excludedProviders.remove(p) } else { settings.data.excludedProviders.insert(p) } }))
                }
            }
            SCSection {
                TextField(String(localized: "Try a request…"), text: $testPrompt, axis: .vertical)
                Button(String(localized: "Show decision")) {
                    Task {
                        do {
                            let plan = try await app.engine.plan(messages: [ChatMessage(role: .user, text: testPrompt)],
                                                                 candidates: app.usableModels, preferences: settings.routingPreferences)
                            testResult = "\(plan.decision.model.displayName) · \(plan.recommendedMode.title)\n" + plan.decision.reasons.joined(separator: "\n")
                        } catch { testResult = error.localizedDescription }
                    }
                }
                .disabled(testPrompt.isEmpty)
                if let testResult { Text(testResult).font(.footnote) }
            } header: { Text("Test") } footer: {
                Text("The Smart Engine analyses task type, complexity, capabilities, context length, limits, costs, provider health and past success. Paid API models are only considered when enabled.")
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Auto Engine"))
    }
}

struct MemorySettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: \MemoryItem.createdAt, order: .reverse) private var items: [MemoryItem]
    @State private var newItem = ""

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection {
                Toggle(String(localized: "Memory"), isOn: $settings.data.memoryEnabled)
            } footer: {
                Text("When on, SmartCode includes the items below in new requests. Items are only saved when you choose \"Remember this\" or add them here. Avoid sensitive data.")
            }
            SCSection(String(localized: "Saved items")) {
                ForEach(items) { item in
                    TextField("", text: Binding(get: { item.text }, set: { item.text = $0; try? context.save() }), axis: .vertical)
                }
                .onDelete { idx in idx.map { items[$0] }.forEach { context.delete($0) }; try? context.save() }
                HStack {
                    TextField(String(localized: "Add item"), text: $newItem)
                    Button(String(localized: "Add")) {
                        context.insert(MemoryItem(text: newItem)); newItem = ""; try? context.save()
                    }.disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if !items.isEmpty {
                SCSection { Button(String(localized: "Delete all memory"), role: .destructive) { items.forEach { context.delete($0) }; try? context.save() } }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Memory"))
    }
}

struct PersonalInstructionsView: View {
    @Environment(AppState.self) private var app
    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection {
                TextEditor(text: $settings.data.personalInstructions).frame(minHeight: 200)
            } footer: {
                Text("Sent with every request, e.g. preferred language, tone or tech stack.")
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Personal Instructions"))
    }
}

// MARK: - Application

struct AppearanceSettingsView: View {
    @Environment(AppState.self) private var app
    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection {
                Picker(String(localized: "Appearance"), selection: $settings.data.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .disabled(settings.data.theme.forcedScheme != nil)
            } footer: {
                if settings.data.theme.forcedScheme != nil {
                    Text("The current theme has its own background, so light or dark is chosen by the theme.")
                }
            }
            ThemeSettingsSection()
            SCSection {
                Toggle(String(localized: "Elegant reading font for answers"), isOn: Binding(
                    get: { settings.data.readingSerif ?? false }, set: { settings.data.readingSerif = $0 }))
                    .accessibilityIdentifier("readingSerifToggle")
            } footer: {
                Text("Answers use a calm serif typeface with generous line spacing; interface, code, file names and commands stay in sans-serif and monospace.")
            }
            SCSection {
                Toggle(String(localized: "Haptic feedback"), isOn: Binding(get: { settings.data.hapticsEnabled },
                                                                         set: { settings.data.hapticsEnabled = $0; Haptics.enabled = $0 }))
            }
        }
        .themedBackground(settings.data.theme)
        .scScreen()
        .navigationTitle(String(localized: "Appearance"))
    }
}

struct LanguageSettingsView: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        Form {
            SCSection {
                ForEach(AppLanguage.Code.allCases) { code in
                    Button {
                        Haptics.selection()
                        AppLanguage.shared.choose(code)
                    } label: {
                        HStack(spacing: DS.Spacing.m) {
                            Text(verbatim: code.flag).font(.title2)
                            Text(verbatim: code.name).foregroundStyle(theme.text)
                            Spacer()
                            if AppLanguage.current == code { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(theme.accent) }
                        }
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(AppLanguage.current == code ? .isSelected : [])
                    .accessibilityIdentifier("settings-language-\(code.rawValue)")
                }
            } footer: {
                Text("Applies to the whole app right away, and to e-mails from SmartCode. Texts from iOS itself, such as permission questions, change the next time you open the app. The AI answers in the language you write in.")
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Language"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct VoiceSettingsView: View {
    @Environment(AppState.self) private var app
    @State private var realtimeReady = false

    private var deviceVoices: [AVSpeechSynthesisVoice] {
        let lang = String(AppLanguage.spoken.prefix(2))
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(lang) }
            .sorted { $0.quality.rawValue > $1.quality.rawValue }
    }

    var body: some View {
        @Bindable var settings = app.settings
        let engine = settings.data.voiceEngine ?? "realtime"
        Form {
            SCSection {
                Picker(String(localized: "Voice"), selection: Binding(get: { engine }, set: { settings.data.voiceEngine = $0 })) {
                    Text("Natural (OpenAI)").tag("realtime")
                    Text("iPhone voice (free)").tag("device")
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: { Text("Voice mode") } footer: {
                if engine == "realtime" {
                    Text(realtimeReady
                         ? String(localized: "Uses OpenAI's realtime voice like ChatGPT: natural, fast and interruptible. Billed to your OpenAI API key.")
                         : String(localized: "Needs an OpenAI API key with paid usage allowed (AI Providers › OpenAI). Until then the iPhone voice is used."))
                } else {
                    Text("Free and private, but sounds less natural.")
                }
            }

            if engine == "realtime" {
                SCSection(String(localized: "Natural voice")) {
                    Picker(String(localized: "Voice"), selection: Binding(get: { settings.data.realtimeVoice ?? "marin" },
                                                                         set: { settings.data.realtimeVoice = $0 })) {
                        ForEach(RealtimeVoiceSession.voices, id: \.self) { v in
                            Text(v.capitalized + (v == "marin" || v == "cedar" ? " ★" : "")).tag(v)
                        }
                    }
                }
            }

            SCSection {
                Picker(String(localized: "iPhone voice"), selection: $settings.data.voiceIdentifier) {
                    Text("Best available").tag(String?.none)
                    ForEach(deviceVoices, id: \.identifier) { v in
                        Text("\(v.name)\(v.quality == .premium ? " (Premium)" : v.quality == .enhanced ? " (Enhanced)" : "")").tag(Optional(v.identifier))
                    }
                }
                VStack(alignment: .leading) {
                    Text("Speaking rate")
                    Slider(value: $settings.data.speechRate, in: AVSpeechUtteranceMinimumSpeechRate...AVSpeechUtteranceMaximumSpeechRate)
                }
                Toggle(String(localized: "Read answers aloud automatically"), isOn: $settings.data.autoSpeakResponses)
                Button(String(localized: "Test voice")) { SpeechSynthesizer.shared.speak(String(localized: "Hello, I am SmartCode."), settings: settings.data) }
            } header: { Text("Read aloud") } footer: {
                Text("Tip: free, much better sounding iPhone voices: Settings app › Accessibility › Read & Speak › Voices › choose a voice marked “Premium” and download it.")
            }

            SCSection {
                NavigationLink { LanguageSettingsView() } label: {
                    LabeledContent(String(localized: "App language"), value: "\(AppLanguage.current.flag) \(AppLanguage.current.name)")
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Voice"))
        .task { realtimeReady = await RealtimeVoiceSession.isAvailable(store: app.credentials) }
    }
}

struct NotificationSettingsView: View {
    @Environment(AppState.self) private var app
    @State private var status: UNAuthorizationStatus = .notDetermined

    private func categoryToggle(_ c: AnswerNotifier.Category, _ title: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { !(app.settings.data.notificationsOff ?? []).contains(c.rawValue) },
            set: { on in
                var off = Set(app.settings.data.notificationsOff ?? [])
                if on { off.remove(c.rawValue) } else { off.insert(c.rawValue) }
                app.settings.data.notificationsOff = off.sorted()
            }))
    }

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Toggle(String(localized: "Notify when answers finish in the background"), isOn: Binding(get: { settings.data.notificationsEnabled }, set: { on in
                Task {
                    if on {
                        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
                        settings.data.notificationsEnabled = granted
                    } else { settings.data.notificationsEnabled = false }
                    status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                }
            }))
            if status == .denied {
                Button(String(localized: "Allow in iOS Settings")) {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            Text("SmartCode tells you when an answer or a Work task finishes while you are in another app.")
                .font(.footnote).foregroundStyle(.secondary)
            if settings.data.notificationsEnabled {
                SCSection {
                    categoryToggle(.answer, String(localized: "Answers"))
                    categoryToggle(.research, String(localized: "DeepSearch research"))
                    categoryToggle(.file, String(localized: "Created files"))
                    categoryToggle(.coding, String(localized: "Coding tasks"))
                } header: {
                    Text(String(localized: "Notify me about"))
                } footer: {
                    Text(String(localized: "Tapping a notification opens the chat with the result."))
                }
            }
            SCSection {
                Toggle(String(localized: "Server-side background jobs (OpenAI API)"), isOn: Binding(
                    get: { settings.data.backgroundJobs ?? true }, set: { settings.data.backgroundJobs = $0 }))
            } footer: {
                Text(String(localized: "Answers with an OpenAI API key run as background jobs at OpenAI: they continue while SmartCode is closed and the app picks them up where it left off, without a second request. Other providers keep running in the background for as long as iOS allows and continue automatically when you return."))
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Notifications"))
        .task { status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
    }
}

struct StorageSettingsView: View {
    @Environment(\.modelContext) private var context
    @State private var counts: (chats: Int, messages: Int, files: Int) = (0, 0, 0)
    @State private var cacheSize = Int64(0)

    var body: some View {
        Form {
            LabeledContent(String(localized: "Chats"), value: "\(counts.chats)")
            LabeledContent(String(localized: "Messages"), value: "\(counts.messages)")
            LabeledContent(String(localized: "Project files"), value: "\(counts.files)")
            LabeledContent(String(localized: "Temporary files"), value: ByteCountFormatter.string(fromByteCount: cacheSize, countStyle: .file))
            Button(String(localized: "Clear temporary files")) {
                let tmp = FileManager.default.temporaryDirectory
                (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil))?.forEach { try? FileManager.default.removeItem(at: $0) }
                load()
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Storage"))
        .onAppear(perform: load)
    }

    private func load() {
        counts = ((try? context.fetchCount(FetchDescriptor<ChatThread>())) ?? 0,
                  (try? context.fetchCount(FetchDescriptor<StoredMessage>())) ?? 0,
                  (try? context.fetchCount(FetchDescriptor<ProjectFile>())) ?? 0)
        let tmp = FileManager.default.temporaryDirectory
        cacheSize = ((try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

// MARK: - Security

struct PrivacySecurityView: View {
    @State private var entries: [AuditLog.Entry] = []
    var body: some View {
        Form {
            SCSection(String(localized: "How SmartCode handles data")) {
                Label(String(localized: "Chats are stored locally on this device."), systemImage: "iphone")
                Label(String(localized: "Tokens and API keys are stored in the iOS Keychain."), systemImage: "key")
                Label(String(localized: "Messages go only to the provider you use, over HTTPS."), systemImage: "lock")
                Label(String(localized: "Switching providers in a chat asks for consent first."), systemImage: "hand.raised")
                Label(String(localized: "No analytics or tracking."), systemImage: "eye.slash")
            }
            SCSection(String(localized: "Audit log")) {
                ForEach(entries) { e in
                    VStack(alignment: .leading) {
                        Text(e.action).font(.subheadline.monospaced())
                        Text("\(e.date.formatted()) \(e.detail)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if entries.isEmpty { Text("No entries.").foregroundStyle(.secondary) }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Privacy & Security"))
        .task { entries = await AuditLog.shared.entries() }
    }
}

struct DataManagementView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @State private var confirmArchived = false
    var body: some View {
        Form {
            Button(String(localized: "Delete archived chats"), role: .destructive) { confirmArchived = true }
            Button(String(localized: "Unarchive all chats")) {
                (try? context.fetch(FetchDescriptor<ChatThread>(predicate: #Predicate { $0.isArchived })))?.forEach { $0.isArchived = false }
                try? context.save()
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Data Management"))
        .confirmationDialog(String(localized: "Delete all archived chats?"), isPresented: $confirmArchived, titleVisibility: .visible) {
            Button(String(localized: "Delete"), role: .destructive) {
                (try? context.fetch(FetchDescriptor<ChatThread>(predicate: #Predicate { $0.isArchived })))?.forEach {
                    app.discardChat($0.id)
                    if app.selectedThreadID == $0.id { app.openThread(nil) }
                    DeletedRecord.track($0, in: context)
                    context.delete($0)
                }
                try? context.save()
            }
        }
    }
}

struct ExportDataView: View {
    @Environment(\.modelContext) private var context
    @State private var exportURL: URL?
    @State private var error: String?

    var body: some View {
        Form {
            SCSection {
                Button(String(localized: "Prepare export")) { prepare() }
                if let exportURL {
                    ShareLink(item: exportURL) { Label(String(localized: "Share export"), systemImage: "square.and.arrow.up") }
                }
                if let error { Text(error).foregroundStyle(.red) }
            } footer: {
                Text("Exports all chats, projects and memory as JSON. Credentials are never exported.")
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Export Data"))
    }

    private func prepare() {
        struct ExportMessage: Codable { var role: String; var text: String; var model: String?; var date: Date }
        struct ExportChat: Codable { var title: String; var created: Date; var messages: [ExportMessage] }
        struct ExportProject: Codable { var name: String; var summary: String; var instructions: String; var files: [String: String] }
        struct Export: Codable { var exportedAt: Date; var chats: [ExportChat]; var projects: [ExportProject]; var memory: [String] }
        do {
            let chats = try context.fetch(FetchDescriptor<ChatThread>()).map { t in
                ExportChat(title: t.displayTitle, created: t.createdAt,
                           messages: t.sortedMessages.map { ExportMessage(role: $0.roleRaw, text: $0.text, model: $0.modelName, date: $0.createdAt) })
            }
            let projects = try context.fetch(FetchDescriptor<Project>()).map { p in
                ExportProject(name: p.name, summary: p.summary, instructions: p.instructions,
                              files: Dictionary(p.files.map { ($0.path, String(data: $0.content, encoding: .utf8) ?? "<binary>") }, uniquingKeysWith: { a, _ in a }))
            }
            let memory = try context.fetch(FetchDescriptor<MemoryItem>()).map(\.text)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(Export(exportedAt: Date(), chats: chats, projects: projects, memory: memory))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("SmartCode-Export.json")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            exportURL = url
        } catch { self.error = error.localizedDescription }
    }
}

struct DeleteDataView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @State private var confirm = false
    @State private var done = false

    var body: some View {
        Form {
            SCSection {
                Button(String(localized: "Delete all data"), role: .destructive) { confirm = true }
            } footer: {
                Text("Deletes all chats, projects, memory, usage statistics, settings and removes all connected accounts and keys from this device.")
            }
            if done { Text("All data was deleted.").foregroundStyle(.secondary) }
        }
        .scScreen()
        .navigationTitle(String(localized: "Delete Data"))
        .confirmationDialog(String(localized: "Delete everything?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(String(localized: "Delete everything"), role: .destructive) {
                Task {
                    app.sync.paused = true
                    while app.sync.isSyncing { try? await Task.sleep(nanoseconds: 200_000_000) }
                    app.discardAllChats()
                    app.openThread(nil)
                    try? context.delete(model: StoredMessage.self)
                    try? context.delete(model: ChatThread.self)
                    try? context.delete(model: ProjectFile.self)
                    try? context.delete(model: Project.self)
                    try? context.delete(model: MemoryItem.self)
                    try? context.delete(model: CustomAgent.self)
                    try? context.delete(model: WorkSessionRecord.self)
                    try? context.delete(model: DeletedRecord.self)
                    try? context.save()
                    await app.accounts.removeAll()
                    try? await app.worker.disconnect()
                    await app.usage.clear()
                    await AuditLog.shared.clear()
                    app.settings.reset()
                    app.openThread(nil)
                    done = true
                    // Deleted only on this device: nothing is uploaded, and the next sign-in loads the account again.
                    app.sync.forgetLocalSyncState()
                    try? await app.sync.signOut(uploadFirst: false)
                }
            }
        } message: { Text("This cannot be undone.") }
    }
}

// MARK: - Advanced

struct APIConnectionsView: View {
    @Environment(AppState.self) private var app
    @State private var pendingEnable: ProviderID?

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection {
                ForEach(ProviderID.allCases.filter(\.usesAPIKey), id: \.self) { p in
                    Toggle(isOn: Binding(get: { settings.data.apiApproved.contains(p) }, set: { on in
                        if on { pendingEnable = p } else {
                            settings.data.apiApproved.remove(p)
                            Task { await AuditLog.shared.record("api.consent.revoked", p.rawValue) }
                        }
                    })) {
                        VStack(alignment: .leading) {
                            Text(String(localized: "Paid \(p.displayName) API usage"))
                            Text(app.accounts.hasAPIKey(p) ? String(localized: "Key stored") : String(localized: "No key — add one in Connected Accounts"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("Off by default. While off, SmartCode never sends billed API requests. Cost limits apply when on.")
            }
            NavigationLink(String(localized: "Cost limits")) { LimitsView() }
        }
        .scScreen()
        .navigationTitle(String(localized: "API Connections"))
        .alert(String(localized: "Enable paid API usage?"), isPresented: Binding(get: { pendingEnable != nil }, set: { if !$0 { pendingEnable = nil } }), presenting: pendingEnable) { p in
            Button(String(localized: "Enable")) {
                settings.data.apiApproved.insert(p)
                Task { await AuditLog.shared.record("api.consent.granted", p.rawValue); await app.refreshModels() }
                pendingEnable = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) { pendingEnable = nil }
        } message: { p in
            Text("Requests with your \(p.displayName) API key are billed by \(p.displayName) per token. Your cost limits will be enforced.")
        }
    }
}

struct DeveloperSettingsView: View {
    @Environment(AppState.self) private var app
    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Toggle(String(localized: "Developer mode"), isOn: $settings.data.developerMode)
            SCSection(String(localized: "Agent limits")) {
                Stepper(String(localized: "Parallel agents: \(settings.data.maxParallelAgents)"), value: $settings.data.maxParallelAgents, in: 1...6)
                Stepper(String(localized: "Max tasks per plan: \(settings.data.maxAgentTasks)"), value: $settings.data.maxAgentTasks, in: 2...30)
            }
            SCSection(String(localized: "OAuth configuration")) {
                LabeledContent("Authorize", value: ChatGPTAuthConfiguration.openSourceDefault.authorizeURL.absoluteString).font(.caption)
                LabeledContent("Redirect", value: ChatGPTAuthConfiguration.openSourceDefault.redirectURI.absoluteString).font(.caption)
                LabeledContent("Scope", value: ChatGPTAuthConfiguration.openSourceDefault.scope).font(.caption)
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Developer Settings"))
    }
}

struct DiagnosticsView: View {
    @Environment(AppState.self) private var app
    @State private var reports: [DiagnosticsCollector.Report] = []
    @State private var health: [ProviderID: ProviderHealthMonitor.Health] = [:]
    @State private var cooldowns: Set<String> = []

    var body: some View {
        Form {
            SCSection(String(localized: "Providers")) {
                ForEach(ProviderID.allCases, id: \.self) { p in
                    let h = health[p]
                    LabeledContent(p.displayName, value: h.map { $0.consecutiveFailures == 0 ? String(localized: "Healthy") : String(localized: "\($0.consecutiveFailures) recent errors") } ?? String(localized: "No requests yet"))
                }
            }
            SCSection(String(localized: "Models")) {
                LabeledContent(String(localized: "Available"), value: "\(app.models.count)")
                ForEach(Array(cooldowns), id: \.self) { Text(String(localized: "Limit reached: \($0)")).font(.caption) }
                ForEach(Array(app.modelErrors.keys), id: \.self) { p in Text("\(p.displayName): \(app.modelErrors[p] ?? "")").font(.caption).foregroundStyle(.red) }
            }
            SCSection(String(localized: "Device")) {
                LabeledContent("iOS", value: UIDevice.current.systemVersion)
                LabeledContent(String(localized: "App version"), value: Bundle.main.appVersion)
                LabeledContent(String(localized: "Network"), value: NetworkMonitor.shared.isOnline ? String(localized: "Online") : String(localized: "Offline"))
            }
            SCSection {
                if reports.isEmpty {
                    Text("No crash reports. iOS delivers them up to a day after a problem.").foregroundStyle(.secondary)
                }
                ForEach(reports) { r in
                    ShareLink(item: r.json, preview: SharePreview("SmartCode \(r.kind)")) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(r.kind) · \(r.date.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.primary)
                            Text(r.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
                if !reports.isEmpty {
                    Button(String(localized: "Delete reports"), role: .destructive) { DiagnosticsCollector.shared.clear(); reports = [] }
                }
            } header: {
                Text("Crash reports")
            } footer: {
                Text("Stored only on this iPhone. Tap a report to share it, for example to get help fixing a problem.")
            }
            Button(String(localized: "Re-check connections")) { Task { await app.accounts.refreshStatuses(); await app.refreshModels(); await load() } }
        }
        .scScreen()
        .navigationTitle(String(localized: "Diagnostics"))
        .task { await load() }
    }

    private func load() async {
        reports = DiagnosticsCollector.shared.load()
        health = await app.engine.health.snapshot()
        cooldowns = await app.usage.activeCooldowns()
    }
}

struct AboutView: View {
    var body: some View {
        Form {
            SCSection {
                HStack(spacing: DS.Spacing.l) {
                    SmartCodeLogo(size: 60)
                    VStack(alignment: .leading) {
                        Text("SmartCode").font(.title3.bold())
                        Text(String(localized: "Version \(Bundle.main.appVersion)")).foregroundStyle(.secondary)
                    }
                }
            }
            SCSection {
                Text("SmartCode is an independent app. ChatGPT is a trademark of OpenAI; Claude is a trademark of Anthropic. SmartCode is not affiliated with or endorsed by either company.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "About SmartCode"))
    }
}

extension Bundle {
    var appVersion: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}
