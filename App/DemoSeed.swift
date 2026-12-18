import Foundation
import SwiftData
import SmartCodeKit

/// Sample content for automated UI screenshots only (`-uitesting -seed-demo`, in-memory store).
/// Never runs for real users.
enum DemoSeed {
    /// Sample chat to open after start-up (UI tests of a chat with messages).
    @MainActor static var demoChatID: UUID?

    /// Called after bootstrap (which starts with a new chat), so the selection is not reset.
    @MainActor
    static func openRequestedChat(app: AppState) {
        if let id = demoChatID { app.openThread(id) }
    }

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
        seedDynamicUI(context: context)
        try? context.save()
        // UI tests of a chat with messages (keyboard, selection) open the first sample chat directly.
        if args.contains("-open-demo-chat"), let t = first { demoChatID = t.id }
    }

    /// UI-test sample: an answer with native components and a finished DeepSearch card (test data only,
    /// clearly fictional values, never shown to users).
    @MainActor
    private static func seedDynamicUI(context: ModelContext) {
        let t = ChatThread(title: "UI-Test: Komponenten")
        t.updatedAt = Date().addingTimeInterval(60)
        context.insert(t)
        let user = StoredMessage(role: .user, text: "Zeig mir die Testdaten als Diagramm.")
        user.thread = t
        context.insert(user)
        let fence = "```"
        let answer = StoredMessage(role: .assistant, text: """
        Testdaten für den UI-Test [S1].

        \(fence)smartui
        {"type":"statisticCard","title":"Kennzahlen (Testdaten)","items":[{"label":"Wert A","value":"42","delta":"+3 %"},{"label":"Wert B","value":"17","delta":"-2 %"}]}
        \(fence)

        \(fence)smartui
        {"type":"barChart","title":"Verteilung (Testdaten)","unit":"%","data":[{"label":"Alpha","value":40},{"label":"Beta","value":30},{"label":"Gamma","value":20},{"label":"Delta","value":10}],"footnote":"Fiktive Testwerte"}
        \(fence)

        \(fence)smartui
        {"type":"lineChart","title":"Verlauf (Testdaten)","series":[{"name":"Reihe","points":[{"x":"2021","y":3},{"x":"2022","y":5},{"x":"2023","y":4},{"x":"2024","y":7}]}]}
        \(fence)

        \(fence)smartui
        {"type":"pieChart","title":"Anteile (Testdaten)","unit":"%","data":[{"label":"Eins","value":50},{"label":"Zwei","value":30},{"label":"Drei","value":20}]}
        \(fence)

        \(fence)smartui
        {"type":"table","title":"Tabelle (Testdaten)","columns":["Name","Wert","Kategorie","Notiz"],"rows":[["A",1,"x","kurz"],["B",2,"y","etwas länger"],["C",3,"z","—"]]}
        \(fence)

        \(fence)smartui
        {"type":"timeline","title":"Zeitstrahl (Testdaten)","events":[{"date":"2020","title":"Start"},{"date":"2022","title":"Mitte","detail":"Beschreibung"},{"date":"2024","title":"Heute"}]}
        \(fence)
        """, modelName: "Claude", provider: .anthropic)
        answer.isComplete = true
        answer.thread = t
        var p = ResearchProgress(question: "Testfrage", mode: .standard, maxPages: 100, startedAt: Date().addingTimeInterval(-95))
        p.phase = .done
        p.finishedAt = Date()
        p.discovered = 64; p.fetched = 38; p.analyzed = 31; p.used = 2; p.queries = 6
        p.sources = [
            ResearchSource(id: 1, url: "https://example.org/test", title: "Testquelle (UI-Test)", publisher: "example.org", published: "2024-01-01",
                           accessed: Date(), quality: 0.6, tier: .general, relevance: 1, corroboration: 1, language: "de", kind: "html"),
            ResearchSource(id: 2, url: "https://example.com/test", title: "Zweite Testquelle", publisher: "example.com", published: nil,
                           accessed: Date(), quality: 0.55, tier: .general, relevance: 0.8, corroboration: 0, language: "de", kind: "html"),
        ]
        answer.researchRaw = p.encoded()
        context.insert(answer)
    }
}
