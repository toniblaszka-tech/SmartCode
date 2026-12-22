import SwiftUI
import SwiftData
import AppIntents

@main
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
    @State private var host = AppHost(uiTesting: SmartCodeApp.isUITesting)
    /// Cold start only: the animation never repeats on tab switches or returning from the background.
    @State private var splashDone = SmartCodeApp.isUITesting

    var body: some Scene {
        WindowGroup {
            AccountSpaceRoot(host: host, splashDone: $splashDone)
        }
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
