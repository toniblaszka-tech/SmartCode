import SwiftUI
import SwiftData
import SmartCodeKit

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = app.settings
        NavigationStack {
            Form {
                Section(String(localized: "Account")) {
                    NavigationLink { SmartCodeAccountView() } label: {
                        LabeledContent {
                            Text(app.sync.email ?? String(localized: "Not signed in")).font(.footnote)
                        } label: { Label(String(localized: "SmartCode Account & Sync"), systemImage: "arrow.triangle.2.circlepath.icloud") }
                    }
                    NavigationLink { ProfileView() } label: { Label(String(localized: "My Profile"), systemImage: "person.crop.circle") }
                    NavigationLink { ConnectedAccountsView() } label: { Label(String(localized: "Connected Accounts"), systemImage: "link") }
                        .accessibilityIdentifier("connectedAccountsLink")
                    NavigationLink { UsageView() } label: { Label(String(localized: "Subscriptions & Usage"), systemImage: "chart.bar") }
                }
                Section(String(localized: "Artificial Intelligence")) {
                    NavigationLink { ModelsSettingsView() } label: { Label(String(localized: "Models"), systemImage: "cpu") }
                    NavigationLink { AutoEngineSettingsView() } label: { Label(String(localized: "Auto Engine"), systemImage: "sparkles") }
                    NavigationLink { AgentsSettingsView() } label: { Label(String(localized: "Agents & Workers"), systemImage: "person.3") }
                    NavigationLink { MemorySettingsView() } label: { Label(String(localized: "Memory"), systemImage: "brain") }
                    NavigationLink { PersonalInstructionsView() } label: { Label(String(localized: "Personal Instructions"), systemImage: "text.quote") }
                }
                Section(String(localized: "Application")) {
                    NavigationLink { AppearanceSettingsView() } label: { Label(String(localized: "Appearance"), systemImage: "circle.lefthalf.filled") }
                    NavigationLink { LanguageSettingsView() } label: { Label(String(localized: "Language"), systemImage: "globe") }
                    NavigationLink { VoiceSettingsView() } label: { Label(String(localized: "Voice"), systemImage: "waveform") }
                    NavigationLink { NotificationSettingsView() } label: { Label(String(localized: "Notifications"), systemImage: "bell") }
                    NavigationLink { StorageSettingsView() } label: { Label(String(localized: "Storage"), systemImage: "internaldrive") }
                }
                Section(String(localized: "Security")) {
                    Toggle(isOn: Binding(get: { settings.data.faceIDEnabled }, set: { newValue in
                        Task {
                            // Require successful authentication before enabling the lock.
                            let allowed = newValue ? await BiometricLock.authenticate(reason: String(localized: "Enable app lock")) : true
                            if allowed {
                                settings.data.faceIDEnabled = newValue
                                await AuditLog.shared.record("security.applock", newValue ? "on" : "off")
                            }
                        }
                    })) { Label(BiometricLock.biometryName, systemImage: "faceid") }
                    NavigationLink { PrivacySecurityView() } label: { Label(String(localized: "Privacy & Security"), systemImage: "hand.raised") }
                    NavigationLink { DataManagementView() } label: { Label(String(localized: "Data Management"), systemImage: "externaldrive") }
                    NavigationLink { ExportDataView() } label: { Label(String(localized: "Export Data"), systemImage: "square.and.arrow.up") }
                    NavigationLink { DeleteDataView() } label: { Label(String(localized: "Delete Data"), systemImage: "trash") }
                }
                Section(String(localized: "Advanced")) {
                    NavigationLink { APIConnectionsView() } label: { Label(String(localized: "API Connections"), systemImage: "key") }
                    NavigationLink { WorkerServerSettingsView() } label: { Label(String(localized: "Worker Server"), systemImage: "server.rack") }
                    NavigationLink { DeveloperSettingsView() } label: { Label(String(localized: "Developer Settings"), systemImage: "hammer") }
                    NavigationLink { DiagnosticsView() } label: { Label(String(localized: "Diagnostics"), systemImage: "stethoscope") }
                    NavigationLink { AboutView() } label: { Label(String(localized: "About SmartCode"), systemImage: "info.circle") }
                }
            }
            .navigationTitle(String(localized: "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(String(localized: "Done")) { dismiss() } } }
        }
    }
}

// MARK: - Account

struct ProfileView: View {
    @Environment(AppState.self) private var app
    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section {
                TextField(String(localized: "Name"), text: $settings.data.profileName)
                    .textContentType(.name)
            } footer: {
                Text("Your name is stored only on this device and used for the greeting.")
            }
            Section(String(localized: "Connected")) {
                ForEach(app.accounts.accounts) { a in
                    LabeledContent(a.label, value: a.mode == .subscription ? String(localized: "Subscription") : String(localized: "API"))
                }
                if app.accounts.accounts.isEmpty { Text("No accounts connected.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(String(localized: "My Profile"))
    }
}

struct ConnectedAccountsView: View {
    @Environment(AppState.self) private var app
    @State private var keySheet: ProviderID?

    var body: some View {
        let manager = app.accounts
        Form {
            Section {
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

            Section {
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

            Section {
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
                Section { ErrorBanner(message: error).listRowInsets(EdgeInsets()) }
            }
        }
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
                Section {
                    SecureField(String(localized: "API key"), text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                } footer: {
                    Text("The key is checked with a free request and stored only in the iOS Keychain on this device. Requests made with it are billed by \(provider.displayName).")
                }
                if let error = app.accounts.lastError { Section { Text(error).foregroundStyle(.red) } }
                Section {
                    Link(provider == .anthropic ? String(localized: "Create a key in the Claude Console") : String(localized: "Create a key on platform.openai.com"),
                         destination: URL(string: provider == .anthropic ? "https://platform.claude.com/" : "https://platform.openai.com/api-keys")!)
                }
            }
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
            Section(String(localized: "Estimated API costs")) {
                LabeledContent(String(localized: "Today"), value: today, format: .currency(code: "USD"))
                LabeledContent(String(localized: "This month"), value: month, format: .currency(code: "USD"))
                Text("Estimates based on token counts. Actual costs are shown in your provider's billing dashboard.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section(String(localized: "Subscriptions")) {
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
            Section(String(localized: "By model")) {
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
            Section(String(localized: "Agents")) {
                let agentRecords = records.filter { $0.agentName != nil }
                LabeledContent(String(localized: "Agent runtime"), value: Duration.seconds(agentRecords.reduce(0) { $0 + $1.durationSeconds }), format: .units(allowed: [.hours, .minutes, .seconds]))
            }
            NavigationLink(String(localized: "Limits")) { LimitsView() }
        }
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
            Section {
                limitField(String(localized: "Daily"), $settings.data.costLimits.dailyUSD)
                limitField(String(localized: "Monthly"), $settings.data.costLimits.monthlyUSD)
                limitField(String(localized: "Per project"), $settings.data.costLimits.perProjectUSD)
                limitField(String(localized: "Per agent run"), $settings.data.costLimits.perAgentRunUSD)
            } footer: {
                Text("Applies to paid API usage. Requests are stopped automatically when a limit would be exceeded.")
            }
            Section {
                Slider(value: $settings.data.costLimits.warningThreshold, in: 0.5...0.95, step: 0.05) {
                    Text("Warning threshold")
                }
                Text(String(localized: "Warn at \(Int(settings.data.costLimits.warningThreshold * 100)) %")).font(.footnote)
            }
        }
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
