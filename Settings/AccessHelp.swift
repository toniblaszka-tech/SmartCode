import SwiftUI

// Access help: the owner helps people who cannot get into their account any more. The server creates one-time links;
// the person does the step themselves, so the owner never sees or sets a password (server: accessHelp.ts).

struct AccessHelpLink: Decodable, Equatable { var url: String; var expiresAt: String }

enum AccessHelpAction: String {
    case password, email, twoFactor, verify, unlock, revokeLinks
    var linkTitle: String {
        switch self {
        case .email: String(localized: "New e-mail address")
        case .twoFactor: String(localized: "Switch off two-factor sign-in")
        default: String(localized: "New password")
        }
    }
}

extension BetaTester {
    var isLoginLocked: Bool { lockedUntil.flatMap(AccountDates.parse).map { $0 > Date() } ?? false }
    /// What keeps this person out right now. Only facts from the server; nothing is guessed.
    var accessProblems: [String] {
        var p: [String] = []
        if isLoginLocked { p.append(String(localized: "Sign-in locked")) }
        if emailVerified == false { p.append(String(localized: "E-mail not confirmed")) }
        if role == nil {
            if beta == nil { p.append(String(localized: "No beta access")) }
            else if beta?.isExpired == true { p.append(String(localized: "Beta access expired")) }
            else if beta?.status == "suspended" { p.append(String(localized: "Beta access suspended")) }
            else if beta?.status != "active" { p.append(String(localized: "Beta access revoked")) }
        }
        return p
    }
}

struct AccessHelpView: View {
    var body: some View {
        AdminLock(title: String(localized: "Access help")) { AccessHelpList() }
    }
}

private struct AccessHelpList: View {
    @Environment(AppState.self) private var app
    @State private var testers: [BetaTester]?
    @State private var query = ""
    @State private var error: String?

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        let all = (testers ?? []).filter { $0.role != "owner" }
        let stuck = all.filter { !$0.accessProblems.isEmpty }
        let rest = all.filter { $0.accessProblems.isEmpty }
        List {
            if let error { ErrorBanner(message: error) }
            if let testers, !testers.isEmpty, testers.allSatisfy({ $0.emailVerified == nil }) {
                ErrorBanner(message: String(localized: "The SmartCode server is older than this app. Update it to use the access help."))
            }
            SCSection {
                Text("Choose who cannot sign in any more. You create a one-time link and send it to that person.").font(.footnote)
            }
            if !stuck.isEmpty {
                SCSection { ForEach(stuck) { row($0, api) } } header: { Text("Something is blocking access") }
            }
            if !rest.isEmpty {
                SCSection { ForEach(rest) { row($0, api) } } header: { Text("All other accounts") }
            }
            if testers != nil, all.isEmpty { Text("No accounts found.").foregroundStyle(.secondary) }
        }
        .overlay { if testers == nil && error == nil { ProgressView() } }
        .scScreen()
        .searchable(text: $query, prompt: String(localized: "E-mail, user name or name"))
        .refreshable { await load(api) }
        .task(id: query) {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
            if !Task.isCancelled { await load(api) }
        }
    }

    private func row(_ t: BetaTester, _ api: BetaAdminAPI) -> some View {
        NavigationLink { AccessHelpDetailView(tester: t, showsBetaAccess: true) { await load(api) } } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(t.displayName).font(.body.weight(.semibold))
                Text(t.email).font(.caption).foregroundStyle(.secondary)
                ForEach(t.accessProblems, id: \.self) { p in
                    Label(p, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .accessibilityIdentifier("accessHelp-\(t.username)")
    }

    private func load(_ api: BetaAdminAPI) async {
        let asked = query
        do {
            let list = try await api.testers(query: asked)
            if asked == query { testers = list; error = nil }
        } catch is CancellationError {
        } catch { if asked == query && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

struct AccessHelpDetailView: View {
    @Environment(AppState.self) private var app
    @State var tester: BetaTester
    /// Opened from the tester's own page, the way back there is the back button.
    var showsBetaAccess: Bool
    var changed: () async -> Void
    @State private var created: CreatedLink?
    @State private var working = false
    @State private var info: String?
    @State private var error: String?

    struct CreatedLink: Identifiable { let id = UUID(); var action: AccessHelpAction; var link: AccessHelpLink }

    var body: some View {
        let api = BetaAdminAPI(sync: app.sync)
        Form {
            if let error { SCSection { ErrorBanner(message: error) } }
            if let info { SCSection { Label(info, systemImage: "checkmark.circle").foregroundStyle(.green) } }
            SCSection {
                LabeledContent(String(localized: "E-mail")) { Text(tester.email).textSelection(.enabled) }
                if let v = tester.emailVerified { LabeledContent(String(localized: "E-mail confirmed"), value: v ? String(localized: "Yes") : String(localized: "No")) }
                LabeledContent(String(localized: "Sign-in"), value: tester.signIn.joined(separator: ", ").ifEmpty("—"))
                if let t = tester.twoFactor { LabeledContent(String(localized: "Two-factor sign-in"), value: t ? String(localized: "On") : String(localized: "Off")) }
                LabeledContent(String(localized: "Last active"), value: BetaText.date(tester.lastSeenAt))
                ForEach(tester.accessProblems, id: \.self) { Label($0, systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
            }
            SCSection {
                Button(String(localized: "Create link for a new password")) { link(api, .password) }.accessibilityIdentifier("helpPasswordLink")
                Button(String(localized: "Send link by e-mail")) { mail(api, .password) }
            } header: { Text("Password forgotten") } footer: { Text("Signs the person out everywhere once the new password is set.") }
            SCSection {
                Button(String(localized: "Create link for a new e-mail address")) { link(api, .email) }.accessibilityIdentifier("helpEmailLink")
                if tester.emailVerified == false {
                    Button(String(localized: "Send confirmation e-mail again")) { mail(api, .verify) }
                }
            } header: { Text("E-mail lost or wrong") } footer: { Text("The person enters the new address and confirms it there. Until then nothing changes.") }
            if tester.twoFactor == true {
                SCSection {
                    Button(String(localized: "Create link to switch off two-factor sign-in")) { link(api, .twoFactor) }
                } header: { Text("Second device lost") } footer: { Text("The person needs their password for this. If that is lost as well, start with a new password.") }
            }
            SCSection {
                if tester.isLoginLocked {
                    Button(String(localized: "Lift sign-in lock")) { run(String(localized: "The sign-in lock is lifted.")) { try await api.help(tester.userId, .unlock) } }
                }
                Button(String(localized: "End all sessions")) { run(String(localized: "Signed out on all devices.")) { try await api.endSessions(tester.userId) } }
                Button(String(localized: "Make open links invalid")) { run(String(localized: "Open links no longer work.")) { try await api.help(tester.userId, .revokeLinks) } }
                if showsBetaAccess {
                    NavigationLink(String(localized: "Change beta access")) { BetaTesterDetailView(tester: tester, showsHelp: false) { await reload(api) } }
                }
            } header: { Text("More") } footer: { Text("Every step is recorded in the server's audit log, without the link itself.") }
        }
        .disabled(working)
        .scScreen()
        .navigationTitle(tester.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $created) { c in NavigationStack { AccessHelpLinkView(name: tester.displayName, action: c.action, link: c.link) } }
    }

    private func link(_ api: BetaAdminAPI, _ action: AccessHelpAction) {
        run(nil) { created = CreatedLink(action: action, link: try await api.helpLink(tester.userId, action)) }
    }

    private func mail(_ api: BetaAdminAPI, _ action: AccessHelpAction) {
        run(String(localized: "E-mail sent to \(tester.email).")) { try await api.help(tester.userId, action, mail: true) }
    }

    private func run(_ message: String?, _ work: @escaping () async throws -> Void) {
        working = true; info = nil; error = nil
        Task {
            do { try await work(); info = message; await reload(BetaAdminAPI(sync: app.sync)) } catch { self.error = error.localizedDescription }
            working = false
        }
    }

    private func reload(_ api: BetaAdminAPI) async {
        if let fresh = try? await api.testers(query: tester.email).first(where: { $0.userId == tester.userId }) { tester = fresh }
        await changed()
    }
}

/// The new link, shown once.
struct AccessHelpLinkView: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let action: AccessHelpAction
    let link: AccessHelpLink
    @State private var copied = false

    private var expires: Date? { AccountDates.parse(link.expiresAt) }

    var body: some View {
        Form {
            SCSection {
                Label(String(localized: "Send this link only to \(name). Whoever has it can change the account."), systemImage: "exclamationmark.shield")
                    .font(.footnote).foregroundStyle(.orange)
            }
            SCSection {
                Text(link.url).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).accessibilityIdentifier("helpLinkText")
                Button {
                    // The link leaves the clipboard when it expires.
                    UIPasteboard.general.setItems([["public.utf8-plain-text": link.url]], options: expires.map { [.expirationDate: $0] } ?? [:])
                    copied = true
                } label: { Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc") }
                ShareLink(item: message) { Label(String(localized: "Share"), systemImage: "square.and.arrow.up") }
            } header: { Text(action.linkTitle) } footer: {
                if let expires { Text("Works once, until \(expires.formatted(date: .omitted, time: .shortened)). The link is only shown now; you can create a new one at any time.") }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "One-time link"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        .interactiveDismissDisabled()
    }

    private var message: String {
        let time = expires?.formatted(date: .omitted, time: .shortened) ?? "—"
        return switch action {
        case .email: String(localized: "Here is your link to enter a new e-mail address for SmartCode. It works once, until \(time):") + "\n" + link.url
        case .twoFactor: String(localized: "Here is your link to switch off two-factor sign-in for SmartCode. It works once, until \(time):") + "\n" + link.url
        default: String(localized: "Here is your link to set a new password for SmartCode. It works once, until \(time):") + "\n" + link.url
        }
    }
}
