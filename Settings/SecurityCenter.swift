import SwiftUI
import SmartCodeKit

// MARK: - Fresh second factor for administration

/// The server only opens the administration to a session that confirmed a second factor in the last
/// 15 minutes. When it asks for that, the open admin screen shows the code entry.
@Observable
@MainActor
final class AdminConfirmation {
    enum Need: String, Identifiable { case code = "reauth", setup = "2fa_required"; var id: String { rawValue } }
    static let shared = AdminConfirmation()
    var need: Need?

    static func watch<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch let e as SyncService.ServerError {
            if let n = e.reason.flatMap(Need.init(rawValue:)) { shared.need = n }
            throw e
        }
    }
}

extension View {
    /// Shows the code entry when the server asks for it; `retry` runs after a successful confirmation.
    func adminConfirmation(_ retry: @escaping () async -> Void) -> some View { modifier(AdminConfirmationModifier(retry: retry)) }
}

private struct AdminConfirmationModifier: ViewModifier {
    let retry: () async -> Void
    @State private var state = AdminConfirmation.shared
    func body(content: Content) -> some View {
        content.sheet(item: $state.need) { need in
            NavigationStack { AdminConfirmationView(need: need) { state.need = nil; await retry() } }
                .presentationDetents([.medium, .large])
        }
    }
}

struct AdminConfirmationView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let need: AdminConfirmation.Need
    var done: () async -> Void
    @State private var code = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            if need == .setup {
                SCSection {
                    Label(String(localized: "Two-factor protection is required"), systemImage: "lock.shield").font(.headline)
                    Text("The administration only opens with a second factor, so that a stolen password or device is not enough. Set it up once with an authenticator app (iPhone: Passwords app).")
                        .font(.subheadline)
                    Text("Settings › your name › Two-factor authentication").font(.footnote).foregroundStyle(.secondary)
                } footer: { Text("If you sign in with Google, GitHub or Discord and have no password yet, first set one with “Forgot password?”.") }
            } else {
                SCSection {
                    TextField(String(localized: "6-digit code or recovery code"), text: $code)
                        .textContentType(.oneTimeCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("adminCode")
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    Button { confirm() } label: {
                        HStack { if working { ProgressView() }; Text(String(localized: "Confirm")) }.frame(maxWidth: .infinity)
                    }
                    .disabled(working || code.trimmingCharacters(in: .whitespaces).count < 6)
                } footer: { Text("Valid for 15 minutes on this device.") }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Confirm it's you"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Close")) { dismiss() } } }
    }

    private func confirm() {
        working = true; error = nil
        let c = code.trimmingCharacters(in: .whitespaces)
        let isCode = c.count == 6 && c.allSatisfy(\.isNumber)
        Task {
            do {
                _ = try await app.sync.authedData("/v1/admin/elevate", method: "POST", data: try JSONEncoder().encode([isCode ? "code" : "recoveryCode": c]))
                await done()
            } catch { self.error = error.localizedDescription }
            working = false
        }
    }
}

// MARK: - Security Center

/// Answer of `/v1/admin/security`. Everything the server could not measure is nil and shown as "not available".
struct SecurityStatus: Decodable {
    struct Warning: Decodable, Hashable { var severity: String; var text: String }
    struct Blocked: Decodable { var since: String; var unauthorized: Int; var forbidden: Int; var rateLimited: Int; var serverErrors: Int }
    struct Event: Decodable, Hashable { var at: String; var action: String; var email: String? }
    struct Activity: Decodable {
        var failedLogins24h: Int; var failedCodes24h: Int; var tokenReuse24h: Int; var adminDenied24h: Int
        var lockedAccounts: Int; var activeSessions: Int; var adminsWithoutTwoFactor: Int; var events: [Event]
    }
    struct RestoreTest: Decodable { var at: String; var ok: Bool }
    struct Host: Decodable {
        var at: String; var updates: Int; var securityUpdates: Int; var rebootRequired: Bool; var automaticUpdates: Bool
        var sshPassword: Bool; var sshKeys: Int; var sshFailures24h: Int; var firewall: Bool; var unneededPorts: String
        var fail2ban: Bool; var bannedNow: Int; var bannedTotal: Int; var lastBackup: String?; var restoreTest: RestoreTest?
        var lastExport: String?; var certificateDays: Int?; var diskPercent: Int
    }
    struct Scan: Decodable {
        struct Check: Decodable, Identifiable { var id: String; var title: String; var ok: Bool; var count: Int? }
        var at: String; var commit: String; var ok: Bool; var checks: [Check]
    }
    struct SelfCheck: Decodable {
        struct Check: Decodable, Identifiable { var id: String; var ok: Bool; var severity: String; var title: String; var detail: String }
        var at: String; var checks: [Check]
    }
    var release: String?; var uptimeSeconds: Int; var blocked: Blocked; var activity: Activity
    var host: Host?; var scan: Scan?; var selfCheck: SelfCheck?; var maintenance: Bool; var latestBuild: Int?; var warnings: [Warning]
}

struct SecurityCenterView: View {
    @Environment(AppState.self) private var app
    @State private var data: SecurityStatus?
    @State private var error: String?
    @State private var checking = false

    private var api: BetaAdminAPI { BetaAdminAPI(sync: app.sync) }

    var body: some View {
        Form {
            if let error { SCSection { ErrorBanner(message: error) } }
            if let d = data {
                warnings(d)
                selfCheck(d)
                scan(d)
                host(d)
                activity(d)
                versions(d)
                SCSection {
                    NavigationLink(String(localized: "Testers and sessions")) { BetaTestersView() }
                    if app.beta.isOwner { NavigationLink(String(localized: "Maintenance and features")) { BetaSettingsView() } }
                } header: { Text("Actions") } footer: { Text("Suspend people, end sessions, switch on maintenance mode or switch off a feature that is at risk.") }
            } else if error == nil { ProgressView() }
        }
        .scScreen()
        .navigationTitle(String(localized: "Security Center"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("securityCenter")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do { data = try await api.security(); error = nil } catch { self.error = error.localizedDescription }
    }

    private func runCheck() {
        checking = true
        Task {
            do { _ = try await api.runSecurityCheck(); await load() } catch { self.error = error.localizedDescription }
            checking = false
        }
    }

    @ViewBuilder private func warnings(_ d: SecurityStatus) -> some View {
        SCSection {
            if d.warnings.isEmpty {
                Label(String(localized: "No open warnings"), systemImage: "checkmark.shield").foregroundStyle(.green)
            }
            ForEach(d.warnings, id: \.self) { w in
                Label { Text(w.text).font(.subheadline) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Self.color(w.severity)) }
            }
        } header: { Text("Warnings") } footer: { Text("Based on the checks below. No system is completely secure.") }
    }

    @ViewBuilder private func selfCheck(_ d: SecurityStatus) -> some View {
        SCSection {
            if let c = d.selfCheck {
                ForEach(c.checks) { x in result(x.title, ok: x.ok, detail: x.detail) }
                LabeledContent(String(localized: "Checked"), value: BetaText.date(c.at))
            } else { Text("Not run yet since the server started.").foregroundStyle(.secondary) }
            if app.beta.isOwner {
                Button { runCheck() } label: { HStack { if checking { ProgressView() }; Text(String(localized: "Check the server now")) } }
                    .disabled(checking).accessibilityIdentifier("runSecurityCheck")
            }
        } header: { Text("Server self-check") }
    }

    @ViewBuilder private func scan(_ d: SecurityStatus) -> some View {
        SCSection {
            if let s = d.scan {
                ForEach(s.checks) { c in
                    result(c.title, ok: c.ok, detail: c.count.map { String(localized: "\($0) findings") })
                }
                LabeledContent(String(localized: "Last scan"), value: BetaText.date(s.at))
                LabeledContent(String(localized: "Version checked"), value: s.commit)
            } else { missing() }
        } header: { Text("Security scan of the code") } footer: { Text("Runs on GitHub every day and before every release. Findings that matter block the release.") }
    }

    @ViewBuilder private func host(_ d: SecurityStatus) -> some View {
        SCSection {
            if let h = d.host {
                result(String(localized: "Firewall"), ok: h.firewall, detail: h.unneededPorts.isEmpty ? nil : h.unneededPorts)
                result(String(localized: "SSH only with key"), ok: !h.sshPassword, detail: String(localized: "\(h.sshFailures24h) failed attempts in 24 h"))
                result(String(localized: "Brute-force protection"), ok: h.fail2ban, detail: String(localized: "\(h.bannedNow) blocked now"))
                result(String(localized: "Security updates"), ok: h.securityUpdates == 0 && h.automaticUpdates, detail: String(localized: "\(h.securityUpdates) available"))
                if h.rebootRequired { result(String(localized: "Restart needed"), ok: false, detail: nil) }
                LabeledContent(String(localized: "Last backup"), value: BetaText.date(h.lastBackup))
                result(String(localized: "Restore tested"), ok: h.restoreTest?.ok == true, detail: BetaText.date(h.restoreTest?.at))
                LabeledContent(String(localized: "Backup outside the server"), value: BetaText.date(h.lastExport))
                if let days = h.certificateDays { result(String(localized: "HTTPS certificate"), ok: days >= 14, detail: String(localized: "\(days) days left")) }
                LabeledContent(String(localized: "Checked"), value: BetaText.date(h.at))
            } else { missing() }
        } header: { Text("Server") } footer: { if d.host == nil { Text("Set up once on the server: deploy/security-setup.sh") } }
    }

    @ViewBuilder private func activity(_ d: SecurityStatus) -> some View {
        SCSection {
            LabeledContent(String(localized: "Failed sign-ins (24 h)"), value: "\(d.activity.failedLogins24h)")
            LabeledContent(String(localized: "Wrong second factors (24 h)"), value: "\(d.activity.failedCodes24h)")
            LabeledContent(String(localized: "Locked accounts"), value: "\(d.activity.lockedAccounts)")
            LabeledContent(String(localized: "Suspicious sessions ended (24 h)"), value: "\(d.activity.tokenReuse24h)")
            LabeledContent(String(localized: "Active sessions"), value: "\(d.activity.activeSessions)")
            LabeledContent(String(localized: "Blocked requests"), value: "\(d.blocked.unauthorized + d.blocked.forbidden + d.blocked.rateLimited)")
        } header: { Text("Activity") } footer: { Text("Blocked requests since \(BetaText.date(d.blocked.since)).") }
        if !d.activity.events.isEmpty {
            SCSection {
                ForEach(d.activity.events, id: \.self) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: e.action).font(.system(.footnote, design: .monospaced))
                        Text(verbatim: [e.email, BetaText.date(e.at)].compactMap { $0 }.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            } header: { Text("Security log") }
        }
    }

    @ViewBuilder private func versions(_ d: SecurityStatus) -> some View {
        SCSection {
            LabeledContent(String(localized: "Server version"), value: d.release ?? "—")
            LabeledContent(String(localized: "This app"), value: "Build \(SyncService.appBuild)")
            LabeledContent(String(localized: "Latest build"), value: d.latestBuild.map { "Build \($0)" } ?? "—")
            LabeledContent(String(localized: "Maintenance mode"), value: d.maintenance ? String(localized: "On") : String(localized: "Off"))
        } header: { Text("Versions") }
    }

    private func missing() -> some View { Text("Not available").foregroundStyle(.secondary) }

    private func result(_ title: String, ok: Bool, detail: String?) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(.secondary) }
            }
        } icon: { Image(systemName: ok ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(ok ? Color.green : Color.red) }
        .accessibilityElement(children: .combine)
        .accessibilityValue(ok ? String(localized: "OK") : String(localized: "Problem"))
    }

    static func color(_ severity: String) -> Color {
        switch severity { case "critical", "high": .red; case "medium": .orange; default: .yellow }
    }
}
