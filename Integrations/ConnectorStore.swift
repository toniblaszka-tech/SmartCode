import Foundation
import Observation
import CryptoKit
import SmartCodeKit

/// A connected service (remote MCP server) — the equivalent of "Connectors" in Claude
/// and "Apps" in ChatGPT. Secrets (tokens, OAuth client) live only in the Keychain.
struct Connector: Codable, Identifiable, Hashable {
    enum Auth: String, Codable { case none, token, oauth }
    /// When to ask before a tool runs.
    enum Approval: String, Codable, CaseIterable, Identifiable {
        case writes, always, never
        var id: String { rawValue }
        var title: String {
            switch self {
            case .writes: return String(localized: "Ask before changes")
            case .always: return String(localized: "Always ask")
            case .never: return String(localized: "Never ask")
            }
        }
    }

    var id: UUID
    var templateID: String?
    var name: String
    var icon: String
    var colorHex: String
    var url: String
    var auth: Auth
    var enabled: Bool
    var approval: Approval
    var tools: [MCPTool]
    var disabledTools: Set<String>
    var alwaysAllowed: Set<String>
    var lastError: String?
    var lastSync: Date?

    var isConnected: Bool { lastSync != nil && lastError == nil }
    var activeTools: [MCPTool] { tools.filter { !disabledTools.contains($0.name) } }

    /// Prefix for tool names sent to the model, e.g. "github".
    var slug: String {
        let base = (templateID ?? name).lowercased().filter { $0.isLetter || $0.isNumber }
        return String((base.isEmpty ? "mcp" : base).prefix(16))
    }
}

/// A ready-made entry in the connector gallery.
struct ConnectorTemplate: Identifiable, Hashable {
    let id: String
    let name: String
    let summary: String
    let icon: String
    let colorHex: String
    let url: String
    let auth: Connector.Auth
    let category: String
    var tokenHelpURL: String? = nil
    var tokenHint: String? = nil
    var approval: Connector.Approval = .writes
}

enum ConnectorCatalog {
    static var all: [ConnectorTemplate] { [
        ConnectorTemplate(id: "github", name: "GitHub",
                          summary: String(localized: "Repos, code, issues and pull requests"),
                          icon: "chevron.left.forwardslash.chevron.right", colorHex: "24292F",
                          url: "https://api.githubcopilot.com/mcp/", auth: .token, category: "Code",
                          tokenHelpURL: "https://github.com/settings/personal-access-tokens/new",
                          tokenHint: String(localized: "Create a fine-grained personal access token: choose the repositories and grant Contents, Issues and Pull requests (read-only or read & write).")),
        ConnectorTemplate(id: "context7", name: "Context7",
                          summary: String(localized: "Up-to-date docs for thousands of libraries"),
                          icon: "books.vertical", colorHex: "0EA5E9",
                          url: "https://mcp.context7.com/mcp", auth: .none, category: "Docs"),
        ConnectorTemplate(id: "deepwiki", name: "DeepWiki",
                          summary: String(localized: "Ask questions about any public GitHub repo"),
                          icon: "text.book.closed", colorHex: "16A34A",
                          url: "https://mcp.deepwiki.com/mcp", auth: .none, category: "Docs"),
        ConnectorTemplate(id: "mslearn", name: "Microsoft Learn",
                          summary: String(localized: "Official docs for .NET, Azure, C# and more"),
                          icon: "graduationcap", colorHex: "0078D4",
                          url: "https://learn.microsoft.com/api/mcp", auth: .none, category: "Docs"),
        ConnectorTemplate(id: "cloudflaredocs", name: "Cloudflare Docs",
                          summary: String(localized: "Workers, Pages, R2 and more"),
                          icon: "cloud", colorHex: "F38020",
                          url: "https://docs.mcp.cloudflare.com/mcp", auth: .none, category: "Docs"),
        ConnectorTemplate(id: "huggingface", name: "Hugging Face",
                          summary: String(localized: "Search models, datasets, Spaces and papers"),
                          icon: "face.smiling", colorHex: "FF9D00",
                          url: "https://huggingface.co/mcp", auth: .none, category: "Docs"),
        ConnectorTemplate(id: "notion", name: "Notion",
                          summary: String(localized: "Read and write pages and databases"),
                          icon: "doc.text", colorHex: "111111",
                          url: "https://mcp.notion.com/mcp", auth: .oauth, category: "Projects"),
        ConnectorTemplate(id: "linear", name: "Linear",
                          summary: String(localized: "Issues, projects and cycles"),
                          icon: "checklist", colorHex: "5E6AD2",
                          url: "https://mcp.linear.app/mcp", auth: .oauth, category: "Projects"),
        ConnectorTemplate(id: "sentry", name: "Sentry",
                          summary: String(localized: "Errors, stack traces and releases"),
                          icon: "ant", colorHex: "362D59",
                          url: "https://mcp.sentry.dev/mcp", auth: .oauth, category: "Code"),
        ConnectorTemplate(id: "vercel", name: "Vercel",
                          summary: String(localized: "Projects, deployments and logs"),
                          icon: "triangle", colorHex: "000000",
                          url: "https://mcp.vercel.com", auth: .oauth, category: "Code"),
        ConnectorTemplate(id: "supabase", name: "Supabase",
                          summary: String(localized: "Database, tables, SQL and edge functions"),
                          icon: "cylinder.split.1x2", colorHex: "3ECF8E",
                          url: "https://mcp.supabase.com/mcp", auth: .oauth, category: "Data", approval: .always),
        ConnectorTemplate(id: "stripe", name: "Stripe",
                          summary: String(localized: "Customers, payments and docs"),
                          icon: "creditcard", colorHex: "635BFF",
                          url: "https://mcp.stripe.com", auth: .oauth, category: "Data", approval: .always),
    ] }
}

/// One resolved tool for a model call.
struct ResolvedTool {
    let connectorID: UUID
    let connectorName: String
    let connectorIcon: String
    let tool: MCPTool
    let approval: Connector.Approval
    let alwaysAllowed: Bool
}

@Observable
@MainActor
final class ConnectorStore {
    private(set) var connectors: [Connector] = []
    var busy: Set<UUID> = []

    private let keychain: KeychainStore
    private let fileURL: URL
    @ObservationIgnored private var clients: [UUID: MCPClient] = [:]
    /// Exposed tool name → (connector, tool); rebuilt for every request.
    @ObservationIgnored private var exposed: [String: (UUID, String)] = [:]
    private let signIn = ConnectorSignInCoordinator()

    init(directory dir: URL, keychainService: String) {
        keychain = KeychainStore(service: keychainService)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("connectors.json")
        if let data = try? Data(contentsOf: fileURL), let list = try? JSONDecoder().decode([Connector].self, from: data) {
            connectors = list
        }
    }

    var connected: [Connector] { connectors.filter(\.isConnected) }
    var hasActiveTools: Bool { connectors.contains { $0.enabled && $0.isConnected && !$0.activeTools.isEmpty } }

    func connector(_ id: UUID) -> Connector? { connectors.first { $0.id == id } }
    func isAdded(_ template: ConnectorTemplate) -> Bool { connectors.contains { $0.templateID == template.id } }

    // MARK: Adding and removing

    @discardableResult
    func add(_ template: ConnectorTemplate) -> Connector {
        if let existing = connectors.first(where: { $0.templateID == template.id }) { return existing }
        let c = Connector(id: UUID(), templateID: template.id, name: template.name, icon: template.icon,
                          colorHex: template.colorHex, url: template.url, auth: template.auth, enabled: true,
                          approval: template.approval, tools: [], disabledTools: [], alwaysAllowed: [])
        connectors.append(c)
        save()
        return c
    }

    func addCustom(name: String, url: String, auth: Connector.Auth) throws -> Connector {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: trimmed), u.scheme == "https", u.host != nil else {
            throw MCPError.unsupported(String(localized: "Please enter an https:// address of an MCP server."))
        }
        let c = Connector(id: UUID(), templateID: nil,
                          name: name.trimmingCharacters(in: .whitespaces).isEmpty ? (u.host ?? "MCP") : name,
                          icon: "puzzlepiece.extension", colorHex: "6B7280", url: trimmed, auth: auth, enabled: true,
                          approval: .writes, tools: [], disabledTools: [], alwaysAllowed: [])
        connectors.append(c)
        save()
        return c
    }

    /// Static connector tokens changed (→ Secure Vault). OAuth sessions are never reported.
    @ObservationIgnored var onTokenChange: ((String, Data?) -> Void)?

    func remove(_ id: UUID) {
        onTokenChange?(Self.tokenKey(id), nil)
        connectors.removeAll { $0.id == id }
        clients[id] = nil
        save()
        Task {
            try? await keychain.delete(Self.tokenKey(id))
            try? await keychain.delete(Self.oauthKey(id))
            await AuditLog.shared.record("connector.removed", id.uuidString)
        }
    }

    func update(_ id: UUID, _ change: (inout Connector) -> Void) {
        guard let i = connectors.firstIndex(where: { $0.id == id }) else { return }
        change(&connectors[i])
        save()
    }

    // MARK: Credentials

    func saveToken(_ token: String, for id: UUID) async {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { try? await keychain.delete(Self.tokenKey(id)) } else { try? await keychain.writeString(t, for: Self.tokenKey(id)) }
        onTokenChange?(Self.tokenKey(id), t.isEmpty ? nil : Data(t.utf8))
        update(id) { c in if c.auth == .none, !t.isEmpty { c.auth = .token } }
        clients[id] = nil
        await refresh(id)
    }

    func hasToken(_ id: UUID) async -> Bool {
        ((try? await keychain.readString(Self.tokenKey(id))) ?? nil)?.isEmpty == false
    }

    // MARK: Connecting

    /// Loads the tool list. For OAuth connectors that aren't signed in yet, starts sign-in.
    func refresh(_ id: UUID) async {
        guard let c = connector(id) else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        do {
            let tools = try await client(for: c).listTools()
            update(id) { $0.tools = tools; $0.lastSync = Date(); $0.lastError = nil }
            await AuditLog.shared.record("connector.connected", c.name)
        } catch MCPError.authorizationRequired(let challenge) {
            if c.auth == .oauth || c.auth == .none {
                await startOAuth(id, challenge: challenge)
            } else {
                update(id) { $0.lastError = String(localized: "The token was rejected. Check it and its permissions.") }
            }
        } catch {
            update(id) { $0.lastError = error.localizedDescription; $0.lastSync = nil }
        }
    }

    func startOAuth(_ id: UUID, challenge: MCPAuthChallenge? = nil) async {
        guard let c = connector(id), let endpoint = URL(string: c.url) else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        do {
            let client = try await MCPOAuth.prepare(endpoint: endpoint, challenge: challenge)
            let pending = try MCPOAuth.begin(client)
            let callback = try await signIn.run(url: pending.url)
            let tokens = try await MCPOAuth.complete(callback: callback, pending: pending)
            let stored = StoredOAuth(client: client, tokens: tokens)
            try await keychain.write(try JSONEncoder().encode(stored), for: Self.oauthKey(id))
            update(id) { $0.auth = .oauth; $0.lastError = nil }
            clients[id] = nil
            let tools = try await self.client(for: connector(id) ?? c).listTools()
            update(id) { $0.tools = tools; $0.lastSync = Date() }
            await AuditLog.shared.record("connector.signedIn", c.name)
        } catch AIProviderError.cancelled {
            // user closed the sheet
        } catch {
            update(id) { $0.lastError = error.localizedDescription; $0.lastSync = nil }
        }
    }

    func signOut(_ id: UUID) async {
        try? await keychain.delete(Self.oauthKey(id))
        try? await keychain.delete(Self.tokenKey(id))
        onTokenChange?(Self.tokenKey(id), nil)
        clients[id] = nil
        update(id) { $0.lastSync = nil; $0.tools = []; $0.lastError = nil }
    }

    private func client(for c: Connector) throws -> MCPClient {
        if let existing = clients[c.id] { return existing }
        guard let url = URL(string: c.url) else { throw MCPError.unsupported("URL") }
        let id = c.id
        let keychain = self.keychain
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let client = MCPClient(endpoint: url, clientVersion: version) {
            try await Self.accessToken(for: id, keychain: keychain)
        }
        clients[c.id] = client
        return client
    }

    /// Bearer token for a request: personal token, or OAuth access token (refreshed when expiring).
    nonisolated static func accessToken(for id: UUID, keychain: KeychainStore) async throws -> String? {
        if let data = try await keychain.read(oauthKey(id)), var stored = try? JSONDecoder().decode(StoredOAuth.self, from: data) {
            if stored.tokens.needsRefresh, stored.tokens.refreshToken != nil {
                stored.tokens = try await MCPOAuth.refresh(stored.tokens, client: stored.client)
                try await keychain.write(try JSONEncoder().encode(stored), for: oauthKey(id))
            }
            return stored.tokens.accessToken
        }
        return try await keychain.readString(tokenKey(id))
    }

    struct StoredOAuth: Codable {
        var client: MCPOAuthClient
        var tokens: MCPTokens
    }

    nonisolated static func tokenKey(_ id: UUID) -> String { "connector.\(id.uuidString).token" }
    nonisolated static func oauthKey(_ id: UUID) -> String { "connector.\(id.uuidString).oauth" }

    // MARK: Tools for the model

    /// Tool definitions of all enabled, connected connectors (max. 128, the OpenAI limit).
    func toolDefinitions() -> [ToolDefinition] {
        exposed = [:]
        var defs: [ToolDefinition] = []
        for c in connectors where c.enabled && c.isConnected {
            for tool in c.activeTools {
                guard defs.count < 128 else { break }
                let name = Self.exposedName(slug: c.slug, tool: tool.name)
                exposed[name] = (c.id, tool.name)
                let access = tool.readOnly ? "read-only" : "can change data"
                defs.append(ToolDefinition(name: name,
                                           description: "[\(c.name), \(access)] \(tool.description)",
                                           inputSchemaJSON: tool.inputSchemaJSON))
            }
        }
        return defs
    }

    /// `slug__tool`, limited to the characters and length all providers accept.
    static func exposedName(slug: String, tool: String) -> String {
        let cleaned = tool.map { ($0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-")) ? $0 : "_" }
        var name = "\(slug)__\(String(cleaned))"
        if name.count > 64 {
            let hash = SHA256.hash(data: Data(name.utf8)).prefix(3).map { String(format: "%02x", $0) }.joined()
            name = String(name.prefix(57)) + "_" + hash
        }
        return name
    }

    /// Name of the connector behind an exposed tool name (for the "sent data" view).
    func connectorName(forTool exposedName: String) -> String? {
        exposed[exposedName].flatMap { connector($0.0)?.name }
    }

    func resolve(_ exposedName: String) -> ResolvedTool? {
        guard let (cid, toolName) = exposed[exposedName], let c = connector(cid),
              let tool = c.tools.first(where: { $0.name == toolName }) else { return nil }
        return ResolvedTool(connectorID: cid, connectorName: c.name, connectorIcon: c.icon, tool: tool,
                            approval: c.approval, alwaysAllowed: c.alwaysAllowed.contains(toolName))
    }

    func needsApproval(_ t: ResolvedTool) -> Bool {
        if t.alwaysAllowed { return false }
        switch t.approval {
        case .always: return true
        case .never: return false
        case .writes: return !t.tool.readOnly
        }
    }

    func allowAlways(_ t: ResolvedTool) {
        update(t.connectorID) { $0.alwaysAllowed.insert(t.tool.name) }
    }

    func call(_ t: ResolvedTool, argumentsJSON: String) async -> MCPToolResult {
        guard let c = connector(t.connectorID) else { return MCPToolResult(text: "Connector removed.", isError: true) }
        do {
            let client = try client(for: c)
            return try await client.callTool(name: t.tool.name, argumentsJSON: argumentsJSON)
        } catch MCPError.authorizationRequired {
            update(c.id) { $0.lastError = String(localized: "Sign in again to use this connector.") }
            return MCPToolResult(text: "Authorization expired. Ask the user to reconnect \(c.name) in Settings › Connectors.", isError: true)
        } catch {
            return MCPToolResult(text: "Tool failed: \(error.localizedDescription)", isError: true)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(connectors) {
            try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        }
    }
}
