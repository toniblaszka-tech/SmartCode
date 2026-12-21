import SwiftUI
import SmartCodeKit

// MARK: - Connection form (chat card and Settings)

/// Native form for adding a server. Password and private key go straight from here to the SmartCode
/// backend (Secure Vault); they are never part of a chat message and never sent to an AI model.
struct ServerConnectForm: View {
    let onDone: (ConnectedServer?) -> Void
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme

    enum Auth: String, CaseIterable, Identifiable { case generated, password, key; var id: String { rawValue } }

    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = ""
    @State private var auth: Auth = .generated
    @State private var password = ""
    @State private var privateKey = ""
    @State private var draft: ConnectedServer?
    @State private var draftSignature = ""
    @State private var check: ServerCheckResult?
    @State private var busy = false
    @State private var error: String?

    private var signature: String { [name, host, port, username, auth.rawValue, password, privateKey].joined(separator: "\u{1}") }
    private var credentialsSignature: String { [host, port, username, auth.rawValue, password, privateKey].joined(separator: "\u{1}") }
    private var complete: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && Int(port).map { (1...65535).contains($0) } == true
            && (auth == .generated || (auth == .password && !password.isEmpty) || (auth == .key && !privateKey.isEmpty))
    }

    var body: some View {
        Form {
            SCSection {
                field(String(localized: "Server name"), text: $name, prompt: String(localized: "My VPS"))
                field(String(localized: "IP address or domain"), text: $host, prompt: "203.0.113.10", keyboard: .URL)
                HStack {
                    field(String(localized: "SSH port"), text: $port, prompt: "22", keyboard: .numberPad).frame(maxWidth: 110)
                    field(String(localized: "Username"), text: $username, prompt: "smartcode")
                }
            } header: { Text("Server") }

            SCSection {
                Picker(String(localized: "Authentication"), selection: $auth) {
                    Text("SmartCode key (recommended)").tag(Auth.generated)
                    Text("Password").tag(Auth.password)
                    Text("Private SSH key").tag(Auth.key)
                }
                .accessibilityIdentifier("serverAuthPicker")
                switch auth {
                case .password:
                    SecureField(String(localized: "Password"), text: $password).textContentType(.password)
                        .accessibilityIdentifier("serverPassword")
                case .key:
                    SecureField(String(localized: "Paste the private key (OpenSSH format)"), text: $privateKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                case .generated:
                    if let key = draft?.publicKey, draft?.authMethod == "generated" {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Add this public key on the server to ~/.ssh/authorized_keys of the user, then test the connection:")
                                .font(.footnote).foregroundStyle(theme.textSecondary)
                            Text(key).font(.caption2.monospaced()).textSelection(.enabled).lineLimit(4)
                            Button { UIPasteboard.general.string = key; Haptics.success() } label: { Label(String(localized: "Copy public key"), systemImage: "doc.on.doc") }
                            Text(verbatim: "echo '\(key)' >> ~/.ssh/authorized_keys").font(.caption2.monospaced()).foregroundStyle(theme.textSecondary).textSelection(.enabled)
                        }
                    } else {
                        Text("SmartCode creates its own SSH key for this server. You add its public key once on the server – no password is stored.")
                            .font(.footnote).foregroundStyle(theme.textSecondary)
                    }
                }
            } header: { Text("Authentication") } footer: {
                Text("Password and key are encrypted on the SmartCode server (Secure Vault). They are never shown in the chat or sent to an AI model.")
            }

            if let check {
                SCSection {
                    if check.ok {
                        Label(String(localized: "Connection works"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        if let s = check.system { LabeledContent(String(localized: "System"), value: s) }
                        if let u = check.user { LabeledContent(String(localized: "User"), value: u) }
                        if let k = check.hostKey {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Host key").font(.caption).foregroundStyle(theme.textSecondary)
                                Text(k).font(.caption2.monospaced()).textSelection(.enabled)
                                Text("Compare it with the key of your server (e.g. ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub). SmartCode pins it when you save.")
                                    .font(.caption2).foregroundStyle(theme.textTertiary)
                            }
                        }
                    } else {
                        Label(check.error ?? String(localized: "The connection failed."), systemImage: "xmark.octagon.fill").foregroundStyle(.orange)
                    }
                } header: { Text("Connection test") }
                .accessibilityIdentifier("serverCheckResult")
            }
            if let error { SCSection { Text(error).foregroundStyle(.orange) } }

            SCSection {
                Button { test() } label: {
                    HStack { if busy { ProgressView() }; Text("Test connection").frame(maxWidth: .infinity) }
                }
                .disabled(!complete || busy)
                .accessibilityIdentifier("serverTest")
                Button { save() } label: { Text("Save server").fontWeight(.semibold).frame(maxWidth: .infinity) }
                    .disabled(busy || check?.ok != true || draftSignature != credentialsSignature)
                    .accessibilityIdentifier("serverSave")
                Button(String(localized: "Cancel"), role: .cancel) { onDone(nil) }
                    .frame(maxWidth: .infinity)
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Connect server"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: credentialsSignature) { _, new in
            // Changed credentials need a new test (and a new draft) before saving.
            if new != draftSignature { check = nil }
        }
    }

    private func field(_ title: String, text: Binding<String>, prompt: String, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(theme.textSecondary)
            TextField(prompt, text: text).keyboardType(keyboard).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }

    private func test() {
        busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                // Same credentials as the existing draft (e.g. after adding the generated key): test again.
                if draft == nil || draftSignature != credentialsSignature {
                    let secret: String? = auth == .password ? password : auth == .key ? privateKey : nil
                    draft = try await app.sync.createServerDraft(name: name.isEmpty ? host : name, host: host.trimmingCharacters(in: .whitespaces),
                                                                 port: Int(port) ?? 22, username: username.trimmingCharacters(in: .whitespaces),
                                                                 authMethod: auth.rawValue, secret: secret)
                    draftSignature = credentialsSignature
                }
                if let d = draft { check = try await app.sync.checkServer(d.id) }
                if check?.ok == true { Haptics.success() } else { Haptics.warning() }
            } catch {
                self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription
            }
        }
    }

    private func save() {
        guard let d = draft, let key = check?.hostKey else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let saved = try await app.sync.activateServer(d.id, name: name.isEmpty ? host : name, hostKey: key)
                password = ""; privateKey = ""
                app.tools.invalidate()
                Haptics.success()
                onDone(saved)
            } catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
        }
    }
}

// MARK: - Settings › Servers

struct ServersSettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var servers: [ConnectedServer] = []
    @State private var problem: String?
    @State private var adding = false
    @State private var loaded = false

    var body: some View {
        Form {
            if let problem { SCSection { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) } }
            SCSection {
                ForEach(servers) { s in
                    NavigationLink { ServerDetailView(server: s) { Task { await load() } } } label: {
                        HStack(spacing: DS.Spacing.m) {
                            Image(systemName: "server.rack").foregroundStyle(theme.textSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name).font(.body.weight(.medium))
                                Text("\(s.username)@\(s.host):\(s.port)").font(.caption.monospaced()).foregroundStyle(theme.textSecondary)
                            }
                            Spacer()
                            Circle().fill(s.lastCheckOk == true ? Color.green : s.lastCheckOk == false ? Color.orange : theme.textTertiary).frame(width: 8, height: 8)
                        }
                    }
                }
                if loaded && servers.isEmpty && problem == nil {
                    Text("No server connected yet.").foregroundStyle(theme.textSecondary)
                }
                Button { adding = true } label: { Label(String(localized: "Connect server"), systemImage: "plus") }
                    .disabled(problem != nil)
                    .accessibilityIdentifier("addServer")
            } footer: {
                Text("SmartCode reads system information directly. Every change on a server needs your approval in the app and then runs on the SmartCode server, also when the app is closed.")
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Servers"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $adding) {
            NavigationStack { ServerConnectForm { saved in adding = false; if saved != nil { Task { await load() } } } }
        }
    }

    private func load() async {
        app.tools.invalidate()
        let a = await app.tools.availability(app.sync)
        problem = a.serverConnect ? nil : SmartCodeTools.userReason(a.reason)
        servers = a.servers
        loaded = true
    }
}

extension SmartCodeTools {
    /// The model-facing reason in the user's words.
    static func userReason(_ reason: String?) -> String {
        guard let reason else { return String(localized: "Server Connect is not available.") }
        if reason.contains("not signed in") { return String(localized: "Sign in to your SmartCode account to connect servers.") }
        if reason.contains("older version") { return String(localized: "The SmartCode server is an older version without Server Connect. It has to be updated (deploy) first.") }
        if reason.contains("worker service") { return String(localized: "Server Connect is switched off on the SmartCode server (worker service or Secure Vault missing).") }
        return String(localized: "The SmartCode server cannot be reached right now.")
    }
}

struct ServerDetailView: View {
    let server: ConnectedServer
    let onChange: () -> Void
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var resources: JSONValue?
    @State private var containers: [JSONValue] = []
    @State private var actions: [ServerAction] = []
    @State private var status: String?
    @State private var busy = false
    @State private var confirmDelete = false

    var body: some View {
        Form {
            SCSection {
                LabeledContent(String(localized: "Address"), value: "\(server.host):\(server.port)")
                LabeledContent(String(localized: "User"), value: server.username)
                if let k = server.hostKey { LabeledContent(String(localized: "Host key")) { Text(k).font(.caption2.monospaced()).lineLimit(2) } }
                Button { checkNow() } label: { HStack { if busy { ProgressView() }; Text("Test connection") } }.disabled(busy)
                if let status { Text(status).font(.footnote).foregroundStyle(theme.textSecondary) }
            }
            if let r = resources {
                SCSection {
                    if let cpus = r["cpus"]?.number { LabeledContent(String(localized: "CPU cores"), value: "\(Int(cpus))") }
                    if case .array(let load) = r["load"] ?? .null { LabeledContent(String(localized: "Load"), value: load.compactMap(\.number).map { String(format: "%.2f", $0) }.joined(separator: " · ")) }
                    if let total = r["memory"]?["total"]?.number, let used = r["memory"]?["used"]?.number {
                        LabeledContent(String(localized: "Memory"), value: "\(bytes(used)) / \(bytes(total))")
                    }
                    if case .array(let disks) = r["disks"] ?? .null {
                        ForEach(Array(disks.enumerated()), id: \.offset) { _, d in
                            LabeledContent(d["mount"]?.string ?? "–", value: "\(bytes(d["used"]?.number ?? 0)) / \(bytes(d["size"]?.number ?? 0))")
                        }
                    }
                } header: { Text("Resources") }
            }
            if !containers.isEmpty {
                SCSection {
                    ForEach(Array(containers.enumerated()), id: \.offset) { _, c in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c["name"]?.string ?? "–").font(.body.weight(.medium))
                            Text("\(c["image"]?.string ?? "") · \(c["status"]?.string ?? "")").font(.caption).foregroundStyle(theme.textSecondary)
                        }
                    }
                } header: { Text("Docker") }
            }
            if !actions.isEmpty {
                SCSection {
                    ForEach(actions) { a in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.command).font(.caption.monospaced()).lineLimit(3)
                            Text(actionStatus(a)).font(.caption2).foregroundStyle(a.status == "failed" ? Color.orange : theme.textSecondary)
                            if let out = a.result?["stdout"]?.string, !out.isEmpty {
                                Text(String(out.suffix(600))).font(.caption2.monospaced()).foregroundStyle(theme.textSecondary).lineLimit(8)
                            }
                        }
                    }
                } header: { Text("Actions") } footer: { Text("Approved actions keep running on the SmartCode server when the app is closed; their output is kept here.") }
            }
            SCSection { Button(String(localized: "Remove server"), role: .destructive) { confirmDelete = true } }
        }
        .scScreen()
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(String(localized: "Remove \(server.name) from SmartCode?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(String(localized: "Remove"), role: .destructive) {
                Task { try? await app.sync.deleteServer(server.id); app.tools.invalidate(); onChange(); dismiss() }
            }
        } message: { Text("The server itself stays unchanged. SmartCode deletes its stored access.") }
    }

    private func bytes(_ v: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(v), countStyle: .binary) }

    private func actionStatus(_ a: ServerAction) -> String {
        let when = AccountDates.parse(a.createdAt)?.formatted(date: .abbreviated, time: .shortened) ?? ""
        let s = switch a.status {
        case "pending": String(localized: "Waiting for approval")
        case "approved", "running": String(localized: "Running")
        case "done": String(localized: "Done")
        case "failed": String(localized: "Failed")
        case "rejected": String(localized: "Rejected – nothing was changed")
        default: String(localized: "Expired")
        }
        let exit = a.result?["exitCode"]?.number.map { " · exit \(Int($0))" } ?? ""
        return "\(when) · \(s)\(exit)"
    }

    private func load() async {
        if let d = try? await app.sync.inspectServer(server.id, op: "resources"),
           let v = try? JSONDecoder().decode(JSONValue.self, from: d) { resources = v["result"] }
        if let d = try? await app.sync.inspectServer(server.id, op: "docker"),
           let v = try? JSONDecoder().decode(JSONValue.self, from: d), case .array(let list) = v["result"]?["containers"] ?? .null { containers = list }
        actions = (try? await app.sync.serverActions(serverID: server.id)) ?? []
    }

    private func checkNow() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let r = try await app.sync.checkServer(server.id)
                status = r.ok ? String(localized: "Connection works: \(r.system ?? "")") : (r.error ?? String(localized: "The connection failed."))
            } catch { status = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
        }
    }
}
