import SwiftUI
import SwiftData
import AppIntents

@main
struct SmartCodeApp: App {
    private static let isUITesting = ProcessInfo.processInfo.arguments.contains("-uitesting")
    static var isUITestingShared: Bool { isUITesting }
    @State private var appState = AppState(inMemory: SmartCodeApp.isUITesting)
    private let container = Persistence.makeContainer(inMemory: SmartCodeApp.isUITesting)

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .environment(\.appTheme, appState.settings.data.theme)
                .tint(appState.settings.data.theme.isStandard ? nil : appState.settings.data.theme.accent)
                .preferredColorScheme(appState.settings.data.theme.forcedScheme ?? colorScheme)
                .onChange(of: appState.settings.data.theme, initial: true) { _, theme in ThemeApplier.applyUIKit(theme) }
                .task {
                    DiagnosticsCollector.shared.start()
                    NotificationRouter.shared.start()
                    NotificationRouter.shared.onOpenThread = { id in appState.openThread(id) }
                    NetworkMonitor.shared.onReconnect = { appState.resumeInterruptedChats() }
                    appState.sync.attach(container)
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

/// App Shortcuts (Siri / Spotlight / Shortcuts app).
struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "New Chat"
    static let description = IntentDescription("Opens a new SmartCode chat.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        if let url = URL(string: "smartcode://new") { await UIApplication.shared.open(url) }
        return .result()
    }
}

struct SmartCodeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NewChatIntent(),
                    phrases: ["New chat in \(.applicationName)", "Neuer Chat in \(.applicationName)"],
                    shortTitle: "New Chat",
                    systemImageName: "square.and.pencil")
    }
}
