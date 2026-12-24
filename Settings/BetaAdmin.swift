import SwiftUI
import Charts
import LocalAuthentication
import SmartCodeKit

// MARK: - Models (server: /v1/admin/beta/*)

struct BetaRedeemer: Codable, Equatable, Identifiable {
    var userId: String; var email: String; var username: String; var redeemedAt: String
    var accessStatus: String?; var accessExpiresAt: String?; var label: String?
    var id: String { userId + redeemedAt }
}

struct BetaCode: Codable, Equatable, Identifiable {
    var id: String; var name: String; var description: String; var masked: String
    var maxUses: Int?; var uses: Int; var remaining: Int?
    var codeExpiresAt: String?; var accessDays: Int?; var group: String?
    var status: String; var createdAt: String; var lastUsedAt: String?
    var redeemers: [BetaRedeemer]?
    /// Only in the answer right after creating (shown once).
    var code: String?
    var expires: Date? { codeExpiresAt.flatMap(AccountDates.parse) }
}

struct BetaTesterAccess: Codable, Equatable {
    var status: String; var grantedAt: String; var expiresAt: String?; var label: String?; var group: String?
    var features: [String: Bool]?; var limits: [String: Int]?; var codeId: String?; var codeName: String?
    var expires: Date? { expiresAt.flatMap(AccountDates.parse) }
    var isExpired: Bool { status == "active" && (expires.map { $0 < Date() } ?? false) }
}

struct BetaTester: Codable, Equatable, Identifiable {
    var userId: String; var email: String; var username: String; var createdAt: String; var role: String?
    var lastSeenAt: String?; var appVersion: String?; var os: String?
    var beta: BetaTesterAccess?
    var jobs: Int; var storageBytes: Int; var feedback: Int; var signIn: [String]
    /// Missing on servers older than December 23, 2026.
    var emailVerified: Bool?; var twoFactor: Bool?; var lockedUntil: String?
    var id: String { userId }
    var displayName: String { beta?.label?.ifEmpty(username) ?? username }
}

struct BetaFeedbackItem: Codable, Equatable, Identifiable {
    var id: String; var kind: String; var category: String; var text: String; var appVersion: String?; var os: String?
    var occurredAt: String?; var diagnostics: String?; var status: String; var createdAt: String; var hasScreenshot: Bool
    var email: String; var username: String
}

struct BetaSettingsModel: Codable, Equatable {
    var phase: String; var registrations: Bool; var maxTesters: Int?; var betaEndsAt: String?; var defaultAccessDays: Int?
    var maintenance: BetaMaintenance; var versions: BetaVersions; var features: [String: Bool]; var limits: BetaLimits; var termsVersion: Int

    private enum CodingKeys: String, CodingKey { case phase, registrations, maxTesters, betaEndsAt, defaultAccessDays, maintenance, versions, features, limits, termsVersion }
    /// Empty values are sent as null ("no limit"), not left out ("unchanged").
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(phase, forKey: .phase); try c.encode(registrations, forKey: .registrations)
        try c.encode(maxTesters, forKey: .maxTesters); try c.encode(betaEndsAt, forKey: .betaEndsAt)
        try c.encode(defaultAccessDays, forKey: .defaultAccessDays); try c.encode(maintenance, forKey: .maintenance)
        try c.encode(versions, forKey: .versions); try c.encode(features, forKey: .features)
        try c.encode(limits, forKey: .limits); try c.encode(termsVersion, forKey: .termsVersion)
    }
}

struct BetaDashboard: Codable, Equatable {
    struct Codes: Codable, Equatable { var total: Int; var available: Int; var used: Int; var expired: Int; var revoked: Int; var disabled: Int }
    struct Disk: Codable, Equatable { var total: Double; var free: Double }
    struct Server: Codable, Equatable { var load: [Double]; var cpus: Int; var memTotal: Double; var memFree: Double; var disk: Disk? }
    var release: String?; var counts: [String: Double]; var codes: Codes; var server: Server; var errorRate: Double
    var warnings: [String]
}

// MARK: - Server calls

@MainActor
struct BetaAdminAPI {
    let sync: SyncService

    /// UI tests only (`-beta-admin`): fixed answers per path prefix, no server.
    static var demo: [String: String]?

    private func call<T: Decodable>(_ path: String, method: String = "GET", json: [String: Any?]? = nil) async throws -> T {
        if let demo = Self.demo {
            let key = demo.keys.filter { path.hasPrefix($0) }.max { $0.count < $1.count } ?? ""
            return try JSONDecoder().decode(T.self, from: Data((demo[key] ?? "{\"ok\":true}").utf8))
        }
        let data = try json.map { try JSONSerialization.data(withJSONObject: $0.mapValues { $0 ?? NSNull() }) }
        return try await AdminConfirmation.watch { try JSONDecoder().decode(T.self, from: try await sync.authedData(path, method: method, data: data)) }
    }

    func security() async throws -> SecurityStatus { try await call("/v1/admin/security") }
    func runSecurityCheck() async throws -> SecurityStatus.SelfCheck { try await call("/v1/admin/security/check", method: "POST", json: [:]) }

    private struct OK: Decodable { var ok: Bool? }

    func dashboard() async throws -> BetaDashboard { try await call("/v1/admin/beta/dashboard") }

    func codes(query: String = "") async throws -> [BetaCode] {
        struct R: Decodable { var codes: [BetaCode] }
        let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let r: R = try await call("/v1/admin/beta/codes" + (q.isEmpty ? "" : "?q=\(q)"))
        return r.codes
    }

    func create(_ body: [String: Any?]) async throws -> [BetaCode] {
        struct R: Decodable { var codes: [BetaCode] }
        let r: R = try await call("/v1/admin/beta/codes", method: "POST", json: body)
        return r.codes
    }

    func update(_ id: String, _ body: [String: Any?]) async throws -> BetaCode {
        struct R: Decodable { var code: BetaCode }
        let r: R = try await call("/v1/admin/beta/codes/\(id)", method: "PATCH", json: body)
        return r.code
    }

    func revoke(_ id: String, access: Bool) async throws { let _: OK = try await call("/v1/admin/beta/codes/\(id)/revoke", method: "POST", json: ["revokeAccess": access]) }
    func delete(_ id: String) async throws { let _: OK = try await call("/v1/admin/beta/codes/\(id)", method: "DELETE") }
    func replace(_ id: String) async throws -> BetaCode {
        struct R: Decodable { var code: BetaCode }
        let r: R = try await call("/v1/admin/beta/codes/\(id)/replace", method: "POST", json: [:])
        return r.code
    }

    func testers(query: String = "") async throws -> [BetaTester] {
        struct R: Decodable { var testers: [BetaTester] }
        let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let r: R = try await call("/v1/admin/beta/testers" + (q.isEmpty ? "" : "?q=\(q)"))
        return r.testers
    }

    func updateTester(_ id: String, _ body: [String: Any?]) async throws { let _: [String: JSONValue] = try await call("/v1/admin/beta/testers/\(id)", method: "PATCH", json: body) }
    func endSessions(_ id: String) async throws { let _: [String: JSONValue] = try await call("/v1/admin/beta/testers/\(id)/sessions/end", method: "POST", json: [:]) }
    func setRole(_ id: String, admin: Bool) async throws { let _: OK = try await call("/v1/admin/beta/testers/\(id)/role", method: "PUT", json: ["role": admin ? "admin" : nil]) }

    // Access help (owner only)
    func liftSignInLock(_ id: String) async throws { let _: OK = try await call("/v1/admin/accounts/\(id)/unlock", method: "POST", json: [:]) }
    func revokeLinks(_ id: String) async throws { let _: OK = try await call("/v1/admin/accounts/\(id)/links/revoke", method: "POST", json: [:]) }
    func helpByMail(_ id: String, _ action: AccessHelpAction) async throws {
        let _: OK = try await call("/v1/admin/accounts/\(id)/help", method: "POST", json: ["action": action.rawValue, "deliver": "mail"])
    }
    func helpLink(_ id: String, _ action: AccessHelpAction) async throws -> AccessHelpLink {
        try await call("/v1/admin/accounts/\(id)/help", method: "POST", json: ["action": action.rawValue, "deliver": "link"])
    }

    func settings() async throws -> BetaSettingsModel {
        struct R: Decodable { var settings: BetaSettingsModel }
        let r: R = try await call("/v1/admin/beta/settings")
        return r.settings
    }

    func save(_ s: BetaSettingsModel) async throws -> BetaSettingsModel {
        struct R: Decodable { var settings: BetaSettingsModel }
        let data = try JSONEncoder().encode(s)
        let r = try JSONDecoder().decode(R.self, from: try await sync.authedData("/v1/admin/beta/settings", method: "PUT", data: data))
        return r.settings
    }

    func feedback() async throws -> [BetaFeedbackItem] {
        struct R: Decodable { var feedback: [BetaFeedbackItem] }
        let r: R = try await call("/v1/admin/feedback")
        return r.feedback
    }
    func screenshot(_ id: String) async throws -> Data { try await sync.authedData("/v1/admin/feedback/\(id)/screenshot") }
    func setFeedbackStatus(_ id: String, _ status: String) async throws { let _: OK = try await call("/v1/admin/feedback/\(id)", method: "PATCH", json: ["status": status]) }
}

enum BetaText {
    static func codeStatus(_ s: String) -> String {
        switch s {
        case "unused": String(localized: "Unused")
        case "partial": String(localized: "Partly used")
        case "used_up": String(localized: "Used up")
        case "expired": String(localized: "Expired")
        case "disabled": String(localized: "Disabled")
        case "revoked": String(localized: "Revoked")
        default: s
        }
    }
    static func codeColor(_ s: String) -> Color {
        switch s { case "unused", "partial": .green; case "used_up": .blue; case "expired": .orange; default: .red }
    }
    static func accessStatus(_ a: BetaTesterAccess?) -> String {
        guard let a else { return String(localized: "No access") }
        if a.isExpired { return String(localized: "Expired") }
        switch a.status { case "active": return String(localized: "Active"); case "suspended": return String(localized: "Suspended"); default: return String(localized: "Revoked") }
    }
    static func accessColor(_ a: BetaTesterAccess?) -> Color {
        guard let a else { return .gray }
        if a.isExpired { return .orange }
        return a.status == "active" ? .green : .red
    }
    static func feedbackStatus(_ s: String) -> String {
        switch s {
        case "new": String(localized: "New")
        case "review": String(localized: "In review")
        case "progress": String(localized: "In progress")
        case "fixed": String(localized: "Fixed")
        case "closed": String(localized: "Closed")
        default: s
        }
    }
    static func date(_ s: String?) -> String {
        guard let d = s.flatMap(AccountDates.parse) else { return "—" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct BetaBadge: View {
    var text: String; var color: Color
    var body: some View {
        Text(text).font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule()).foregroundStyle(color)
    }
}

// MARK: - Beta-Verwaltung (owner and admins)

struct BetaAdminView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        AdminLock(title: String(localized: "Beta administration")) {
            Form {
                SCSection {
                    NavigationLink { BetaDashboardView() } label: { Label(String(localized: "Overview"), systemImage: "chart.bar.xaxis") }
                    NavigationLink { BetaCodesView() } label: { Label(String(localized: "Invitation codes"), systemImage: "ticket") }
                        .accessibilityIdentifier("betaCodesLink")
                    NavigationLink { BetaTestersView() } label: { Label(String(localized: "Testers"), systemImage: "person.3") }
                    NavigationLink { BetaFeedbackAdminView() } label: { Label(String(localized: "Feedback"), systemImage: "ladybug") }
                }
                SCSection {
                    NavigationLink { SecurityCenterView() } label: { Label(String(localized: "Security Center"), systemImage: "lock.shield") }
                        .accessibilityIdentifier("securityCenterLink")
                }
                if app.beta.isOwner {
                    SCSection {
                        NavigationLink { BetaSettingsView() } label: { Label(String(localized: "Beta settings & features"), systemImage: "slider.horizontal.3") }
                    } footer: { Text("Global settings can only be changed by the owner.") }
                }
                SCSection {
                    Text("Every change is recorded in the server's audit log. Private chats, files and API keys of testers are never shown here.")
                        .font(.footnote)
                }
            }
        }
    }
}

/// Face ID in front of the pages for owner and admins.
struct AdminLock<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    @Environment(AppState.self) private var app
    @State private var unlocked = false
    @State private var failed = false

    var body: some View {
        Group {
            if unlocked {
                content()
            } else {
                VStack(spacing: DS.Spacing.l) {
                    Image(systemName: "lock.shield").font(.system(size: 44))
                    Text(String(localized: "\(title) is protected")).font(.headline)
                    if failed { Text(String(localized: "Authentication failed.")).foregroundStyle(.red).font(.footnote) }
                    Button(String(localized: "Unlock with \(BiometricLock.biometryName)")) { Task { await unlock() } }.buttonStyle(BetaPrimaryButtonStyle())
                }
                .padding()
            }
        }
        .scScreen()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .adminConfirmation {}
        .task {
            await unlock()
            // Asks the server right away, so the second factor is requested here and not in the middle of the work.
            if unlocked { _ = try? await BetaAdminAPI(sync: app.sync).security() }
        }
    }

    private func unlock() async {
        if SmartCodeApp.isUITestingShared { unlocked = true; return }
        // Local protection on top of the server-side role check (the server decides what is allowed).
        let ctx = LAContextAvailability.canAuthenticate
        if !ctx { unlocked = true; return }
        unlocked = await BiometricLock.authenticate(reason: String(localized: "Open \(title)"))
        failed = !unlocked
    }
}

enum LAContextAvailability {
    static var canAuthenticate: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
}

// MARK: Dashboard

struct ChartBar: Identifiable { let id: String; let value: Double; let color: Color }

struct BetaDashboardView: View {
    @Environment(AppState.self) private var app
    @State private var data: BetaDashboard?
    @State private var error: String?

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        Form {
            if let error { SCSection { ErrorBanner(message: error) } }
            if let d = data {
                if !d.warnings.isEmpty {
                    SCSection { ForEach(d.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) } }
                }
                SCSection {
                    let c = d.counts
                    let rows = [
                        ChartBar(id: String(localized: "Active"), value: c["active"] ?? 0, color: .green),
                        ChartBar(id: String(localized: "Expired"), value: c["expired_access"] ?? 0, color: .orange),
                        ChartBar(id: String(localized: "Suspended"), value: c["suspended"] ?? 0, color: .yellow),
                        ChartBar(id: String(localized: "Revoked"), value: c["revoked_access"] ?? 0, color: .red),
                    ]
                    Chart(rows) { r in
                        BarMark(x: .value("Status", r.id), y: .value("Testers", r.value)).foregroundStyle(r.color)
                    }
                    .frame(height: 160)
                    LabeledContent(String(localized: "Accounts"), value: "\(Int(c["accounts"] ?? 0))")
                    LabeledContent(String(localized: "Testers with access"), value: "\(Int(c["active"] ?? 0))")
                } header: { Text("Testers") }
                SCSection {
                    let k = d.codes
                    Chart([ChartBar(id: String(localized: "Available"), value: Double(k.available), color: .green),
                           ChartBar(id: String(localized: "Used"), value: Double(k.used), color: .blue),
                           ChartBar(id: String(localized: "Expired"), value: Double(k.expired), color: .orange),
                           ChartBar(id: String(localized: "Revoked"), value: Double(k.revoked + k.disabled), color: .red)]) { r in
                        BarMark(x: .value("Status", r.id), y: .value("Codes", r.value)).foregroundStyle(r.color)
                    }
                    .frame(height: 140)
                    LabeledContent(String(localized: "Codes in total"), value: "\(k.total)")
                } header: { Text("Invitation codes") }
                SCSection {
                    LabeledContent(String(localized: "Running tasks"), value: "\(Int(d.counts["running_jobs"] ?? 0))")
                    LabeledContent(String(localized: "Tasks (24 h)"), value: "\(Int(d.counts["jobs_day"] ?? 0))")
                    LabeledContent(String(localized: "Error rate (24 h)"), value: d.errorRate.formatted(.percent.precision(.fractionLength(0))))
                    LabeledContent(String(localized: "Open feedback"), value: "\(Int(d.counts["open_feedback"] ?? 0))")
                    LabeledContent(String(localized: "Cloud storage used"), value: ByteCountFormatter.string(fromByteCount: Int64(d.counts["storage"] ?? 0), countStyle: .file))
                } header: { Text("Usage") }
                SCSection {
                    let s = d.server
                    Gauge(value: min(1, (s.load.first ?? 0) / Double(max(1, s.cpus)))) { Text("CPU") } currentValueLabel: {
                        Text((s.load.first ?? 0).formatted(.number.precision(.fractionLength(2))))
                    }
                    Gauge(value: s.memTotal > 0 ? 1 - s.memFree / s.memTotal : 0) { Text(String(localized: "Memory")) } currentValueLabel: {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(s.memTotal - s.memFree), countStyle: .memory))
                    }
                    if let disk = s.disk {
                        Gauge(value: disk.total > 0 ? 1 - disk.free / disk.total : 0) { Text(String(localized: "Disk")) } currentValueLabel: {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(disk.free), countStyle: .file) + " " + String(localized: "free"))
                        }
                    }
                    LabeledContent(String(localized: "Release"), value: d.release ?? "—")
                } header: { Text("Server") }
            } else if error == nil { ProgressView() }
        }
        .scScreen()
        .navigationTitle(String(localized: "Overview"))
        .refreshable { await load(api) }
        .task {
            await load(api)
            // Live: refreshes while the overview is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                await load(api)
            }
        }
    }

    private func load(_ api: BetaAdminAPI) async {
        do { data = try await api.dashboard(); error = nil } catch { self.error = error.localizedDescription }
    }
}

// MARK: Codes

struct BetaCodesView: View {
    @Environment(AppState.self) private var app
    @State private var codes: [BetaCode] = []
    @State private var query = ""
    @State private var filter = "all"
    @State private var error: String?
    @State private var createShown = false
    @State private var created: [BetaCode] = []
    @State private var renaming: BetaCode?
    @State private var newName = ""
    @State private var deleting: BetaCode?

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        List {
            if let error { ErrorBanner(message: error) }
            Picker(String(localized: "Filter"), selection: $filter) {
                Text(String(localized: "All")).tag("all")
                Text(String(localized: "Available")).tag("available")
                Text(String(localized: "Used up")).tag("used_up")
                Text(String(localized: "Expired")).tag("expired")
                Text(String(localized: "Revoked")).tag("revoked")
            }
            .pickerStyle(.segmented)
            ForEach(visible) { c in
                NavigationLink { BetaCodeDetailView(code: c) { await load(api) } } label: { BetaCodeRow(code: c) }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { deleting = c } label: { Label(String(localized: "Delete"), systemImage: "trash") }.tint(.red)
                        Button { newName = c.name; renaming = c } label: { Label(String(localized: "Rename"), systemImage: "pencil") }.tint(.blue)
                    }
                    .contextMenu {
                        Button { newName = c.name; renaming = c } label: { Label(String(localized: "Rename"), systemImage: "pencil") }
                        Button(role: .destructive) { deleting = c } label: { Label(String(localized: "Delete"), systemImage: "trash") }
                    }
            }
            if visible.isEmpty && error == nil { Text(String(localized: "No codes yet. Tap + to create an invitation.")).foregroundStyle(.secondary) }
        }
        .scScreen()
        .searchable(text: $query, prompt: String(localized: "Name, e-mail or last 4 characters"))
        .navigationTitle(String(localized: "Invitation codes"))
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { createShown = true } label: { Image(systemName: "plus") }.accessibilityIdentifier("betaCreateCode") } }
        .refreshable { await load(api) }
        .task { await load(api) }
        .onChange(of: query) { _, _ in Task { await load(api) } }
        .sheet(isPresented: $createShown) {
            NavigationStack { BetaCreateCodeView { codes in created = codes; createShown = false; Task { await load(api) } } }
        }
        .sheet(isPresented: Binding(get: { !created.isEmpty }, set: { if !$0 { created = [] } })) {
            NavigationStack { BetaCreatedCodesView(codes: created) }
        }
        .alert(String(localized: "Rename code"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(String(localized: "Name"), text: $newName)
            Button(String(localized: "Save")) {
                guard let c = renaming else { return }
                let name = newName.trimmingCharacters(in: .whitespaces)
                Task { do { _ = try await api.update(c.id, ["name": name]); await load(api) } catch { self.error = error.localizedDescription } }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(String(localized: "Delete this code?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button(String(localized: "Delete code"), role: .destructive) {
                guard let c = deleting else { return }
                Task { do { try await api.delete(c.id); await load(api) } catch { self.error = error.localizedDescription } }
            }
        } message: {
            Text("The code can no longer be used and disappears from the list. Testers who already used it keep their access – revoke it in the code's details to remove that as well.")
        }
    }

    private var visible: [BetaCode] {
        codes.filter { c in
            switch filter {
            case "available": c.status == "unused" || c.status == "partial"
            case "used_up": c.status == "used_up"
            case "expired": c.status == "expired"
            case "revoked": c.status == "revoked" || c.status == "disabled"
            default: true
            }
        }
    }

    private func load(_ api: BetaAdminAPI) async {
        do { codes = try await api.codes(query: query); error = nil } catch { self.error = error.localizedDescription }
    }
}

private struct BetaCodeRow: View {
    let code: BetaCode
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(code.name).font(.body.weight(.semibold))
                Spacer()
                BetaBadge(text: BetaText.codeStatus(code.status), color: BetaText.codeColor(code.status))
            }
            Text(code.masked).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
            HStack(spacing: DS.Spacing.m) {
                Label("\(code.uses)/\(code.maxUses.map(String.init) ?? "∞")", systemImage: "person.badge.key")
                if let exp = code.expires { Label(exp.formatted(date: .abbreviated, time: .omitted), systemImage: "clock") }
            }
            .font(.caption).foregroundStyle(.secondary)
            // Which e-mail signed in with this code.
            ForEach(code.redeemers ?? []) { r in
                Label(r.email, systemImage: "envelope").font(.caption).foregroundStyle(.primary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct BetaCreateCodeView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    var done: ([BetaCode]) -> Void

    @State private var name = ""
    @State private var description = ""
    @State private var count = 1
    @State private var usesMode = "1"
    @State private var customUses = 3
    @State private var validity = "168"
    @State private var customValidUntil = Date().addingTimeInterval(14 * 86_400)
    @State private var accessMode = "30"
    @State private var customAccessDays = 45
    @State private var group = ""
    @State private var limitsOn = false
    @State private var jobsPerDay = 100
    @State private var parallelJobs = 2
    @State private var disabledFeatures: Set<String> = []
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            SCSection {
                TextField(String(localized: "Name (e.g. who gets it)"), text: $name).accessibilityIdentifier("betaCodeName")
                TextField(String(localized: "Description (optional)"), text: $description, axis: .vertical)
                Stepper(String(localized: "Number of codes: \(count)"), value: $count, in: 1...50)
            }
            SCSection {
                Picker(String(localized: "Activations"), selection: $usesMode) {
                    Text(String(localized: "Single use")).tag("1")
                    Text("5").tag("5"); Text("10").tag("10")
                    Text(String(localized: "Unlimited")).tag("unlimited")
                    Text(String(localized: "Custom")).tag("custom")
                }
                if usesMode == "custom" { Stepper("\(customUses)", value: $customUses, in: 1...10_000) }
                Picker(String(localized: "Code valid for"), selection: $validity) {
                    Text(String(localized: "24 hours")).tag("24")
                    Text(String(localized: "3 days")).tag("72")
                    Text(String(localized: "7 days")).tag("168")
                    Text(String(localized: "14 days")).tag("336")
                    Text(String(localized: "30 days")).tag("720")
                    Text(String(localized: "60 days")).tag("1440")
                    Text(String(localized: "90 days")).tag("2160")
                    Text(String(localized: "Unlimited")).tag("unlimited")
                    Text(String(localized: "Custom date")).tag("custom")
                }
                if validity == "custom" { DatePicker(String(localized: "Valid until"), selection: $customValidUntil, in: Date()...) }
                Picker(String(localized: "Access after activation"), selection: $accessMode) {
                    Text(String(localized: "7 days")).tag("7")
                    Text(String(localized: "14 days")).tag("14")
                    Text(String(localized: "30 days")).tag("30")
                    Text(String(localized: "60 days")).tag("60")
                    Text(String(localized: "90 days")).tag("90")
                    Text(String(localized: "Unlimited")).tag("unlimited")
                    Text(String(localized: "Custom")).tag("custom")
                }
                if accessMode == "custom" { Stepper(String(localized: "\(customAccessDays) days"), value: $customAccessDays, in: 1...3650) }
            } footer: { Text("How long the code can be redeemed, and how long a tester keeps access after redeeming it.") }
            SCSection {
                TextField(String(localized: "Tester group (optional)"), text: $group)
                Toggle(String(localized: "Own limits"), isOn: $limitsOn)
                if limitsOn {
                    Stepper(String(localized: "Tasks per day: \(jobsPerDay)"), value: $jobsPerDay, in: 0...10_000, step: 10)
                    Stepper(String(localized: "Parallel tasks: \(parallelJobs)"), value: $parallelJobs, in: 0...20)
                }
            }
            SCSection {
                ForEach(BetaFeature.allCases) { f in
                    Toggle(f.title, isOn: Binding(get: { !disabledFeatures.contains(f.rawValue) },
                                                  set: { on in if on { disabledFeatures.remove(f.rawValue) } else { disabledFeatures.insert(f.rawValue) } }))
                }
            } header: { Text("Features for these testers") } footer: {
                Text("A feature that is switched off globally stays off. Normal invitation codes never grant administrator rights.")
            }
            if let error { SCSection { Text(error).foregroundStyle(.red) } }
        }
        .scScreen()
        .navigationTitle(String(localized: "New invitation"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Create")) { create() }
                    .disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("betaCreateConfirm")
            }
        }
    }

    private func create() {
        working = true; error = nil
        var body: [String: Any?] = ["name": name.trimmingCharacters(in: .whitespaces), "description": description, "count": count]
        switch usesMode { case "unlimited": body["maxUses"] = nil; case "custom": body["maxUses"] = customUses; default: body["maxUses"] = Int(usesMode) }
        switch validity {
        case "unlimited": body["codeValidHours"] = nil
        case "custom": body["codeValidHours"] = nil; body["codeExpiresAt"] = ISO8601DateFormatter().string(from: customValidUntil)
        default: body["codeValidHours"] = Int(validity)
        }
        switch accessMode { case "unlimited": body["accessDays"] = nil; case "custom": body["accessDays"] = customAccessDays; default: body["accessDays"] = Int(accessMode) }
        body["group"] = group.trimmingCharacters(in: .whitespaces).isEmpty ? nil : group
        body["limits"] = limitsOn ? ["jobsPerDay": jobsPerDay, "parallelJobs": parallelJobs] : nil
        body["features"] = disabledFeatures.isEmpty ? nil : Dictionary(uniqueKeysWithValues: disabledFeatures.map { ($0, false) })
        Task {
            do { done(try await BetaAdminAPI(sync: app.sync).create(body)) } catch { self.error = error.localizedDescription }
            working = false
        }
    }
}

/// The new codes in full – shown once, then only masked.
struct BetaCreatedCodesView: View {
    @Environment(\.dismiss) private var dismiss
    let codes: [BetaCode]
    @State private var copied: String?

    var body: some View {
        List {
            SCSection {
                Label(String(localized: "Copy or share the codes now. For security they are only shown once."), systemImage: "exclamationmark.shield")
                    .font(.footnote).foregroundStyle(.orange)
            }
            ForEach(codes) { c in
                if let code = c.code {
                    VStack(alignment: .leading, spacing: DS.Spacing.s) {
                        Text(c.name).font(.headline)
                        Text(code).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                            .accessibilityIdentifier("betaCreatedCode")
                        HStack {
                            Button { UIPasteboard.general.string = code; copied = c.id } label: {
                                Label(copied == c.id ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied == c.id ? "checkmark" : "doc.on.doc")
                            }
                            .buttonStyle(.bordered)
                            ShareLink(item: invitation(code, c)) { Label(String(localized: "Share"), systemImage: "square.and.arrow.up") }
                                .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            if codes.count > 1 {
                Button { UIPasteboard.general.string = codes.compactMap { c in c.code.map { "\(c.name): \($0)" } }.joined(separator: "\n") } label: {
                    Label(String(localized: "Copy all"), systemImage: "doc.on.doc")
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "New codes"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        .interactiveDismissDisabled()
    }

    private func invitation(_ code: String, _ c: BetaCode) -> String {
        var lines = [String(localized: "You're invited to the SmartCode beta!"), "",
                     String(localized: "Your invitation code: \(code)")]
        if let exp = c.expires { lines.append(String(localized: "Valid until \(exp.formatted(date: .long, time: .omitted))")) }
        lines.append(String(localized: "Open SmartCode, sign in and enter the code."))
        return lines.joined(separator: "\n")
    }
}

struct BetaCodeDetailView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var code: BetaCode
    var changed: () async -> Void
    @State private var error: String?
    @State private var renaming = false
    @State private var newName = ""
    @State private var editingDescription = false
    @State private var newDescription = ""
    @State private var confirmRevoke = false
    @State private var confirmDelete = false
    @State private var replaced: BetaCode?

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        Form {
            if let error { SCSection { ErrorBanner(message: error) } }
            SCSection {
                LabeledContent(String(localized: "Name"), value: code.name)
                if !code.description.isEmpty { Text(code.description).font(.footnote) }
                LabeledContent(String(localized: "Code"), value: code.masked).font(.system(.footnote, design: .monospaced))
                LabeledContent(String(localized: "Status")) { BetaBadge(text: BetaText.codeStatus(code.status), color: BetaText.codeColor(code.status)) }
                LabeledContent(String(localized: "Activations"), value: "\(code.uses) / \(code.maxUses.map(String.init) ?? "∞")")
                LabeledContent(String(localized: "Code valid until"), value: code.expires?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Unlimited"))
                LabeledContent(String(localized: "Access after activation"), value: code.accessDays.map { String(localized: "\($0) days") } ?? String(localized: "Unlimited"))
                if let g = code.group { LabeledContent(String(localized: "Group"), value: g) }
                LabeledContent(String(localized: "Created"), value: BetaText.date(code.createdAt))
                LabeledContent(String(localized: "Last used"), value: BetaText.date(code.lastUsedAt))
            }
            SCSection {
                if (code.redeemers ?? []).isEmpty { Text(String(localized: "Not used yet.")).foregroundStyle(.secondary) }
                ForEach(code.redeemers ?? []) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.email).font(.body.weight(.medium)).textSelection(.enabled)
                        Text("\(r.label?.ifEmpty(r.username) ?? r.username) · \(BetaText.date(r.redeemedAt))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: { Text("Signed in with this code") }
            if code.status != "revoked" {
                SCSection {
                    Button(String(localized: "Rename")) { newName = code.name; renaming = true }
                    Button(String(localized: "Edit description")) { newDescription = code.description; editingDescription = true }
                    if code.status == "disabled" {
                        Button(String(localized: "Enable")) { patch(api, ["state": "active"]) }
                    } else {
                        Button(String(localized: "Disable")) { patch(api, ["state": "disabled"]) }
                    }
                    Button(String(localized: "Extend validity by 7 days")) { patch(api, ["codeExpiresAt": iso((code.expires.map { max($0, Date()) } ?? Date()).addingTimeInterval(7 * 86_400))]) }
                    Button(String(localized: "Extend validity by 30 days")) { patch(api, ["codeExpiresAt": iso((code.expires.map { max($0, Date()) } ?? Date()).addingTimeInterval(30 * 86_400))]) }
                    if let exp = code.expires, exp.timeIntervalSinceNow > 86_400 {
                        Button(String(localized: "Shorten validity by 1 day")) { patch(api, ["codeExpiresAt": iso(exp.addingTimeInterval(-86_400))]) }
                    }
                    Stepper(String(localized: "Activations: \(maxUsesText)"),
                            onIncrement: { patch(api, ["maxUses": (code.maxUses ?? code.uses) + 1]) },
                            onDecrement: { if let m = code.maxUses, m > max(1, code.uses) { patch(api, ["maxUses": m - 1]) } })
                    Button(String(localized: "Create replacement code")) {
                        Task { do { replaced = try await api.replace(code.id); await changed() } catch { self.error = error.localizedDescription } }
                    }
                    Button(String(localized: "Revoke"), role: .destructive) { confirmRevoke = true }
                }
            }
            SCSection {
                Button(String(localized: "Delete code"), role: .destructive) { confirmDelete = true }
            }
        }
        .scScreen()
        .navigationTitle(code.name)
        .navigationBarTitleDisplayMode(.inline)
        .alert(String(localized: "Rename code"), isPresented: $renaming) {
            TextField(String(localized: "Name"), text: $newName)
            Button(String(localized: "Save")) { patch(api, ["name": newName.trimmingCharacters(in: .whitespaces)]) }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
        .alert(String(localized: "Description"), isPresented: $editingDescription) {
            TextField(String(localized: "Description"), text: $newDescription)
            Button(String(localized: "Save")) { patch(api, ["description": newDescription]) }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(String(localized: "Revoke this code?"), isPresented: $confirmRevoke, titleVisibility: .visible) {
            Button(String(localized: "Revoke code only"), role: .destructive) { revoke(api, access: false) }
            Button(String(localized: "Revoke code and testers' access"), role: .destructive) { revoke(api, access: true) }
        } message: { Text("A revoked code cannot be activated again. Accounts and their data are never deleted.") }
        .confirmationDialog(String(localized: "Delete this code?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(String(localized: "Delete code"), role: .destructive) {
                Task { do { try await api.delete(code.id); await changed(); dismiss() } catch { self.error = error.localizedDescription } }
            }
        } message: { Text("Testers who already used it keep their access.") }
        .sheet(isPresented: Binding(get: { replaced != nil }, set: { if !$0 { replaced = nil } })) {
            if let r = replaced { NavigationStack { BetaCreatedCodesView(codes: [r]) } }
        }
    }

    private func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
    private var maxUsesText: String { code.maxUses.map(String.init) ?? "∞" }

    private func patch(_ api: BetaAdminAPI, _ body: [String: Any?]) {
        Task {
            do { code = try await api.update(code.id, body); error = nil; await changed() } catch { self.error = error.localizedDescription }
        }
    }

    private func revoke(_ api: BetaAdminAPI, access: Bool) {
        Task {
            do {
                try await api.revoke(code.id, access: access)
                code.status = "revoked"
                await changed()
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: Testers

struct BetaTestersView: View {
    @Environment(AppState.self) private var app
    @State private var testers: [BetaTester] = []
    @State private var query = ""
    @State private var error: String?
    @State private var csv: ExportFile?

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        List {
            if let error { ErrorBanner(message: error) }
            ForEach(testers) { t in
                NavigationLink { BetaTesterDetailView(tester: t) { await load(api) } } label: { BetaTesterRow(tester: t) }
            }
        }
        .scScreen()
        .searchable(text: $query, prompt: String(localized: "E-mail, user name or name"))
        .navigationTitle(String(localized: "Testers"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { export(api) } label: { Image(systemName: "square.and.arrow.up") }.accessibilityLabel(String(localized: "Export as CSV"))
            }
        }
        .refreshable { await load(api) }
        .task { await load(api) }
        .onChange(of: query) { _, _ in Task { await load(api) } }
        .sheet(item: $csv) { f in ActivityShareSheet(items: [f.url]) }
    }

    private func load(_ api: BetaAdminAPI) async {
        do { testers = try await api.testers(query: query); error = nil } catch { self.error = error.localizedDescription }
    }

    private func export(_ api: BetaAdminAPI) {
        Task {
            do {
                let data = try await app.sync.authedData("/v1/admin/beta/testers.csv")
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("smartcode-testers.csv")
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                csv = ExportFile(url: url)
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct BetaTesterRow: View {
    let tester: BetaTester
    private var badge: String {
        switch tester.role {
        case "owner": return String(localized: "Owner")
        case "admin": return String(localized: "Admin")
        default: return BetaText.accessStatus(tester.beta)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(tester.displayName).font(.body.weight(.semibold))
                Spacer()
                BetaBadge(text: badge, color: tester.role != nil ? Color.purple : BetaText.accessColor(tester.beta))
            }
            Text(tester.email).font(.caption).foregroundStyle(.secondary)
            if let exp = tester.beta?.expires, tester.role == nil {
                Text(String(localized: "until \(exp.formatted(date: .abbreviated, time: .omitted))")).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct BetaTesterDetailView: View {
    @Environment(AppState.self) private var app
    @State var tester: BetaTester
    var showsHelp = true
    var changed: () async -> Void
    @State private var error: String?
    @State private var renaming = false
    @State private var newLabel = ""
    @State private var customDate = Date().addingTimeInterval(30 * 86_400)
    @State private var confirmRemove = false
    @State private var info: String?

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        let editable = tester.role != "owner" && (tester.role != "admin" || app.beta.isOwner)
        Form {
            if let error { SCSection { ErrorBanner(message: error) } }
            if let info { SCSection { Label(info, systemImage: "checkmark.circle").foregroundStyle(.green) } }
            SCSection {
                LabeledContent(String(localized: "Name"), value: tester.displayName)
                LabeledContent(String(localized: "E-mail")) { Text(tester.email).textSelection(.enabled) }
                LabeledContent(String(localized: "User name"), value: tester.username)
                LabeledContent(String(localized: "Sign-in"), value: tester.signIn.joined(separator: ", ").ifEmpty("—"))
                LabeledContent(String(localized: "Registered"), value: BetaText.date(tester.createdAt))
                LabeledContent(String(localized: "Last active"), value: BetaText.date(tester.lastSeenAt))
                LabeledContent(String(localized: "App version"), value: tester.appVersion.map { "Build \($0)" } ?? "—")
                if let os = tester.os { LabeledContent(String(localized: "System"), value: os) }
            }
            SCSection {
                LabeledContent(String(localized: "Status")) { BetaBadge(text: tester.role.map { $0 == "owner" ? String(localized: "Owner") : String(localized: "Admin") } ?? BetaText.accessStatus(tester.beta),
                                                                     color: tester.role != nil ? .purple : BetaText.accessColor(tester.beta)) }
                if let b = tester.beta {
                    LabeledContent(String(localized: "Unlocked"), value: BetaText.date(b.grantedAt))
                    LabeledContent(String(localized: "Access until"), value: b.expires?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Unlimited"))
                    if let n = b.codeName { LabeledContent(String(localized: "Invitation"), value: n) }
                }
                LabeledContent(String(localized: "Tasks"), value: "\(tester.jobs)")
                LabeledContent(String(localized: "Cloud storage"), value: ByteCountFormatter.string(fromByteCount: Int64(tester.storageBytes), countStyle: .file))
                LabeledContent(String(localized: "Feedback sent"), value: "\(tester.feedback)")
            } header: { Text("Beta") } footer: { Text("Private chats, files and API keys are not visible here.") }
            if showsHelp && app.beta.isOwner && tester.role != "owner" {
                SCSection {
                    NavigationLink { AccessHelpDetailView(tester: tester, showsBetaAccess: false, changed: changed) } label: { Label(String(localized: "Access help"), systemImage: "lifepreserver") }
                } footer: { Text("Links for a new password or e-mail address if this person cannot sign in any more.") }
            }
            if editable {
                SCSection {
                    Button(String(localized: "Rename")) { newLabel = tester.beta?.label ?? ""; renaming = true }
                    Button(String(localized: "Extend by 7 days")) { patch(api, ["extendDays": 7], String(localized: "Extended.")) }
                    Button(String(localized: "Extend by 30 days")) { patch(api, ["extendDays": 30], String(localized: "Extended.")) }
                    Button(String(localized: "Shorten by 7 days")) { patch(api, ["extendDays": -7], String(localized: "Shortened.")) }
                    Button(String(localized: "Unlimited access")) { patch(api, ["expiresAt": nil], String(localized: "Access is now unlimited.")) }
                    DatePicker(String(localized: "Access until"), selection: $customDate, in: Date()..., displayedComponents: .date)
                    Button(String(localized: "Set this date")) { patch(api, ["expiresAt": ISO8601DateFormatter().string(from: customDate)], String(localized: "Saved.")) }
                } header: { Text("Access") }
                SCSection {
                    if tester.beta?.status == "active" {
                        Button(String(localized: "Suspend")) { patch(api, ["status": "suspended"], String(localized: "Suspended – signed out on all devices.")) }
                    } else {
                        Button(String(localized: "Unlock")) { patch(api, ["status": "active"], String(localized: "Unlocked.")) }
                    }
                    Button(String(localized: "End all sessions")) {
                        Task { do { try await api.endSessions(tester.userId); info = String(localized: "Signed out on all devices.") } catch { self.error = error.localizedDescription } }
                    }
                    Button(String(localized: "Remove beta access"), role: .destructive) { confirmRemove = true }
                } footer: { Text("Removing access does not delete the account, chats or settings. The person can no longer use the beta.") }
                SCSection {
                    ForEach(BetaFeature.allCases) { f in
                        Toggle(f.title, isOn: Binding(get: { tester.beta?.features?[f.rawValue] ?? true }, set: { on in
                            var feats = tester.beta?.features ?? [:]
                            feats[f.rawValue] = on
                            patch(api, ["features": feats], nil)
                        }))
                    }
                    Button(String(localized: "Reset to global settings")) { patch(api, ["features": nil, "limits": nil], String(localized: "Saved.")) }
                } header: { Text("Features") }
                if app.beta.isOwner && tester.role != "owner" {
                    SCSection {
                        Toggle(String(localized: "Administrator"), isOn: Binding(get: { tester.role == "admin" }, set: { on in
                            Task {
                                do { try await api.setRole(tester.userId, admin: on); tester.role = on ? "admin" : nil; await changed() }
                                catch { self.error = error.localizedDescription }
                            }
                        }))
                    } footer: { Text("Administrators can manage codes, testers and feedback, but not change global settings or the owner.") }
                }
            }
        }
        .scScreen()
        .navigationTitle(tester.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .alert(String(localized: "Rename tester"), isPresented: $renaming) {
            TextField(String(localized: "Name"), text: $newLabel)
            Button(String(localized: "Save")) {
                let label = newLabel.trimmingCharacters(in: .whitespaces)
                patch(api, ["label": label.isEmpty ? nil : label], String(localized: "Saved."))
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { Text("Only visible in the beta administration. The account's user name stays the same.") }
        .confirmationDialog(String(localized: "Remove beta access?"), isPresented: $confirmRemove, titleVisibility: .visible) {
            Button(String(localized: "Remove access"), role: .destructive) { patch(api, ["status": "revoked"], String(localized: "Access removed.")) }
        } message: { Text("The account and its data stay. The person is signed out and needs a new code to return.") }
    }

    private func patch(_ api: BetaAdminAPI, _ body: [String: Any?], _ message: String?) {
        Task {
            do {
                try await api.updateTester(tester.userId, body)
                if let fresh = try await api.testers(query: tester.email).first(where: { $0.userId == tester.userId }) { tester = fresh }
                info = message; error = nil
                await changed()
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: Feedback

struct BetaFeedbackAdminView: View {
    @Environment(AppState.self) private var app
    @State private var items: [BetaFeedbackItem] = []
    @State private var filter = "open"
    @State private var error: String?

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        List {
            if let error { ErrorBanner(message: error) }
            Picker(String(localized: "Filter"), selection: $filter) {
                Text(String(localized: "Open")).tag("open")
                Text(String(localized: "All")).tag("all")
            }
            .pickerStyle(.segmented)
            ForEach(visible) { f in
                NavigationLink { BetaFeedbackDetailView(item: f) { await load(api) } } label: { BetaFeedbackRow(item: f) }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Feedback"))
        .refreshable { await load(api) }
        .task { await load(api) }
    }

    private var visible: [BetaFeedbackItem] {
        filter == "all" ? items : items.filter { $0.status != "fixed" && $0.status != "closed" }
    }

    private func load(_ api: BetaAdminAPI) async {
        do { items = try await api.feedback(); error = nil } catch { self.error = error.localizedDescription }
    }
}

private struct BetaFeedbackRow: View {
    let item: BetaFeedbackItem
    private var icon: String {
        switch item.kind { case "bug": return "ladybug"; case "feature": return "sparkles"; default: return "lightbulb" }
    }
    private var color: Color {
        switch item.status { case "new": return .blue; case "fixed", "closed": return .green; default: return .orange }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Image(systemName: icon)
                Text(LocalizedStringKey(item.category)).font(.body.weight(.semibold))
                Spacer()
                BetaBadge(text: BetaText.feedbackStatus(item.status), color: color)
            }
            Text(item.text).font(.caption).lineLimit(2)
            Text(verbatim: "\(item.email) · \(BetaText.date(item.createdAt))").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct BetaFeedbackDetailView: View {
    @Environment(AppState.self) private var app
    @State var item: BetaFeedbackItem
    var changed: () async -> Void
    @State private var image: UIImage?
    @State private var error: String?

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        Form {
            if let error { SCSection { ErrorBanner(message: error) } }
            SCSection {
                Picker(String(localized: "Status"), selection: Binding(get: { item.status }, set: { s in
                    item.status = s
                    Task { do { try await api.setFeedbackStatus(item.id, s); await changed() } catch { self.error = error.localizedDescription } }
                })) {
                    ForEach(["new", "review", "progress", "fixed", "closed"], id: \.self) { Text(BetaText.feedbackStatus($0)).tag($0) }
                }
                LabeledContent(String(localized: "From"), value: item.email)
                LabeledContent(String(localized: "Sent"), value: BetaText.date(item.createdAt))
                if let o = item.occurredAt { LabeledContent(String(localized: "Happened"), value: BetaText.date(o)) }
                if let v = item.appVersion { LabeledContent(String(localized: "App version"), value: v) }
                if let os = item.os { LabeledContent(String(localized: "System"), value: os) }
            }
            SCSection { Text(item.text).textSelection(.enabled) }
            if let d = item.diagnostics { SCSection { Text(d).font(.system(.caption, design: .monospaced)).textSelection(.enabled) } header: { Text("Diagnostics") } }
            if item.hasScreenshot {
                SCSection {
                    if let image { Image(uiImage: image).resizable().scaledToFit() } else { ProgressView() }
                } header: { Text("Screenshot") }
            }
        }
        .scScreen()
        .navigationTitle(Text(LocalizedStringKey(item.category)))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard item.hasScreenshot, image == nil else { return }
            image = (try? await api.screenshot(item.id)).flatMap(UIImage.init(data:))
        }
    }
}

// MARK: Global settings (owner)

struct BetaSettingsView: View {
    @Environment(AppState.self) private var app
    @State private var s: BetaSettingsModel?
    @State private var saved: BetaSettingsModel?
    @State private var error: String?
    @State private var info: String?
    @State private var confirmEnd = false

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        Form {
            if let error { SCSection { ErrorBanner(message: error) } }
            if let info { SCSection { Label(info, systemImage: "checkmark.circle").foregroundStyle(.green) } }
            if s != nil {
                let b = Binding(get: { s! }, set: { s = $0 })
                SCSection {
                    Toggle(String(localized: "Beta active"), isOn: Binding(get: { b.wrappedValue.phase == "active" }, set: { on in
                        if on { b.wrappedValue.phase = "active" } else { confirmEnd = true }
                    }))
                    Toggle(String(localized: "New registrations"), isOn: b.registrations)
                    let maxText = b.wrappedValue.maxTesters.map(String.init) ?? "∞"
                    Stepper(String(localized: "Max. testers: \(maxText)"),
                            onIncrement: { b.wrappedValue.maxTesters = (b.wrappedValue.maxTesters ?? 0) + 5 },
                            onDecrement: { if let m = b.wrappedValue.maxTesters { b.wrappedValue.maxTesters = max(1, m - 5) } })
                    Button(b.wrappedValue.maxTesters == nil ? String(localized: "Set a limit") : String(localized: "No limit")) {
                        b.wrappedValue.maxTesters = b.wrappedValue.maxTesters == nil ? 25 : nil
                    }
                    Toggle(String(localized: "End date"), isOn: Binding(get: { b.wrappedValue.betaEndsAt != nil }, set: { on in
                        b.wrappedValue.betaEndsAt = on ? ISO8601DateFormatter().string(from: Date().addingTimeInterval(60 * 86_400)) : nil
                    }))
                    if let end = b.wrappedValue.betaEndsAt.flatMap(AccountDates.parse) {
                        DatePicker(String(localized: "Beta ends"), selection: Binding(get: { end }, set: { b.wrappedValue.betaEndsAt = ISO8601DateFormatter().string(from: $0) }), displayedComponents: .date)
                    }
                } header: { Text("Beta") } footer: {
                    Text("Ending the beta never opens SmartCode to everyone – afterwards only the owner and administrators have access.")
                }
                SCSection {
                    Toggle(String(localized: "Maintenance mode"), isOn: b.maintenance.enabled)
                    TextField(String(localized: "Message for testers"), text: b.maintenance.message, axis: .vertical)
                } header: { Text("Maintenance") }
                SCSection {
                    optionalInt(String(localized: "Minimum build"), b.versions.minimum)
                    optionalInt(String(localized: "Recommended build"), b.versions.recommended)
                    optionalInt(String(localized: "Latest build"), b.versions.latest)
                    TextField(String(localized: "Release notes"), text: b.versions.notes, axis: .vertical)
                    Toggle(String(localized: "Critical update"), isOn: b.versions.critical)
                    LabeledContent(String(localized: "This app"), value: "Build \(SyncService.appBuild)")
                } header: { Text("Versions") } footer: { Text("Builds below the minimum are asked to update. The build number comes from the app and is a hint, not a security check.") }
                SCSection {
                    Stepper(String(localized: "Tasks per day: \(b.wrappedValue.limits.jobsPerDay)"), value: b.limits.jobsPerDay, in: 0...100_000, step: 10)
                    Stepper(String(localized: "Parallel tasks: \(b.wrappedValue.limits.parallelJobs)"), value: b.limits.parallelJobs, in: 0...50)
                } header: { Text("Limits per tester") }
                SCSection {
                    ForEach(BetaFeature.allCases) { f in
                        Toggle(isOn: Binding(get: { b.wrappedValue.features[f.rawValue] ?? true }, set: { b.wrappedValue.features[f.rawValue] = $0 })) {
                            VStack(alignment: .leading) {
                                Text(f.title)
                                Text(f.serverEnforced ? String(localized: "Enforced by the server") : String(localized: "Hidden in the app"))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Features") }
                SCSection {
                    Button(String(localized: "Save")) { save(api) }.disabled(s == saved).accessibilityIdentifier("betaSettingsSave")
                }
            } else if error == nil { ProgressView() }
        }
        .scScreen()
        .navigationTitle(String(localized: "Beta settings"))
        .navigationBarTitleDisplayMode(.inline)
        .task { do { s = try await api.settings(); saved = s } catch { self.error = error.localizedDescription } }
        .confirmationDialog(String(localized: "End the beta?"), isPresented: $confirmEnd, titleVisibility: .visible) {
            Button(String(localized: "End beta"), role: .destructive) { s?.phase = "ended" }
        } message: { Text("Testers lose access. Nothing is opened to the public. You can start the beta again later.") }
    }

    private func optionalInt(_ title: String, _ value: Binding<Int?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("—", text: Binding(get: { value.wrappedValue.map(String.init) ?? "" },
                                         set: { value.wrappedValue = Int($0.filter(\.isNumber)) }))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 90)
        }
    }

    private func save(_ api: BetaAdminAPI) {
        guard let s else { return }
        Task {
            do { let r = try await api.save(s); self.s = r; saved = r; info = String(localized: "Saved."); error = nil; await app.beta.refresh() }
            catch { self.error = error.localizedDescription }
        }
    }
}
