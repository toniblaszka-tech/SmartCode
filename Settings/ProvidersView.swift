import SwiftUI
import SmartCodeKit

extension Color {
    init(hex: String) {
        let v = UInt64(hex, radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// Neutral provider tile (SF Symbol on the provider colour). No third-party logos are bundled.
struct ProviderIcon: View {
    let provider: ProviderID
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(Color(hex: provider.colorHex).gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: provider.symbolName)
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

/// Settings › AI Providers: one clear list of every AI with its icon and status.
struct ProvidersView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        let manager = app.accounts
        List {
            Section {
                ForEach(manager.accounts.filter { $0.mode == .subscription }) { a in
                    HStack(spacing: DS.Spacing.m) {
                        ProviderIcon(provider: .openAI)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.label)
                            StatusText(status: a.status)
                        }
                        Spacer()
                        if a.isActive { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    }
                    .swipeActions {
                        Button(String(localized: "Remove"), role: .destructive) {
                            Task { await manager.removeChatGPT(subject: String(a.id.dropFirst("chatgpt:".count))) }
                        }
                    }
                }
                Button {
                    Task { await manager.signInWithChatGPT() }
                } label: {
                    HStack(spacing: DS.Spacing.m) {
                        ProviderIcon(provider: .openAI)
                        Text("Sign in with ChatGPT")
                    }
                }
                .disabled(manager.isWorking)
                .accessibilityIdentifier("signInWithChatGPT")
            } header: {
                Text("Subscriptions")
            } footer: {
                Text("ChatGPT Plus/Pro via OpenAI's official sign-in. Claude subscriptions cannot be used by third-party apps (Anthropic policy) — use an Anthropic API key below.")
            }

            Section {
                ForEach(ProviderID.allCases, id: \.self) { p in
                    NavigationLink { ProviderDetailView(provider: p) } label: { row(p) }
                }
            } header: {
                Text("AI providers")
            } footer: {
                Text("Connect any provider with your own API key. Usage is billed by the provider and stays off until you allow it.")
            }

            if let error = manager.lastError {
                Section { Text(error).foregroundStyle(.red).font(.footnote) }
            }
        }
        .navigationTitle(String(localized: "AI Providers"))
        .overlay { if manager.isWorking { ProgressView() } }
        .refreshable { await manager.refreshStatuses(); await app.refreshModels() }
    }

    private func row(_ p: ProviderID) -> some View {
        let connected = app.accounts.hasAPIKey(p)
        let count = app.models.filter { $0.provider == p && $0.accessMode == .api }.count
        let allowed = app.settings.data.apiApproved.contains(p)
        return HStack(spacing: DS.Spacing.m) {
            ProviderIcon(provider: p)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.displayName)
                Group {
                    if !connected { Text("Not connected") }
                    else if !allowed { Text("Key stored · usage not allowed yet").foregroundStyle(.orange) }
                    else { Text(String(localized: "Connected · \(count) models")).foregroundStyle(.green) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if p.supportsWebSearch { Image(systemName: "globe").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct ProviderDetailView: View {
    @Environment(AppState.self) private var app
    let provider: ProviderID
    @State private var key = ""

    var body: some View {
        @Bindable var settings = app.settings
        let manager = app.accounts
        let connected = manager.hasAPIKey(provider)
        let models = app.models.filter { $0.provider == provider && $0.accessMode == .api }
        Form {
            Section {
                HStack(spacing: DS.Spacing.l) {
                    ProviderIcon(provider: provider, size: 56)
                    VStack(alignment: .leading) {
                        Text(provider.displayName).font(.title3.bold())
                        Text(connected ? String(localized: "Connected") : String(localized: "Not connected"))
                            .font(.subheadline).foregroundStyle(connected ? .green : .secondary)
                    }
                }
                .listRowBackground(Color.clear)
            }

            Section {
                if connected {
                    LabeledContent(String(localized: "API key"), value: "••••••••")
                    Button(String(localized: "Remove key"), role: .destructive) { Task { await manager.removeAPIKey(for: provider) } }
                } else {
                    SecureField(String(localized: "Paste API key"), text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(String(localized: "Save key")) {
                        Task { if await manager.saveAPIKey(key, for: provider) { key = ""; await app.refreshModels() } }
                    }
                    .disabled(key.isEmpty || manager.isWorking)
                }
                Link(String(localized: "Get an API key"), destination: provider.apiKeyPageURL)
            } header: { Text("API key") } footer: {
                Text("Stored only in the iOS Keychain on this device. Checked with a free request before saving.")
            }

            Section {
                Toggle(String(localized: "Allow paid usage"), isOn: Binding(
                    get: { settings.data.apiApproved.contains(provider) },
                    set: { on in
                        if on { settings.data.apiApproved.insert(provider) } else { settings.data.apiApproved.remove(provider) }
                        Task { await AuditLog.shared.record(on ? "api.consent.granted" : "api.consent.revoked", provider.rawValue) }
                    }))
            } footer: {
                Text("Requests are billed by \(provider.displayName) per token. Your cost limits in Settings › Subscriptions & Usage apply.")
            }

            if !models.isEmpty {
                Section(String(localized: "Models")) {
                    ForEach(models) { m in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(m.displayName)
                            HStack(spacing: 4) { ForEach(m.capabilities.labels, id: \.self) { Tag(text: $0) } }
                        }
                    }
                }
            }
            if let error = manager.lastError { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
        }
        .navigationTitle(provider.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}
