import SwiftUI
import SwiftData
import AppIntents
import SmartCodeKit

/// Before SwiftUI starts: the language has to be known before iOS picks the texts of its own (permission questions, system sheets).
@main
enum SmartCodeMain {
    @MainActor static func main() {
        // Before the first unlock after a restart no setting can be read; `AppLaunch` loads it as soon as that is possible.
        if ProtectedStorage.isReadable { AppLanguage.shared.load() }
        SmartCodeApp.main()
    }
}

struct SmartCodeApp: App {
    // Test switches and sample data exist only in debug builds – the released app has no such back door.
    #if DEBUG
    private static let isUITesting = ProcessInfo.processInfo.arguments.contains("-uitesting")
    #else
    private static let isUITesting = false
    #endif
    static var isUITestingShared: Bool { isUITesting }
    static var showLoginInTests: Bool { ProcessInfo.processInfo.arguments.contains("-show-login") }
    /// Holds the state of the signed-in account's space and replaces it when the account changes.
    @State private var launch = AppLaunch(uiTesting: SmartCodeApp.isUITesting)
    /// Cold start only: the animation never repeats on tab switches or returning from the background.
    @State private var splashDone = SmartCodeApp.isUITesting

    var body: some Scene {
        WindowGroup {
            if let host = launch.host {
                AccountSpaceRoot(host: host, splashDone: $splashDone)
            } else {
                Color("LaunchBackground").ignoresSafeArea()
            }
        }
    }
}

/// Builds the app's state as soon as the storage of the device can be read. iOS may start the app in the background
/// before the iPhone was unlocked for the first time after a restart; everything then looks empty – settings,
/// account, tokens. The app waits for that moment instead of starting as "signed out".
@Observable
@MainActor
final class AppLaunch {
    private(set) var host: AppHost?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(uiTesting: Bool) {
        if uiTesting || ProtectedStorage.isReadable { host = AppHost(uiTesting: uiTesting); return }
        for name in [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.start() }
            })
        }
    }

    private func start() {
        guard host == nil, ProtectedStorage.isReadable else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        AppLanguage.shared.load()
        host = AppHost(uiTesting: false)
    }
}

/// Whether files, settings and Keychain entries can be read (they are encrypted until the first unlock after a restart).
enum ProtectedStorage {
    private static var marker: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("smartcode-install")
    }

    /// This installation has started before (a marker file; deleted together with the app).
    static var isKnownInstall: Bool { FileManager.default.fileExists(atPath: marker.path) }

    static func markInstall() {
        guard !isKnownInstall else { return }
        try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("1".utf8).write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static var isReadable: Bool {
        if isKnownInstall, (try? Data(contentsOf: marker)) == nil { return false }
        do { _ = try KeychainStore(service: AccountSpace.sessionKeychainService).readNow(SyncService.refreshKey) }
        catch let e as KeychainError where e.isLocked { return false }
        catch { return true }
        return true
    }
}

/// The whole app for one account space. A new space (another account signs in, or signing out) rebuilds
/// everything below with that space's own data, settings and connections.
private struct AccountSpaceRoot: View {
    let host: AppHost
    @Binding var splashDone: Bool

    var body: some View {
        let appState = host.state
        ZStack {
            RootView()
                // The app builds and initialises underneath the start animation.
                .opacity(splashDone ? 1 : 0)
                .scaleEffect(splashDone || UIAccessibility.isReduceMotionEnabled ? 1 : 0.97)
            if !splashDone {
                SplashView(background: appState.settings.data.theme.pageBackground) {
                    withAnimation(.easeOut(duration: 0.35)) { splashDone = true }
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .environment(appState)
        .environment(\.appTheme, appState.settings.data.theme)
        .environment(\.locale, AppLanguage.locale)
        // Text colour from the theme (Frese, Chromium); other themes keep the system label colour.
        .modifier(ThemeTextColor(color: appState.settings.data.theme.textPrimary))
        .environment(\.readingSerif, appState.settings.data.readingSerif ?? false)
        .tint(appState.settings.data.theme.controlTint)
        .toggleStyle(AccentToggleStyle(tint: appState.settings.data.theme.toggleTint))
        .preferredColorScheme(appState.settings.data.theme.forcedScheme ?? colorScheme(appState))
        .onChange(of: appState.settings.data.theme, initial: true) { _, theme in ThemeApplier.applyUIKit(theme) }
        .modelContainer(host.container)
        .id(host.space.storageKey)
        .task(id: host.space.storageKey) { await host.start() }
        .onOpenURL { url in
            // smartcode://oauth/complete is consumed by ASWebAuthenticationSession;
            // smartcode://new opens a new chat (App Shortcut / widget);
            // smartcode://chat/<id> opens a chat (notifications, background task UI).
            if url.host == "new" { host.state.openThread(nil) }
            if url.host == "chat", let id = UUID(uuidString: url.lastPathComponent) { host.state.openThread(id) }
        }
        // E-mails of the server follow the language of the app.
        .onChange(of: AppLanguage.current) { _, _ in Task { await appState.sync.syncLanguage() } }
    }

    private func colorScheme(_ appState: AppState) -> ColorScheme? {
        switch appState.settings.data.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// The theme's main text colour as the default foreground of the whole app (only when the theme defines one).
private struct ThemeTextColor: ViewModifier {
    let color: Color?
    func body(content: Content) -> some View {
        if let color { content.foregroundStyle(color) } else { content }
    }
}
