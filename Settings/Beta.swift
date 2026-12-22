import SwiftUI
import PhotosUI
import SmartCodeKit

// MARK: - Models (server: Backend/src/betaRoutes.ts)

struct BetaAccess: Codable, Equatable {
    var status: String
    var expiresAt: String?
    var grantedAt: String?
    var label: String?
    var expires: Date? { expiresAt.flatMap(AccountDates.parse) }
}

struct BetaMaintenance: Codable, Equatable {
    var enabled: Bool; var message: String; var until: String?
    private enum CodingKeys: String, CodingKey { case enabled, message, until }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled); try c.encode(message, forKey: .message); try c.encode(until, forKey: .until)
    }
}
struct BetaVersions: Codable, Equatable {
    var minimum: Int?; var recommended: Int?; var latest: Int?; var notes: String; var critical: Bool
    private enum CodingKeys: String, CodingKey { case minimum, recommended, latest, notes, critical }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(minimum, forKey: .minimum); try c.encode(recommended, forKey: .recommended); try c.encode(latest, forKey: .latest)
        try c.encode(notes, forKey: .notes); try c.encode(critical, forKey: .critical)
    }
}
struct BetaLimits: Codable, Equatable { var jobsPerDay: Int; var parallelJobs: Int }

struct BetaStatus: Codable, Equatable {
    var phase: String
    var maintenance: BetaMaintenance
    var versions: BetaVersions
    var termsVersion: Int
    var signedIn: Bool
    var role: String?
    var access: BetaAccess?
    var hasAccess: Bool?
    var features: [String: Bool]?
    var limits: BetaLimits?
    var termsAccepted: Bool?

    var isPrivileged: Bool { role == "owner" || role == "admin" }
}

/// Feature flags the owner switches in the Beta-Verwaltung. The server enforces its own (Server Connect,
/// GitHub, DeepSearch jobs, Blender, code interpreter, background tasks, cloud sync); the app hides the rest.
enum BetaFeature: String, CaseIterable, Identifiable {
    case smartcodeModel, webSearch, deepSearch, agents, serverConnect, github, pdfCreation, fileCreation, exeBuild, blender
    case studio3d, imageGeneration, voiceMode, artifacts, generativeUI, automations, backgroundTasks, codeInterpreter, cloudSync, experimental
    var id: String { rawValue }
    var title: String {
        switch self {
        case .smartcodeModel: String(localized: "SmartCode model")
        case .webSearch: String(localized: "Web search")
        case .deepSearch: String(localized: "DeepSearch")
        case .agents: String(localized: "Agents")
        case .serverConnect: String(localized: "Server Connect")
        case .github: String(localized: "GitHub")
        case .pdfCreation: String(localized: "PDF creation")
        case .fileCreation: String(localized: "File creation")
        case .exeBuild: String(localized: "EXE build")
        case .blender: String(localized: "Blender")
        case .studio3d: String(localized: "3D Studio")
        case .imageGeneration: String(localized: "Image generation")
        case .voiceMode: String(localized: "Voice mode")
        case .artifacts: String(localized: "Artifacts")
        case .generativeUI: String(localized: "Generative UI")
        case .automations: String(localized: "Automations")
        case .backgroundTasks: String(localized: "Background tasks")
        case .codeInterpreter: String(localized: "Code interpreter")
        case .cloudSync: String(localized: "Cloud sync")
        case .experimental: String(localized: "Experimental features")
        }
    }
    /// Enforced by the backend itself (otherwise hidden in the app only).
    var serverEnforced: Bool { [.deepSearch, .serverConnect, .github, .blender, .backgroundTasks, .codeInterpreter, .cloudSync].contains(self) }
}

// MARK: - Gate state

/// Closed beta on the device: asks the server whether this account may use SmartCode, and shows the
/// invitation, terms, maintenance or update screen otherwise. The real check is on the server – every
/// protected request is refused there without access; this only explains it and hides what cannot work.
@Observable
@MainActor
final class BetaGate {
    /// `checking`: a session exists, the first answer about its access is still on the way.
    enum Screen: Equatable { case open, checking, signIn, code, terms, maintenance(String), update }

    private let sync: SyncService
    private(set) var status: BetaStatus?
    private(set) var loading = false
    /// The server is older than this app (no closed beta there): nothing is gated.
    private(set) var legacyServer = false
    private(set) var lastError: String?
    private static let cacheKey = "smartcode.beta.status.v1"
    private static let cacheDateKey = "smartcode.beta.status.date.v1"
    private static let cacheAccountKey = "smartcode.beta.status.account.v1"
    /// The server was asked at least once in this run (or could not be reached).
    private(set) var asked = false
    /// UI tests only (`-beta-gate`, `-beta-admin`): fixed states without a server.
    static var demo: BetaStatus?

    init(sync: SyncService) {
        self.sync = sync
        let d = UserDefaults.standard
        let owner = d.string(forKey: Self.cacheAccountKey)
        // Only this account's answer counts, and "nobody is signed in" is not an answer about an account.
        if owner == nil || owner == sync.profile?.id, let data = d.data(forKey: Self.cacheKey),
           let s = try? JSONDecoder().decode(BetaStatus.self, from: data), s.signedIn { status = s }
    }

    var isPrivileged: Bool { status?.isPrivileged == true }
    var isOwner: Bool { status?.role == "owner" }

    func isEnabled(_ f: BetaFeature) -> Bool {
        guard let s = status, !legacyServer else { return true }
        return s.features?[f.rawValue] ?? true
    }

    /// Which screen covers the app right now.
    var screen: Screen {
        if legacyServer { return .open }
        if SmartCodeApp.isUITestingShared && Self.demo == nil { return .open }
        if Self.demo != nil { return Self.screen(status: status, session: .signedIn, needsVerification: false, asked: true) }
        return Self.screen(status: status, session: sync.phase, needsVerification: sync.needsVerification, asked: asked)
    }

    /// The session decides about signing in, the server's answer about access. A missing answer is never "signed out".
    static func screen(status: BetaStatus?, session: AuthPhase, needsVerification: Bool, asked: Bool) -> Screen {
        if session.needsSignIn || needsVerification { return .signIn }
        guard session != .initializing, let s = status, s.signedIn else { return asked ? .open : .checking }
        if s.isPrivileged { return s.termsAccepted == false ? .terms : .open }
        if s.maintenance.enabled { return .maintenance(s.maintenance.message) }
        if let min = s.versions.minimum, let build = Int(SyncService.appBuild), build < min { return .update }
        if s.hasAccess != true { return .code }
        if s.termsAccepted == false { return .terms }
        return .open
    }

    /// Asks the server. Offline, the last answer counts while the access it showed has not expired.
    func refresh() async {
        if let demo = Self.demo { status = demo; return }
        loading = true
        defer { loading = false; asked = true }
        let account = sync.profile?.id
        do {
            var s = try JSONDecoder().decode(BetaStatus.self, from: try await sync.optionallyAuthedData("/v1/beta/status"))
            if !s.signedIn, sync.isSignedIn {
                // Older servers answer an expired access token with "nobody is signed in": a checked request
                // renews it (or ends the session), then the answer counts.
                await sync.restoreSession()
                guard sync.isSignedIn else { return }
                s = try JSONDecoder().decode(BetaStatus.self, from: try await sync.optionallyAuthedData("/v1/beta/status"))
            }
            // Signed out or switched meanwhile, or still no statement about this account: keep what is known.
            guard account == sync.profile?.id, s.signedIn == sync.isSignedIn else { return }
            legacyServer = false
            lastError = nil
            apply(s)
        } catch let e as SyncService.ServerError where e.status == 404 {
            legacyServer = true
        } catch {
            lastError = error.localizedDescription
            // Expired cached access does not keep the app open offline.
            if var s = status, let exp = s.access?.expires, exp < Date(), !s.isPrivileged { s.hasAccess = false; status = s }
        }
    }

    private func apply(_ s: BetaStatus) {
        status = s
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.cacheKey) }
        UserDefaults.standard.set(Date(), forKey: Self.cacheDateKey)
        UserDefaults.standard.set(sync.profile?.id, forKey: Self.cacheAccountKey)
    }

    /// Forgets the answer (sign-out, account switch).
    func reset() {
        status = nil
        asked = false
        UserDefaults.standard.removeObject(forKey: Self.cacheKey)
        UserDefaults.standard.removeObject(forKey: Self.cacheAccountKey)
    }

    /// Redeems a beta invitation (SC-BETA-…) or the owner activation code (SC-OWNER-…).
    func redeem(_ input: String) async throws -> String {
        let code = BetaCodeFormat.clean(input)
        if code.hasPrefix("SCOWNER") {
            struct R: Decodable { var ok: Bool }
            _ = try JSONDecoder().decode(R.self, from: try await sync.authedData("/v1/owner/activate", method: "POST",
                                                                                  data: try JSONEncoder().encode(["code": BetaCodeFormat.format(code, prefix: "SC-OWNER")])))
            await refresh()
            await AuditLog.shared.record("owner.activated")
            return String(localized: "You are now the owner of this SmartCode server.")
        }
        struct R: Decodable { var ok: Bool; var already: Bool?; var expiresAt: String? }
        let r = try JSONDecoder().decode(R.self, from: try await sync.authedData("/v1/beta/redeem", method: "POST",
                                                                                  data: try JSONEncoder().encode(["code": BetaCodeFormat.format(code, prefix: "SC-BETA")])))
        await refresh()
        await AuditLog.shared.record("beta.redeemed")
        if r.already == true { return String(localized: "Your beta access is already active.") }
        if let d = r.expiresAt.flatMap(AccountDates.parse) {
            return String(localized: "Beta access activated until \(d.formatted(date: .long, time: .omitted)).")
        }
        return String(localized: "Beta access activated.")
    }

    func acceptTerms() async throws {
        guard let v = status?.termsVersion else { return }
        _ = try await sync.authedData("/v1/beta/terms", method: "POST", data: try JSONSerialization.data(withJSONObject: ["version": v]))
        await refresh()
    }
}

/// Formatting of invitation codes while typing: SC-BETA-XXXX-XXXX-XXXX-XXXX.
enum BetaCodeFormat {
    static let alphabet = Set("ABCDEFGHJKMNPQRSTVWXYZ23456789")

    /// Letters and digits only, upper case.
    static func clean(_ s: String) -> String { s.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) } }

    /// Puts the dashes back while typing (works with and without the prefix, also when pasted).
    static func live(_ input: String) -> String {
        var raw = clean(input)
        var prefix = "SC-BETA"
        if raw.hasPrefix("SCOWNER") { prefix = "SC-OWNER"; raw.removeFirst(7) }
        else if raw.hasPrefix("SCBETA") { raw.removeFirst(6) }
        else if "SCBETA".hasPrefix(raw) || "SCOWNER".hasPrefix(raw) { return input.uppercased() }
        let body = String(raw.prefix(16))
        let groups = stride(from: 0, to: body.count, by: 4).map { i -> String in
            let start = body.index(body.startIndex, offsetBy: i)
            return String(body[start..<body.index(start, offsetBy: min(4, body.count - i))])
        }
        return ([prefix] + groups).joined(separator: "-")
    }

    static func format(_ cleaned: String, prefix: String) -> String {
        var raw = cleaned
        let p = prefix.replacingOccurrences(of: "-", with: "")
        if raw.hasPrefix(p) { raw.removeFirst(p.count) }
        return live(p + raw)
    }

    static func isComplete(_ s: String) -> Bool {
        var raw = clean(s)
        if raw.hasPrefix("SCOWNER") { raw.removeFirst(7) } else if raw.hasPrefix("SCBETA") { raw.removeFirst(6) }
        return raw.count == 16 && raw.allSatisfy { alphabet.contains($0) }
    }
}

/// Filled button: background and label come from the same theme pair, so the label is readable in every theme.
struct BetaPrimaryButtonStyle: ButtonStyle {
    @Environment(\.appTheme) private var theme
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(theme.filledButtonForeground)
            .tint(theme.filledButtonForeground)
            .padding(.vertical, 14).padding(.horizontal, DS.Spacing.xl)
            .background(theme.filledButtonStyle, in: Capsule())
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

// MARK: - Gate screens

/// Covers the app while the account has no beta access (or during maintenance / when an update is needed).
struct BetaGateView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    let screen: BetaGate.Screen

    var body: some View {
        ZStack {
            theme.pageBackground.ignoresSafeArea()
            switch screen {
            case .checking: BetaCheckingScreen()
            case .signIn: BetaSignInScreen()
            case .code: BetaCodeScreen()
            case .terms: BetaTermsScreen()
            case .maintenance(let message): BetaMessageScreen(icon: "wrench.and.screwdriver", title: String(localized: "Maintenance"),
                                                               message: message.isEmpty ? String(localized: "SmartCode is being serviced. Please try again shortly.") : message)
            case .update: BetaMessageScreen(icon: "arrow.down.app", title: String(localized: "Update required"),
                                            message: app.beta.status?.versions.notes.ifEmpty(String(localized: "This version of SmartCode is no longer supported. Please install the latest beta version.")) ?? "")
            case .open: EmptyView()
            }
        }
        .accessibilityIdentifier("betaGate")
    }
}

private struct BetaHeader: View {
    @Environment(\.appTheme) private var theme
    var title: String
    var subtitle: String
    var body: some View {
        VStack(spacing: DS.Spacing.m) {
            SmartCodeLogo(size: 64)
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(subtitle).font(.subheadline).foregroundStyle(theme.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Quiet start screen while the first answer of the server is on the way.
private struct BetaCheckingScreen: View {
    var body: some View {
        VStack(spacing: DS.Spacing.l) {
            SmartCodeLogo(size: 64)
            ProgressView()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Checking your session"))
        .accessibilityIdentifier("sessionChecking")
    }
}

private struct BetaSignInScreen: View {
    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.xl) {
                BetaHeader(title: String(localized: "Welcome to SmartCode Beta"),
                           subtitle: String(localized: "SmartCode is in a closed beta. Sign in or create an account, then enter your invitation code."))
                SmartCodeAuthView()
            }
            .padding(DS.Spacing.xl)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

private struct BetaCodeScreen: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var showInfo = false
    @State private var confirmSignOut = false

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.xl) {
                BetaHeader(title: String(localized: "Welcome to SmartCode Beta"),
                           subtitle: String(localized: "Enter your invitation code to unlock SmartCode."))
                if let a = app.beta.status?.access, a.status != "active" {
                    ErrorBanner(message: a.status == "expired"
                                ? String(localized: "Your beta access has expired. Ask for a new invitation code.")
                                : String(localized: "Your beta access has been suspended or revoked. Please contact the SmartCode team."))
                }
                BetaCodeForm()
                let email = app.sync.profile?.email ?? app.sync.email ?? ""
                Text(String(localized: "Signed in as \(email)"))
                    .font(.footnote).foregroundStyle(theme.textSecondary)
                HStack(spacing: DS.Spacing.l) {
                    Button(String(localized: "What is an invitation code?")) { showInfo = true }
                    Button(String(localized: "Sign out"), role: .destructive) { confirmSignOut = true }
                }
                .font(.footnote)
                NavigationLink(String(localized: "Send feedback")) { BetaFeedbackView() }.font(.footnote)
            }
            .padding(DS.Spacing.xl)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await app.beta.refresh() }
        .alert(String(localized: "Invitation code"), isPresented: $showInfo) {
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            Text("SmartCode is being tested with a small group. Invitation codes look like SC-BETA-XXXX-XXXX-XXXX-XXXX and are handed out by the SmartCode team. Your account, chats and settings stay as they are – the code only unlocks the beta.")
        }
        .confirmationDialog(String(localized: "Sign out of SmartCode?"), isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(String(localized: "Sign out")) { Task { try? await app.sync.signOut(); app.beta.reset(); await app.beta.refresh() } }
        }
    }
}

/// Code field with live formatting, paste button, activation and clear errors (used by the gate and Settings › Account).
struct BetaCodeForm: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var code = ""
    @State private var working = false
    @State private var error: String?
    @State private var success: String?
    var onSuccess: (() -> Void)?

    var body: some View {
        VStack(spacing: DS.Spacing.m) {
            HStack {
                TextField("SC-BETA-XXXX-XXXX-XXXX-XXXX", text: $code)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .onChange(of: code) { _, new in
                        // Dashes only once the code is complete: rewriting the text while someone types
                        // fast loses or swaps characters.
                        if BetaCodeFormat.isComplete(new) {
                            let f = BetaCodeFormat.live(new)
                            if f != new { code = f }
                        }
                        error = nil
                    }
                    .accessibilityIdentifier("betaCodeField")
                Button {
                    if let s = UIPasteboard.general.string { code = BetaCodeFormat.live(s) }
                } label: { Image(systemName: "doc.on.clipboard") }
                .accessibilityLabel(String(localized: "Paste"))
            }
            .padding(DS.Spacing.m)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))

            Button {
                working = true; error = nil; success = nil
                Task {
                    do { success = try await app.beta.redeem(code); code = ""; onSuccess?() }
                    catch { self.error = error.localizedDescription }
                    working = false
                }
            } label: {
                HStack { if working { ProgressView() }; Text(String(localized: "Activate")) }.frame(maxWidth: .infinity)
            }
            .buttonStyle(BetaPrimaryButtonStyle())
            .disabled(working || !BetaCodeFormat.isComplete(code))
            .accessibilityIdentifier("betaActivateButton")

            if let error { Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
            if let success { Label(success, systemImage: "checkmark.seal.fill").font(.footnote).foregroundStyle(.green) }
        }
    }
}

private struct BetaTermsScreen: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var agreed = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.l) {
                BetaHeader(title: String(localized: "Beta terms"), subtitle: String(localized: "Please read this before you start."))
                BetaTermsText()
                Toggle(String(localized: "I have read the beta terms and the privacy information and agree."), isOn: $agreed)
                    .accessibilityIdentifier("betaTermsToggle")
                Button {
                    working = true
                    Task {
                        do { try await app.beta.acceptTerms() } catch { self.error = error.localizedDescription }
                        working = false
                    }
                } label: { Text(String(localized: "Continue")).frame(maxWidth: .infinity) }
                .buttonStyle(BetaPrimaryButtonStyle())
                .disabled(!agreed || working)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .padding(DS.Spacing.xl)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }
}

/// The beta terms. Legal details the operator has not provided are marked as missing – nothing is invented.
struct BetaTermsText: View {
    @Environment(\.appTheme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            point("testtube.2", String(localized: "Test version"), String(localized: "SmartCode is pre-release software. Features can change, fail or be switched off, and data loss cannot be ruled out. Keep copies of important work."))
            point("key", String(localized: "Your keys and costs"), String(localized: "AI providers are used with your own API keys and accounts. Their prices apply; SmartCode shows estimates but does not cause costs without your consent."))
            point("lock.shield", String(localized: "Data"), String(localized: "Your account, synced chats and projects are stored on the SmartCode server. API keys are stored encrypted. The SmartCode team does not read private chats. You can export or delete your data in Settings › Account at any time."))
            point("ladybug", String(localized: "Feedback"), String(localized: "Feedback and diagnostics are only sent when you send them yourself, and you see what is included."))
            point("hand.raised", String(localized: "Fair use"), String(localized: "Do not use SmartCode for illegal purposes, do not attack other systems and do not pass on your invitation code. Access can be suspended for misuse."))
            point("doc.text", String(localized: "Legal information"), String(localized: "Operator, imprint, contact for data protection requests and the full privacy policy: not yet provided by the operator. This information will be added before a public release."))
            NavigationLink(String(localized: "How SmartCode handles data")) { PrivacySecurityView() }.font(.footnote)
        }
    }

    private func point(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: DS.Spacing.m) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(theme.textSecondary)
            }
        }
    }
}

private struct BetaMessageScreen: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    let icon: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: DS.Spacing.l) {
            Image(systemName: icon).font(.system(size: 48)).foregroundStyle(theme.accent)
            Text(title).font(.title2.bold())
            Text(message).multilineTextAlignment(.center).foregroundStyle(theme.textSecondary)
            Button(String(localized: "Try again")) { Task { await app.beta.refresh() } }
                .buttonStyle(.bordered)
                .disabled(app.beta.loading)
        }
        .padding(DS.Spacing.xl)
        .frame(maxWidth: 460)
    }
}

// MARK: - Settings › Account: beta status and code redemption

struct BetaAccountSection: View {
    @Environment(AppState.self) private var app
    @State private var redeemShown = false

    var body: some View {
        if !app.beta.legacyServer {
            SCSection {
                if let s = app.beta.status {
                    LabeledContent(String(localized: "Beta access")) {
                        if s.role == "owner" { Text(String(localized: "Owner")) }
                        else if s.role == "admin" { Text(String(localized: "Administrator")) }
                        else if s.hasAccess == true {
                            Text(s.access?.expires.map { String(localized: "until \($0.formatted(date: .abbreviated, time: .omitted))") } ?? String(localized: "unlimited"))
                        } else { Text(String(localized: "Not active")).foregroundStyle(.orange) }
                    }
                }
                Button { redeemShown = true } label: { Label(String(localized: "Redeem activation code"), systemImage: "ticket") }
                    .accessibilityIdentifier("redeemActivationCode")
            } header: { Text("Beta") } footer: {
                Text("Invitation codes (SC-BETA-…) unlock the beta. The one-time owner code (SC-OWNER-…) from the server console makes this account the owner of the server.")
            }
            .sheet(isPresented: $redeemShown) {
                NavigationStack {
                    ScrollView { BetaCodeForm { Task { try? await Task.sleep(for: .seconds(1.2)); redeemShown = false } }.padding(DS.Spacing.xl) }
                        .scScreen()
                        .navigationTitle(String(localized: "Redeem activation code"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { redeemShown = false } } }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }
}

// MARK: - Beta & Feedback

struct BetaFeedbackView: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    @State private var kind = "bug"
    @State private var category = "Chat"
    @State private var text = ""
    @State private var whenKnown = false
    @State private var when = Date()
    @State private var photo: PhotosPickerItem?
    @State private var screenshot: Data?
    @State private var includeDiagnostics = false
    @State private var working = false
    @State private var sent = false
    @State private var error: String?

    static let categories = ["Chat", "Sign-in", "Sync", "Projects & files", "DeepSearch", "Server Connect", "3D Studio", "Design", "Performance", "Other"]

    private var diagnostics: String {
        """
        SmartCode \(SyncService.appVersion) (\(SyncService.appBuild))
        iOS \(UIDevice.current.systemVersion) · \(UIDevice.current.model)
        Language: \(Locale.current.identifier)
        Theme: \(app.settings.data.themeID)
        Beta: \(app.beta.status?.role ?? app.beta.status?.access?.status ?? "–")
        """
    }

    var body: some View {
        Form {
            if let s = app.beta.status, !app.beta.legacyServer {
                SCSection {
                    LabeledContent(String(localized: "Status"), value: s.isPrivileged ? (s.role == "owner" ? String(localized: "Owner") : String(localized: "Administrator"))
                                   : s.hasAccess == true ? String(localized: "Active") : String(localized: "Not active"))
                    if let exp = s.access?.expires, !s.isPrivileged {
                        LabeledContent(String(localized: "Access until"), value: exp.formatted(date: .long, time: .omitted))
                    }
                    LabeledContent(String(localized: "App version"), value: "\(SyncService.appVersion) (\(SyncService.appBuild))")
                    if let latest = s.versions.latest, let build = Int(SyncService.appBuild), build < latest {
                        Text(String(localized: "A newer beta version is available (build \(latest)).")).font(.footnote).foregroundStyle(.orange)
                    }
                } header: { Text("Beta") }
            }
            if sent {
                SCSection {
                    Label(String(localized: "Thank you! Your feedback has been sent."), systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    Button(String(localized: "Send more feedback")) { sent = false; text = ""; screenshot = nil; photo = nil }
                }
            } else {
                SCSection {
                    Picker(String(localized: "Type"), selection: $kind) {
                        Text(String(localized: "Report a bug")).tag("bug")
                        Text(String(localized: "Suggest an improvement")).tag("improvement")
                        Text(String(localized: "Request a feature")).tag("feature")
                    }
                    Picker(String(localized: "Area"), selection: $category) {
                        ForEach(Self.categories, id: \.self) { Text(LocalizedStringKey($0)).tag($0) }
                    }
                    TextField(String(localized: "What happened? What did you expect?"), text: $text, axis: .vertical)
                        .lineLimit(4...12)
                        .accessibilityIdentifier("feedbackText")
                    if kind == "bug" {
                        Toggle(String(localized: "I know when it happened"), isOn: $whenKnown)
                        if whenKnown { DatePicker(String(localized: "When"), selection: $when, in: ...Date()) }
                    }
                }
                SCSection {
                    PhotosPicker(selection: $photo, matching: .screenshots) {
                        Label(screenshot == nil ? String(localized: "Add screenshot") : String(localized: "Replace screenshot"), systemImage: "photo")
                    }
                    if let screenshot, let img = UIImage(data: screenshot) {
                        Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 220)
                        Button(String(localized: "Remove screenshot"), role: .destructive) { self.screenshot = nil; photo = nil }
                    }
                    Toggle(String(localized: "Include diagnostics"), isOn: $includeDiagnostics)
                    if includeDiagnostics {
                        Text(diagnostics).font(.system(.caption, design: .monospaced)).foregroundStyle(theme.textSecondary)
                    }
                } footer: {
                    Text("Only what you see here is sent – no chats, keys, files or account data. Check the screenshot for private content before sending.")
                }
                if let error { SCSection { Text(error).foregroundStyle(.red) } }
                SCSection {
                    Button { send() } label: {
                        HStack { if working { ProgressView() }; Text(String(localized: "Send")) }.frame(maxWidth: .infinity)
                    }
                    .disabled(working || text.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 || !app.sync.isSignedIn)
                    .accessibilityIdentifier("feedbackSend")
                    if !app.sync.isSignedIn { Text(String(localized: "Sign in to send feedback.")).font(.footnote).foregroundStyle(.orange) }
                }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "Beta & Feedback"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.beta.refresh() }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
                screenshot = Self.compressed(img)
            }
        }
    }

    /// JPEG under ~1.5 MB (the server accepts up to 2 MB).
    static func compressed(_ image: UIImage) -> Data? {
        var img = image
        let maxSide: CGFloat = 1600
        let side = max(img.size.width, img.size.height)
        if side > maxSide {
            let scale = maxSide / side
            let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
            img = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        }
        var q: CGFloat = 0.8
        while q > 0.2 {
            if let d = img.jpegData(compressionQuality: q), d.count < 1_500_000 { return d }
            q -= 0.15
        }
        return img.jpegData(compressionQuality: 0.2)
    }

    private func send() {
        working = true; error = nil
        var body: [String: Any] = ["kind": kind, "category": category, "text": text.trimmingCharacters(in: .whitespacesAndNewlines),
                                   "appVersion": "\(SyncService.appVersion) (\(SyncService.appBuild))", "os": "iOS \(UIDevice.current.systemVersion)"]
        if kind == "bug" && whenKnown { body["occurredAt"] = ISO8601DateFormatter().string(from: when) }
        if includeDiagnostics { body["diagnostics"] = diagnostics }
        if let screenshot { body["screenshot"] = screenshot.base64EncodedString() }
        Task {
            do {
                _ = try await app.sync.authedData("/v1/feedback", method: "POST", data: try JSONSerialization.data(withJSONObject: body))
                sent = true
            } catch { self.error = error.localizedDescription }
            working = false
        }
    }
}
