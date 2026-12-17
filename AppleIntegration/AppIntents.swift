import AppIntents
import SwiftUI
import SmartCodeKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Actions requested from Siri, Shortcuts or Spotlight; the app picks them up when it is open.
@Observable
@MainActor
final class IntentInbox {
    enum Action: Equatable {
        case newChat
        case ask(String)
        case open(AppState.SidebarDestination)
    }
    static let shared = IntentInbox()
    var pending: Action?
}

struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "New Chat"
    static let description = IntentDescription("Opens a new SmartCode chat.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.shared.pending = .newChat
        return .result()
    }
}

struct AskSmartCodeIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask SmartCode"
    static let description = IntentDescription("Opens SmartCode and sends your question in a new chat.")
    static let openAppWhenRun = true

    @Parameter(title: "Question", requestValueDialog: "What do you want to ask?")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.shared.pending = .ask(question)
        return .result()
    }
}

struct OpenDeveloperToolsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Developer Tools"
    static let description = IntentDescription("JSON, Base64, JWT, hashes, regex and more – offline.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.shared.pending = .open(.tools)
        return .result()
    }
}

struct OpenProjectsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Projects"
    static let description = IntentDescription("Shows your SmartCode projects.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.shared.pending = .open(.projects)
        return .result()
    }
}

#if canImport(FoundationModels)
/// Answers right inside Siri / Shortcuts with Apple Intelligence – on the device, without opening the app.
@available(iOS 26.0, *)
struct QuickAskOnDeviceIntent: AppIntent {
    static let title: LocalizedStringResource = "Quick Question (on device)"
    static let description = IntentDescription("Answers a short question with Apple Intelligence on this iPhone. Nothing is sent to the internet.")

    @Parameter(title: "Question", requestValueDialog: "What do you want to know?")
    var question: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard SystemLanguageModel.default.isAvailable else {
            let msg = String(localized: "Apple Intelligence is not available on this device right now.")
            return .result(value: msg, dialog: IntentDialog(stringLiteral: msg))
        }
        let session = LanguageModelSession(instructions: "You are SmartCode, a concise programming assistant. Answer in the user's language in a few sentences.")
        let answer = try await session.respond(to: question).content
        return .result(value: answer, dialog: IntentDialog(stringLiteral: answer))
    }
}
#endif

struct SmartCodeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskSmartCodeIntent(),
                    phrases: ["Ask \(.applicationName)", "Frag \(.applicationName)", "\(.applicationName) fragen"],
                    shortTitle: "Ask SmartCode",
                    systemImageName: "bubble.left.and.text.bubble.right")
        AppShortcut(intent: NewChatIntent(),
                    phrases: ["New chat in \(.applicationName)", "Neuer Chat in \(.applicationName)"],
                    shortTitle: "New Chat",
                    systemImageName: "square.and.pencil")
        AppShortcut(intent: OpenDeveloperToolsIntent(),
                    phrases: ["Open \(.applicationName) tools", "\(.applicationName) Tools öffnen"],
                    shortTitle: "Developer Tools",
                    systemImageName: "wrench.and.screwdriver")
        AppShortcut(intent: OpenProjectsIntent(),
                    phrases: ["Open \(.applicationName) projects", "\(.applicationName) Projekte öffnen"],
                    shortTitle: "Projects",
                    systemImageName: "folder")
    }
}
