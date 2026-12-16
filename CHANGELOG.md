# Changelog

## [1.0.0] – 2026-12-16 (Entwicklungsstand, noch nicht veröffentlicht)

### Hinzugefügt
- SmartCodeKit: Modelle, `AIProvider`, ProviderRegistry, SSE-Parser, HTTP-Transport.
- OpenAIProvider: Sign in with ChatGPT (Abonutzung über Responses API, `store:false`/`stream:true`) und offizielle API mit eigenem Schlüssel.
- AnthropicProvider: offizielle Claude API mit eigenem Schlüssel. Abo-Status transparent als „nicht verfügbar“.
- OAuth: PKCE, dynamische Client-Registrierung, ID-Token-Prüfung (JWKS), Token-Manager mit gemeinsamem Refresh, mehrere Konten.
- Smart Engine: Task Classifier, Capability Registry, Model Router mit Begründung, Cost/Usage Manager, Fallback, Context Manager, Execution Planner, Health Monitoring.
- Agenten: 8 integrierte Agenten, eigene Agenten, Planvalidierung, Orchestrator (parallel, Abhängigkeiten, Retries, Timeouts, Kosten, Pause, Abbruch), Work-Pipeline, Datei-Extraktion.
- iOS-App: Chat, Composer, Modellauswahl, Sidebar, Einstellungen (alle Bereiche), Projekte, Work-Modus, Memory, Face ID, Diktat, TTS, App Shortcuts, DE/EN, App-Icon, Liquid Glass ab iOS 26.
- Worker Server: Fastify, BullMQ, Redis, PostgreSQL, SSE, Docker-Sandbox, Token-Auth, Rate Limiting, Audit-Log, Docker Compose.
- Tests: SmartCodeKit (Provider, Auth, Engine, Agenten), App-Logik, UI-Tests, Backend (20 Tests inkl. Integration).
- Dokumentation.

### Bekannt
- Swift-Code ist noch nicht in Xcode kompiliert (in Linux-Umgebung entwickelt).
