import SwiftUI
import SmartCodeKit

struct ConnectorIcon: View {
    let icon: String
    let colorHex: String
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(Color(hex: colorHex).gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: icon)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

/// Settings › Connectors: connect GitHub, docs and project tools (MCP), like Claude's
/// connectors and ChatGPT's apps.
struct ConnectorsView: View {
    @Environment(AppState.self) private var app
    @State private var selected: UUID?
    @State private var showCustom = false

    var body: some View {
        let store = app.connectors
        List {
            if !store.connectors.isEmpty {
                SCSection(String(localized: "Your connectors")) {
                    ForEach(store.connectors) { c in
                        Button { selected = c.id } label: { ConnectorRow(connector: c, busy: store.busy.contains(c.id)) }
                            .buttonStyle(.plain)
                    }
                }
            }
            ForEach(["Code", "Docs", "Projects", "Data"], id: \.self) { category in
                let templates = ConnectorCatalog.all.filter { $0.category == category && !store.isAdded($0) }
                if !templates.isEmpty {
                    SCSection(Self.title(category)) {
                        ForEach(templates) { t in
                            Button {
                                let c = store.add(t)
                                selected = c.id
                                if t.auth != .token { Task { await store.refresh(c.id) } }
                            } label: {
                                HStack(spacing: DS.Spacing.m) {
                                    ConnectorIcon(icon: t.icon, colorHex: t.colorHex)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(t.name).foregroundStyle(.primary)
                                        Text(t.summary).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(.tint)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("connector.\(t.id)")
                        }
                    }
                }
            }
            SCSection {
                Button { showCustom = true } label: {
                    Label(String(localized: "Add custom MCP server"), systemImage: "link.badge.plus")
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Connectors"))
        .navigationDestination(item: $selected) { id in ConnectorDetailView(id: id) }
        .sheet(isPresented: $showCustom) {
            AddCustomConnectorView { id in selected = id }
        }
    }

    static func title(_ category: String) -> String {
        switch category {
        case "Code": return String(localized: "Code")
        case "Docs": return String(localized: "Documentation")
        case "Projects": return String(localized: "Projects & notes")
        default: return String(localized: "Data & payments")
        }
    }
}

struct ConnectorRow: View {
    let connector: Connector
    var busy = false

    var body: some View {
        HStack(spacing: DS.Spacing.m) {
            ConnectorIcon(icon: connector.icon, colorHex: connector.colorHex)
            VStack(alignment: .leading, spacing: 2) {
                Text(connector.name).foregroundStyle(.primary)
                Text(subtitle).font(.footnote).foregroundStyle(connector.lastError == nil ? Color.secondary : Color.red).lineLimit(1)
            }
            Spacer()
            if busy {
                ProgressView()
            } else {
                ConnectorStatusDot(connector: connector)
            }
        }
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        if let error = connector.lastError { return error }
        if connector.isConnected {
            let n = connector.activeTools.count
            return connector.enabled ? String(localized: "\(n) tools") : String(localized: "Paused")
        }
        return String(localized: "Not connected")
    }
}

struct ConnectorStatusDot: View {
    let connector: Connector
    var body: some View {
        Circle()
            .fill(connector.lastError != nil ? Color.red : connector.isConnected ? (connector.enabled ? Color.green : Color.orange) : Color.secondary.opacity(0.4))
            .frame(width: 8, height: 8)
    }
}

struct ConnectorDetailView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let id: UUID
    @State private var token = ""
    @State private var hasToken = false
    @State private var confirmRemove = false

    var body: some View {
        let store = app.connectors
        if let c = store.connector(id) {
            let template = ConnectorCatalog.all.first { $0.id == c.templateID }
            let busy = store.busy.contains(id)
            List {
                SCSection {
                    HStack(spacing: DS.Spacing.m) {
                        ConnectorIcon(icon: c.icon, colorHex: c.colorHex, size: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(c.name).font(.title3.weight(.semibold))
                            Text(template?.summary ?? c.url).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    if let error = c.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.red)
                    }
                }

                SCSection(String(localized: "Connection")) {
                    switch c.auth {
                    case .token:
                        SecureField(hasToken ? String(localized: "Token saved – enter a new one to replace") : String(localized: "Access token"), text: $token)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .font(.body.monospaced())
                        if let hint = template?.tokenHint {
                            Text(hint).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let help = template?.tokenHelpURL.flatMap(URL.init(string:)) {
                            Button { openURL(help) } label: { Label(String(localized: "Create token"), systemImage: "arrow.up.right.square") }
                        }
                        Button {
                            let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
                            token = ""
                            Task {
                                if t.isEmpty { await store.refresh(id) } else { await store.saveToken(t, for: id) }
                                hasToken = await store.hasToken(id)
                            }
                        } label: { Label(hasToken && token.isEmpty ? String(localized: "Connect") : String(localized: "Save & connect"), systemImage: "bolt.horizontal") }
                        .disabled((token.trimmingCharacters(in: .whitespaces).isEmpty && !hasToken) || busy)
                    case .oauth:
                        if c.isConnected {
                            Button(role: .destructive) { Task { await store.signOut(id) } } label: {
                                Label(String(localized: "Sign out"), systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        } else {
                            Button { Task { await store.startOAuth(id) } } label: {
                                Label(String(localized: "Sign in with \(c.name)"), systemImage: "person.badge.key")
                            }
                            .disabled(busy)
                        }
                    case .none:
                        if !c.isConnected {
                            Button { Task { await store.refresh(id) } } label: { Label(String(localized: "Connect"), systemImage: "bolt.horizontal") }
                                .disabled(busy)
                        }
                    }
                    if c.isConnected {
                        Button { Task { await store.refresh(id) } } label: { Label(String(localized: "Reload tools"), systemImage: "arrow.clockwise") }
                            .disabled(busy)
                    }
                    if busy { HStack { ProgressView(); Text(String(localized: "Connecting…")).foregroundStyle(.secondary) } }
                }

                if c.isConnected {
                    SCSection {
                        Toggle(String(localized: "Use in chats"), isOn: Binding(get: { c.enabled }, set: { v in store.update(id) { $0.enabled = v } }))
                        Picker(String(localized: "Approval"), selection: Binding(get: { c.approval }, set: { v in store.update(id) { $0.approval = v } })) {
                            ForEach(Connector.Approval.allCases) { Text($0.title).tag($0) }
                        }
                        if !c.alwaysAllowed.isEmpty {
                            Button(String(localized: "Reset “always allow” (\(c.alwaysAllowed.count))")) {
                                store.update(id) { $0.alwaysAllowed = [] }
                            }
                        }
                    }

                    SCSection(String(localized: "Tools (\(c.activeTools.count)/\(c.tools.count))")) {
                        ForEach(c.tools) { tool in
                            Toggle(isOn: Binding(get: { !c.disabledTools.contains(tool.name) },
                                                 set: { on in store.update(id) { if on { $0.disabledTools.remove(tool.name) } else { $0.disabledTools.insert(tool.name) } } })) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(tool.displayName).font(.subheadline.weight(.medium))
                                        Text(tool.readOnly ? String(localized: "Read") : String(localized: "Write"))
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background((tool.readOnly ? Color.blue : Color.orange).opacity(0.15), in: Capsule())
                                            .foregroundStyle(tool.readOnly ? Color.blue : Color.orange)
                                    }
                                    if !tool.description.isEmpty {
                                        Text(tool.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                        }
                    }
                }

                if c.auth == .none {
                    SCSection {
                        DisclosureGroup(String(localized: "Add access token (optional)")) {
                            SecureField(String(localized: "Access token"), text: $token)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            Button(String(localized: "Save")) {
                                let t = token
                                token = ""
                                Task { await store.saveToken(t, for: id) }
                            }
                            .disabled(token.isEmpty)
                        }
                    }
                }

                SCSection {
                    LabeledContent("URL") { Text(c.url).font(.caption.monospaced()).textSelection(.enabled) }
                    Button(String(localized: "Remove connector"), role: .destructive) { confirmRemove = true }
                }
            }
            .scScreen()
            .navigationTitle(c.name)
            .navigationBarTitleDisplayMode(.inline)
            .task { hasToken = await store.hasToken(id) }
            .confirmationDialog(String(localized: "Remove \(c.name)?"), isPresented: $confirmRemove, titleVisibility: .visible) {
                Button(String(localized: "Remove"), role: .destructive) {
                    store.remove(id)
                    dismiss()
                }
            }
        } else {
            ContentUnavailableView(String(localized: "Connector removed"), systemImage: "puzzlepiece.extension")
        }
    }
}

struct AddCustomConnectorView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    var onAdded: (UUID) -> Void
    @State private var name = ""
    @State private var url = "https://"
    @State private var auth: Connector.Auth = .oauth
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                SCSection {
                    TextField(String(localized: "Name"), text: $name)
                    TextField("https://example.com/mcp", text: $url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.body.monospaced())
                }
                SCSection {
                    Picker(String(localized: "Sign-in"), selection: $auth) {
                        Text(String(localized: "Automatic (OAuth)")).tag(Connector.Auth.oauth)
                        Text(String(localized: "Access token")).tag(Connector.Auth.token)
                        Text(String(localized: "None")).tag(Connector.Auth.none)
                    }
                } footer: {
                    Text(String(localized: "Only add servers you trust: the AI can read what their tools return."))
                }
                if let error {
                    SCSection { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.footnote) }
                }
            }
            .scScreen()
            .navigationTitle(String(localized: "Custom MCP server"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Add")) {
                        do {
                            let c = try app.connectors.addCustom(name: name, url: url, auth: auth)
                            if auth != .token { Task { await app.connectors.refresh(c.id) } }
                            dismiss()
                            onAdded(c.id)
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
            }
        }
    }
}
