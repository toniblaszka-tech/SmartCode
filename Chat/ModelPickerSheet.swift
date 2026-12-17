import SwiftUI
import SmartCodeKit

struct ModelPickerSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let selection: ModelSelection
    let onSelect: (ModelSelection) -> Void

    var body: some View {
        NavigationStack {
            List {
                SCSection {
                    row(.auto, title: "Auto", subtitle: String(localized: "Smart Engine picks the best available model."))
                    row(.agent, title: "Agent", subtitle: String(localized: "One specialised agent works on the task."))
                    row(.multiAgent, title: "Multi-Agent", subtitle: String(localized: "A team of agents plans, builds and reviews."))
                    row(.deepResearch, title: "Deep Research", subtitle: String(localized: "Searches the web in depth and answers with sources."))
                    row(.work, title: "Work", subtitle: String(localized: "Large tasks with files, progress and results."))
                }

                let favorites = app.models.filter { app.settings.data.favoriteModelIDs.contains($0.id) }
                if !favorites.isEmpty {
                    SCSection(String(localized: "Favorites")) { ForEach(favorites) { modelRow($0) } }
                }
                let recents = app.settings.data.recentModelIDs.compactMap { app.model(id: $0) }.filter { !favorites.contains($0) }
                if !recents.isEmpty {
                    SCSection(String(localized: "Recent")) { ForEach(recents) { modelRow($0) } }
                }
                ForEach(ProviderID.allCases, id: \.self) { provider in
                    let models = app.models.filter { $0.provider == provider }
                    if !models.isEmpty {
                        SCSection {
                            ForEach(models) { modelRow($0) }
                        } header: {
                            HStack(spacing: 6) {
                                ProviderIcon(provider: provider, size: 18)
                                Text(String(localized: "\(provider.modelFamilyName) models"))
                            }
                        }
                    }
                }
                if app.models.isEmpty {
                    SCSection {
                        if app.isLoadingModels {
                            ProgressView()
                        } else {
                            Text("No models available. Connect an account in Settings.").foregroundStyle(.secondary)
                            Button(String(localized: "Open Settings")) { dismiss(); app.showSettings = true }
                        }
                    }
                }
                ForEach(Array(app.modelErrors.keys), id: \.self) { p in
                    SCSection { Label("\(p.displayName): \(app.modelErrors[p] ?? "")", systemImage: "exclamationmark.triangle").font(.footnote) }
                }
            }
            .scScreen()
            .navigationTitle(String(localized: "Model"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(String(localized: "Done")) { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Button { Task { await app.refreshModels() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel(String(localized: "Reload models"))
                }
            }
        }
    }

    private func row(_ s: ModelSelection, title: String, subtitle: String) -> some View {
        Button {
            onSelect(s); Haptics.tap(); dismiss()
        } label: {
            HStack {
                Image(systemName: s.icon).frame(width: 28)
                VStack(alignment: .leading) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selection == s { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
    }

    private func modelRow(_ m: AIModel) -> some View {
        let apiBlocked = m.accessMode == .api && !app.settings.data.apiApproved.contains(m.provider)
        let pricing = CapabilityRegistry.shared.estimatedPricing(for: m)
        return Button {
            onSelect(.model(m.id)); Haptics.tap(); dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(m.displayName).foregroundStyle(.primary)
                    Spacer()
                    if selection == .model(m.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                HStack(spacing: 4) {
                    Tag(text: m.provider.displayName)
                    Tag(text: m.accessMode == .subscription ? String(localized: "Subscription") : String(localized: "API"))
                    if m.capabilities.contains(.reasoning) { Tag(text: "Reasoning") }
                    if m.capabilities.contains(.vision) { Tag(text: "Vision") }
                    if m.capabilities.contains(.toolCalling) { Tag(text: "Tools") }
                }
                if m.accessMode == .api {
                    Text(String(format: String(localized: "≈ $%.2f / $%.2f per 1M tokens (estimate)"), pricing.inputPerMTok, pricing.outputPerMTok))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if apiBlocked {
                    Text("Paid API usage is off — enable it in Settings › API Connections.").font(.caption2).foregroundStyle(.orange)
                }
            }
        }
        .disabled(apiBlocked)
        .swipeActions {
            Button {
                app.settings.toggleFavorite(m.id)
            } label: {
                Label(String(localized: "Favorite"), systemImage: app.settings.data.favoriteModelIDs.contains(m.id) ? "star.slash" : "star")
            }
            .tint(.yellow)
        }
        .contextMenu {
            Button { app.settings.toggleFavorite(m.id) } label: {
                Label(app.settings.data.favoriteModelIDs.contains(m.id) ? String(localized: "Remove favorite") : String(localized: "Add favorite"), systemImage: "star")
            }
        }
    }
}
