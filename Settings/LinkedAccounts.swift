import SwiftUI
import AuthenticationServices
import CryptoKit
import SmartCodeKit

// MARK: - Models (server: /v1/identities)

struct LinkedAccounts: Decodable, Equatable {
    struct Permissions: Decodable, Equatable { var repositories: Bool; var servers: Bool }
    struct Account: Decodable, Equatable {
        var provider: String
        var email: String?
        var displayName: String?
        var username: String?
        var avatarUrl: String?
        var linkedAt: String
        var lastLoginAt: String?
        var needsReauth: Bool
        var privateRelay: Bool
        var permissions: Permissions
    }
    struct Provider: Decodable, Equatable, Identifiable { var id: String; var name: String; var configured: Bool; var account: Account? }
    struct Password: Decodable, Equatable { var set: Bool; var email: String }
    var providers: [Provider]
    var password: Password
    var preferred: String?
    var methods: Int
}

struct GitHubRepo: Decodable, Identifiable, Hashable {
    var fullName: String
    var isPrivate: Bool
    var description: String?
    var defaultBranch: String
    var updatedAt: String
    var htmlUrl: String
    var language: String?
    var id: String { fullName }
    enum CodingKeys: String, CodingKey { case fullName, isPrivate = "private", description, defaultBranch, updatedAt, htmlUrl, language }
}

struct GitHubContents: Decodable {
    struct Entry: Decodable, Identifiable, Hashable { var name: String; var path: String; var type: String; var size: Int?; var id: String { path } }
    var kind: String
    var entries: [Entry]?
    var path: String?
    var size: Int?
    var text: String?
}

struct DiscordGuild: Decodable, Identifiable { var id: String; var name: String; var owner: Bool; var iconUrl: String? }

struct AuthProviderSetup: Decodable {
    struct Item: Decodable, Identifiable {
        var id: String; var name: String; var configured: Bool; var source: String?
        var clientId: String?; var secret: String?; var redirectUri: String?; var updatedAt: String?
    }
    var providers: [Item]
    var vault: Bool
}

// MARK: - Server calls

extension SyncService {
    /// UI tests only: shown instead of the server's answer (`-seed-linked-accounts`).
    @MainActor static var demoLinkedAccounts: LinkedAccounts?

    private func decoded<T: Decodable>(_ path: String, method: String = "GET", json: [String: Any?]? = nil) async throws -> T {
        let data = try json.map { try JSONSerialization.data(withJSONObject: $0.mapValues { $0 ?? NSNull() }) }
        return try JSONDecoder().decode(T.self, from: try await authedData(path, method: method, data: data))
    }
    private struct Done: Decodable { var ok: Bool? }

    func linkedAccounts() async throws -> LinkedAccounts {
        if let demo = Self.demoLinkedAccounts { return demo }
        return try await decoded("/v1/identities")
    }

    /// Connects a provider to the signed-in account: a one-time link ticket from the server opens the
    /// provider's own page; the provider confirms the account. `intent` asks for extra permissions.
    func linkProvider(_ provider: String, intent: String = "link", using web: WebAuthSession) async throws {
        struct Ticket: Decodable { var url: String }
        let ticket: Ticket = try await decoded("/v1/identities/\(provider)/ticket", method: "POST", json: ["intent": intent])
        guard let url = URL(string: ticket.url) else { throw ServerError(status: 0, message: Self.providerError("provider", provider: provider), canReset: false) }
        let items = try await webCallback(url, using: web)
        if let error = items.first(where: { $0.name == "error" })?.value {
            throw ServerError(status: 409, message: Self.providerError(error, provider: provider), reason: error, canReset: false)
        }
        if let code = items.first(where: { $0.name == "link_code" })?.value {
            // Only the signed-in app that started this can complete it (nobody can slip in a foreign account).
            let _: Done = try await decoded("/v1/identities/link/confirm", method: "POST", json: ["code": code])
        } else if !items.contains(where: { $0.name == "linked" }) {   // "linked": server before the hardening
            throw ServerError(status: 400, message: Self.providerError("provider", provider: provider), canReset: false)
        }
        await AuditLog.shared.record("account.link", provider)
    }

    func linkApple(identityToken: String, nonce: String, fullName: String?) async throws {
        let _: Done = try await decoded("/v1/identities/apple/link", method: "POST",
                                        json: ["identityToken": identityToken, "nonce": nonce, "fullName": fullName])
        await AuditLog.shared.record("account.link", "apple")
    }

    func unlinkProvider(_ provider: String) async throws {
        let _: Done = try await decoded("/v1/identities/\(provider)", method: "DELETE")
        await AuditLog.shared.record("account.unlink", provider)
    }

    /// "ok", "signin" (checked at every sign-in), "reauth" or "not_linked".
    func checkProvider(_ provider: String) async throws -> String {
        struct R: Decodable { var status: String }
        let r: R = try await decoded("/v1/identities/\(provider)/check", method: "POST")
        return r.status
    }

    func setPreferredSignIn(_ method: String?) async throws {
        let _: Done = try await decoded("/v1/identities/preferred", method: "PUT", json: ["method": method])
    }

    func githubRepos(page: Int = 1) async throws -> [GitHubRepo] {
        struct R: Decodable { var repos: [GitHubRepo] }
        let r: R = try await decoded("/v1/github/repos?page=\(page)")
        return r.repos
    }

    func githubContents(_ repo: String, path: String) async throws -> GitHubContents {
        let p = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#"))) ?? ""
        return try await decoded("/v1/github/repos/\(repo)/contents?path=\(p)")
    }

    func discordGuilds() async throws -> [DiscordGuild] {
        struct R: Decodable { var guilds: [DiscordGuild] }
        let r: R = try await decoded("/v1/discord/guilds")
        return r.guilds
    }

    /// Provider setup; only the instance owner gets an answer (403 otherwise).
    func authProviderSetup() async throws -> AuthProviderSetup { try await AdminConfirmation.watch { try await decoded("/v1/admin/auth-providers") } }

    func saveAuthProvider(_ id: String, clientId: String, clientSecret: String?) async throws {
        let _: Done = try await decoded("/v1/admin/auth-providers/\(id)", method: "PUT", json: ["clientId": clientId, "clientSecret": clientSecret])
        await loadStatus()
    }

    func removeAuthProvider(_ id: String) async throws {
        let _: Done = try await decoded("/v1/admin/auth-providers/\(id)", method: "DELETE")
        await loadStatus()
    }
}

// MARK: - Sign in with Apple

/// Native "Sign in with Apple" (Face ID / Touch ID, "Hide My Email"). Needs the Sign in with Apple
/// capability, which only an app signed with a paid Apple Developer account has – until then the
/// button is not shown (`SmartCodeSignInWithApple` in Info.plist).
@MainActor
final class AppleSignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    static var isAvailable: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "SmartCodeSignInWithApple") as? String)?.uppercased() == "YES"
    }

    struct Credential { var identityToken: String; var nonce: String; var fullName: String? }
    private var continuation: CheckedContinuation<Credential, Error>?
    private var nonce = ""

    func start() async throws -> Credential {
        nonce = Self.randomNonce()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        return try await withCheckedThrowingContinuation { c in
            continuation = c
            controller.performRequests()
        }
    }

    static func randomNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        MainActor.assumeIsolated {
            guard let c = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = c.identityToken, let token = String(data: data, encoding: .utf8) else {
                continuation?.resume(throwing: SyncService.ServerError(status: 400, message: SyncService.providerError("provider", provider: "apple"), canReset: false))
                continuation = nil
                return
            }
            let name = c.fullName.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
            continuation?.resume(returning: Credential(identityToken: token, nonce: nonce, fullName: name?.isEmpty == true ? nil : name))
            continuation = nil
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        MainActor.assumeIsolated {
            if let e = error as? ASAuthorizationError, e.code == .canceled { continuation?.resume(throwing: CancellationError()) }
            else { continuation?.resume(throwing: error) }
            continuation = nil
        }
    }

    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }
}

// MARK: - Provider marks

/// The providers' official marks, as their sign-in guidelines ask for (never SmartCode's own icon).
struct ProviderMark: View {
    let provider: String
    var size: CGFloat = 20
    @Environment(\.appTheme) private var theme

    var body: some View {
        Group {
            switch provider {
            case "apple":
                Image(systemName: "apple.logo").font(.system(size: size * 0.92, weight: .medium))
                    .foregroundStyle(theme.textPrimary ?? Color.primary)
            case "google":
                ZStack {
                    ForEach(0..<4, id: \.self) { i in
                        MarkShape(part: .google(i)).fill(Color(hex: ProviderMarkPaths.googleColors[i]))
                    }
                }
            case "discord":
                MarkShape(part: .discord).fill(Color(hex: ProviderMarkPaths.discordColor), style: FillStyle(eoFill: true))
            case "github":
                MarkShape(part: .github).fill(theme.textPrimary ?? Color.primary, style: FillStyle(eoFill: true))
            case "password":
                Image(systemName: "envelope.fill").font(.system(size: size * 0.8)).foregroundStyle(theme.textSecondary)
            default:
                Image(systemName: "person.crop.circle").font(.system(size: size * 0.9))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct MarkShape: Shape {
    enum Part: Sendable { case google(Int), discord, github }
    let part: Part

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch part {
        case .google(let i):
            switch i {
            case 0: ProviderMarkPaths.google0(&p)
            case 1: ProviderMarkPaths.google1(&p)
            case 2: ProviderMarkPaths.google2(&p)
            default: ProviderMarkPaths.google3(&p)
            }
        case .discord: ProviderMarkPaths.discord0(&p)
        case .github: ProviderMarkPaths.github0(&p)
        }
        let side = min(rect.width, rect.height)
        return p.applying(CGAffineTransform(scaleX: side, y: side)
            .concatenating(CGAffineTransform(translationX: rect.minX + (rect.width - side) / 2, y: rect.minY + (rect.height - side) / 2)))
    }
}

// MARK: - Sign-in buttons (sign-in and registration screen)

/// One button per provider the server really offers. Apple uses Apple's own button.
struct ProviderSignInButtons: View {
    let register: Bool
    let disabled: Bool
    let onWeb: (String) -> Void
    let onApple: () -> Void
    @Environment(AppState.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appTheme) private var theme

    static let order = ["apple", "google", "github", "discord"]

    func offered(_ status: SyncService.Status?) -> [String] {
        guard let p = status?.providers else { return [] }
        return Self.order.filter { p.offers($0) && ($0 != "apple" || AppleSignIn.isAvailable) }
    }

    var body: some View {
        let list = offered(app.sync.serverStatus)
        if !list.isEmpty {
            HStack {
                Rectangle().fill(theme.hairline).frame(height: 1)
                Text("or").font(.footnote).foregroundStyle(theme.textSecondary)
                Rectangle().fill(theme.hairline).frame(height: 1)
            }
            .padding(.vertical, DS.Spacing.xs)
            VStack(spacing: 10) {
                ForEach(list, id: \.self) { id in
                    if id == "apple" {
                        SignInWithAppleButton(register ? .signUp : .signIn, onRequest: { _ in }, onCompletion: { _ in })
                            .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                            .frame(height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            // The request runs through AppleSignIn (nonce for the server); the button only starts it.
                            .overlay(Color.clear.contentShape(Rectangle()).onTapGesture { if !disabled { onApple() } })
                            .accessibilityIdentifier("appleButton")
                    } else {
                        Button { onWeb(id) } label: {
                            HStack(spacing: 10) {
                                ProviderMark(provider: id, size: 20)
                                Text(title(id)).fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.hairline, lineWidth: 1))
                        }
                        .foregroundStyle(theme.textPrimary ?? Color.primary)
                        .disabled(disabled)
                        .accessibilityIdentifier("\(id)Button")
                    }
                }
            }
        }
    }

    private func title(_ id: String) -> String {
        let name = SyncService.providerName(id)
        return register ? String(localized: "Sign up with \(name)") : String(localized: "Sign in with \(name)")
    }
}

// MARK: - Settings › Linked Accounts

struct LinkedAccountsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var data: LinkedAccounts?
    @State private var loading = false
    @State private var busy: String?
    @State private var message: String?
    @State private var messageIsError = false
    @State private var confirmRemove: LinkedAccounts.Provider?
    @State private var isOwner = false
    @State private var webAuth = WebAuthSession()
    @State private var apple = AppleSignIn()

    var body: some View {
        Form {
            if let message {
                SCSection {
                    Label(message, systemImage: messageIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(messageIsError ? Color.orange : Color.green)
                        .accessibilityIdentifier("linkedAccountsMessage")
                }
            }
            if let data {
                SCSection {
                    ForEach(data.providers.filter { $0.account != nil }) { p in providerRow(p, data) }
                    passwordRow(data)
                } header: { Text("Connected") } footer: {
                    Text("You can sign in to the same SmartCode account with every connected method – chats, projects, keys and settings stay the same.")
                }
                let open = data.providers.filter { $0.account == nil }
                if !open.isEmpty {
                    SCSection {
                        ForEach(open) { p in providerRow(p, data) }
                    } header: { Text("Not connected") } footer: {
                        Text("Connecting opens the provider's own sign-in page. Accounts are never linked just because the e-mail address matches.")
                    }
                }
                featureSections(data)
                if isOwner {
                    SCSection {
                        NavigationLink { AuthProviderSetupView() } label: {
                            Label(String(localized: "Set up sign-in providers"), systemImage: "key.horizontal")
                        }
                        .accessibilityIdentifier("providerSetupLink")
                    } footer: { Text("Only you as the owner of this server see this.") }
                }
            } else if loading {
                SCSection { HStack { ProgressView(); Text("Loading…").foregroundStyle(theme.textSecondary) } }
            } else if !app.sync.isSignedIn && SyncService.demoLinkedAccounts == nil {
                SCSection { Text("Sign in to your SmartCode account to connect other sign-in methods.").foregroundStyle(theme.textSecondary) }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Linked Accounts"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .animation(AnimationManager.reduceMotion ? nil : .easeInOut(duration: 0.25), value: data)
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible, presenting: confirmRemove) { p in
            Button(String(localized: "Remove link"), role: .destructive) { remove(p) }
        } message: { p in
            Text("Your SmartCode account and your \(p.name) account stay as they are. You just can no longer sign in with \(p.name).")
        }
    }

    private var confirmTitle: String {
        String(localized: "Remove \(confirmRemove?.name ?? "") link?")
    }

    // MARK: Rows

    @ViewBuilder
    private func providerRow(_ p: LinkedAccounts.Provider, _ data: LinkedAccounts) -> some View {
        let a = p.account
        HStack(alignment: .center, spacing: DS.Spacing.m) {
            ZStack(alignment: .bottomTrailing) {
                if let s = a?.avatarUrl, let url = URL(string: s) {
                    AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { theme.surfaceRaised }
                        .frame(width: 40, height: 40).clipShape(Circle())
                    ProviderMark(provider: p.id, size: 16)
                        .padding(2).background(theme.surface, in: Circle()).offset(x: 4, y: 4)
                } else {
                    ProviderMark(provider: p.id, size: 26).frame(width: 40, height: 40)
                        .background(theme.surfaceRaised, in: Circle())
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(p.name).font(.body.weight(.semibold))
                    if data.preferred == p.id { Image(systemName: "star.fill").font(.caption2).foregroundStyle(theme.accent).accessibilityLabel(String(localized: "Preferred")) }
                }
                if let a {
                    if let n = a.username ?? a.displayName { Text(n).font(.subheadline).foregroundStyle(theme.textSecondary).lineLimit(1) }
                    if let e = a.email { Text(a.privateRelay ? String(localized: "\(e) (hidden by Apple)") : e).font(.caption).foregroundStyle(theme.textSecondary).lineLimit(1) }
                    Text(dates(a)).font(.caption2).foregroundStyle(theme.textTertiary)
                } else if !p.configured {
                    Text("Not set up on the server yet").font(.caption).foregroundStyle(theme.textTertiary)
                }
            }
            Spacer(minLength: 8)
            if busy == p.id { ProgressView() } else { status(p) }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .contextMenu { if a != nil { actions(p, data) } }
        .swipeActions(edge: .trailing) {
            if a != nil { Button(String(localized: "Remove"), role: .destructive) { confirmRemove = p }.tint(.red) }
        }
        .accessibilityElement(children: a != nil ? .combine : .contain)
        .accessibilityIdentifier("linked-\(p.id)")
        .overlay(alignment: .trailing) {
            // Tap target for the actions menu / connect button.
            if a != nil {
                Menu { actions(p, data) } label: { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func status(_ p: LinkedAccounts.Provider) -> some View {
        if let a = p.account {
            if a.needsReauth {
                Label(String(localized: "Sign in again"), systemImage: "exclamationmark.circle.fill").labelStyle(.titleAndIcon)
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            } else {
                Label(String(localized: "Connected"), systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.green)
            }
        } else if p.configured && (p.id != "apple" || AppleSignIn.isAvailable) {
            Button(String(localized: "Connect")) { connect(p.id) }
                .buttonStyle(.bordered).controlSize(.small).tint(theme.controlTint)
                .disabled(busy != nil)
                .accessibilityIdentifier("connect-\(p.id)")
        } else {
            Text("Unavailable").font(.caption).foregroundStyle(theme.textTertiary)
        }
    }

    @ViewBuilder
    private func actions(_ p: LinkedAccounts.Provider, _ data: LinkedAccounts) -> some View {
        Button { check(p.id) } label: { Label(String(localized: "Check connection"), systemImage: "checkmark.shield") }
        if p.id != "apple" {
            Button { connect(p.id, reauth: true) } label: { Label(String(localized: "Sign in again"), systemImage: "arrow.clockwise") }
        }
        Button { check(p.id, refreshOnly: true) } label: { Label(String(localized: "Update account info"), systemImage: "person.crop.circle.badge.checkmark") }
        if data.preferred != p.id {
            Button { setPreferred(p.id) } label: { Label(String(localized: "Use as preferred sign-in"), systemImage: "star") }
        }
        Divider()
        Button(role: .destructive) { confirmRemove = p } label: { Label(String(localized: "Remove link"), systemImage: "minus.circle") }
            .disabled(data.methods <= 1)
    }

    @ViewBuilder
    private func passwordRow(_ data: LinkedAccounts) -> some View {
        HStack(spacing: DS.Spacing.m) {
            ProviderMark(provider: "password", size: 22).frame(width: 40, height: 40).background(theme.surfaceRaised, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("E-mail & password").font(.body.weight(.semibold))
                    if data.preferred == "password" { Image(systemName: "star.fill").font(.caption2).foregroundStyle(theme.accent) }
                }
                Text(data.password.email).font(.caption).foregroundStyle(theme.textSecondary).lineLimit(1)
            }
            Spacer()
            if data.password.set {
                Menu {
                    if data.preferred != "password" { Button(String(localized: "Use as preferred sign-in")) { setPreferred("password") } }
                } label: { Label(String(localized: "Set"), systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.green) }
            } else {
                Button(String(localized: "Set password")) { sendPasswordMail(data.password.email) }
                    .buttonStyle(.bordered).controlSize(.small).tint(theme.controlTint)
                    .disabled(busy != nil)
            }
        }
        .accessibilityIdentifier("linked-password")
    }

    @ViewBuilder
    private func featureSections(_ data: LinkedAccounts) -> some View {
        if let gh = data.providers.first(where: { $0.id == "github" })?.account {
            SCSection {
                if gh.permissions.repositories {
                    NavigationLink { GitHubReposView() } label: { Label(String(localized: "Repositories"), systemImage: "folder") }
                } else {
                    Button { connect("github", intent: "repo") } label: { Label(String(localized: "Allow repository access"), systemImage: "lock.open") }
                        .disabled(busy != nil)
                }
            } header: { Text("GitHub for coding") } footer: {
                Text("Separate permission for reading your repositories (public and private). Signing in with GitHub does not need it.")
            }
        }
        if let dc = data.providers.first(where: { $0.id == "discord" })?.account {
            SCSection {
                if dc.permissions.servers {
                    NavigationLink { DiscordGuildsView() } label: { Label(String(localized: "My Discord servers"), systemImage: "person.3") }
                } else {
                    Button { connect("discord", intent: "guilds") } label: { Label(String(localized: "Allow showing my servers"), systemImage: "lock.open") }
                        .disabled(busy != nil)
                }
            } header: { Text("Discord") } footer: {
                Text("Official Discord access only – no self-bots and no user tokens for automation.")
            }
        }
    }

    private func dates(_ a: LinkedAccounts.Account) -> String {
        let linked = AccountDates.parse(a.linkedAt)?.formatted(date: .abbreviated, time: .omitted) ?? "–"
        let last = a.lastLoginAt.flatMap(AccountDates.parse)?.formatted(date: .abbreviated, time: .shortened)
        return last.map { String(localized: "Linked \(linked) · last sign-in \($0)") } ?? String(localized: "Linked \(linked)")
    }

    // MARK: Actions

    private func load() async {
        loading = data == nil
        defer { loading = false }
        do {
            data = try await app.sync.linkedAccounts()
            if SyncService.demoLinkedAccounts == nil { isOwner = app.beta.isOwner }
        } catch let e as SyncService.ServerError where e.status == 404 {
            // The route does not exist: the SmartCode server runs an older version than this app.
            message = String(localized: "The SmartCode server runs an older version without linked accounts. It has to be updated (deploy) – then Apple, Google, GitHub, Discord and e-mail appear here.")
            messageIsError = true
        } catch { show(error) }
    }

    private func perform(_ id: String, _ work: @escaping () async throws -> String?) {
        guard busy == nil else { return }
        busy = id
        message = nil
        Task {
            defer { busy = nil }
            do {
                if let ok = try await work() { message = ok; messageIsError = false; Haptics.success() }
                await load()
            } catch is CancellationError {
            } catch { show(error) }
        }
    }

    private func connect(_ id: String, intent: String = "link", reauth: Bool = false) {
        let name = SyncService.providerName(id)
        perform(id) {
            if id == "apple" {
                let c = try await apple.start()
                try await app.sync.linkApple(identityToken: c.identityToken, nonce: c.nonce, fullName: c.fullName)
            } else {
                try await app.sync.linkProvider(id, intent: intent, using: webAuth)
            }
            return intent == "repo" ? String(localized: "GitHub repository access is allowed.")
                : intent == "guilds" ? String(localized: "Discord servers can be shown now.")
                : reauth ? String(localized: "\(name) is connected again.") : String(localized: "\(name) is now connected.")
        }
    }

    private func check(_ id: String, refreshOnly: Bool = false) {
        let name = SyncService.providerName(id)
        perform(id) {
            switch try await app.sync.checkProvider(id) {
            case "ok": return refreshOnly ? String(localized: "Account info updated.") : String(localized: "The connection to \(name) works.")
            case "signin": return String(localized: "\(name) is confirmed at every sign-in – nothing is stored for it on the server.")
            default: throw SyncService.ServerError(status: 401, message: String(localized: "\(name) needs a new sign-in. Choose “Sign in again”."), canReset: false)
            }
        }
    }

    private func remove(_ p: LinkedAccounts.Provider) {
        perform(p.id) {
            try await app.sync.unlinkProvider(p.id)
            return String(localized: "\(p.name) is no longer linked.")
        }
    }

    private func setPreferred(_ method: String) {
        perform(method) {
            try await app.sync.setPreferredSignIn(method)
            return String(localized: "Preferred sign-in saved.")
        }
    }

    private func sendPasswordMail(_ email: String) {
        perform("password") {
            try await app.sync.requestPasswordReset(email: email)
            return String(localized: "We sent you an e-mail to set a password.")
        }
    }

    private func show(_ e: Error) {
        message = (e as? SyncService.ServerError)?.message ?? String(localized: "No connection to the SmartCode server. Check your internet connection and try again.")
        messageIsError = true
        Haptics.warning()
    }
}

// MARK: - GitHub repositories (read)

struct GitHubReposView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var repos: [GitHubRepo] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.orange) }
            ForEach(repos) { r in
                NavigationLink { GitHubFolderView(repo: r.fullName, path: "") } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(r.fullName).font(.body.weight(.medium)).lineLimit(1)
                            if r.isPrivate { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(theme.textSecondary) }
                        }
                        if let d = r.description, !d.isEmpty { Text(d).font(.caption).foregroundStyle(theme.textSecondary).lineLimit(2) }
                        if let l = r.language { Text(l).font(.caption2).foregroundStyle(theme.textTertiary) }
                    }
                }
                .listRowBackground(theme.surface)
            }
        }
        .scScreen()
        .overlay { if loading && repos.isEmpty { ProgressView() } }
        .navigationTitle(String(localized: "Repositories"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { repos = try await app.sync.githubRepos() } catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
            loading = false
        }
    }
}

struct GitHubFolderView: View {
    let repo: String
    let path: String
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var contents: GitHubContents?
    @State private var error: String?

    var body: some View {
        Group {
            if let c = contents, c.kind == "file" {
                ScrollView([.vertical, .horizontal]) {
                    Text(c.text ?? String(localized: "This file is too large or not text."))
                        .font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding()
                }
                .background(theme.pageBackground)
            } else {
                List {
                    if let error { Text(error).foregroundStyle(.orange) }
                    ForEach((contents?.entries ?? []).sorted { ($0.type == "dir" ? 0 : 1, $0.name) < ($1.type == "dir" ? 0 : 1, $1.name) }) { e in
                        NavigationLink { GitHubFolderView(repo: repo, path: e.path) } label: {
                            Label(e.name, systemImage: e.type == "dir" ? "folder" : "doc.text")
                        }
                        .listRowBackground(theme.surface)
                    }
                }
                .scScreen()
                .overlay { if contents == nil && error == nil { ProgressView() } }
            }
        }
        .navigationTitle(path.isEmpty ? repo : (path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { contents = try await app.sync.githubContents(repo, path: path) } catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
        }
    }
}

// MARK: - Discord servers

struct DiscordGuildsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var guilds: [DiscordGuild] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.orange) }
            ForEach(guilds) { g in
                HStack(spacing: DS.Spacing.m) {
                    if let s = g.iconUrl, let url = URL(string: s) {
                        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { theme.surfaceRaised }
                            .frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    } else {
                        Text(String(g.name.prefix(1))).font(.headline).frame(width: 32, height: 32)
                            .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    Text(g.name).lineLimit(1)
                    Spacer()
                    if g.owner { Text("Owner").font(.caption).foregroundStyle(theme.textSecondary) }
                }
                .listRowBackground(theme.surface)
            }
        }
        .scScreen()
        .overlay { if loading && guilds.isEmpty { ProgressView() } }
        .navigationTitle(String(localized: "My Discord servers"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { guilds = try await app.sync.discordGuilds() } catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
            loading = false
        }
    }
}

// MARK: - Provider setup (instance owner)

struct AuthProviderSetupView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var setup: AuthProviderSetup?
    @State private var error: String?

    var body: some View {
        Form {
            if let error { SCSection { Text(error).foregroundStyle(.orange) } }
            if let setup {
                if !setup.vault { SCSection { Text("The Secure Vault is not active on the server – credentials cannot be stored.").foregroundStyle(.orange) } }
                ForEach(setup.providers) { p in
                    SCSection {
                        NavigationLink { AuthProviderEditView(item: p) { Task { await load() } } } label: {
                            HStack(spacing: DS.Spacing.m) {
                                ProviderMark(provider: p.id, size: 22)
                                Text(p.name)
                                Spacer()
                                Text(p.configured ? (p.source == "env" ? String(localized: "Server file") : String(localized: "Set up")) : String(localized: "Not set up"))
                                    .font(.caption).foregroundStyle(p.configured ? Color.green : theme.textTertiary)
                            }
                        }
                    }
                }
            } else if error == nil {
                SCSection { ProgressView() }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Sign-in providers"))
        .navigationBarTitleDisplayMode(.inline)
        .adminConfirmation { await load() }
        .task { await load() }
    }

    private func load() async {
        do { setup = try await app.sync.authProviderSetup(); error = nil } catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
    }
}

struct AuthProviderEditView: View {
    let item: AuthProviderSetup.Item
    let onSaved: () -> Void
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var clientId = ""
    @State private var secret = ""
    @State private var saving = false
    @State private var error: String?
    @State private var confirmRemove = false

    var body: some View {
        Form {
            SCSection {
                Text(guide).font(.subheadline)
                if let uri = item.redirectUri {
                    LabeledContent(String(localized: "Callback URL")) {
                        Text(uri).font(.caption.monospaced()).textSelection(.enabled).multilineTextAlignment(.trailing)
                    }
                    Button { UIPasteboard.general.string = uri; Haptics.success() } label: { Label(String(localized: "Copy callback URL"), systemImage: "doc.on.doc") }
                }
            } header: { Text("At \(item.name)") }
            if item.source == "env" {
                SCSection { Text("Set in the server file /etc/smartcode/.env – change it there.").foregroundStyle(theme.textSecondary) }
            } else {
                SCSection {
                    TextField(item.id == "apple" ? String(localized: "Bundle ID (app.smartcode.ios)") : String(localized: "Client ID"), text: $clientId)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if item.id != "apple" {
                        SecureField(item.secret.map { String(localized: "Client secret (stored: \($0))") } ?? String(localized: "Client secret"), text: $secret)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    if let error { Text(error).font(.caption).foregroundStyle(.orange) }
                    Button { save() } label: { if saving { ProgressView() } else { Text("Save") } }
                        .disabled(saving || clientId.trimmingCharacters(in: .whitespaces).isEmpty || (item.id != "apple" && secret.isEmpty))
                } header: { Text("Credentials") } footer: {
                    Text("The secret is encrypted on the server (Secure Vault) and never shown again – only its first and last characters.")
                }
                if item.configured {
                    SCSection {
                        Button(String(localized: "Remove credentials"), role: .destructive) { confirmRemove = true }
                    } footer: { Text("Linked accounts stay, but nobody can sign in with \(item.name) until it is set up again.") }
                }
            }
        }
        .scScreen()
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { clientId = item.clientId ?? "" }
        .confirmationDialog(String(localized: "Remove \(item.name) credentials?"), isPresented: $confirmRemove, titleVisibility: .visible) {
            Button(String(localized: "Remove"), role: .destructive) {
                Task { try? await app.sync.removeAuthProvider(item.id); onSaved(); dismiss() }
            }
        }
    }

    private var guide: String {
        switch item.id {
        case "github": String(localized: "github.com › Settings › Developer settings › OAuth Apps › New OAuth App. Homepage: https://api.aloune.com, Authorization callback URL: the URL below. Then “Generate a new client secret”.")
        case "discord": String(localized: "discord.com/developers/applications › New Application › OAuth2. Add the URL below under Redirects and copy Client ID and Client Secret.")
        case "google": String(localized: "Google Cloud Console › APIs & Services › Credentials › OAuth client ID (Web application). Add the URL below as an authorised redirect URI.")
        default: String(localized: "Needs a paid Apple Developer account: the app must be signed with the “Sign in with Apple” capability. Enter the app's bundle ID here.")
        }
    }

    private func save() {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                try await app.sync.saveAuthProvider(item.id, clientId: clientId.trimmingCharacters(in: .whitespaces),
                                                     clientSecret: item.id == "apple" ? nil : secret.trimmingCharacters(in: .whitespaces))
                secret = ""
                Haptics.success()
                onSaved()
                dismiss()
            } catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
        }
    }
}
