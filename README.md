# SmartCode

Native iOS/iPadOS-App (SwiftUI), die ChatGPT- und Claude-Modelle in einer Oberfläche vereint – mit
intelligenter Modellauswahl (Smart Engine), Agenten, Multi-Agent- und Work-Modus sowie einem optionalen
selbst gehosteten Worker Server.

> **Wichtig – Anbieterregeln (Stand 16.12.2026)**
> - **ChatGPT:** Verbindung über OpenAIs offizielles *Sign in with ChatGPT* (OAuth + PKCE). Die Nutzung des
>   ChatGPT-Abos (Plus/Pro) für Anfragen ist ein **begrenztes OpenAI-Programm**: offen für Open-Source-/lokal laufende
>   Clients, kostenpflichtige oder gehostete Apps brauchen eine Freigabe über OpenAIs Interessenformular.
> - **Claude:** Anthropic **erlaubt Drittanbieter-Apps keinen Claude.ai-Login und keine Nutzung von Free/Pro/Max/Ultra-Abos**.
>   SmartCode zeigt diesen Status ehrlich an und bietet stattdessen optional die offizielle Anthropic-API mit eigenem
>   API-Schlüssel (kostenpflichtig, standardmäßig aus).
> Details und Quellen: [Documentation/AUTHENTICATION.md](Documentation/AUTHENTICATION.md).

## Funktionsumfang

| Bereich | Status |
|---|---|
| Hauptchat (Streaming, Markdown, Tabellen, Formeln, Syntax-Highlighting, Kopieren, Bearbeiten, Neu generieren, Teilen, Verzweigen, Auto-Titel, Stop) | implementiert |
| Sidebar (Suche, Projekte, Agents, Work, Angeheftet, Heute/Gestern/7 Tage/Älter, Archiv, Umbenennen/Löschen/Archivieren/Anheften/Teilen/Export) | implementiert |
| Einstellungen (alle Bereiche aus der Spezifikation) | implementiert |
| Sign in with ChatGPT (ASWebAuthenticationSession, PKCE, state, nonce, ID-Token-Prüfung per JWKS, Keychain, Refresh, mehrere Konten, Kontowechsel) | implementiert, **nicht gegen echte OpenAI-Server getestet** |
| Claude-Abo-Verbindung | **bewusst nicht implementiert** (von Anthropic nicht erlaubt) – Status wird transparent angezeigt |
| Offizielle OpenAI- und Anthropic-API mit eigenem Schlüssel | implementiert, nur nach ausdrücklicher Zustimmung |
| Provider-Architektur (`AIProvider`), dynamische Modellliste | implementiert |
| Smart Engine (Task Classifier, Capability Registry, Model Router, Cost/Usage Manager, Fallback, Context Manager, Execution Planner, Health Monitoring, Begründung der Modellwahl) | implementiert + Unit-Tests |
| Agent-System, Multi-Agent (DAG, parallel, Retries, Timeouts, Kostenlimit, Abbruch, Pause), eigene Agenten | implementiert + Unit-Tests |
| Work-Modus (Plan → Freigabe → Ausführung → Zusammenfassung, Dateien, ZIP-Export) | implementiert |
| Projekte (Anweisungen, Gedächtnis, Chats, Dateien, Import/Export, Aktivität) | implementiert |
| Smart Memory (opt-in, einsehbar/editierbar/löschbar, Filter für sensible Daten) | implementiert |
| Worker Server (Node/TS, Fastify, PostgreSQL, Redis, BullMQ, SSE, Docker-Sandbox, Token-Auth, Rate Limiting, Audit-Log) | implementiert, **20 Tests grün** (inkl. Integrationstest mit echtem Postgres + Redis) |
| Face ID, Keychain, Share Sheets, Dateien-App, Kamera, Fotos, Diktat, Text-to-Speech, Haptik, App Shortcuts, Dark/Light, DE/EN | implementiert |
| Widgets / Live Activities | nicht umgesetzt (siehe Bekannte Einschränkungen) |

## Projektstruktur

```
SmartCode/
├── App/              App-Einstieg, AppState (DI-Container), RootView, Info.plist
├── Core/             Modelle, Fehler, AIProvider-Protokoll, ProviderRegistry    ┐
├── Networking/       HTTP-Transport, SSE-Parser                                │
├── Providers/        OpenAIProvider, AnthropicProvider                          │ SmartCodeKit
├── SmartEngine/      Classifier, Registry, Router, Kosten, Nutzung, Kontext …   │ (Framework,
├── Agents/           Agent-Definitionen, Plan-Validierung, Orchestrator, Work   │ plattform-
├── Authentication/   OAuth/ (PKCE, SIWC-Client, ID-Token) · iOS/ (UI-Flow)     ┘ neutral)
├── Chat/             Chat-UI, Composer, Markdown, Modellauswahl, Sidebar, Sprache
├── DesignSystem/     Abstände, Liquid Glass, Logo, Haptik
├── Settings/         Einstellungen, Konten, Nutzung, Agenten-Editor, Worker
├── Projects/         Projekte, Work-Modus, ZIP-Export
├── Memory/           Speicherregeln
├── Security/         Keychain, Face ID, Audit-Log, Redaktion, Anhangsprüfung
├── Storage/          SwiftData-Modelle, Export
├── Workers/          Client für den Worker Server
├── Resources/        Assets (App-Icon), String-Kataloge (de/en)
├── Tests/            SmartCodeKitTests, SmartCodeAppTests
├── UITests/          XCUITests
├── Backend/          Worker Server (Node.js/TypeScript)
├── Documentation/    Architektur, Auth, Provider, Agents, Workers, Security, Privacy
├── project.yml       XcodeGen-Spezifikation
└── Package.swift     SwiftPM für SmartCodeKit (`swift test` auf macOS)
```

## Schnellstart

```bash
brew install xcodegen
cd SmartCode
xcodegen generate
open SmartCode.xcodeproj    # Team unter Signing & Capabilities setzen, auf iPhone ausführen
swift test                  # Kern-Tests (macOS)
```

Ausführlich: [INSTALLATION.md](INSTALLATION.md).

## Dokumentation

- [INSTALLATION.md](INSTALLATION.md) – Xcode, iPhone, Signing, TestFlight, Server
- [Documentation/ARCHITECTURE.md](Documentation/ARCHITECTURE.md)
- [Documentation/AUTHENTICATION.md](Documentation/AUTHENTICATION.md) – inkl. Anbieterfreigaben
- [Documentation/PROVIDERS.md](Documentation/PROVIDERS.md)
- [Documentation/AGENTS.md](Documentation/AGENTS.md)
- [Documentation/WORKERS.md](Documentation/WORKERS.md)
- [Documentation/SECURITY.md](Documentation/SECURITY.md)
- [Documentation/PRIVACY.md](Documentation/PRIVACY.md)
- [CHANGELOG.md](CHANGELOG.md)

## Bekannte Einschränkungen

1. **Der Swift-Code wurde in einer Linux-Umgebung ohne Xcode geschrieben und ist noch nicht kompiliert worden.**
   Rechne beim ersten Build mit kleineren Compiler-Korrekturen. Die Swift-Tests (SmartCodeKit, App, UI) sind
   geschrieben, aber noch nicht ausgeführt. Der Worker Server ist dagegen gebaut und getestet.
2. ChatGPT-Abo-Nutzung hängt von OpenAIs Programmfreigabe ab. Der Open-Source-Flow verlangt eine Loopback-Redirect-URI
   (`http://127.0.0.1:1455/auth/callback`). SmartCode empfängt sie mit einem In-App-Listener, während das
   Anmeldefenster offen ist. Dieser Weg ist auf iOS nicht offiziell dokumentiert und muss am Gerät verifiziert werden.
   Für freigegebene Partner-Apps gibt es den Universal-Link-Weg (siehe AUTHENTICATION.md).
3. Der Refresh-Request für SIWC folgt dem OAuth-2.0-Standard (`grant_type=refresh_token`), weil die OpenAI-Seite
   das Format nicht ausdrücklich nennt.
4. OpenAI stellt für die Abo-Nutzung keine Restlimits bereit. SmartCode zeigt deshalb nur „Limit erreicht“ an,
   wenn der Server das meldet.
5. LaTeX wird vereinfacht dargestellt (Symbole, Brüche, Exponenten), ohne vollständige TeX-Engine.
6. Widgets und Live Activities sind nicht umgesetzt. iOS beendet Hintergrundarbeit nach kurzer Zeit. Lange Aufgaben
   gehören auf den Worker Server.
7. Agenten führen keine echten Werkzeugaufrufe aus, etwa Webrecherche. Sie arbeiten per Modellantwort. Dateien
   landen erst nach Freigabe im Projekt. Code-Ausführung läuft nur über den Worker Server (`sandbox.exec`).
