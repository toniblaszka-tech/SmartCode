import Foundation
import Observation
import SwiftData
import SwiftUI

/// Where one SmartCode account keeps its data on this device.
///
/// Every account has its own local database (chats, projects, memory, agents), its own settings, its own
/// Keychain entries (AI provider keys and sign-ins, connector logins, worker token), its own plugins and
/// 3D scenes. Signing out and signing in with another account therefore starts with that account's own
/// data and connections – nothing of the previous account is visible or used.
///
/// - The data that existed before accounts ("legacy" storage: the default store, standard settings and the
///   original Keychain service) belongs to exactly one account: the one that was signed in when this
///   version was installed, or the first account that chooses to take it over.
/// - While signed out, the app runs on an empty in-memory space (only the sign-in screen is reachable).
/// - The session (who is signed in) is global and lives in its own Keychain service.
struct AccountSpace: Equatable {
    enum Kind: Equatable { case legacy, account, signedOut, uiTests }

    let kind: Kind
    /// Identifies the storage (two accounts never share one; the legacy owner maps to "legacy").
    let storageKey: String
    let defaults: UserDefaults
    let suiteName: String?
    let keychainService: String
    let directory: URL
    /// nil = in memory only.
    let storeURL: URL?

    static func == (a: AccountSpace, b: AccountSpace) -> Bool { a.storageKey == b.storageKey }

    var persistsUsage: Bool { kind == .legacy || kind == .account }
    var syncsWithServer: Bool { kind == .legacy || kind == .account }

    // MARK: Locations

    static var supportRoot: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static let legacyKeychainService = "app.smartcode.credentials"
    static let sessionKeychainService = "app.smartcode.session"
    static var legacyStoreURL: URL { ModelConfiguration(schema: Persistence.schema).url }

    private static let legacyOwnerKey = "smartcode.space.legacyOwner"
    private static let legacyMigratedKey = "smartcode.space.legacyMigrated"
    static let legacyOwnerPendingKey = "smartcode.space.legacyOwnerPending"

    /// The account that owns the data from before accounts (nil = nobody yet).
    static var legacyOwner: String? {
        get { UserDefaults.standard.string(forKey: legacyOwnerKey) }
        set { UserDefaults.standard.set(newValue, forKey: legacyOwnerKey) }
    }

    static var legacy: AccountSpace {
        AccountSpace(kind: .legacy, storageKey: "legacy", defaults: .standard, suiteName: nil,
                     keychainService: legacyKeychainService, directory: supportRoot, storeURL: legacyStoreURL)
    }

    static func account(_ id: String) -> AccountSpace {
        if legacyOwner == id { return legacy }
        let safe = sanitized(id)
        let dir = supportRoot.appendingPathComponent("Accounts", isDirectory: true).appendingPathComponent(safe, isDirectory: true)
        let suite = "smartcode.space.\(safe)"
        return AccountSpace(kind: .account, storageKey: "account-\(safe)", defaults: UserDefaults(suiteName: suite) ?? .standard,
                            suiteName: suite, keychainService: "\(legacyKeychainService).\(safe)", directory: dir,
                            storeURL: dir.appendingPathComponent("SmartCode.store"))
    }

    static var signedOut: AccountSpace {
        let suite = "smartcode.space.signedout"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smartcode-signed-out", isDirectory: true)
        return AccountSpace(kind: .signedOut, storageKey: "signed-out", defaults: UserDefaults(suiteName: suite) ?? .standard,
                            suiteName: suite, keychainService: "app.smartcode.signedout", directory: dir, storeURL: nil)
    }

    static var uiTests: AccountSpace {
        AccountSpace(kind: .uiTests, storageKey: "uitests", defaults: UserDefaults(suiteName: "smartcode.uitests")!,
                     suiteName: "smartcode.uitests", keychainService: "app.smartcode.uitests", directory: supportRoot, storeURL: nil)
    }

    static func sanitized(_ id: String) -> String {
        String(id.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }.prefix(64))
    }

    // MARK: Database

    @MainActor
    func makeContainer() -> ModelContainer {
        guard let storeURL else { return Persistence.makeContainer(inMemory: true) }
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if kind == .legacy { return Persistence.makeContainer(inMemory: false) }
        LocalProtection.pinContents(of: storeURL.deletingLastPathComponent())
        do {
            let container = try ModelContainer(for: Persistence.schema, configurations: ModelConfiguration(schema: Persistence.schema, url: storeURL))
            LocalProtection.pin(storeURL)   // again: the store files exist only after the container opened them
            return container
        } catch {
            return Persistence.makeContainer(inMemory: true)
        }
    }

    // MARK: Migration from the version without account spaces

    /// Moves the session tokens out of the shared Keychain service into the global session service.
    @MainActor
    static func migrateSessionTokens() {
        let old = KeychainStore(service: legacyKeychainService)
        let session = KeychainStore(service: sessionKeychainService)
        for key in [SyncService.tokenKey, SyncService.refreshKey] {
            guard (try? session.readNow(key)) == nil, let data = try? old.readNow(key) else { continue }
            if (try? session.writeNow(data, for: key)) != nil { try? old.deleteNow(key) }
        }
    }

    /// Runs once: the account signed in while this version is installed keeps the existing data.
    @MainActor
    static func migrateLegacyOwnership() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: legacyMigratedKey) else { return }
        let session = SyncService.storedSession()
        if session.signedIn {
            if let id = session.accountID { legacyOwner = id } else { d.set(true, forKey: legacyOwnerPendingKey) }
        }
        d.set(true, forKey: legacyMigratedKey)
    }

    /// Chats, projects and other items in the legacy storage that no account owns yet.
    @MainActor
    static func unclaimedLegacySummary() -> SyncService.ImportSummary? {
        guard legacyOwner == nil, FileManager.default.fileExists(atPath: legacyStoreURL.path),
              let container = try? ModelContainer(for: Persistence.schema,
                                                  configurations: ModelConfiguration(schema: Persistence.schema, url: legacyStoreURL, allowsSave: false))
        else { return nil }
        let context = ModelContext(container)
        let chats = ((try? context.fetch(FetchDescriptor<ChatThread>())) ?? []).filter { !$0.messages.isEmpty }.count
        let projects = (try? context.fetchCount(FetchDescriptor<Project>())) ?? 0
        let other = ((try? context.fetchCount(FetchDescriptor<MemoryItem>())) ?? 0) + ((try? context.fetchCount(FetchDescriptor<CustomAgent>())) ?? 0)
        guard chats + projects + other > 0 else { return nil }
        return SyncService.ImportSummary(chats: chats, projects: projects, other: other)
    }

    // MARK: Removing an account's data from this device

    /// Files of the legacy storage that belong to its owner (other files in Application Support are global).
    private static let legacyFiles = ["connectors.json", "plugins.json", "usage.json", "smartcode-sync-docs.json", "Scenes3D"]

    /// Deletes this space's local copy: database, settings, Keychain entries, files. Call only while the
    /// space is not in use.
    @MainActor
    func removeLocalData() {
        let fm = FileManager.default
        if let storeURL {
            for suffix in ["", "-wal", "-shm"] { try? fm.removeItem(atPath: storeURL.path + suffix) }
        }
        try? KeychainStore(service: keychainService).deleteAllNow()
        switch kind {
        case .account:
            try? fm.removeItem(at: directory)
            if let suiteName { defaults.removePersistentDomain(forName: suiteName) }
        case .legacy:
            for name in Self.legacyFiles { try? fm.removeItem(at: directory.appendingPathComponent(name)) }
            let global: Set<String> = ["smartcode.sync.url", "smartcode.sync.email"]
            for key in defaults.dictionaryRepresentation().keys where !global.contains(key)
                && (key.hasPrefix("smartcode.sync.") || key.hasPrefix("draft.") || key == AppSettings.defaultsKey
                    || key == WorkerClient.urlDefaultsKey || key == AccountManager.activeAccountDefaultsKey) {
                defaults.removeObject(forKey: key)
            }
            Self.legacyOwner = nil
        case .signedOut, .uiTests:
            break
        }
    }
}

/// Owns the app state of the account space in use and replaces it when the signed-in account changes.
@Observable
@MainActor
final class AppHost {
    private(set) var state: AppState
    private(set) var container: ModelContainer
    private(set) var space: AccountSpace
    @ObservationIgnored private let pinned: Bool
    @ObservationIgnored private var servicesStarted = false

    init(uiTesting: Bool) {
        #if DEBUG
        TestHooks.prepare()
        #endif
        pinned = uiTesting
        if !uiTesting {
            let session = KeychainStore(service: AccountSpace.sessionKeychainService)
            SyncService.repairStoredSession(sameInstall: ProtectedStorage.isKnownInstall, read: session.readNow)
            ProtectedStorage.markInstall()
            AccountSpace.migrateSessionTokens()
            AccountSpace.migrateLegacyOwnership()
        }
        if uiTesting {
            // Every UI-test launch starts clean, like the in-memory state before account spaces
            // (no drafts, settings or sign-ins left over from the previous test).
            UserDefaults().removePersistentDomain(forName: "smartcode.uitests")
            try? KeychainStore(service: "app.smartcode.uitests").deleteAllNow()
        }
        let space = uiTesting ? AccountSpace.uiTests : Self.desiredSpace()
        let built = Self.build(space)
        self.space = space
        self.state = built.state
        self.container = built.container
        wire(built.state)
    }

    /// The space for the session on this device.
    private static func desiredSpace() -> AccountSpace {
        let session = SyncService.storedSession()
        guard session.signedIn else { return .signedOut }
        guard let id = session.accountID else { return .legacy }   // older install: profile arrives shortly
        return .account(id)
    }

    private static func build(_ space: AccountSpace) -> (state: AppState, container: ModelContainer) {
        Scene3DStore.activate(root: space.directory.appendingPathComponent("Scenes3D", isDirectory: true))
        Drafts.defaults = space.defaults
        return (AppState(space: space), space.makeContainer())
    }

    private func wire(_ state: AppState) {
        state.host = self
        state.sync.onEvent = { [weak self] event in self?.handle(event) }
    }

    /// Start-up work for the space in use (runs again after every account switch).
    func start() async {
        let appState = state
        if !servicesStarted {
            servicesStarted = true
            DiagnosticsCollector.shared.start()
            NotificationRouter.shared.start()
        }
        NotificationRouter.shared.onOpenThread = { [weak self] id in self?.state.openThread(id) }
        NetworkMonitor.shared.onReconnect = { [weak self] in
            self?.state.resumeInterruptedChats()
            Task { await self?.state.sync.restoreSession() }
        }
        if space.kind == .account, let id = appState.sync.profile?.id,
           !UserDefaults.standard.bool(forKey: Self.askedKey(id)), let summary = AccountSpace.unclaimedLegacySummary() {
            appState.sync.pendingImport = summary
        }
        appState.sync.attach(container)
        #if DEBUG
        DemoSeed.applyIfRequested(app: appState, context: container.mainContext)
        // UI tests: open the sample chat right away – loading the models can take a while and must not
        // switch the chat underneath a running test.
        DemoSeed.openRequestedChat(app: appState)
        #endif
        await appState.bootstrap()
        #if DEBUG
        if TestHooks.streamDemo {
            await appState.providers.register(StreamDemoProvider(), mode: .subscription)
            await appState.refreshModels()
            if let i = TestHooks.arguments.firstIndex(of: "-demo-model"), TestHooks.arguments.indices.contains(i + 1) {
                appState.chatViewModel(threadID: appState.selectedThreadID, context: container.mainContext)
                    .setSelection(.model("openai:subscription:" + TestHooks.arguments[i + 1]))
            }
            if TestHooks.arguments.contains("-demo-agents") {
                appState.chatViewModel(threadID: appState.selectedThreadID, context: container.mainContext).setSelection(.multiAgent)
            }
            TestHooks.autoSend(appState, context: container.mainContext)
            TestHooks.switchChats(appState, context: container.mainContext)
        }
        #endif
        // Secure Vault: the account's API keys come back on a new install / device, then the providers reload.
        if space.syncsWithServer && !pinned {
            appState.vault.onRestored = { [weak appState] in
                await appState?.accounts.bootstrap()
                await appState?.refreshModels()
            }
            Task { await appState.vault.restore() }
        }
        // Reconnect running server-side jobs and continue cut-off answers after a restart.
        if !pinned && space.syncsWithServer {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard appState === state else { return }
            appState.restoreRunningWork(context: container.mainContext)
        }
    }

    private static func askedKey(_ id: String) -> String { "smartcode.space.importAsked.\(AccountSpace.sanitized(id))" }

    // MARK: Account changes

    private func handle(_ event: SyncService.SessionEvent) {
        switch event {
        case .changed(let interactive):
            reconcile(unlock: interactive)
        case .removeLocalData:
            let old = space
            switchTo(.signedOut, unlock: true)
            old.removeLocalData()
        case .accountDeleted:
            let old = space
            switchTo(.signedOut, unlock: true)
            // The data from before accounts goes back to the device; a pure account copy is removed with the account.
            if old.kind == .legacy { AccountSpace.legacyOwner = nil } else { old.removeLocalData() }
        }
    }

    private func reconcile(unlock: Bool) {
        guard !pinned else { return }
        let session = SyncService.storedSession()
        if session.signedIn, let id = session.accountID, UserDefaults.standard.bool(forKey: AccountSpace.legacyOwnerPendingKey) {
            AccountSpace.legacyOwner = id
            UserDefaults.standard.removeObject(forKey: AccountSpace.legacyOwnerPendingKey)
        }
        let desired = Self.desiredSpace()
        guard desired != space else { return }
        let leaving = state.vault
        let signedOut = desired.kind == .signedOut && space.syncsWithServer
        switchTo(desired, unlock: unlock)
        // Signed out: the account's synced keys leave this device (restored at the next sign-in) – only when
        // everything is uploaded, otherwise they stay.
        if signedOut { Task { _ = await leaving.purgeLocalCopiesForSignOut() } }
    }

    private func switchTo(_ next: AccountSpace, unlock: Bool) {
        state.shutdown()
        let built = Self.build(next)
        if unlock { built.state.isLocked = false }
        space = next
        container = built.container
        state = built.state
        wire(built.state)
    }

    // MARK: Data from before accounts

    /// Whether data from before accounts can still be taken into the signed-in account.
    var canAdoptLegacyData: Bool { space.kind == .account && AccountSpace.legacyOwner == nil }

    func legacySummary() -> SyncService.ImportSummary? { canAdoptLegacyData ? AccountSpace.unclaimedLegacySummary() : nil }

    /// `takeOver`: the data from before accounts becomes this account's data (uploaded after a local backup).
    /// Otherwise it stays untouched on this device and can be taken over later in the account settings.
    func decideLegacyImport(takeOver: Bool) async {
        guard let id = state.sync.profile?.id else { return }
        UserDefaults.standard.set(true, forKey: Self.askedKey(id))
        state.sync.pendingImport = nil
        await AuditLog.shared.record("sync.import.decision", takeOver ? "import" : "later")
        guard takeOver, canAdoptLegacyData else {
            await state.sync.syncNow()
            return
        }
        AccountSpace.legacyOwner = id
        // Everything in it is uploaded to this account (nothing is duplicated: records keep their ids).
        UserDefaults.standard.set(true, forKey: SyncService.fullResyncKey)
        switchTo(.account(id), unlock: true)
    }
}
