# Architektur

## Überblick

```
┌──────────────────────────── iOS-App (SwiftUI, MVVM) ────────────────────────────┐
│ Views ─ ViewModels (@Observable) ─ AppState (DI-Container)                       │
│   Chat · Sidebar · Settings · Projects/Work · Agents                             │
│                │                                                                 │
│   AccountManager ── Keychain        SwiftData (Chats, Projekte, Memory, Work)    │
│                │                                                                 │
│ ┌──────────────┴────────────── SmartCodeKit (Framework) ───────────────────────┐ │
│ │ SmartEngine: TaskClassifier → ModelRouter (CapabilityRegistry, CostManager,  │ │
│ │              UsageManager, HealthMonitor) → FallbackManager, ContextManager, │ │
│ │              ExecutionPlanner                                                │ │
│ │ Agents: WorkPipeline → ExecutionPlan (validiert) → AgentOrchestrator         │ │
│ │ ProviderRegistry → AIProvider: OpenAIProvider · AnthropicProvider · …        │ │
│ │ Networking: HTTPTransport (URLSession) · SSEParser                           │ │
│ │ Authentication/OAuth: PKCE · ChatGPTAuthClient · ID-Token-Verifier           │ │
│ └──────────────────────────────────────────────────────────────────────────────┘ │
└──────────────────────────────────────────────┬───────────────────────────────────┘
                                               │ HTTPS (optional)
                                  ┌────────────┴────────────┐
                                  │ Worker Server (Backend) │ Fastify · BullMQ · Redis · PostgreSQL · Docker
                                  └─────────────────────────┘
```

## Prinzipien

- **Local first:** Chats, Projekte, Gedächtnis und Nutzungsstatistik liegen auf dem Gerät (SwiftData bzw. JSON mit
  Data Protection). Ein Server ist für normale Chats nicht nötig.
- **Getrennte Verantwortlichkeiten:** UI-unabhängige Logik liegt in `SmartCodeKit`. Die App enthält nur UI, Plattformdienste
  (Keychain, Face ID, ASWebAuthenticationSession, Speech) und Persistenz.
- **Dependency Injection über Protokolle:** `AIProvider`, `HTTPTransport`, `CredentialStore`, `IDTokenVerifier`,
  `APIConsentChecking`, `AgentExecutor`. Tests ersetzen sie durch Stubs. Test-Doubles gibt es nur in den Test-Targets.
- **Swift Concurrency:** Actors für geteilten Zustand (`ProviderRegistry`, `SmartEngine`, `UsageManager`,
  `ProviderHealthMonitor`, `AgentOrchestrator`, `ChatGPTTokenManager`). Streaming läuft über `AsyncThrowingStream`.
  Abbruch per Task-Cancellation reicht bis zur URLSession durch.

## Datenfluss einer Chat-Nachricht

1. `ChatViewModel.send()` speichert die Nutzernachricht (SwiftData).
2. Im **Auto-Modus** ruft es `SmartEngine.plan()` auf: Klassifikation, dann Routing über alle *nutzbaren* Modelle
   (API-Modelle nur mit Zustimmung). Ergebnis: Modell, Alternativen, Begründung und ein Moduswechsel-Vorschlag.
3. Wechselt der Anbieter innerhalb eines Chats, fragt die App vorher nach Zustimmung.
4. `SmartEngine.execute()` passt den Kontext ans Fenster an und prüft das Budget (nur API).
   Dann folgt das Streaming. Bei wiederholbaren Fehlern nimmt es das nächste Modell, aber nur, solange noch nichts
   gestreamt wurde. Danach werden Nutzung und Erfolg protokolliert.
5. Die UI aktualisiert sich gedrosselt (~16 fps), um Scroll-Performance und Akku zu schonen.

## Einen neuen Anbieter hinzufügen

1. `ProviderID` um einen Fall erweitern.
2. Typ implementieren, der `AIProvider` erfüllt (`connectionStatus`, `availableModels`, `stream`, `usageInfo`).
3. Regeln in `CapabilityRegistry.defaultRules` für die Modellfamilien ergänzen. Unbekannte Modelle erhalten ein
   neutrales Profil und funktionieren trotzdem.
4. In `AccountManager.registerProviders()` registrieren und die Verbindungs-UI ergänzen.

Chat, Router und Agenten brauchen keine Änderung. Für Ollama (lokal) wäre `accessMode` neu als `.local` zu modellieren
(Kosten 0, Datenschutz-Bonus im Router).

## Persistenz

| Daten | Ort |
|---|---|
| Chats, Nachrichten, Anhänge | SwiftData (`ChatThread`, `StoredMessage`, Anhänge als external storage) |
| Projekte, Dateien, Aktivität | SwiftData (`Project`, `ProjectFile`) |
| Memory | SwiftData (`MemoryItem`) |
| Eigene Agenten, Work-Verläufe | SwiftData (`CustomAgent`, `WorkSessionRecord`) |
| Einstellungen | UserDefaults (JSON, keine Geheimnisse) |
| Tokens, API-Schlüssel, Worker-Token, Host-ID | Keychain |
| Nutzungsstatistik | `Application Support/usage.json` (completeFileProtection) |
| Audit-Log | `Application Support/audit.jsonl` (redigiert) |

## Performance

- `LazyVStack` für Nachrichten, gedrosselte Stream-Updates, Syntax-Highlighting nur bis 40.000 Zeichen.
- Bilder werden vor dem Senden auf maximal 2048 px verkleinert.
- Der Context Manager kürzt lange Verläufe vor dem Senden.
- Keine Hintergrundaktivität außer der laufenden Anfrage. Lange Aufgaben gehören auf den Worker Server.
