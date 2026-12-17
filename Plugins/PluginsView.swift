import SwiftUI
import UniformTypeIdentifiers

/// Settings › Plugins: gallery, toggles, import (link, JSON, file) and own plugins.
struct PluginsView: View {
    @Environment(AppState.self) private var app
    @State private var showImport = false
    @State private var editing: SmartPlugin?

    var body: some View {
        let store = app.plugins
        let groups = Dictionary(grouping: store.installed, by: \.category)
        List {
            ForEach(groups.keys.sorted(), id: \.self) { category in
                SCSection(category) {
                    ForEach(groups[category] ?? []) { p in
                        NavigationLink { PluginDetailView(plugin: p) } label: {
                            HStack(spacing: DS.Spacing.m) {
                                Image(systemName: p.icon)
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 30, height: 30)
                                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(p.name)
                                        if let c = p.command { Text("/\(c)").font(.caption.monospaced()).foregroundStyle(.secondary) }
                                    }
                                    Text(p.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(get: { store.isEnabled(p) }, set: { store.setEnabled(p, $0) }))
                                    .labelsHidden()
                            }
                        }
                    }
                }
            }
        }
        .scScreen()
        .navigationTitle("Plugins")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { editing = SmartPlugin(id: "user.\(UUID().uuidString.prefix(8).lowercased())", name: "", icon: "puzzlepiece.extension",
                                                   summary: "", command: nil, instructions: "", alwaysOn: false,
                                                   category: String(localized: "My plugins"), version: "1.0", author: "") } label: {
                        Label(String(localized: "Create plugin"), systemImage: "plus")
                    }
                    Button { showImport = true } label: { Label(String(localized: "Import plugin"), systemImage: "square.and.arrow.down") }
                } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showImport) { PluginImportView() }
        .sheet(item: $editing) { p in NavigationStack { PluginEditor(plugin: p) } }
    }
}

struct PluginDetailView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let plugin: SmartPlugin
    @State private var editing = false

    var body: some View {
        let store = app.plugins
        Form {
            SCSection {
                HStack(spacing: DS.Spacing.l) {
                    Image(systemName: plugin.icon).font(.title2)
                        .frame(width: 56, height: 56)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading) {
                        Text(plugin.name).font(.title3.bold())
                        Text("\(plugin.author) · v\(plugin.version)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)
            }
            SCSection {
                Toggle(String(localized: "Enabled"), isOn: Binding(get: { store.isEnabled(plugin) }, set: { store.setEnabled(plugin, $0) }))
                if let c = plugin.command { LabeledContent(String(localized: "Command"), value: "/\(c)") }
                LabeledContent(String(localized: "Applies"), value: plugin.alwaysOn ? String(localized: "Every message") : String(localized: "On command"))
            }
            SCSection(String(localized: "What it does")) {
                Text(plugin.summary)
                Text(plugin.instructions).font(.callout).foregroundStyle(.secondary)
            }
            SCSection {
                ShareLink(item: store.exportJSON(plugin)) { Label(String(localized: "Share plugin"), systemImage: "square.and.arrow.up") }
                Button { editing = true } label: { Label(String(localized: "Edit"), systemImage: "pencil") }
                Button(role: .destructive) { store.remove(plugin); dismiss() } label: { Label(String(localized: "Remove"), systemImage: "trash") }
            }
        }
        .scScreen()
        .navigationTitle(plugin.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) { NavigationStack { PluginEditor(plugin: plugin) } }
    }
}

struct PluginEditor: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var plugin: SmartPlugin
    @State private var error: String?

    var body: some View {
        Form {
            SCSection {
                TextField(String(localized: "Name"), text: $plugin.name)
                TextField(String(localized: "Short description"), text: $plugin.summary)
                TextField(String(localized: "Command (optional, e.g. lint)"), text: Binding(get: { plugin.command ?? "" },
                                                                                            set: { plugin.command = $0.isEmpty ? nil : $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField(String(localized: "SF Symbol"), text: $plugin.icon)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle(String(localized: "Apply to every message"), isOn: $plugin.alwaysOn)
            }
            SCSection(String(localized: "Instructions for the AI")) {
                TextEditor(text: $plugin.instructions).frame(minHeight: 180)
            }
            if let error { SCSection { Text(error).foregroundStyle(.red) } }
        }
        .scScreen()
        .navigationTitle(plugin.name.isEmpty ? String(localized: "New plugin") : plugin.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Save")) {
                    do { try app.plugins.upsert(plugin); dismiss() } catch { self.error = error.localizedDescription }
                }
            }
        }
    }
}

struct PluginImportView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var json = ""
    @State private var message: String?
    @State private var showFile = false

    var body: some View {
        NavigationStack {
            Form {
                SCSection(String(localized: "From link")) {
                    TextField("https://…/plugin.json", text: $link)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(String(localized: "Import")) {
                        Task {
                            do {
                                guard let url = URL(string: link) else { return }
                                let n = try await app.plugins.importFromURL(url)
                                message = String(localized: "\(n) plugin(s) installed.")
                            } catch { message = error.localizedDescription }
                        }
                    }
                    .disabled(link.isEmpty)
                }
                SCSection(String(localized: "Paste JSON")) {
                    TextEditor(text: $json).font(.footnote.monospaced()).frame(minHeight: 140)
                    Button(String(localized: "Import")) {
                        do { message = String(localized: "\(try app.plugins.importJSON(Data(json.utf8))) plugin(s) installed.") }
                        catch { message = error.localizedDescription }
                    }
                    .disabled(json.isEmpty)
                }
                SCSection {
                    Button { showFile = true } label: { Label(String(localized: "Choose file"), systemImage: "folder") }
                }
                if let message { SCSection { Text(message) } }
            }
            .scScreen()
            .navigationTitle(String(localized: "Import plugin"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
            .fileImporter(isPresented: $showFile, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do { message = String(localized: "\(try app.plugins.importJSON(Data(contentsOf: url))) plugin(s) installed.") }
                catch { message = error.localizedDescription }
            }
        }
    }
}
