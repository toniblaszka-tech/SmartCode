import SwiftUI

/// Settings › SmartCode Account & Sync: sign in to your SmartCode server so the same chats
/// appear on the iPhone and in the web app on your PC.
struct SmartCodeAccountView: View {
    @Environment(AppState.self) private var app
    @State private var server = ""
    @State private var email = ""
    @State private var password = ""
    @State private var register = false
    @State private var registrationOpen = false
    @State private var working = false
    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var showCustomServer = false

    var body: some View {
        let sync = app.sync
        Form {
            if sync.isSignedIn {
                SCSection {
                    LabeledContent(String(localized: "Account"), value: sync.email ?? "")
                    LabeledContent(String(localized: "Server"), value: sync.serverURL?.host ?? "")
                    LabeledContent(String(localized: "Last sync")) {
                        if sync.isSyncing { ProgressView() }
                        else { Text(sync.lastSync.map { $0.formatted(date: .omitted, time: .shortened) } ?? "—") }
                    }
                    Button(String(localized: "Sync now")) { Task { await sync.syncNow() } }
                        .disabled(sync.isSyncing)
                } footer: {
                    Text("Your chats sync automatically. Image and PDF attachments stay on this iPhone.")
                }
                if let url = sync.serverURL {
                    SCSection {
                        Link(destination: url) { Label(String(localized: "Open web app"), systemImage: "safari") }
                        ShareLink(item: url) { Label(String(localized: "Send link to PC"), systemImage: "square.and.arrow.up") }
                    } footer: {
                        Text("Open this address in the browser on your PC and sign in with the same e-mail and password.")
                    }
                }
                SCSection {
                    Button(String(localized: "Sign out"), role: .destructive) { confirmSignOut = true }
                    Button(String(localized: "Delete account"), role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("Deleting your account removes it and all synced chats from the server. Chats on this iPhone stay.")
                }
            } else {
                if SyncService.builtInServer == nil || showCustomServer {
                SCSection {
                    TextField("smartcode.example.com", text: $server)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { Task { registrationOpen = await sync.registrationOpen(at: server) } }
                } header: { Text("Server") } footer: {
                    Text("The address of your SmartCode server (see Documentation/SYNC.md for the one-time setup).")
                }
                }
                SCSection {
                    TextField(String(localized: "E-mail"), text: $email)
                        .keyboardType(.emailAddress).textContentType(.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(String(localized: "Password (min. 10 characters)"), text: $password)
                        .textContentType(register ? .newPassword : .password)
                    if registrationOpen {
                        Picker("", selection: $register) {
                            Text("Sign in").tag(false)
                            Text("Create account").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                SCSection {
                    Button {
                        working = true
                        Task {
                            if await sync.signIn(server: server, email: email, password: password, register: register) { password = "" }
                            working = false
                        }
                    } label: {
                        HStack {
                            Text(register ? String(localized: "Create account") : String(localized: "Sign in"))
                            if working { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(working || (server.isEmpty && SyncService.builtInServer == nil) || email.isEmpty || password.count < 10)
                    if SyncService.builtInServer != nil && !showCustomServer {
                        Button(String(localized: "Use my own server")) { showCustomServer = true }
                            .font(.footnote)
                    }
                }
            }
            if let error = sync.lastError {
                SCSection { Text(error).foregroundStyle(.red).font(.footnote) }
            }
        }
        .scScreen()
        .navigationTitle(String(localized: "SmartCode Account"))
        .onChange(of: server) { _, value in
            Task {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if value == server { registrationOpen = await sync.registrationOpen(at: value) }
            }
        }
        .task { if server.isEmpty, let builtIn = SyncService.builtInServer { registrationOpen = await sync.registrationOpen(at: builtIn) } }
        .confirmationDialog(String(localized: "Delete your SmartCode account?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(String(localized: "Delete account"), role: .destructive) { Task { _ = await sync.deleteAccount() } }
        } message: {
            Text("This cannot be undone.")
        }
        .confirmationDialog(String(localized: "Sign out of SmartCode?"), isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(String(localized: "Sign out"), role: .destructive) { Task { await sync.signOut() } }
        } message: {
            Text("Chats stay on this iPhone and on the server, but stop syncing.")
        }
    }
}
