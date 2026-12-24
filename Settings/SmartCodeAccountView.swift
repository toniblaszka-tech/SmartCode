import SwiftUI
import PhotosUI
import SmartCodeKit

/// Profile picture, or the initials of the username when there is none.
struct AccountAvatar: View {
    @Environment(AppState.self) private var app
    var size: CGFloat = 44

    var body: some View {
        let sync = app.sync
        Group {
            if let image = sync.avatar {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Circle().fill(LinearGradient(colors: [Color.primary.opacity(0.85), Color.primary.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Text(Self.initials(sync.profile?.username ?? sync.email ?? ""))
                        .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(uiColor: .systemBackground)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    static func initials(_ name: String) -> String {
        let parts = name.split(whereSeparator: { " ._-@".contains($0) }).prefix(2)
        let letters = parts.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "S" : letters
    }
}

/// Top row of Settings: name, e-mail, subtle sync state – or "Sign in or create account".
struct AccountHeaderRow: View {
    @Environment(AppState.self) private var app

    var body: some View {
        let sync = app.sync
        HStack(spacing: DS.Spacing.m) {
            if sync.isSignedIn {
                AccountAvatar(size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sync.profile?.username ?? sync.email ?? "").font(.headline).lineLimit(1)
                    Text(sync.profile?.email ?? sync.email ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    HStack(spacing: 4) {
                        Circle().fill(statusColor(sync)).frame(width: 6, height: 6)
                        Text(statusText(sync)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 52)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in or create account").font(.headline)
                    Text("Sync chats and projects across your devices").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("accountHeader")
    }

    private func statusText(_ s: SyncService) -> String {
        if s.needsVerification { return String(localized: "E-mail not confirmed") }
        if s.isSyncing { return String(localized: "Syncing …") }
        if s.lastError != nil { return String(localized: "Sync paused") }
        if let last = s.lastSync {
            let when = last.formatted(.relative(presentation: .named).locale(AppLanguage.locale))
            return String(localized: "Synced \(when)")
        }
        return String(localized: "Synced")
    }

    private func statusColor(_ s: SyncService) -> Color {
        if s.needsVerification || s.lastError != nil { return .orange }
        return .green
    }
}

/// Settings › SmartCode account: sign in, or manage the signed-in account.
struct SmartCodeAccountView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        Group {
            if app.sync.isSignedIn && !app.sync.needsVerification {
                AccountManagementView()
            } else {
                ScrollView {
                    SmartCodeAuthView()
                        .padding(.horizontal, DS.Spacing.xl)
                        .padding(.vertical, DS.Spacing.xl)
                        .frame(maxWidth: 460)
                        .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "SmartCode Account"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AccountManagementView: View {
    @Environment(AppState.self) private var app
    @State private var photo: PhotosPickerItem?
    @State private var working = false
    @State private var message: String?
    @State private var editingName = false
    @State private var newName = ""
    @State private var exportURL: ExportFile?
    @State private var confirmSignOut = false
    @State private var showDelete = false
    @State private var legacy: SyncService.ImportSummary?

    var body: some View {
        let sync = app.sync
        Form {
            SCSection {
                VStack(spacing: DS.Spacing.s) {
                    PhotosPicker(selection: $photo, matching: .images) {
                        AccountAvatar(size: 88)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "camera.circle.fill").font(.title2).symbolRenderingMode(.multicolor)
                                    .background(Circle().fill(Color(uiColor: .systemBackground)))
                            }
                    }
                    .accessibilityLabel(String(localized: "Change profile picture"))
                    Text(sync.profile?.username ?? "").font(.title3.bold())
                    Text(sync.profile?.email ?? sync.email ?? "").font(.subheadline).foregroundStyle(.secondary)
                    if sync.avatar != nil {
                        Button(String(localized: "Remove picture"), role: .destructive) { act { try await sync.removeAvatar() } }.font(.footnote)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DS.Spacing.s)
            }

            SCSection {
                Button { newName = sync.profile?.username ?? ""; editingName = true } label: {
                    LabeledContent(String(localized: "Username"), value: sync.profile?.username ?? "")
                }
                .foregroundStyle(.primary)
                NavigationLink { ChangeEmailView() } label: {
                    LabeledContent(String(localized: "E-mail"), value: sync.profile?.email ?? "")
                }
                LabeledContent(String(localized: "Verification")) {
                    Label(sync.profile?.emailVerified == true ? String(localized: "Confirmed") : String(localized: "Not confirmed"),
                          systemImage: sync.profile?.emailVerified == true ? "checkmark.seal.fill" : "exclamationmark.circle")
                        .foregroundStyle(sync.profile?.emailVerified == true ? .green : .orange)
                }
                if let created = sync.profile?.createdDate {
                    LabeledContent(String(localized: "Member since"), value: created.formatted(date: .long, time: .omitted))
                }
            } header: { Text("Profile") }

            SCSection {
                LabeledContent(String(localized: "Cloud storage"),
                               value: sync.stats.map { ByteCountFormatter.string(fromByteCount: Int64($0.storageBytes), countStyle: .file) } ?? "—")
                if let stats = sync.stats {
                    LabeledContent(String(localized: "Synced chats"), value: "\(stats.threads)")
                    LabeledContent(String(localized: "Synced projects"), value: "\(stats.projects ?? 0)")
                }
                LabeledContent(String(localized: "Last sync")) {
                    if sync.isSyncing { ProgressView() }
                    else { Text(sync.lastSync.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—") }
                }
                Button(String(localized: "Sync now")) { Task { await sync.syncNow() } }.disabled(sync.isSyncing)
                if let problem = sync.lastSyncProblem ?? sync.lastError { Text(problem).font(.footnote).foregroundStyle(.orange) }
            } header: { Text("Sync") } footer: {
                Text("Chats, projects with their files, memory, agents and your personal settings are stored with your account. Image and PDF attachments and files over 3 MB stay on this device for now. API keys: see Secure Vault below. Subscription sign-ins (ChatGPT) stay on this iPhone.")
            }

            VaultSection(vault: app.vault)

            BetaAccountSection()

            if let legacy {
                SCSection {
                    Button { act { await app.host?.decideLegacyImport(takeOver: true) } } label: {
                        Label(String(localized: "Take data from before signing in into this account"), systemImage: "tray.and.arrow.up")
                    }
                } footer: {
                    Text(String(localized: "This iPhone still has \(legacy.chats) chats, \(legacy.projects) projects and \(legacy.other) other items from before you signed in. A backup is made first."))
                }
            }

            SCSection {
                NavigationLink { ChangePasswordView() } label: { Label(String(localized: "Change password"), systemImage: "key") }
                NavigationLink { TwoFactorView() } label: {
                    LabeledContent {
                        Text(sync.profile?.twoFactor == true ? String(localized: "On") : String(localized: "Off"))
                    } label: { Label(String(localized: "Two-factor authentication"), systemImage: "lock.shield") }
                }
                NavigationLink { DevicesView() } label: { Label(String(localized: "Devices & sessions"), systemImage: "laptopcomputer.and.iphone") }
                Toggle(isOn: Binding(get: { app.settings.data.faceIDEnabled }, set: { app.settings.data.faceIDEnabled = $0 })) {
                    Label(String(localized: "Lock app with Face ID"), systemImage: "faceid")
                }
            } header: { Text("Security") }

            SCSection {
                Button { act { exportURL = ExportFile(url: try await sync.exportData()) } } label: {
                    Label(String(localized: "Export my data"), systemImage: "square.and.arrow.up")
                }
                Button(String(localized: "Sign out"), role: .destructive) { confirmSignOut = true }
                Button(String(localized: "Delete account"), role: .destructive) { showDelete = true }
            } footer: {
                Text("Deleting your account removes it and all synced data from the server, and this account's data from this iPhone.")
            }

            if let message { SCSection { Text(message).font(.footnote).foregroundStyle(.red) } }
        }
        .disabled(working)
        .refreshable { await sync.refreshProfile() }
        .task {
            await sync.refreshProfile()
            legacy = app.host?.legacySummary()
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            act {
                guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                try await sync.uploadAvatar(image)
                photo = nil
            }
        }
        .alert(String(localized: "Username"), isPresented: $editingName) {
            TextField(String(localized: "Username"), text: $newName).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(String(localized: "Save")) { act { try await sync.updateUsername(newName.trimmingCharacters(in: .whitespaces)) } }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { Text("3–30 characters: letters, numbers, dot, underscore, hyphen.") }
        .confirmationDialog(String(localized: "Sign out of SmartCode?"), isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(String(localized: "Sign out")) { act { try await sync.signOut() } }
            Button(String(localized: "Sign out and remove data from this iPhone"), role: .destructive) { act { try await sync.signOut(removeLocalData: true) } }
        } message: {
            Text("Everything that is synced stays in your account. Another account that signs in here starts with its own data, keys and settings and never sees yours. If you also remove the data from this iPhone, AI provider keys and sign-ins, attachments and files over 3 MB are deleted, because they are not stored on the server.")
        }
        .sheet(isPresented: $showDelete) { DeleteAccountView() }
        .sheet(item: $exportURL) { f in ActivityShareSheet(items: [f.url]) }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        working = true
        message = nil
        Task {
            defer { working = false }
            do { try await work(); Haptics.success() }
            catch { message = (error as? SyncService.ServerError)?.message ?? error.localizedDescription; Haptics.warning() }
        }
    }
}

struct ChangePasswordView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirm = ""
    @State private var visible = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.m) {
                PasswordField(String(localized: "Current password"), text: $current, visible: $visible, newPassword: false, isError: false)
                PasswordField(String(localized: "New password"), text: $new, visible: $visible, newPassword: true, isError: false)
                if !new.isEmpty { PasswordStrengthView(password: new) }
                PasswordField(String(localized: "Repeat password"), text: $confirm, visible: $visible, newPassword: true, isError: !confirm.isEmpty && confirm != new)
                if let error { Text(error).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading) }
                PrimaryButton(String(localized: "Change password"), working: working,
                              enabled: !current.isEmpty && PasswordStrength.problem(new) == nil && new == confirm) {
                    working = true
                    Task {
                        defer { working = false }
                        do {
                            _ = try await app.sync.changePassword(current: current, new: new)
                            Haptics.success()
                            dismiss()
                        } catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
                    }
                }
                Text("Other devices will be signed out.").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(DS.Spacing.xl)
        }
        .scScreen()
        .navigationTitle(String(localized: "Change password"))
    }
}

struct ChangeEmailView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var visible = false
    @State private var code = ""
    @State private var sent = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.m) {
                if !sent {
                    AuthField(String(localized: "New e-mail address"), text: $email, kind: .email, isError: false)
                    PasswordField(String(localized: "Password"), text: $password, visible: $visible, newPassword: false, isError: false)
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    PrimaryButton(String(localized: "Send code"), working: working, enabled: email.contains("@") && !password.isEmpty) {
                        run { try await app.sync.requestEmailChange(to: email.trimmingCharacters(in: .whitespaces), password: password); sent = true }
                    }
                } else {
                    Text(String(localized: "Enter the code we sent to \(email).")).font(.subheadline).foregroundStyle(.secondary)
                    CodeField(code: $code)
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    PrimaryButton(String(localized: "Confirm"), working: working, enabled: code.count == 6) {
                        run { try await app.sync.confirmEmailChange(code: code); dismiss() }
                    }
                }
            }
            .padding(DS.Spacing.xl)
        }
        .scScreen()
        .navigationTitle(String(localized: "Change e-mail"))
    }

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do { try await work(); Haptics.success() }
            catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
        }
    }
}

struct DevicesView: View {
    @Environment(AppState.self) private var app
    @State private var sessions: [SyncService.DeviceSession] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        Form {
            SCSection {
                if loading { ProgressView().frame(maxWidth: .infinity) }
                ForEach(sessions) { s in
                    HStack {
                        Image(systemName: s.label.localizedCaseInsensitiveContains("iphone") ? "iphone" : s.label.localizedCaseInsensitiveContains("ipad") ? "ipad" : "desktopcomputer")
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.label.isEmpty ? String(localized: "Unknown device") : s.label)
                            Text(s.current ? String(localized: "This device") : (s.lastUsed.map { date -> String in
                                let when = date.formatted(.relative(presentation: .named).locale(AppLanguage.locale))
                                return String(localized: "Active \(when)")
                            } ?? ""))
                                .font(.caption).foregroundStyle(s.current ? .green : .secondary)
                        }
                    }
                    .swipeActions {
                        if !s.current {
                            Button(String(localized: "Sign out"), role: .destructive) { Task { await revoke(s) } }
                                .tint(.red)
                        }
                    }
                }
            } header: { Text("Signed-in devices") } footer: { Text("Swipe left to sign out a device.") }
            if sessions.contains(where: { !$0.current }) {
                SCSection {
                    Button(String(localized: "Sign out all other devices"), role: .destructive) {
                        Task {
                            do { _ = try await app.sync.revokeOtherSessions(); await load() }
                            catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
                        }
                    }
                }
            }
            if let error { SCSection { Text(error).font(.footnote).foregroundStyle(.red) } }
        }
        .scScreen()
        .navigationTitle(String(localized: "Devices"))
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do { sessions = try await app.sync.sessions(); error = nil }
        catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
        loading = false
    }

    private func revoke(_ s: SyncService.DeviceSession) async {
        do { try await app.sync.revokeSession(s.id); await load() }
        catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
    }
}

struct DeleteAccountView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var visible = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.Spacing.m) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.red)
                    Text("Delete SmartCode account").font(.title3.bold())
                    Text("Your account and all synced data are deleted from the server. This cannot be undone. Chats on this iPhone stay.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    PasswordField(String(localized: "Password"), text: $password, visible: $visible, newPassword: false, isError: error != nil)
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    Button(role: .destructive) {
                        working = true
                        Task {
                            defer { working = false }
                            do { try await app.sync.deleteAccount(password: password); dismiss() }
                            catch { self.error = (error as? SyncService.ServerError)?.message ?? error.localizedDescription }
                        }
                    } label: {
                        HStack {
                            if working { ProgressView() }
                            Text("Delete account permanently").fontWeight(.semibold)
                        }
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Color.red.opacity(password.isEmpty ? 0.35 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .disabled(password.isEmpty || working)
                }
                .padding(DS.Spacing.xl)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The account's API keys on the server (SmartCode Secure Vault).
private struct VaultSection: View {
    let vault: VaultSync
    @State private var confirmRemoveAll = false

    var body: some View {
        SCSection {
            Toggle(isOn: Binding(get: { vault.enabled != false }, set: { on in Task { await vault.setEnabled(on) } })) {
                Label(String(localized: "Sync API keys with my account"), systemImage: "key.icloud")
            }
            .accessibilityIdentifier("vaultToggle")
            if vault.enabled != false {
                if vault.items.isEmpty && !vault.isWorking {
                    Text(String(localized: "No keys stored in your account yet.")).font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(vault.items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(VaultNames.label(item.name))
                            Text(item.masked).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { Task { await vault.removeFromAccount(item.name) } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                            .accessibilityLabel(String(localized: "Remove from account"))
                    }
                }
                LabeledContent(String(localized: "Last sync")) {
                    if vault.isWorking { ProgressView() }
                    else { Text(vault.lastSync.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—") }
                }
                Button(String(localized: "Restore keys now")) { Task { await vault.restore() } }.disabled(vault.isWorking)
                if !vault.items.isEmpty {
                    Button(String(localized: "Remove all keys from my account"), role: .destructive) { confirmRemoveAll = true }
                }
            }
            if let error = vault.lastError { Text(error).font(.footnote).foregroundStyle(.orange) }
        } header: {
            Text(String(localized: "API keys (Secure Vault)"))
        } footer: {
            Text(String(localized: "Your API keys, base URLs and search/3D keys are stored AES-256 encrypted on your SmartCode server, for this account only, and come back automatically after a new install or on another device. Only masked keys are shown here. Off = keys stay only on this device."))
        }
        .task { try? await vault.reloadList() }
        .confirmationDialog(String(localized: "Remove all keys from my account?"), isPresented: $confirmRemoveAll, titleVisibility: .visible) {
            Button(String(localized: "Remove from account"), role: .destructive) { Task { await vault.removeAllFromAccount() } }
        } message: {
            Text(String(localized: "The keys stay on this iPhone. Syncing is switched off."))
        }
    }
}

