import SwiftUI
import SwiftData
import AppIntents

@main
struct SmartCodeApp: App {
    private static let isUITesting = ProcessInfo.processInfo.arguments.contains("-uitesting")
    static var isUITestingShared: Bool { isUITesting }
    @State private var appState = AppState(inMemory: SmartCodeApp.isUITesting)
    /// Cold start only: the animation never repeats on tab switches or returning from the background.
    @State private var splashDone = SmartCodeApp.isUITesting
    private let container = Persistence.makeContainer(inMemory: SmartCodeApp.isUITesting)

    var body: some Scene {
        WindowGroup {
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
                .environment(\.readingSerif, appState.settings.data.readingSerif ?? false)
                .tint(appState.settings.data.theme.controlTint)
                .toggleStyle(AccentToggleStyle(tint: appState.settings.data.theme.toggleTint))
                .preferredColorScheme(appState.settings.data.theme.forcedScheme ?? colorScheme)
                .onChange(of: appState.settings.data.theme, initial: true) { _, theme in ThemeApplier.applyUIKit(theme) }
                .task {
                    DiagnosticsCollector.shared.start()
                    NotificationRouter.shared.start()
                    NotificationRouter.shared.onOpenThread = { id in appState.openThread(id) }
                    NetworkMonitor.shared.onReconnect = { appState.resumeInterruptedChats() }
                    appState.sync.attach(container)
                    DemoSeed.applyIfRequested(app: appState, context: container.mainContext)
                    await appState.bootstrap()
                }
                .onOpenURL { url in
                    // smartcode://oauth/complete is consumed by ASWebAuthenticationSession;
                    // smartcode://new opens a new chat (App Shortcut / widget).
                    if url.host == "new" { appState.openThread(nil) }
                }
        }
        .modelContainer(container)
    }

    private var colorScheme: ColorScheme? {
        switch appState.settings.data.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

