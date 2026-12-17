import Foundation
import SwiftData
import SmartCodeKit

/// Sample content for automated UI screenshots only (`-uitesting -seed-demo`, in-memory store).
/// Never runs for real users.
enum DemoSeed {
    @MainActor
    static func applyIfRequested(app: AppState, context: ModelContext) {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-uitesting") else { return }
        if args.contains("-force-light") { app.settings.data.appearance = .light }
        if args.contains("-force-dark") { app.settings.data.appearance = .dark }
        if let i = args.firstIndex(of: "-theme"), i + 1 < args.count { app.settings.data.themeID = args[i + 1] }
        guard args.contains("-seed-demo") else { return }

        let project = Project(name: "Shop", summary: "SwiftUI-Shop mit Warenkorb")
        context.insert(project)
        for (path, text) in [("Sources/Cart.swift", "struct Cart { var items: [Item] = [] }\n"), ("README.md", "# Shop\n")] {
            let file = ProjectFile(path: path, content: Data(text.utf8))
            file.project = project
            context.insert(file)
        }

        let titles = ["Login-Screen in SwiftUI", "API-Fehler 401 beheben", "Python-Skript für CSV", "Website für Bäckerei",
                      "Regex für E-Mail", "Datenbank-Schema planen", "Unit-Tests schreiben", "Git-Konflikt lösen", "Dark Mode einbauen"]
        var first: ChatThread?
        for (i, title) in titles.enumerated() {
            let t = ChatThread(title: title)
            t.updatedAt = Date().addingTimeInterval(TimeInterval(-i * 3_600))
            context.insert(t)
            if i == 0 { first = t }
        }
        if let t = first {
            let user = StoredMessage(role: .user, text: "Bau mir einen Login-Screen in SwiftUI mit E-Mail und Passwort.")
            user.thread = t
            context.insert(user)
            let answer = StoredMessage(role: .assistant, text: """
            Hier ist ein schlanker Login-Screen mit Validierung.

            ## Aufbau
            - E-Mail- und Passwortfeld
            - Button, der erst bei gültiger Eingabe aktiv ist
            - Fehlermeldung unter dem Formular

            File: LoginView.swift
            ```swift
            struct LoginView: View {
                @State private var email = ""
                @State private var password = ""

                var body: some View {
                    Form {
                        TextField("E-Mail", text: $email)
                        SecureField("Passwort", text: $password)
                        Button("Anmelden") { }
                            .disabled(email.isEmpty || password.count < 8)
                    }
                }
            }
            ```

            | Feld | Regel |
            |---|---|
            | E-Mail | gültiges Format |
            | Passwort | mindestens 8 Zeichen |
            """, modelName: "GPT-5", provider: .openAI)
            answer.isComplete = true
            answer.thread = t
            answer.activity = [
                ActivityEntry(kind: .update, title: "Denkt nach"),
                ActivityEntry(kind: .file, title: "LoginView.swift", path: "LoginView.swift"),
                ActivityEntry(kind: .update, title: "Fertig in 7 s"),
            ]
            context.insert(answer)
        }
        try? context.save()
    }
}
