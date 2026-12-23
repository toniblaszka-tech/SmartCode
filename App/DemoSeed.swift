#if DEBUG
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
        if args.contains("-seed-sign-in-providers") {
            SyncService.demoStatus = .init(registration: "open", emailVerification: true, passwordReset: true,
                                           providers: .init(apple: true, google: true, passkeys: false, github: true, discord: true))
        }
        if args.contains("-seed-linked-accounts") { SyncService.demoLinkedAccounts = Self.linkedAccountsDemo }
        if args.contains("-beta-gate") { BetaGate.demo = Self.betaStatus(role: nil, access: false) }
        if args.contains("-beta-terms") {
            var s = Self.betaStatus(role: nil, access: true)
            s.termsAccepted = false
            BetaGate.demo = s
        }
        if args.contains("-open-settings") { app.showSettings = true }
        if args.contains("-beta-admin") {
            BetaGate.demo = Self.betaStatus(role: "owner", access: true)
            BetaAdminAPI.demo = Self.betaAdminDemo
        }
        // UI tests: switch themes while the app runs (same path as the theme picker), every 8 s.
        // The diagnostics label reports the theme in use, so the test knows what the screen should show.
        if let i = args.firstIndex(of: "-theme-cycle"), i + 1 < args.count {
            let ids = args[i + 1].split(separator: ",").map(String.init)
            UITestDiagnostics.shared.probe = { [weak app] in "theme=\(app?.settings.data.themeID ?? "nil")" }
            Task { @MainActor in
                for id in ids {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    AnimationManager.animate(.theme) { app.settings.data.themeID = id }
                }
            }
        }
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
        var seeded: [ChatThread] = []
        for (i, title) in titles.enumerated() {
            let t = ChatThread(title: title)
            t.updatedAt = Date().addingTimeInterval(TimeInterval(-i * 3_600))
            context.insert(t)
            if i == 0 { first = t }
            seeded.append(t)
        }
        // UI tests of the sidebar status (test data only): real BackgroundTaskManager states for four sample chats.
        if args.contains("-seed-activity"), seeded.count >= 5 {
            let tasks = BackgroundTaskManager.shared
            let working = UUID(), research = UUID(), done = UUID(), failed = UUID()
            tasks.begin(working, title: seeded[1].title, threadID: seeded[1].id)
            tasks.report(working, amount: 120)
            tasks.begin(research, title: seeded[2].title, threadID: seeded[2].id, kind: .research)
            tasks.research(research, discovered: 12, fetched: 3)
            tasks.begin(done, title: seeded[3].title, threadID: seeded[3].id)
            tasks.end(done, outcome: .completed)
            tasks.begin(failed, title: seeded[4].title, threadID: seeded[4].id)
            tasks.end(failed, outcome: .failed, reason: "Testfehler")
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
            let began = Date().addingTimeInterval(-600)
            var log = WorkLog(startedAt: began)
            log.mark(.model, note: "GPT-5", now: began)
            log.start(.think, now: began)
            log.start(.write, now: began.addingTimeInterval(4))
            log.mark(.file, title: "LoginView.swift", path: "LoginView.swift", now: began.addingTimeInterval(6))
            log.close(.done, now: began.addingTimeInterval(7))
            // `-demo-work-states`: one step of every state, to look at the summary in all themes.
            if args.contains("-demo-work-states") {
                log = WorkLog(startedAt: began)
                func at(_ s: Double) -> Date { began.addingTimeInterval(s) }
                log.start(.prompt, now: at(0))
                log.start(.model, now: at(1)); log.finish(.model, note: "GPT-5", now: at(2))
                log.mark(.context, note: "Projektdateien: 3 · Erinnerungen: 2", now: at(2))
                log.mark(.level, note: "Hoch", now: at(2))
                log.start(.search, now: at(2))
                log.mark(.sources, note: "Quellen: 8", now: at(9))
                let tool = log.start(.tool, title: "GitHub · Issue lesen", detail: "{}", now: at(9))
                log.finish(tool, failed: true, now: at(12))
                log.start(.agent, title: "Seite bauen", key: "a", now: at(12)); log.finish(.agent, key: "a", failed: true, detail: "Zeitüberschreitung beim Anbieter.", now: at(20))
                log.start(.agent, title: "Seite prüfen", key: "b", state: .waiting, now: at(12)); log.skip(agent: "b", now: at(20))
                log.start(.check, note: "Claude Opus", now: at(20))
                log.start(.write, now: at(26))
                log.mark(.file, title: "LoginView.swift", path: "LoginView.swift", now: at(30))
                log.close(.done, now: at(84))
            }
            answer.workLog = log
            context.insert(answer)
        }
        seedDynamicUI(context: context)
        let generative = seedGenerativeUI(context: context)
        try? context.save()
        if args.contains("-open-generative-chat") { demoChatID = generative }
        // UI tests of a chat with messages (keyboard, selection) open the first sample chat directly.
        if args.contains("-open-demo-chat"), let t = first { demoChatID = t.id }
        if args.contains("-long-prompt"), let t = first {
            Drafts.save(String(repeating: "Dies ist ein sehr langer Prompt mit vielen Sätzen. ", count: 240), for: t.id)
        }
        // A long chat with messages of very different heights (scroll tests).
        if args.contains("-open-long-chat") {
            let t = ChatThread(title: "Langer Chat")
            context.insert(t)
            for i in 0..<40 {
                let q = StoredMessage(role: .user, text: "Frage \(i + 1)" + String(repeating: " mit etwas mehr Text", count: i % 5))
                q.createdAt = Date().addingTimeInterval(TimeInterval(-9_000 + i * 120))
                q.thread = t
                context.insert(q)
                let code = i % 3 == 0 ? "\n\n```swift\n" + (0..<(4 + i % 9)).map { "let wert\($0) = \($0)" }.joined(separator: "\n") + "\n```" : ""
                let table = i % 4 == 1 ? "\n\n| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |" : ""
                let a = StoredMessage(role: .assistant, text: "Antwort \(i + 1). " + String(repeating: "Ein Satz, der die Antwort länger macht. ", count: 1 + (i * 7) % 11) + code + table,
                                      modelName: "Test-Modell", provider: .openAI)
                a.createdAt = q.createdAt.addingTimeInterval(30)
                a.isComplete = true
                a.thread = t
                context.insert(a)
            }
            try? context.save()
            demoChatID = t.id
        }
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

    /// UI-test sample of the generative components (file card, writing block, live calculator chart, quiz).
    /// Fictional test data only.
    @MainActor
    @discardableResult
    private static func seedGenerativeUI(context: ModelContext) -> UUID {
        let t = ChatThread(title: "UI-Test: Generative")
        t.updatedAt = Date().addingTimeInterval(120)
        context.insert(t)
        let user = StoredMessage(role: .user, text: "Erstelle Testdateien und einen Sparrechner.")
        user.thread = t
        context.insert(user)
        let fence = "```"
        let answer = StoredMessage(role: .assistant, text: """
        Hier sind die Testinhalte.

        \(fence)smartui
        {"type":"calculator","title":"Sparplan (Testdaten)","inputs":[{"id":"monthly","label":"Monatlich","value":100,"min":0,"max":1000,"step":10,"unit":"€"},{"id":"rate","label":"Rendite","value":6,"min":0,"max":12,"step":0.5,"unit":"%"},{"id":"years","label":"Jahre","value":20,"min":1,"max":40,"step":1}],"outputs":[{"id":"r","label":"Monatszins","formula":"rate/100/12","decimals":5},{"label":"Endwert","formula":"monthly*((1+r)^(years*12)-1)/r","unit":"€","decimals":0}],"chart":{"variable":"year","from":"0","to":"years","step":1,"style":"area","xLabel":"Jahr","unit":"€","series":[{"name":"Depot","formula":"monthly*((1+r)^(year*12)-1)/r"},{"name":"Eingezahlt","formula":"monthly*12*year"}]}}
        \(fence)

        \(fence)smartui
        {"type":"quiz","title":"Quiz (Testdaten)","questions":[{"question":"Wie viel ist 2 + 2?","options":["3","4","5"],"answer":1,"explanation":"2 + 2 = 4."}]}
        \(fence)

        \(fence)smartui
        {"type":"writing","kind":"email","title":"E-Mail (Testdaten)","to":"team@example.com","subject":"Testbetreff","text":"Hallo Team,\\n\\ndies ist ein Testtext.\\n\\nViele Grüße"}
        \(fence)

        \(fence)smartui
        {"type":"file","name":"Lebenslauf Test.pdf","format":"pdf","content":"# Max Muster\\n\\n## Erfahrung\\n- iOS-Entwicklung\\n- **SwiftUI**"}
        \(fence)

        \(fence)smartui
        {"type":"file","name":"Budget Test.xlsx","format":"xlsx","sheets":[{"name":"Monate","columns":["Monat","Betrag"],"rows":[["Jan",100],["Feb",250]]}]}
        \(fence)
        """, modelName: "Claude", provider: .anthropic)
        answer.isComplete = true
        answer.thread = t
        context.insert(answer)
        return t.id
    }
}

extension DemoSeed {
    /// UI-test sample for Settings › Linked Accounts (never used outside `-uitesting`).
    static let linkedAccountsDemo = LinkedAccounts(
        providers: [
            .init(id: "apple", name: "Apple", configured: true, account: nil),
            .init(id: "google", name: "Google", configured: true, account: .init(
                provider: "google", email: "toni@gmail.com", displayName: "Toni", username: "Toni", avatarUrl: nil,
                linkedAt: "2026-11-02T10:00:00Z", lastLoginAt: "2026-12-21T09:30:00Z", needsReauth: false, privateRelay: false,
                permissions: .init(repositories: false, servers: false))),
            .init(id: "github", name: "GitHub", configured: true, account: .init(
                provider: "github", email: "toni@example.org", displayName: "Toni B", username: "toniblaszka", avatarUrl: nil,
                linkedAt: "2026-12-21T11:00:00Z", lastLoginAt: nil, needsReauth: false, privateRelay: false,
                permissions: .init(repositories: true, servers: false))),
            .init(id: "discord", name: "Discord", configured: true, account: nil),
        ],
        password: .init(set: false, email: "toni@gmail.com"), preferred: "google", methods: 2)
}

// MARK: - Closed beta (UI tests only: screenshots of the gate and the Beta-Verwaltung without a server)

extension DemoSeed {
    static func betaStatus(role: String?, access: Bool) -> BetaStatus {
        BetaStatus(phase: "active", maintenance: BetaMaintenance(enabled: false, message: "", until: nil),
                   versions: BetaVersions(minimum: nil, recommended: nil, latest: nil, notes: "", critical: false),
                   termsVersion: 1, signedIn: true, role: role,
                   access: access ? BetaAccess(status: "active", expiresAt: nil, grantedAt: nil, label: nil) : nil,
                   hasAccess: access, features: nil, limits: BetaLimits(jobsPerDay: 300, parallelJobs: 3), termsAccepted: true)
    }

    private static func iso(_ days: Double) -> String { ISO8601DateFormatter().string(from: Date().addingTimeInterval(days * 86_400)) }

    static var betaAdminDemo: [String: String] {
        let codes = """
        {"codes":[
         {"id":"c1","name":"Lena","description":"Schulfreundin","masked":"SC-BETA-••••-••••-••••-7KQ4","maxUses":1,"uses":1,"remaining":0,
          "codeExpiresAt":"\(iso(6))","accessDays":30,"group":null,"status":"used_up","createdAt":"\(iso(-1))","lastUsedAt":"\(iso(-0.5))",
          "redeemers":[{"userId":"u1","email":"lena.beispiel@example.org","username":"lena","redeemedAt":"\(iso(-0.5))","accessStatus":"active","accessExpiresAt":"\(iso(29))","label":null}]},
         {"id":"c2","name":"Testgruppe Mai","description":"","masked":"SC-BETA-••••-••••-••••-M2XD","maxUses":10,"uses":2,"remaining":8,
          "codeExpiresAt":"\(iso(13))","accessDays":60,"group":"Gruppe A","status":"partial","createdAt":"\(iso(-2))","lastUsedAt":"\(iso(-0.2))",
          "redeemers":[{"userId":"u2","email":"max.muster@example.org","username":"max","redeemedAt":"\(iso(-1))","accessStatus":"active","accessExpiresAt":"\(iso(59))","label":"Max (Cousin)"},
                       {"userId":"u3","email":"sara@example.org","username":"sara","redeemedAt":"\(iso(-0.2))","accessStatus":"active","accessExpiresAt":"\(iso(60))","label":null}]},
         {"id":"c3","name":"Jonas","description":"","masked":"SC-BETA-••••-••••-••••-P9RT","maxUses":1,"uses":0,"remaining":1,
          "codeExpiresAt":"\(iso(3))","accessDays":14,"group":null,"status":"unused","createdAt":"\(iso(-0.1))","lastUsedAt":null,"redeemers":[]}
        ]}
        """
        let testers = """
        {"testers":[
         {"userId":"u1","email":"lena.beispiel@example.org","username":"lena","createdAt":"\(iso(-3))","role":null,"lastSeenAt":"\(iso(-0.01))","appVersion":"130","os":"iOS 26.1",
          "beta":{"status":"active","grantedAt":"\(iso(-0.5))","expiresAt":"\(iso(29))","label":null,"group":null,"features":null,"limits":null,"codeId":"c1","codeName":"Lena"},
          "jobs":12,"storageBytes":524288,"feedback":1,"signIn":["google"],"emailVerified":true,"twoFactor":false,"lockedUntil":null},
         {"userId":"u2","email":"max.muster@example.org","username":"max","createdAt":"\(iso(-2))","role":null,"lastSeenAt":"\(iso(-1))","appVersion":"128","os":"iOS 26.0",
          "beta":{"status":"active","grantedAt":"\(iso(-1))","expiresAt":"\(iso(59))","label":"Max (Cousin)","group":"Gruppe A","features":null,"limits":null,"codeId":"c2","codeName":"Testgruppe Mai"},
          "jobs":3,"storageBytes":10240,"feedback":0,"signIn":["password"],"emailVerified":true,"twoFactor":true,"lockedUntil":"\(iso(0.01))"},
         {"userId":"u3","email":"sara@example.org","username":"sara","createdAt":"\(iso(-1))","role":null,"lastSeenAt":null,"appVersion":null,"os":null,
          "beta":null,"jobs":0,"storageBytes":0,"feedback":0,"signIn":["password"],"emailVerified":false,"twoFactor":false,"lockedUntil":null}
        ]}
        """
        let dashboard = """
        {"release":"demo","counts":{"accounts":5,"testers":3,"active":3,"expired_access":0,"revoked_access":0,"suspended":0,"running_jobs":1,"jobs_day":24,"jobs_failed_day":1,"open_feedback":2,"storage":2097152},
         "codes":{"total":3,"available":2,"used":2,"expired":0,"revoked":0,"disabled":0},
         "server":{"load":[0.4,0.3,0.2],"cpus":4,"memTotal":8000000000,"memFree":5200000000,"disk":{"total":200000000000,"free":150000000000}},
         "errorRate":0.04,"warnings":[]}
        """
        // The scan is missing on purpose: the screen must say so instead of inventing a result.
        let security = """
        {"release":"demo","uptimeSeconds":7200,"blocked":{"since":"\(iso(-0.1))","unauthorized":12,"forbidden":3,"rateLimited":5,"serverErrors":0},
         "activity":{"failedLogins24h":4,"failedCodes24h":1,"tokenReuse24h":0,"adminDenied24h":0,"lockedAccounts":0,"activeSessions":6,"adminsWithoutTwoFactor":0,
          "events":[{"at":"\(iso(-0.05))","action":"admin.elevated","email":"owner@example.org"}]},
         "host":{"at":"\(iso(-0.1))","updates":3,"securityUpdates":1,"rebootRequired":false,"automaticUpdates":true,"sshPassword":false,"sshRoot":"without-password","sshKeys":2,
          "sshFailures24h":41,"firewall":true,"unneededPorts":"","fail2ban":true,"bannedNow":2,"bannedTotal":17,"lastBackup":"\(iso(-0.3))",
          "restoreTest":{"at":"\(iso(-2))","ok":true},"lastExport":null,"certificateDays":61,"diskPercent":21,"warnings":[]},
         "scan":null,"selfCheck":null,"maintenance":false,"latestBuild":null,"warnings":[{"severity":"high","text":"1 Sicherheitsupdates sind verfügbar."}]}
        """
        return ["/v1/admin/beta/codes": codes, "/v1/admin/beta/testers": testers, "/v1/admin/beta/dashboard": dashboard,
                "/v1/admin/feedback": "{\"feedback\":[]}",
                "/v1/admin/accounts/": "{\"ok\":true,\"url\":\"https://demo.invalid/auth/reset?t=demo\",\"expiresAt\":\"\(iso(0.04))\"}", "/v1/admin/security": security]
    }
}
#endif
