import SwiftUI

/// First launch: sign in or create a SmartCode account (chats load from the server afterwards),
/// or continue without an account.
struct WelcomeView: View {
    @Environment(AppState.self) private var app
    @State private var email = ""
    @State private var password = ""
    @State private var register = false
    @State private var registrationOpen = true
    @State private var working = false
    @FocusState private var focused: Field?

    enum Field { case email, password }

    private var hasServer: Bool { SyncService.builtInServer != nil }

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.xl) {
                Spacer(minLength: 60)
                SmartCodeLogo(size: 76)
                VStack(spacing: DS.Spacing.s) {
                    Text("Welcome to SmartCode").font(.largeTitle.bold()).multilineTextAlignment(.center)
                    Text("ChatGPT, Claude, Gemini and more in one app.")
                        .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }

                if hasServer {
                    VStack(spacing: DS.Spacing.m) {
                        if registrationOpen {
                            Picker("", selection: $register) {
                                Text("Sign in").tag(false)
                                Text("Create account").tag(true)
                            }
                            .pickerStyle(.segmented)
                        }
                        TextField(String(localized: "E-mail"), text: $email)
                            .keyboardType(.emailAddress).textContentType(.username)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focused, equals: .email)
                            .submitLabel(.next)
                            .onSubmit { focused = .password }
                            .padding(14)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        SecureField(String(localized: "Password (min. 10 characters)"), text: $password)
                            .textContentType(register ? .newPassword : .password)
                            .focused($focused, equals: .password)
                            .submitLabel(.go)
                            .onSubmit(submit)
                            .padding(14)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        if let error = app.sync.lastError {
                            Text(error).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button(action: submit) {
                            HStack {
                                if working { ProgressView().tint(Color(uiColor: .systemBackground)) }
                                Text(register ? String(localized: "Create account") : String(localized: "Sign in"))
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.primary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(Color(uiColor: .systemBackground))
                        }
                        .disabled(working || email.isEmpty || password.count < 10)
                        Text("Your chats are stored on the SmartCode server and appear on all your devices and in the web app.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }

                Button(String(localized: "Continue without account")) { finish() }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("continueWithoutAccount")
                Spacer(minLength: 40)
            }
            .padding(.horizontal, DS.Spacing.xl)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .task {
            if let server = SyncService.builtInServer { registrationOpen = await app.sync.registrationOpen(at: server) }
        }
        .onChange(of: app.sync.isSignedIn) { _, signedIn in if signedIn { finish() } }
    }

    private func submit() {
        guard !working, !email.isEmpty, password.count >= 10 else { return }
        working = true
        Task {
            if await app.sync.signIn(server: "", email: email, password: password, register: register) {
                password = ""
                finish()
            }
            working = false
        }
    }

    private func finish() {
        Haptics.success()
        app.settings.data.hasCompletedOnboarding = true
    }
}
