import SwiftUI

/// SmartCode account: sign in, create an account, confirm the e-mail address and reset a forgotten
/// password. The server address is built into the app – there is no server field.
struct SmartCodeAuthView: View {
    enum Step: Equatable { case signIn, register, forgot, reset(email: String), verify, twoFactor(challenge: String) }

    @Environment(AppState.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var step: Step = .signIn
    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var code = ""
    @State private var acceptTerms = false
    @State private var showTerms = false
    @State private var showPassword = false
    @State private var working = false
    @State private var error: String?
    @State private var errorField: String?
    @State private var offerReset = false
    @State private var info: String?
    @State private var staySignedIn = true
    @State private var useRecovery = false
    @State private var recovery = ""
    @FocusState private var focus: Field?
    /// Called after a successful sign-in with a confirmed e-mail.
    var onFinished: () -> Void = {}

    enum Field: Hashable { case username, email, password, confirm, code }

    private var sync: SyncService { app.sync }
    private var serverReady: Bool { SyncService.builtInURL != nil || sync.serverURL != nil }

    var body: some View {
        VStack(spacing: DS.Spacing.l) {
            header
            if !serverReady {
                Label(String(localized: "SmartCode accounts are not available in this version yet. You can use the app without an account."), systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if sync.needsVerification {
                VerifyEmailView(onVerified: onFinished)
            } else {
                switch step {
                case .signIn: signInForm
                case .register: registerForm
                case .forgot: forgotForm
                case .reset(let mail): resetForm(mail)
                case .verify: VerifyEmailView(onVerified: onFinished)
                case .twoFactor(let challenge): twoFactorForm(challenge)
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: step)
        // Asks the server which sign-in methods are set up – again every 30 s and when the app comes back,
        // so a method switched on later (or a server that was briefly unreachable) appears without a restart.
        .task {
            while !Task.isCancelled {
                await sync.loadStatus()
                try? await Task.sleep(nanoseconds: (sync.serverStatus == nil ? 5 : 30) * 1_000_000_000)
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await sync.loadStatus() } } }
        .onChange(of: step) { _, _ in error = nil; errorField = nil; offerReset = false; info = nil }
    }

    private var header: some View {
        VStack(spacing: DS.Spacing.s) {
            SmartCodeLogo(size: 64)
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.bottom, DS.Spacing.s)
    }

    private var title: String {
        if sync.needsVerification { return String(localized: "Confirm your e-mail") }
        switch step {
        case .signIn: return String(localized: "Welcome back")
        case .register: return String(localized: "Create your account")
        case .forgot, .reset: return String(localized: "Reset password")
        case .verify: return String(localized: "Confirm your e-mail")
        case .twoFactor: return String(localized: "Verification code")
        }
    }

    private var subtitle: String {
        if sync.needsVerification { return String(localized: "We sent you a 6-digit code.") }
        switch step {
        case .signIn: return String(localized: "Sign in to sync your chats and projects across your devices.")
        case .register: return String(localized: "One account for SmartCode on iPhone and PC.")
        case .forgot: return String(localized: "We will send you a code to set a new password.")
        case .reset: return String(localized: "Enter the code from the e-mail and choose a new password.")
        case .verify: return String(localized: "We sent you a 6-digit code.")
        case .twoFactor: return String(localized: "Enter the 6-digit code from your authenticator app.")
        }
    }

    // MARK: Sign in

    private var signInForm: some View {
        VStack(spacing: DS.Spacing.m) {
            AuthField(String(localized: "E-mail"), text: $email, kind: .email, isError: errorField == "email")
                .focused($focus, equals: .email).submitLabel(.next).onSubmit { focus = .password }
            PasswordField(String(localized: "Password"), text: $password, visible: $showPassword, newPassword: false, isError: errorField == "password")
                .focused($focus, equals: .password).submitLabel(.go).onSubmit(signIn)
            Toggle(String(localized: "Stay signed in"), isOn: $staySignedIn)
                .font(.subheadline)
                .tint(.primary)
                .accessibilityIdentifier("staySignedInToggle")
            messages
            if offerReset {
                Button(String(localized: "Reset password")) { step = .forgot }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            PrimaryButton(String(localized: "Sign in"), working: working, enabled: isEmail(email) && !password.isEmpty, action: signIn)
                .accessibilityIdentifier("signInButton")
            HStack {
                Button(String(localized: "Forgot password?")) { step = .forgot }
                Spacer()
                Button(String(localized: "Create account")) { step = .register }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("showRegisterButton")
            }
            .font(.subheadline)
            externalProviders
        }
    }

    // MARK: Register

    private var registerForm: some View {
        VStack(spacing: DS.Spacing.m) {
            AuthField(String(localized: "Username"), text: $username, kind: .username, isError: errorField == "username")
                .focused($focus, equals: .username).submitLabel(.next).onSubmit { focus = .email }
            AuthField(String(localized: "E-mail"), text: $email, kind: .email, isError: errorField == "email")
                .focused($focus, equals: .email).submitLabel(.next).onSubmit { focus = .password }
            PasswordField(String(localized: "Password"), text: $password, visible: $showPassword, newPassword: true, isError: errorField == "password")
                .focused($focus, equals: .password).submitLabel(.next).onSubmit { focus = .confirm }
            if !password.isEmpty { PasswordStrengthView(password: password) }
            PasswordField(String(localized: "Repeat password"), text: $confirm, visible: $showPassword, newPassword: true,
                          isError: !confirm.isEmpty && confirm != password)
                .focused($focus, equals: .confirm).submitLabel(.done)
            if !confirm.isEmpty && confirm != password {
                Text("The passwords do not match.").font(.caption).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
            }
            Toggle(isOn: $acceptTerms) {
                Text("I agree to the privacy notice and the terms of use.").font(.footnote)
            }
            .toggleStyle(CheckboxToggleStyle())
            .accessibilityIdentifier("acceptTermsToggle")
            Button(String(localized: "Read the terms of use")) { showTerms = true }
                .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("readTermsButton")
                .sheet(isPresented: $showTerms) {
                    NavigationStack {
                        BetaTermsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { showTerms = false } } }
                    }
                }
            messages
            PrimaryButton(String(localized: "Create account"), working: working, enabled: registerValid, action: register)
                .accessibilityIdentifier("registerButton")
            externalProviders
            Button(String(localized: "I already have an account")) { step = .signIn }.font(.subheadline)
        }
    }

    private var registerValid: Bool {
        username.trimmingCharacters(in: .whitespaces).count >= 3 && isEmail(email) && PasswordStrength.problem(password) == nil
            && password == confirm && acceptTerms
    }

    // MARK: Forgot / reset

    private var forgotForm: some View {
        VStack(spacing: DS.Spacing.m) {
            AuthField(String(localized: "E-mail"), text: $email, kind: .email, isError: false)
                .focused($focus, equals: .email).submitLabel(.send).onSubmit(requestReset)
            messages
            PrimaryButton(String(localized: "Send code"), working: working, enabled: isEmail(email), action: requestReset)
            Button(String(localized: "Back to sign in")) { step = .signIn }.font(.subheadline)
        }
    }

    private func resetForm(_ mail: String) -> some View {
        VStack(spacing: DS.Spacing.m) {
            Text(String(localized: "Sent to \(mail)")).font(.footnote).foregroundStyle(.secondary)
            CodeField(code: $code).focused($focus, equals: .code)
            PasswordField(String(localized: "New password"), text: $password, visible: $showPassword, newPassword: true, isError: errorField == "password")
                .focused($focus, equals: .password)
            if !password.isEmpty { PasswordStrengthView(password: password) }
            PasswordField(String(localized: "Repeat password"), text: $confirm, visible: $showPassword, newPassword: true, isError: !confirm.isEmpty && confirm != password)
            messages
            PrimaryButton(String(localized: "Save new password"), working: working,
                          enabled: code.count == 6 && PasswordStrength.problem(password) == nil && password == confirm) { resetPassword(mail) }
            Button(String(localized: "Send a new code")) { step = .forgot }.font(.subheadline)
        }
    }

    // MARK: Two-factor step

    private func twoFactorForm(_ challenge: String) -> some View {
        VStack(spacing: DS.Spacing.m) {
            if useRecovery {
                AuthField(String(localized: "Recovery code (xxxxx-xxxxx)"), text: $recovery, kind: .username, isError: false)
            } else {
                CodeField(code: $code)
                    .onChange(of: code) { _, value in if value.count == 6 { completeTwoFactor(challenge) } }
            }
            messages
            PrimaryButton(String(localized: "Confirm"), working: working, enabled: useRecovery ? recovery.count >= 10 : code.count == 6) {
                completeTwoFactor(challenge)
            }
            Button(useRecovery ? String(localized: "Use the code from the app") : String(localized: "Use a recovery code")) {
                useRecovery.toggle()
                error = nil
            }
            .font(.subheadline)
            Button(String(localized: "Back to sign in")) { step = .signIn }.font(.footnote)
        }
    }

    private func completeTwoFactor(_ challenge: String) {
        run {
            try await sync.completeTwoFactor(challenge: challenge, code: useRecovery ? nil : code, recoveryCode: useRecovery ? recovery : nil)
            code = ""
            recovery = ""
            Haptics.success()
            onFinished()
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private var messages: some View {
        if let error {
            Text(error).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("authError")
        }
        if let info {
            Text(info).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Apple, Google, GitHub and Discord appear only when the server really offers them.
    private var externalProviders: some View {
        ProviderSignInButtons(register: step == .register, disabled: working, onWeb: signIn(with:), onApple: signInWithApple)
    }

    @State private var webAuth = WebAuthSession()
    @State private var apple = AppleSignIn()

    private func signIn(with provider: String) {
        run {
            do {
                let result = try await sync.signIn(with: provider, using: webAuth)
                if case .twoFactor(let challenge) = result { code = ""; step = .twoFactor(challenge: challenge); return }
                Haptics.success()
                onFinished()
            } catch is CancellationError {
                // The user closed the sign-in sheet – nothing to report.
            }
        }
    }

    private func signInWithApple() {
        run {
            do {
                let c = try await apple.start()
                let result = try await sync.signInWithApple(identityToken: c.identityToken, nonce: c.nonce, fullName: c.fullName)
                if case .twoFactor(let challenge) = result { code = ""; step = .twoFactor(challenge: challenge); return }
                Haptics.success()
                onFinished()
            } catch is CancellationError {
            }
        }
    }

    private func isEmail(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let at = t.firstIndex(of: "@") else { return false }
        return t.distance(from: t.startIndex, to: at) > 0 && t[at...].contains(".") && !t.contains(" ")
    }

    private func show(_ e: Error) {
        if let s = e as? SyncService.ServerError {
            error = s.message
            errorField = s.field
            offerReset = s.canReset
        } else {
            error = String(localized: "No connection to the SmartCode server. Check your internet connection and try again.")
        }
        Haptics.warning()
    }

    private func run(_ work: @escaping () async throws -> Void) {
        guard !working else { return }
        working = true
        error = nil
        errorField = nil
        Task {
            defer { working = false }
            do { try await work() } catch { show(error) }
        }
    }

    private func signIn() {
        run {
            let result = try await sync.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password, staySignedIn: staySignedIn)
            password = ""
            if case .twoFactor(let challenge) = result { code = ""; step = .twoFactor(challenge: challenge); return }
            Haptics.success()
            if sync.profile?.emailVerified != false { onFinished() } else { step = .verify }
        }
    }

    private func register() {
        run {
            _ = try await sync.register(username: username.trimmingCharacters(in: .whitespaces),
                                        email: email.trimmingCharacters(in: .whitespaces), password: password)
            password = ""
            confirm = ""
            Haptics.success()
            if sync.profile?.emailVerified == true { onFinished() } else { step = .verify }
        }
    }

    private func requestReset() {
        let mail = email.trimmingCharacters(in: .whitespaces)
        run {
            try await sync.requestPasswordReset(email: mail)
            code = ""
            password = ""
            confirm = ""
            step = .reset(email: mail)
            info = String(localized: "If an account exists for this address, an e-mail with a code is on its way.")
        }
    }

    private func resetPassword(_ mail: String) {
        run {
            try await sync.resetPassword(email: mail, code: code, newPassword: password)
            // Sign in right away with the new password.
            let result = try await sync.signIn(email: mail, password: password)
            password = ""
            confirm = ""
            if case .twoFactor(let challenge) = result { code = ""; step = .twoFactor(challenge: challenge); return }
            Haptics.success()
            onFinished()
        }
    }
}

/// 6-digit code entry with resend countdown. Also notices a confirmation made through the e-mail link.
struct VerifyEmailView: View {
    @Environment(AppState.self) private var app
    @State private var code = ""
    @State private var working = false
    @State private var error: String?
    @State private var cooldownUntil = Date().addingTimeInterval(60)
    var onVerified: () -> Void = {}

    var body: some View {
        VStack(spacing: DS.Spacing.m) {
            let address = app.sync.profile?.email ?? app.sync.email ?? ""
            Text(String(localized: "Enter the code we sent to \(address)."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            CodeField(code: $code)
                .onChange(of: code) { _, value in if value.count == 6 { submit() } }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            PrimaryButton(String(localized: "Confirm"), working: working, enabled: code.count == 6, action: submit)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = Int(cooldownUntil.timeIntervalSince(context.date).rounded(.up))
                Button(left > 0 ? String(localized: "Send new code in \(left) s") : String(localized: "Send new code")) { resend() }
                    .disabled(left > 0)
                    .font(.subheadline)
            }
            Text("You can also tap the link in the e-mail – the app notices it automatically.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(String(localized: "Use a different account"), role: .destructive) { Task { try? await app.sync.signOut() } }
                .font(.footnote)
        }
        // Real check against the server every 5 s while this screen is visible (no fake progress).
        .task {
            while !Task.isCancelled, app.sync.needsVerification {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                await app.sync.refreshProfile()
            }
            if app.sync.isSignedIn, app.sync.profile?.emailVerified == true {
                await app.sync.syncNow()
                onVerified()
            }
        }
    }

    private func submit() {
        guard !working, code.count == 6 else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await app.sync.verify(code: code)
                Haptics.success()
                onVerified()
            } catch {
                self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription
                code = ""
                Haptics.warning()
            }
        }
    }

    private func resend() {
        Task {
            do {
                let wait = try await app.sync.resendVerification()
                cooldownUntil = Date().addingTimeInterval(TimeInterval(wait))
                error = nil
            } catch let e as SyncService.ServerError {
                error = e.message
                if let wait = e.retryAfter { cooldownUntil = Date().addingTimeInterval(TimeInterval(wait)) }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Building blocks

struct AuthField: View {
    enum Kind { case email, username }
    let title: String
    @Binding var text: String
    let kind: Kind
    let isError: Bool

    init(_ title: String, text: Binding<String>, kind: Kind, isError: Bool) {
        self.title = title
        self._text = text
        self.kind = kind
        self.isError = isError
    }

    var body: some View {
        TextField(title, text: $text)
            .keyboardType(kind == .email ? .emailAddress : .default)
            .textContentType(kind == .email ? .username : .nickname)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(14)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(isError ? Color.red.opacity(0.7) : .clear, lineWidth: 1))
    }
}

struct PasswordField: View {
    let title: String
    @Binding var text: String
    @Binding var visible: Bool
    let newPassword: Bool
    let isError: Bool

    init(_ title: String, text: Binding<String>, visible: Binding<Bool>, newPassword: Bool, isError: Bool) {
        self.title = title
        self._text = text
        self._visible = visible
        self.newPassword = newPassword
        self.isError = isError
    }

    var body: some View {
        HStack {
            Group {
                if visible { TextField(title, text: $text) } else { SecureField(title, text: $text) }
            }
            .textContentType(newPassword ? .newPassword : .password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Button { visible.toggle() } label: {
                Image(systemName: visible ? "eye.slash" : "eye").foregroundStyle(.secondary)
            }
            .accessibilityLabel(visible ? String(localized: "Hide password") : String(localized: "Show password"))
        }
        .padding(14)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(isError ? Color.red.opacity(0.7) : .clear, lineWidth: 1))
    }
}

struct CodeField: View {
    @Binding var code: String

    var body: some View {
        TextField("000000", text: $code)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
            .multilineTextAlignment(.center)
            .kerning(8)
            .padding(.vertical, 14)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onChange(of: code) { _, value in
                let digits = String(value.filter(\.isNumber).prefix(6))
                if digits != value { code = digits }
            }
            .accessibilityIdentifier("codeField")
    }
}

struct PrimaryButton: View {
    let title: String
    let working: Bool
    let enabled: Bool
    let action: () -> Void

    init(_ title: String, working: Bool, enabled: Bool, action: @escaping () -> Void) {
        self.title = title
        self.working = working
        self.enabled = enabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                if working { ProgressView().tint(Color(uiColor: .systemBackground)) }
                Text(title).fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.primary.opacity(enabled ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(Color(uiColor: .systemBackground))
        }
        .disabled(working || !enabled)
    }
}

struct CheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .font(.title3).foregroundStyle(configuration.isOn ? Color.primary : Color.secondary)
                configuration.label.frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Mirrors the server rules (Backend/src/accountRoutes.ts `passwordProblem`).
enum PasswordStrength {
    static func problem(_ pw: String) -> String? {
        if pw.count < 10 { return String(localized: "At least 10 characters") }
        if Set(pw).count == 1 { return String(localized: "Not just one repeated character") }
        if pw.allSatisfy(\.isNumber) { return String(localized: "Too easy to guess") }
        if classes(pw) < 2 && pw.count < 16 { return String(localized: "Mix letters and numbers or use 16 characters") }
        return nil
    }

    static func classes(_ pw: String) -> Int {
        [pw.contains(where: \.isLowercase), pw.contains(where: \.isUppercase), pw.contains(where: \.isNumber),
         pw.contains(where: { !$0.isLetter && !$0.isNumber })].filter { $0 }.count
    }

    /// 0 … 4
    static func score(_ pw: String) -> Int {
        guard problem(pw) == nil else { return pw.count >= 6 ? 1 : 0 }
        var s = 2
        if pw.count >= 14 { s += 1 }
        if classes(pw) >= 3 || pw.count >= 20 { s += 1 }
        return min(s, 4)
    }
}

struct PasswordStrengthView: View {
    let password: String

    var body: some View {
        let score = PasswordStrength.score(password)
        let color: Color = score <= 1 ? .red : score == 2 ? .orange : score == 3 ? .yellow : .green
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(i < score ? color : Color.secondary.opacity(0.2)).frame(height: 4)
                }
            }
            Text(PasswordStrength.problem(password) ?? [String(localized: "Okay"), String(localized: "Okay"), String(localized: "Good"),
                                                          String(localized: "Strong"), String(localized: "Very strong")][score])
                .font(.caption).foregroundStyle(score <= 1 ? .red : .secondary)
        }
        .animation(.snappy, value: score)
        .accessibilityElement(children: .combine)
    }
}
