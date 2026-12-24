import SwiftUI
import SwiftData
import SmartCodeKit

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) var theme
    @Environment(\.dismiss) private var dismiss
    /// Shown as a tab (no "Done" button) instead of a sheet.
    var embedded = false

    var body: some View {
        @Bindable var settings = app.settings
        NavigationStack {
            Form {
                SCSection {
                    NavigationLink { SmartCodeAccountView() } label: { AccountHeaderRow() }
                    row(String(localized: "Linked Accounts"), "person.2.badge.key", .gray) { LinkedAccountsView() }
                        .accessibilityIdentifier("linkedAccountsLink")
                }
                SCSection {
                    row(String(localized: "Beta & Feedback"), "ladybug.fill", .orange) { BetaFeedbackView() }
                        .accessibilityIdentifier("betaFeedbackLink")
                    if app.beta.isPrivileged {
                        row(String(localized: "Beta administration"), "person.badge.shield.checkmark.fill", .purple) { BetaAdminView() }
                            .accessibilityIdentifier("betaAdminLink")
                    }
                    if app.beta.isOwner {
                        row(String(localized: "Access help"), "lifepreserver.fill", .blue) { AccessHelpView() }
                            .accessibilityIdentifier("accessHelpLink")
                    }
                }
                SCSection {
                    row(String(localized: "AI Providers"), "square.grid.2x2", .indigo) { ProvidersView() }
                        .accessibilityIdentifier("connectedAccountsLink")
                    row(String(localized: "Usage & Costs"), "chart.bar.fill", .green) { UsageView() }
                }
                SCSection {
                    row(String(localized: "Connectors"), "point.3.connected.trianglepath.dotted", .blue) { ConnectorsView() }
                    if app.beta.isEnabled(.serverConnect) {
                        row(String(localized: "Servers"), "server.rack", .gray) { ServersSettingsView() }
                            .accessibilityIdentifier("serversLink")
                    }
                    if app.beta.isEnabled(.deepSearch) {
                        row(String(localized: "DeepSearch"), "globe.europe.africa", .blue) { ResearchSettingsView() }
                    }
                    row(String(localized: "Dynamic answers"), "chart.bar.xaxis", .blue) { DynamicUISettingsView() }
                    if app.beta.isEnabled(.studio3d) {
                        row(String(localized: "3D Studio"), "cube.transparent", .indigo) { Studio3DSettingsView() }
                            .accessibilityIdentifier("connectorsLink")
                    }
                    row(String(localized: "Prompt Intelligence"), "sparkles", .purple) { PromptIntelligenceSettingsView() }
                        .accessibilityIdentifier("promptIntelligenceLink")
                    row(String(localized: "Plugins & Skills"), "puzzlepiece.extension.fill", .teal) { PluginsView() }
                    row(String(localized: "Personal Instructions"), "text.quote", .orange) { PersonalInstructionsView() }
                    row(String(localized: "Memory"), "brain", .pink) { MemorySettingsView() }
                }
                SCSection {
                    row(String(localized: "Language"), "globe", .blue, value: "\(AppLanguage.current.flag) \(AppLanguage.current.name)") { LanguageSettingsView() }
                        .accessibilityIdentifier("languageLink")
                    row(String(localized: "Voice"), "waveform", .purple) { VoiceSettingsView() }
                    row(String(localized: "Appearance"), "circle.lefthalf.filled", .gray) { AppearanceSettingsView() }
                    row(String(localized: "Notifications"), "bell.fill", .red) { NotificationSettingsView() }
                    row(String(localized: "Privacy & Security"), "hand.raised.fill", .blue) { PrivacyHubView() }
                }
                SCSection {
                    row(String(localized: "Tutorials"), "graduationcap.fill", .orange) { TutorialsView() }
                        .accessibilityIdentifier("tutorialsLink")
                }
                SCSection {
                    row(String(localized: "Advanced"), "slider.horizontal.3", .gray) { AdvancedSettingsView() }
                    row(String(localized: "About SmartCode"), "info.circle.fill", .gray) { AboutView() }
                    row(String(localized: "Terms of use"), "doc.text", .gray) { BetaTermsView() }
                        .accessibilityIdentifier("termsOfUseLink")
                }
            }
            .scScreen()
            .navigationTitle(String(localized: "Settings"))
            .themedBackground(app.settings.data.theme)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded { ToolbarItem(placement: .topBarTrailing) { Button(String(localized: "Done")) { dismiss() } } }
            }
        }
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

extension SettingsView {
    /// iOS-Settings-style row with a coloured icon tile.
    func row<Destination: View>(_ title: String, _ icon: String, _ color: Color, value: String? = nil,
                                @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: DS.Spacing.m) {
                // Calm monochrome icons (no coloured tiles or gradients).
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 26)
                Text(title).font(DS.Typo.body)
                if let value {
                    Spacer(minLength: DS.Spacing.s)
                    Text(value).font(.subheadline).foregroundStyle(theme.textSecondary)
                }
            }
        }
    }
}

/// Face ID, privacy info and data tools on one page.
struct PrivacyHubView: View {
    @Environment(AppState.self) private var app
    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection {
                Toggle(isOn: Binding(get: { settings.data.faceIDEnabled }, set: { newValue in
                    Task {
                        let allowed = newValue ? await BiometricLock.authenticate(reason: String(localized: "Enable app lock")) : true
                        if allowed {
                            settings.data.faceIDEnabled = newValue
                            await AuditLog.shared.record("security.applock", newValue ? "on" : "off")
                        }
                    }
                })) { Label(BiometricLock.biometryName, systemImage: "faceid") }
            }
            SCSection {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keys in the Keychain")
                        Text("API keys and sign-ins are stored encrypted in the iOS Keychain, only on this device.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "key.fill").foregroundStyle(.green) }
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You see what is sent")
                        Text("Under every answer, the hand icon shows which provider received which data: messages, project files, memory, connectors.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "hand.raised.fill").foregroundStyle(.blue) }
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No switch without asking")
                        Text("A chat is only sent to another provider after you agree.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "arrow.left.arrow.right").foregroundStyle(.orange) }
            } header: { Text("Your data") }
            SCSection {
                NavigationLink(String(localized: "How SmartCode handles data")) { PrivacySecurityView() }
                NavigationLink(String(localized: "Export Data")) { ExportDataView() }
                NavigationLink(String(localized: "Data Management")) { DataManagementView() }
                NavigationLink(String(localized: "Delete Data")) { DeleteDataView() }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Privacy & Security"))
    }
}

/// Everything technical in one place, so the main settings stay simple.
struct AdvancedSettingsView: View {
    var body: some View {
        Form {
            SCSection(String(localized: "AI")) {
                NavigationLink(String(localized: "Models")) { ModelsSettingsView() }
                NavigationLink(String(localized: "Auto Engine")) { AutoEngineSettingsView() }
                NavigationLink(String(localized: "Agents & Workers")) { AgentsSettingsView() }
                NavigationLink(String(localized: "Work history")) { WorkListView() }
                NavigationLink(String(localized: "API Connections")) { APIConnectionsView() }
            }
            SCSection(String(localized: "System")) {
                NavigationLink(String(localized: "Worker Server")) { WorkerServerSettingsView() }
                NavigationLink(String(localized: "Storage")) { StorageSettingsView() }
                NavigationLink(String(localized: "Developer Settings")) { DeveloperSettingsView() }
                NavigationLink(String(localized: "Diagnostics")) { DiagnosticsView() }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Advanced"))
    }
}

// MARK: - Account

struct ProfileView: View {
    @Environment(AppState.self) private var app
    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection {
                TextField(String(localized: "Name"), text: $settings.data.profileName)
                    .textContentType(.name)
            } footer: {
                Text("Your name is stored only on this device and used for the greeting.")
            }
            SCSection(String(localized: "Connected")) {
                ForEach(app.accounts.accounts) { a in
                    LabeledContent(a.label, value: a.mode == .subscription ? String(localized: "Subscription") : String(localized: "API"))
                }
                if app.accounts.accounts.isEmpty { Text("No accounts connected.").foregroundStyle(.secondary) }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "My Profile"))
    }
}

struct ConnectedAccountsView: View {
    @Environment(AppState.self) private var app
    @State private var keySheet: ProviderID?

    var body: some View {
        let manager = app.accounts
        Form {
            SCSection {
                ForEach(manager.accounts.filter { $0.provider == .openAI && $0.mode == .subscription }) { a in
                    accountRow(a)
                }
                Button {
                    Task { await manager.signInWithChatGPT() }
                } label: {
                    Label(String(localized: "Sign in with ChatGPT"), systemImage: "person.crop.circle.badge.plus")
                }
                .disabled(manager.isWorking)
                .accessibilityIdentifier("signInWithChatGPT")
            } header: {
                Text("ChatGPT")
            } footer: {
                Text("Uses OpenAI's official \"Sign in with ChatGPT\" with PKCE. Plan usage requires ChatGPT Plus or Pro and is currently a limited OpenAI programme. Your password is never seen or stored by SmartCode.")
            }

            SCSection {
                LabeledContent(String(localized: "Claude subscription")) {
                    Text("Not available").foregroundStyle(.secondary)
                }
                if case .unavailable(let reason) = AnthropicProvider.subscriptionStatus {
                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                }
                Link(String(localized: "Anthropic policy"), destination: URL(string: "https://code.claude.com/docs/en/legal-and-compliance")!)
                    .font(.footnote)
            } header: {
                Text("Claude")
            }

            SCSection {
                ForEach(manager.accounts.filter { $0.mode == .api }) { a in accountRow(a) }
                if !manager.hasAPIKey(.anthropic) {
                    Button { keySheet = .anthropic } label: { Label(String(localized: "Add Anthropic API key"), systemImage: "key") }
                }
                if !manager.hasAPIKey(.openAI) {
                    Button { keySheet = .openAI } label: { Label(String(localized: "Add OpenAI API key"), systemImage: "key") }
                }
            } header: {
                Text("API keys (optional, billed)")
            } footer: {
                Text("API usage is billed by the provider to your own key. It stays off until you enable it in API Connections.")
            }

            if let error = manager.lastError {
                SCSection { ErrorBanner(message: error).listRowInsets(EdgeInsets()) }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Connected Accounts"))
        .overlay { if manager.isWorking { ProgressView() } }
        .refreshable { await manager.refreshStatuses() }
        .sheet(item: $keySheet) { provider in APIKeySheet(provider: provider) }
    }

    @ViewBuilder
    private func accountRow(_ a: ConnectedAccount) -> some View {
        let manager = app.accounts
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(a.label)
                StatusText(status: a.status)
            }
            Spacer()
            if a.isActive && a.mode == .subscription { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
        }
        .contextMenu {
            if a.mode == .subscription {
                let subject = String(a.id.dropFirst("chatgpt:".count))
                if !a.isActive { Button(String(localized: "Use this account")) { Task { await manager.activate(subject: subject) } } }
                Button(String(localized: "Sign in again")) { Task { await manager.signInWithChatGPT(reauthenticate: subject) } }
                Button(String(localized: "Remove"), role: .destructive) { Task { await manager.removeChatGPT(subject: subject) } }
            } else {
                Button(String(localized: "Remove"), role: .destructive) { Task { await manager.removeAPIKey(for: a.provider) } }
            }
        }
        .swipeActions {
            Button(String(localized: "Remove"), role: .destructive) {
                Task {
                    if a.mode == .subscription { await manager.removeChatGPT(subject: String(a.id.dropFirst("chatgpt:".count))) }
                    else { await manager.removeAPIKey(for: a.provider) }
                }
            }
            .tint(.red)
        }
        if a.status == .expired, a.mode == .subscription {
            Button(String(localized: "Sign in again")) {
                Task { await manager.signInWithChatGPT(reauthenticate: String(a.id.dropFirst("chatgpt:".count))) }
            }
        }
    }
}

extension ProviderID: @retroactive Identifiable { public var id: String { rawValue } }

struct StatusText: View {
    let status: ConnectionStatus
    var body: some View {
        switch status {
        case .connected: Label(String(localized: "Connected"), systemImage: "circle.fill").font(.caption).foregroundStyle(.green)
        case .notConnected: Text("Not connected").font(.caption).foregroundStyle(.secondary)
        case .expired: Label(String(localized: "Session expired"), systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
        case .unavailable(let r): Text(r).font(.caption).foregroundStyle(.orange)
        case .error(let e): Text(e).font(.caption).foregroundStyle(.red)
        }
    }
}

struct APIKeySheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let provider: ProviderID
    @State private var key = ""

    var body: some View {
        NavigationStack {
            Form {
                SCSection {
                    SecureField(String(localized: "API key"), text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                } footer: {
                    Text("The key is checked with a free request and stored only in the iOS Keychain on this device. Requests made with it are billed by \(provider.displayName).")
                }
                if let error = app.accounts.lastError { SCSection { Text(error).foregroundStyle(.red) } }
                SCSection {
                    Link(provider == .anthropic ? String(localized: "Create a key in the Claude Console") : String(localized: "Create a key on platform.openai.com"),
                         destination: URL(string: provider == .anthropic ? "https://platform.claude.com/" : "https://platform.openai.com/api-keys")!)
                }
            }
            .scScreen()
            .navigationTitle(provider.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) {
                        Task { if await app.accounts.saveAPIKey(key, for: provider) { key = ""; dismiss() } }
                    }
                    .disabled(key.isEmpty || app.accounts.isWorking)
                }
            }
            .overlay { if app.accounts.isWorking { ProgressView() } }
        }
    }
}

struct UsageView: View {
    @Environment(AppState.self) private var app
    @State private var records: [UsageRecord] = []
    @State private var today = 0.0
    @State private var month = 0.0
    @State private var snapshots: [ProviderID: UsageSnapshot] = [:]

    var body: some View {
        Form {
            SCSection(String(localized: "Estimated API costs")) {
                LabeledContent(String(localized: "Today"), value: today, format: .currency(code: "USD"))
                LabeledContent(String(localized: "This month"), value: month, format: .currency(code: "USD"))
                Text("Estimates based on token counts. Actual costs are shown in your provider's billing dashboard.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            SCSection(String(localized: "Subscriptions")) {
                ForEach(app.accounts.accounts.filter { $0.mode == .subscription }) { a in
                    VStack(alignment: .leading) {
                        Text(a.label)
                        if let s = snapshots[a.provider], let remaining = s.remainingDescription { Text(remaining).font(.caption) }
                        else { Text("Remaining limits are not provided by OpenAI for this integration. You'll be notified when a limit is reached.").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if !app.accounts.accounts.contains(where: { $0.mode == .subscription }) {
                    Text("No subscription connected.").foregroundStyle(.secondary)
                }
            }
            SCSection(String(localized: "By model")) {
                let grouped = Dictionary(grouping: records, by: \.modelID)
                ForEach(grouped.keys.sorted(), id: \.self) { id in
                    let items = grouped[id] ?? []
                    let tokens = items.reduce(TokenUsage()) { $0 + $1.usage }
                    VStack(alignment: .leading) {
                        Text(app.model(id: id)?.displayName ?? id)
                        Text(String(localized: "\(items.count) requests · \(tokens.inputTokens + tokens.outputTokens) tokens · \(items.reduce(0) { $0 + $1.estimatedCostUSD }, format: .currency(code: "USD"))"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if records.isEmpty { Text("No usage yet.").foregroundStyle(.secondary) }
            }
            SCSection(String(localized: "Agents")) {
                let agentRecords = records.filter { $0.agentName != nil }
                LabeledContent(String(localized: "Agent runtime"), value: Duration.seconds(agentRecords.reduce(0) { $0 + $1.durationSeconds }), format: .units(allowed: [.hours, .minutes, .seconds]))
            }
            NavigationLink(String(localized: "Limits")) { LimitsView() }
        }
        .scScreen()
        .navigationTitle(String(localized: "Subscriptions & Usage"))
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        records = await app.usage.records
        today = await app.usage.spentToday()
        month = await app.usage.spentThisMonth()
        for p in await app.providers.all() { if let s = await p.usageInfo() { snapshots[p.id] = s } }
    }
}

struct LimitsView: View {
    @Environment(AppState.self) private var app
    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection {
                limitField(String(localized: "Daily"), $settings.data.costLimits.dailyUSD)
                limitField(String(localized: "Monthly"), $settings.data.costLimits.monthlyUSD)
                limitField(String(localized: "Per project"), $settings.data.costLimits.perProjectUSD)
                limitField(String(localized: "Per agent run"), $settings.data.costLimits.perAgentRunUSD)
            } footer: {
                Text("Applies to paid API usage. Requests are stopped automatically when a limit would be exceeded.")
            }
            SCSection {
                Slider(value: $settings.data.costLimits.warningThreshold, in: 0.5...0.95, step: 0.05) {
                    Text("Warning threshold")
                }
                Text(String(localized: "Warn at \(Int(settings.data.costLimits.warningThreshold * 100)) %")).font(.footnote)
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Limits"))
    }

    private func limitField(_ title: String, _ value: Binding<Double?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(String(localized: "No limit"), value: value, format: .currency(code: "USD"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 140)
        }
    }
}
