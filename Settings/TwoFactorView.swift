import SwiftUI
import UIKit

/// Two-factor authentication: a 6-digit code from an authenticator app (Apple Passwords, Google
/// Authenticator, 1Password …) in addition to the password.
struct TwoFactorView: View {
    @Environment(AppState.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var password = ""
    @State private var visible = false
    @State private var setup: SyncService.TwoFactorSetup?
    @State private var code = ""
    @State private var recoveryCodes: [String] = []
    @State private var working = false
    @State private var error: String?
    @State private var copied = false

    private var enabled: Bool { app.sync.profile?.twoFactor == true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.m) {
                Label(enabled ? String(localized: "Two-factor authentication is on") : String(localized: "Two-factor authentication is off"),
                      systemImage: enabled ? "lock.shield.fill" : "lock.shield")
                    .font(.headline)
                    .foregroundStyle(enabled ? .green : .primary)
                Text("When signing in, SmartCode asks for a 6-digit code from your authenticator app in addition to your password.")
                    .font(.subheadline).foregroundStyle(.secondary)

                if !recoveryCodes.isEmpty {
                    recoveryList
                } else if enabled {
                    if let left = app.sync.recoveryCodesLeft {
                        Text(String(localized: "\(left) recovery codes left")).font(.footnote).foregroundStyle(.secondary)
                    }
                    PasswordField(String(localized: "Password"), text: $password, visible: $visible, newPassword: false, isError: false)
                    AuthField(String(localized: "Code from the app or recovery code"), text: $code, kind: .username, isError: false)
                    errorText
                    Button(role: .destructive) { turnOff() } label: {
                        Text("Turn off two-factor authentication").frame(maxWidth: .infinity).padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .disabled(working || password.isEmpty || code.count < 6)
                } else if let setup {
                    Text("1. Add SmartCode to your authenticator app:").font(.subheadline.weight(.semibold))
                    Button {
                        if let url = URL(string: setup.otpauthUrl) { openURL(url) }
                    } label: { Label(String(localized: "Add to Passwords / authenticator app"), systemImage: "key.viewfinder") }
                    HStack {
                        Text(setup.secret).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button(copied ? String(localized: "Copied") : String(localized: "Copy")) {
                            UIPasteboard.general.string = setup.secret
                            copied = true
                        }
                        .font(.footnote)
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("2. Enter the 6-digit code the app shows:").font(.subheadline.weight(.semibold))
                    CodeField(code: $code)
                    errorText
                    PrimaryButton(String(localized: "Turn on"), working: working, enabled: code.count == 6) { turnOn() }
                } else {
                    PasswordField(String(localized: "Password"), text: $password, visible: $visible, newPassword: false, isError: false)
                    errorText
                    PrimaryButton(String(localized: "Set up"), working: working, enabled: !password.isEmpty) { start() }
                }
            }
            .padding(DS.Spacing.xl)
        }
        .scScreen()
        .navigationTitle(String(localized: "Two-factor authentication"))
        .task { await app.sync.refreshProfile() }
    }

    @ViewBuilder private var errorText: some View {
        if let error { Text(error).font(.footnote).foregroundStyle(.red) }
    }

    private var recoveryList: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            Label(String(localized: "Two-factor authentication is on"), systemImage: "checkmark.shield.fill").foregroundStyle(.green)
            Text("Keep these recovery codes in a safe place. Each works once if you lose access to your authenticator app. They are shown only now.")
                .font(.subheadline).foregroundStyle(.secondary)
            Text(recoveryCodes.joined(separator: "\n"))
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            ShareLink(item: "SmartCode – Wiederherstellungscodes / recovery codes\n\n" + recoveryCodes.joined(separator: "\n")) {
                Label(String(localized: "Save or share codes"), systemImage: "square.and.arrow.up")
            }
            Button(String(localized: "Done")) { recoveryCodes = [] }.padding(.top, DS.Spacing.s)
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do { try await work() } catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription; Haptics.warning() }
        }
    }

    private func start() { run { setup = try await app.sync.startTwoFactorSetup(password: password); password = ""; code = "" } }
    private func turnOn() { run { recoveryCodes = try await app.sync.enableTwoFactor(code: code); setup = nil; code = ""; Haptics.success() } }
    private func turnOff() { run { try await app.sync.disableTwoFactor(password: password, code: code); password = ""; code = ""; Haptics.success() } }
}

/// First sign-in on a device that already has chats or projects: take them into the account or keep them local.
struct ImportDecisionView: View {
    @Environment(AppState.self) private var app
    let summary: SyncService.ImportSummary
    @State private var working = false

    var body: some View {
        VStack(spacing: DS.Spacing.l) {
            Image(systemName: "icloud.and.arrow.up").font(.system(size: 44)).foregroundStyle(.tint)
            Text("Take your data into your account?").font(.title2.bold()).multilineTextAlignment(.center)
            Text(String(localized: "This iPhone has \(summary.chats) chats, \(summary.projects) projects and \(summary.other) other items from before you signed in. In your account they are also available on your other devices."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text("A backup is made on this iPhone first. Nothing is duplicated and newer data is not overwritten.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            PrimaryButton(String(localized: "Take into my account"), working: working, enabled: true) {
                working = true
                Task { await app.host?.decideLegacyImport(takeOver: true); working = false }
            }
            .accessibilityIdentifier("importTakeOver")
            Button(String(localized: "Not now")) {
                Task { await app.host?.decideLegacyImport(takeOver: false) }
            }
            .font(.subheadline)
            .disabled(working)
            Text("The data stays untouched on this iPhone. You can take it over later in the account settings.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(DS.Spacing.xl)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }
}
