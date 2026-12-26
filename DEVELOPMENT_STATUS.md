# SmartCode – Entwicklungsstand

Zentrale Übergabedatei. Sie wird nach jeder abgeschlossenen Phase aktualisiert, damit nach einem Nutzungslimit,
Kontext-Reset, Modellwechsel oder einer neuen Sitzung direkt weitergearbeitet werden kann.

**Stand:** 2026-12-24 · **Fokus:** nur iOS-App + bestehendes Contabo-Backend (Windows AI Studio zurückgestellt)

---

## 1. Anforderungen (Quelle: zwei Aufträge des Inhabers, Dezember 2026)

### Auftrag A – „Advanced File System & Remote Build Engine“
1. Universeller Datei-Upload: alle Formate, auch unbekannte (EXE, MSI, IPA, APK, AAB, DLL, DMG, DEB, ZIP, RAR, 7Z, TAR, GZ,
   Quellcode, 3D, Office, Medien, ganze Projektordner).
2. Nativer Document Picker: Mehrfachauswahl, iCloud/Dateien-App, Teilen aus anderen Apps, Drag & Drop, Ordner,
   Fortschritt, Abbrechen/Fortsetzen, Upload in Teilen; Vorschau mit Name, Größe, Typ, Symbol.
3. KI-Dateianalyse: ZIP entpacken, IPA/APK/EXE statisch analysieren, Quellcode analysieren und bearbeiten.
   Nie automatisch ausführen; Schutz gegen ZIP-Bombs und Path Traversal.
4. Datei-Explorer: Ordner, Vorschau, Öffnen, Umbenennen, Verschieben, Kopieren, Bearbeiten, Löschen, Download,
   Entpacken, Archive erstellen, Suche, Versionen.
5. Echte Windows-EXE per Prompt (PyInstaller auf Windows-Worker, .NET, C/C++, Rust, Go, Electron, Tauri).
   Keine umbenannten Dateien.
6. Universal Build Engine: EXE, MSI, APK, AAB, IPA, Linux, Web, ZIP, Docker, JAR (Minecraft), Discord-Bots.
7. Contabo-VPS als Build-Koordinator (Queue, Logs, Ergebnisse, Benachrichtigungen). Windows- und macOS-Builds über
   GitHub Actions oder autorisierte Worker.
8. GitHub-Integration: Repo anlegen, Dateien hochladen, Workflows, Actions starten, Status, Fehler beheben, Artefakte.
   Kosten vor kostenpflichtigen Builds anzeigen.
9. Live-Build-Fortschritt nur aus echten Ereignissen.
10. Hintergrundverarbeitung serverseitig, Live Activities/Dynamic Island, Push bei Erfolg oder Fehler.
11. Dateikarten im Chat (Symbol, Name, Größe, Format, Status, Download, Teilen, Speichern, Quellcode,
    Projekt, OS/Architektur).
12. Speicherverwaltung (lokal/Cloud/Uploads/Artefakte/Cache/pro Projekt, gezielt löschen, Quoten auf dem VPS).
13. Sicherheit: Sandbox, Limits für CPU/RAM/Speicher/Zeit, kein Zugriff auf Secrets, DB, Host oder fremde Konten.
14. Bestehende Funktionen erhalten.
15. Pflicht-Funktionstests (Upload IPA/EXE/ZIP, Entpacken, Analyse, Bearbeiten, EXE bauen und laden,
    Hintergrund, Sync, Speicher).

### Auftrag B – „Next Generation All-in-One AI Assistant“ (Punkte 16–44)
All-in-One-Assistent. Weitere Anforderungen:
- Antwortqualität auf ChatGPT/Claude-Niveau.
- Auto Engine 2.0 (Modell, Reasoning, Suche, Dateien, Python, Agenten, Mehrmodell, Prüfung).
- Denkmodi Instant…Maximum/Auto mit echten Statusmeldungen und Laufzeit.
- Websuche mindestens wie vor DeepSearch 2.0.
- Deep Research auf dem VPS mit Export.
- Gedächtnis mit Zustimmung, synchronisiert.
- Context Engine (Zusammenfassung, Wiederfinden, semantische Suche).
- Projects/Workspaces.
- Code Interpreter (Python, isoliert).
- Echte Dokumentenerstellung (PDF/DOCX/XLSX/PPTX …).
- Dynamic UI 2.0 und Artifacts (sandboxed, Versionen).
- Voice Mode.
- Kamera und OCR.
- Bildgenerierung.
- Agent Mode mit Freigaben.
- Automatisierungen auf dem VPS mit Kostenlimits.
- MCP und Konnektoren (offizielle OAuth).
- Prompt Intelligence ohne Absichtsänderung.
- Chat-UX.
- Modellvergleich mit Kostenanzeige.
- Personalisierung (synchronisiert).
- Performance.
- Kostenkontrolle und Budgets.
- Qualitäts-Benchmark.

**Reihenfolge (verbindlich):**
1. Fehler
2. Antwortqualität
3. Websuche
4. Auto Engine
5. Gedächtnis/Kontext
6. Datei-Upload
7. Code Interpreter und Dateien
8. EXE-Builds
9. Dynamic UI/Artifacts
10. Agenten/Hintergrund
11. Voice/Multimodal
12. Automatisierungen/Konnektoren
13. Performance und abschließende Tests

### Auftrag E – „Unified Intelligence Engine & Persistent Server Execution“ (20.12., 23:30)
- Modelloption **„SmartCode“** als Standard. Sie orchestriert alle verbundenen Modelle, Agenten und Werkzeuge;
  einzelne Modelle bleiben wählbar.
- Modi Instant, Auto, Thinking, Pro, Max (Orchestrierungsprofile, keine erfundenen Modelle).
- Multi-Model-Zusammenarbeit über einen gemeinsamen strukturierten Aufgabenkontext. Rollen nach Fähigkeiten,
  Kosten und Verfügbarkeit, nicht fest an Anbieter gebunden.
- Agenten: Orchestrator, Research, Coding, Reasoning, Math, Vision, Document, Data, Creative, Blender, Security,
  Verification, Build, UI. Nur bei Bedarf, nie für einfache Fragen.
- Echte Werkzeugaufrufe, nie behauptete Ergebnisse. Quality Engine (Prüfung nur bei komplexen Aufgaben).
- Kostenlimits pro Anfrage und Monat, maximale Agentenzahl, Tokens und Wiederholungen. Nur die Vault-Schlüssel
  des eigenen Kontos.
- **Alle KI-Anfragen serverseitig** als persistente Jobs:
  - Job-ID, Checkpoints, Heartbeats, Zeitlimits.
  - Schutz vor doppelter Ausführung und doppelten Kosten, Abbrechen, Wiederaufnahme nach Neustart.
  - Läuft weiter bei geschlossener App, gesperrtem oder ausgeschaltetem iPhone und Netzabbruch.
  - Wiederverbindung beim Öffnen. Wird eine Anfrage nicht angenommen, zeigt die App das klar an.
- Live Activity und Dynamic Island mit echten Phasen und APNs-Updates; das orange Fehlersymbol beim Verlassen
  der App beheben.
- Push bei Fertigstellung (abschaltbar), öffnet den Chat.
- Activity Center (aktiv, wartend, fertig, fehlgeschlagen; Modelle, Agenten, Zeit, Kosten, Dateien, Quellen;
  öffnen, abbrechen, neu starten).
- Aufklappbare Fortschrittsansicht nur aus echten Serverereignissen.
- Tests mit echten Serverprotokollen (App geschlossen, Neustart, mehrere Chats, Push, Kostenlimits, Kontotrennung).

### Auftrag F – „Server Connect“: KI-Systemadministrator (20.12., 23:30)
- Eigene Server verbinden (SSH-Key bevorzugt, eingeschränkte Benutzer), Zugangsdaten im Secure Vault.
- Automatische Erkennung (OS, CPU, RAM, Platten, Dienste, Docker, Datenbanken, Webserver, Firewall, SSL, Updates).
- Infrastructure Agent mit Chat-Steuerung. Bei mehreren passenden Servern fragt er nach.
- Freigabestufen lesen, ändern, kritisch. Für kritische Aktionen zusätzlich Face ID.
- Bestätigungskarten (Generative UI) mit Befehlen, Risiken und Rückgängig. Die Prüfung der Freigabe passiert
  serverseitig; die KI kann sich nie selbst freigeben.
- SSH-Terminal, Dashboard mit Live-Daten, SFTP-Dateimanager, Deployment generierter Webseiten.
- Persistente Serverjobs mit Pause bei nötiger Zusatzfreigabe (Push). Begrenzte automatische Fehlerbehebung.
- Sicherheit:
  - Host-Key-Prüfung, Protokolle, zeitlich begrenzte Freigaben.
  - Schutz vor Prompt-Injection aus Logs und Dateien.
  - Worker-Netzisolation, Backups vor kritischen Änderungen, Schutz vor Aussperrung.
  - Keine Zugangsdaten an KI-Modelle; die Modelle erzeugen nur strukturierte Tool-Aufrufe.
  - Der SmartCode-Produktionsserver bekommt besonders eingeschränkte Rechte.

### Punkt 37 – Live-Aktivität in der Chat-Seitenleiste (20.12., 23:30)
- Pro Chat eine kleine Statusanimation aus echten Job-Ereignissen: verarbeitet, Recherche, mehrere Modelle,
  Datei, Server, Freigabe nötig (orange), ungelesen (Punkt), Fehler (rot, mit Details).
- Mehrere Chats parallel. Der Status bleibt nach einem App-Neustart erhalten.
- Antippen zeigt Details (Schritt, Zeit, Modelle, Agenten, Freigaben, Abbrechen).
- Filter aktiv, fertig, ungelesen. Reduce Motion beachten, nichts animiert endlos bei Fehlern.

**Umsetzungsplan (Reihenfolge laut Auftrag E):**
1. Persistente Ausführung: Job-Typ `chat.run` im Worker.
   - Anbieter: OpenAI, Anthropic und OpenAI-kompatible (Gemini, Groq, DeepSeek, OpenRouter, Mistral, xAI) mit den
     Vault-Schlüsseln des Kontos.
   - Text-Checkpoints in `job_events`, Endergebnis am Job.
   - Pro Konto und serverweit begrenzte Parallelität; SSRF-Prüfung eigener Base-URLs; Kosten pro Job.
   - Kein automatischer Neustart nach einem Absturz mitten in der Generierung (keine doppelten Kosten); die App
     bietet „Fortsetzen“ an.
   - App: Senden über den Server, SSE-Stream, Wiederverbindung beim Öffnen, Status in der Seitenleiste (Punkt 37).
   - Grenze: ChatGPT-Abo-Anmeldungen (OAuth auf dem Gerät) können nicht auf dem Server laufen. Diese Chats bleiben
     auf dem Gerät, mit dem vorhandenen OpenAI-Hintergrundmodus.
2. Danach SmartCode-Engine (Modi, Multi-Model, Agenten, Prüfung) auf derselben Job-Basis.
3. Danach Server Connect (eigener, netzgetrennter SSH-Worker; Freigaben serverseitig).
4. APNs-Push und Live-Activity-Updates brauchen einen Apple-Push-Schlüssel, also einen kostenpflichtigen
   Apple-Developer-Account. Mit SideStore/AltStore gibt es keine Push-Berechtigung. Ehrlich mitteilen.

### Dauerhafte Regeln (Auszug)
- Keine simulierten Funktionen, Fortschritte, Platzhalter oder vorgetäuschten Erfolge. Nichts als fertig melden,
  was nicht implementiert **und** getestet ist.
- Keine zusätzlichen API-Kosten, Server oder bezahlten Dienste ohne ausdrückliche Zustimmung. Kosten vorher anzeigen.
- Nur offizielle Authentifizierung. Keine inoffiziellen ChatGPT/Claude-Endpunkte, keine Session-Cookies, keine
  Token-Weitergabe zwischen Anbietern.
- Secrets nie im Repo, in Logs oder in Antworten. Server-Passwörter und Keys nie veröffentlichen.
- KI-generierter Code nur isoliert und ressourcenbegrenzt ausführen.
- Websuche, DeepSearch und normale Antwortgenerierung nicht ohne Not umbauen. Keine Benutzerdaten löschen.
- Branding und Logo nicht ändern. Umbenennung SmartCode/AlouneCode ist noch nicht entschieden.
- Produktionsdeployments nur mit Freigabe. Kritische und destruktive Serveränderungen nur nach Rückfrage.
- Nach jedem Update (neuer Build) einen Changelog für Discord mitliefern: immer auf Englisch, zum Kopieren, höchstens 2.000 Zeichen, für Tester verständlich, nur wirklich Enthaltenes (Auftrag 23.12.).

---

## 2. Infrastruktur
- **Repo:** `toniblaszka-tech/SmartCode` (öffentlich). iOS-App in SwiftUI (Ordner Chat, Settings, App …).
  Geteilte Logik in `SmartCodeKit` (Core, Providers, SmartEngine, Agents, DynamicUI, Research, Scene3D).
- **Backend:** `Backend/` mit Node 22, Fastify 5, Postgres 16, Redis/BullMQ und Docker-Sandbox (`sandbox.exec`).
  Läuft auf dem Contabo-VPS 169.58.161.45 (Ubuntu 24.04, nur SSH-Key) hinter Caddy unter https://api.aloune.com.
  Pfade: Code `/opt/smartcode`, Env `/etc/smartcode/.env`, Daten `/var/lib/smartcode`
  (pro Benutzer: `users/<name>/`), Backups `/var/backups/smartcode`.
  Deploy: `ssh smartcode@169.58.161.45 "cd /opt/smartcode && ./deploy/deploy.sh"` (Health-Check 3× in Folge, Rollback).
- **CI:** „iOS Build (unsigned IPA for SideStore/AltStore)“ auf `macos-26` (Release-Build, Kit-Tests, App-Tests,
  UI-Tests, IPA als Release `build-N`). Daneben „Server (stack test + deployment)“.
  Ein neuer Push bricht laufende iOS-Builds ab.
  Kapazitäts- oder Port-Störungen der Runner beheben mit `gh run rerun <id> --failed`.
- **Migrationen (Backend):** Nur am Ende anhängen, nie dazwischen einfügen. Ein Test sichert die ersten 21 per Hash.

## 3. Bereits implementiert (vor dieser Phase, laut Code, README und CHANGELOG)
- Chat: Streaming, Markdown, Tabellen, einfache Formeln, Syntax-Highlighting, Bearbeiten, Neu generieren,
  Verzweigen, Auto-Titel.
- Sidebar mit Suche, Projekten, Archiv und Anheften.
- Provider: OpenAI, Anthropic und kompatible Anbieter (Gemini, Mistral, DeepSeek, Grok, Perplexity, Groq,
  OpenRouter), ChatGPT-Abo-Anmeldung, Apple on-device.
- Smart Engine: Classifier, Router, Fallback, Context Manager (kürzt lange Verläufe), Kosten- und Nutzungslimits.
- Websuche im normalen Chat: native Websuche des Anbieters mit tool choice „auto“.
  Bei API-Modellen nur nach Zustimmung (`autoWebSearchAPI`).
- Deep Research: native Suche des Modells plus optionale DeepSearch-2.0-Engine (Brave/Tavily/SearXNG,
  Wikipedia, OpenAlex, Server-Crawl).
- Prompt Intelligence, Dynamic UI (smartui), 3D-Szenen und 3D Studio, Blender AI über den Worker.
- Agents, Multi-Agent und Work-Modus.
- Projekte mit Dateien und ZIP-Import.
- Gedächtnis (opt-in), Voice Mode, Konnektoren und Plugins.
- Konten mit E-Mail-Bestätigung, Passwort-Reset, Google-Login (PKCE) und 2FA (TOTP).
- Pro Konto ein eigener Datenraum auf dem Gerät.
- Cloud-Sync für Chats und Dokumente; Benutzerordner auf dem VPS.

## 4. Diese Phase – Phase 1/2: Fehler und Antwortqualität (2026-12-20)

### Gefundene Ursachen
1. **Kein aktuelles Datum im Systemprompt.** Modelle hielten ihr Trainingsjahr für die Gegenwart.
   Das ist schlecht für alles Aktuelle und für die Entscheidung, ob gesucht werden muss.
2. **~2.000 Tokens Dynamic-UI- und 3D-Schema in jeder Anfrage,** auch bei „Hallo“. Das verdrängt Kontext und lenkt
   das Modell zu JSON-Komponenten.
3. **Prompt Intelligence (Auto) schrieb fast jede Nachricht um** (Fast/Smart/Advanced), bevor das eigentliche Modell
   sie sah. Das kostet eine zusätzliche Anfrage und bis zu 12 s Wartezeit, und der Inhalt konnte verschoben werden.
   ChatGPT und Claude senden den Originaltext.
4. **Sehr knapper Basis-Prompt** ohne Hinweise zu Antwortlänge, Genauigkeit oder Rückfragen.
5. Server-CI für 6a8f07f war rot. Ursache war eine Runner-Störung (Port 443 belegt), kein Codefehler. Neu gestartet.

### Änderungen
- `ChatViewModel.basePrompt(now:)` liefert Datum, Uhrzeit, Zeitzone und Region sowie knappe Regeln:
  Sprache, Länge passend zur Aufgabe, sorgfältig rechnen, ehrlich bei Unsicherheit, Tippfehler wohlwollend lesen,
  sinnvolle Rückfragen, Markdown und Formeln.
- 3D-Schema nur, wenn der Chat 3D betrifft (`DynamicUI.mentions3D`) oder schon eine Szene enthält.
  Sonst `DynamicUI.instructionsWithout3D`.
- Prompt Intelligence Auto optimiert nur lange, komplexe Aufträge. Wird optimiert und nicht vom Nutzer geprüft,
  erhält das Modell zuerst den Originaltext und danach die strukturierte Fassung (`PromptEngine.messageForModel`).
- Tests: `BasePromptTests`, `DynamicUITests.testThreeDSchemaOnlyWhenRelevant`,
  `PromptEngineTests.testModelGetsOriginalWordsFirst`, angepasster Auto-Modus-Test.

### Tests dieser Phase
- Commit `7425ddb`: iOS-CI grün. Release-Build und alle 165 SmartCodeKit-Tests bestanden (0 Fehler), darunter die
  neuen Tests. Die Live-Recherche-Tests fanden echte Quellen über Wikipedia, OpenAlex und Internet Archive.
  IPA `build-78` heruntergeladen und geprüft: gültiges Bundle `app.smartcode.ios`.
- **Nicht auf dem Gerät getestet:** die Wirkung auf echte Antworten (in der CI gibt es keine Anbieter-Schlüssel).

### Phase 2b – Kontext, Websuche-Hinweis, Gedächtnis (Commit nach 7425ddb)
- **Kontext:** `ContextManager.fit` lässt alte Nachrichten nicht mehr spurlos weg. Eine kostenlose Notiz listet die
  früheren Anfragen des Nutzers: die erste immer, dann die neuesten, gekürzt, innerhalb von etwa 10 % des Budgets.
  Das Budget zieht jetzt den Systemprompt ab, denn Projektdateien konnten das Fenster sprengen.
  Modelle ohne bekanntes Fenster nehmen 64.000 Tokens an, statt ungekürzt zu senden.
- **Websuche:** Wenn eine Frage aktuelle Informationen braucht (`ResearchPrompts.needsCurrentInformation`), die
  Antwort aber nicht suchen kann, erscheint einmal pro Sitzung ein Hinweis mit dem Grund.
  Mögliche Gründe: Auto-Suche aus, das Modell kann nicht suchen, oder API-Suche ist aus Kostengründen nicht freigegeben.
  Vorher antwortete das Modell kommentarlos aus altem Wissen.
- **Gedächtnis:** Große Gedächtnisse werden auf etwa 6.000 Zeichen begrenzt. Bevorzugt werden passende, dann neuere
  Einträge (`MemorySelector`). Kleine Gedächtnisse gehen vollständig mit.
- Tests: `testContextFitKeepsEarlierUserRequests`, `testEarlierRequestsNoteRespectsLimit`,
  `testRecognisesQuestionsNeedingCurrentInformation`, `MemorySelectorTests`.

## 4c. Generative UI Engine – Teil 1 (Auftrag C, 2026-12-20, Commit nach 76df8ff)
Auftrag C: „Generative UI & Interactive Response Engine“, Punkte 14–31. Das vorhandene smartui-Protokoll wird
erweitert, kein paralleles System.
- **Bereits vorhanden (vorher geprüft):**
  - 18 Komponenten: table, bar/line/pie, statisticCard, comparison, timeline, map, calculator, sourceCard,
    checklist, accordion, form, progress, infoCard, code, scene3d.
  - Strikte Validierung, Text-Fallback, Speicherung im Chat (Rohdaten), Export als CSV/XLSX/PNG/PDF/MD/JSON.
  - Sichere Formeln (`UIFormula`, nur Arithmetik).
- **Neu:**
  - `file`: Die KI liefert den Inhalt, die App erzeugt die echte Datei auf dem Gerät.
    - PDF über UIMarkupTextPrintFormatter, A4 mit Seitenumbruch.
    - DOCX als eigenes OOXML mit Überschriften, Listen, Tabellen und fett/kursiv.
    - XLSX mit mehreren Blättern.
    - CSV, MD, TXT, HTML (Markdown escaped), JSON (validiert), SVG.
    - Dateikarte zeigt Symbol und Farbe je Format, echten Namen und echte Größe.
    - Funktionen: Speichern in Dateien, Vorschau per QuickLook (auch beim Antippen), Teilen, Bearbeiten
      (Textformate) mit „Original wiederherstellen“.
    - Bearbeitungen bleiben pro Konto-Datenraum gespeichert.
  - `writing` (E-Mail, Brief, Bewerbung, Nachricht, Post, Prompt, Dokument):
    - Bearbeitbarer Editor, Kopieren, Mail-App (mailto), als TXT/Word/PDF teilen.
    - „Überarbeiten“ (kürzer, förmlicher, freundlicher, Rechtschreibung, Englisch) sendet eine Chat-Nachricht.
    - Bearbeitung gespeichert, Original wiederherstellbar.
  - `quiz`: Multiple Choice mit Auswertung, Erklärung und Ergebnis. Alternativ Lernkarten zum Umdrehen.
  - Rechner mit `chart`: Datenreihen als Formeln der Eingaben und einer x-Variable, live neu berechnet beim
    Verschieben der Regler, ohne KI-Anfrage. Höchstens 400 Punkte. Stile line, area, bar.
  - `areaChart` (lineChart mit Fläche).
  - Systemprompt: Regeln, wann file, writing, quiz und Rechner-Diagramm zu nutzen sind. Nie erfundene Links,
    Größen, Preise, Bewertungen oder Quellen.
- **Tests:** `GenerativeUITests` mit 10 Tests.
  - Abgedeckt: Validierung, sichere Namen, DOCX/XLSX als wohlgeformtes XML und per `FileInspector` zurückgelesen,
    HTML-Escaping, Quiz, ETF-Sparplan mit Live-Diagramm, Flächendiagramm.
  - Die DOCX/XLSX-Dateien werden zusätzlich als `LIVE-FILE` ins CI-Log geschrieben und außerhalb mit
    python-docx/openpyxl geöffnet.
- **Verifiziert (040ac59, build-84):**
  - 195/195 Kit-Tests bestanden.
  - Die erzeugte DOCX öffnet in python-docx: Überschriften als „Heading 1/2“, Listen, Tabelle.
  - LibreOffice rendert sie korrekt.
  - Die XLSX mit zwei Blättern öffnet in openpyxl, Zahlen sind Zahlen.
  - IPA build-84 heruntergeladen und geprüft.
- **Noch nicht verifiziert:**
  - Das Aussehen der Karten im Simulator (`ScreenshotTests.testCaptureGenerativeComponents`, ab bde9a0f+).
  - Die PDF-Erzeugung auf dem Gerät (UIKit, nur in der App).
- **Noch offen aus Auftrag C:**
  - Artifacts (sandboxed WebView mit Versionen).
  - Produktkarten mit recherchierten Bildern und Preisen.
  - Bildergalerie, Tabs, Layout-Container (row/column/grid).
  - Code-Blöcke mit Zeilennummern und Vollbild.
  - Sync der Bearbeitungen über das Backend (heute nur lokal).
  - Versionsvergleich bei Schreibblöcken.

## 4d. Secure API Vault & Konto-Synchronisierung (Auftrag D, 2026-12-20)
Auftrag D: „Secure API Vault & Account Synchronization“, Punkte 32–40.
- **Backend:**
  - Neue Dateien `src/vault.ts` und `src/vaultRoutes.ts`.
  - Migration 28/29 `vault_secrets` (nur angehängt). Löschen mit dem Konto per Cascade plus `deleteUser`.
  - Verschlüsselung AES-256-GCM, zufälliger IV, AAD = `smartcode-vault:<userId>:<name>`. Ein Wert lässt sich
    deshalb weder in ein anderes Konto noch in einen anderen Eintrag verschieben.
  - Schlüsselbund mit Key-IDs: `VAULT_KEYS` oder `DATA_DIR/keys/vault.json` (0600), getrennt von der Datenbank
    und vom 2FA-Schlüssel.
  - Rotation: `npm run vault:rotate`, schreibt alle Einträge neu mit dem neuen Schlüssel.
  - `deploy/backup.sh` schließt `keys/vault.json` aus. Die DB-Dumps enthalten nur Chiffretext.
    **Der Tresor-Schlüssel muss getrennt gesichert werden.** Ohne ihn sind die gespeicherten Schlüssel nach einer
    Wiederherstellung unlesbar; die App meldet das, und der Nutzer gibt sie neu ein.
  - Endpunkte:
    - `GET /v1/vault`: nur maskiert.
    - `GET /v1/vault/secrets`: Wiederherstellung, `no-store`, Audit „vault.restore“.
    - `PUT` und `DELETE /v1/vault/items/:name`.
    - `POST /v1/vault/import`: überschreibt nie.
  - Zugriff nur mit bestätigtem Konto, Ratenlimits, höchstens 200 Einträge.
  - Freigabeliste der Namen: `*.api.key`, `*.base.url`, `research.search.*`, `scene3d.*.apikey`,
    `connector.<uuid>.token`. Nie dabei: ChatGPT-Abo-OAuth, Connector-OAuth, SmartCode-Session.
  - Base-URLs nur http(s) ohne Zugangsdaten. Server-seitiger Aufruf eigener Endpunkte gibt es noch nicht; vorher
    kommt eine SSRF-Prüfung (DNS, private Netze).
  - Werte erscheinen nie in Logs, Audit-Details oder Fehlermeldungen.
- **App:**
  - `VaultedCredentialStore` (Keychain-Hülle) meldet Änderungen synchronisierbarer Einträge an `VaultSync`.
    Connector-Tokens laufen über `ConnectorStore.onTokenChange`.
  - Anmeldung, App-Start und Rückkehr in die App (höchstens alle 10 Min.): Schlüssel wiederherstellen, dann
    Anbieter und Modelle neu laden.
  - Eine lokale Änderung, die noch nicht hochgeladen ist, gewinnt. Ersetzte lokale Werte bleiben als
    `<name>.local-backup` erhalten.
  - Erste Anmeldung mit nur lokalen Schlüsseln: Rückfrage „Mit Konto synchronisieren“ oder „Nur auf diesem Gerät“.
  - Abmelden: Die synchronisierten Schlüssel werden vom Gerät entfernt, aber nur, wenn alles hochgeladen ist.
  - Einstellungen › SmartCode-Konto › „API-Schlüssel (Secure Vault)“:
    - Schalter, Liste mit maskierten Schlüsseln.
    - Einzeln oder alle aus dem Konto entfernen, Jetzt wiederherstellen, Fehleranzeige.
  - Einstellungs-Sync ergänzt: eigene Modell-IDs, Recherche-Anbieter und -Optionen, Auto-Websuche, Blender-Modell.
    Zustimmungen zu kostenpflichtigen APIs bleiben bewusst pro Gerät.
- **Tests:**
  - Backend: `test/vault.test.ts` mit 9 Tests, alle grün.
    - Abgedeckt: Bindung an Konto und Eintrag, Manipulation, Dateirechte 0600, Rotation mit Neuverschlüsselung,
      Schlüsselbund aus der Umgebung, Freigabeliste, Maskierung, Speichern, Liste, Wiederherstellen, Ändern,
      Löschen, Trennung der Konten (auch kopierte Zeile unlesbar), 401/403, Import ohne Überschreiben,
      Löschen mit dem Konto.
    - Gesamte Backend-Suite: 93 bestanden, 1 übersprungen.
  - Kit: `VaultNamesTests` (gleiche Freigabeliste wie der Server).
- **Noch offen:**
  - Deploy auf den VPS (wartet auf Freigabe).
  - Test mit zwei echten Geräten.
  - Mehrere Schlüssel pro Anbieter.
  - Nutzung und Kosten pro Anbieter in der Anbieterliste.
  - Server-seitige Ausführung mit Tresor-Schlüsseln (mit SSRF-Schutz).
  - Sync der Connector-Liste (heute nur ihre Tokens).

## 4e. Sicherheitsfix: Jobs gehören einem Konto (2026-12-20, vor Auftrag E)
- **Befund:**
  - Die Job-Tabelle hatte keinen Besitzer.
  - Jeder angemeldete Nutzer mit bestätigter E-Mail konnte über `GET /v1/jobs` alle Jobs aller Konten sehen:
    Recherche-Ergebnisse, LLM-Ausgaben und Blender-Ergebnisdateien.
  - Er konnte außerdem Ereignisse streamen, Dateien laden und Jobs anderer Konten pausieren oder abbrechen.
- **Fix:**
  - Spalte `jobs.owner` (`user:<id>`; NULL = per Worker-Token angelegt, also Server-Besitzer).
  - Alle Job-Routen (Liste, Abruf, Events, Dateien, Abbrechen, Pause/Fortsetzen) prüfen den Besitzer.
    Fremde Jobs antworten mit 404 und verraten nichts. Der Worker-Token des Server-Besitzers sieht weiterhin alles.
  - Alte Jobs ohne Besitzer sind für Konten unsichtbar.
- **Test:** `test/jobIsolation.test.ts` (zwei Konten, alle Aktionen, Worker-Token, anonym). Backend: 94 bestanden.
- **Wartet auf Deploy** zusammen mit dem Secure Vault.

## 4f. Bugfix Seitenleiste: weiße Kacheln und fehlende Aktivitätsanzeige (Auftrag G, 21.12.)
- **Weiße „Kacheln“ beim Wischen (Screenshot des Nutzers):** Das waren keine Kacheln, sondern die Wisch-Aktionen
  einer Chat-Zeile (Löschen, Archivieren).
  - Ursache: Die App setzt global `.tint(theme.controlTint)`, in neutralen Themes `.primary`, also Weiß im
    Dunkel- und Schwarz im Hellmodus. „Archivieren“ hatte keine eigene Farbe, unter iOS 26 übernimmt sogar das
    destruktive „Löschen“ den Tint. Weißes Symbol auf weißer Kapsel.
  - Fix: Alle 6 Wisch-Aktionen der App haben feste Farben.
    - Seitenleiste: Löschen rot, Archivieren indigo, Anheften orange.
    - Agenten-Jobs: Abbrechen orange.
    - Anbieter, Konten, Geräte: Entfernen/Abmelden rot.
    - Modell-Favorit: gelb (war schon gesetzt).
  - Archivieren heißt bei archivierten Chats jetzt „Wiederherstellen“.
- **Aktivitätsanzeige:** Sie war bisher nur geplant, nicht gebaut (ehrlich korrigiert).
  - Neu: `BackgroundTaskManager.chatActivity`, ein Status pro Chat aus den echten Arbeitszuständen
    (Antwort, DeepSearch, Agenten und nach einem Neustart wiederaufgenommene Server-Jobs).
  - Zustände: wartet/unterbrochen (Uhr), arbeitet (nativer Mini-Ladekreis), Recherche (pulsierende Lupe),
    Freigabe nötig (orange, aus Tool-Freigabe, Anbieterwechsel oder Prompt-Prüfung), ungelesen (blauer Punkt),
    fehlgeschlagen (rot).
  - Abgebrochen und inaktiv zeigen nichts. Eine Verbindungsunterbrechung gilt nicht als Fehler
    (`reconnecting` und `interrupted`).
  - Aktualisiert nur bei Zustandswechseln, nicht pro gestreamtem Zeichen. Die Anzeige ist eine eigene View; der
    Titel verschiebt sich nicht.
  - Reduce Motion: statische Symbole statt Animation.
  - „Ungelesen“ und „fehlgeschlagen“ bleiben über einen App-Neustart erhalten. Öffnen des Chats setzt sie zurück.
    Eine Antwort, die fertig wird, während der Chat offen ist, gilt als gelesen.
  - Sichtbar unter „Zuletzt verwendet“ und in der vollständigen Liste.
  - Der Status ist auch der Bedienungshilfen-Wert der Zeile (VoiceOver und UI-Test).
- **Ergebnis (`0c84379`, build-94):** Der Test ist auf iPhone 17 Pro Max und 17e in allen drei Themes bestanden.
  - Alle fünf Status stimmen.
  - Auf den Screenshots sind Ladekreis, Lupe, blauer Punkt und rotes Dreieck sichtbar, ohne weiße Flächen und
    ohne verschobene Titel.
  - Die Wisch-Aktionen sind in hell und dunkel lesbar: Archivieren indigo, Löschen rot.
  - 197/197 Kit-Tests bestanden. IPA build-94 heruntergeladen und geprüft.
  - Für die Screenshots öffnet der Parameter `-open-sidebar` (nur UI-Tests) die Seitenleiste, weil der Tipp auf
    den Toolbar-Knopf im Simulator seit iOS 26 unzuverlässig ist. Auf dem Gerät des Nutzers öffnet sie normal.
  - Nicht in der CI testbar: drei echte gleichzeitige KI-Antworten, App schließen und wieder öffnen.
- **Test:** `ScreenshotTests.testCaptureSidebarActivityAndSwipeActions` in den Themes dark, light und midnight.
  - Prüft den Status von fünf Beispielchats.
  - Wischt eine Zeile und macht Screenshots `14-sidebar-activity` und `15-sidebar-swipe` (Branch `ci-screens`).
  - Testdaten nur mit `-seed-activity`.
- **Grenzen:**
  - Der Status kommt aus der Arbeit, die die App kennt. Eine rein serverseitige Chat-Ausführung (`chat.run`,
    Auftrag E) gibt es noch nicht.
  - Nach vollständigem Schließen kommen nur die Aufgaben zurück, die schon heute auf dem Server weiterlaufen:
    OpenAI-Hintergrundantworten und DeepSearch-Server-Jobs.
  - Filter der Seitenleiste (aktiv, fertig, ungelesen) und Detailansicht beim Antippen des Status sind noch offen.

## 4g. Theme Engine: Ursache behoben, neue Themes Frese und Chromium (Auftrag H, 21.12.)
- **Ursache des schwarzen Listenbereichs:**
  - `ThemeApplier.applyUIKit` setzte `UICollectionView`/`UITableView.appearance().backgroundColor` auf die
    Seitenfarbe. Das überstrahlte auch die Liste der Seitenleiste.
  - Im Theme „iOS System“ ist die Seite schwarz, die Seitenleiste grau. Deshalb waren Kopf und Fußleiste grau,
    die Liste dazwischen schwarz.
  - UIAppearance wirkt nur auf neu erzeugte Listen. Offene Listen behielten nach einem Theme-Wechsel die alte Farbe.
  - In der CI fiel es nicht auf: Im Standard-Theme (Anthrazit) sind Seite und Seitenleiste gleich.
- **Behebung:**
  - Der Appearance-Hack ist entfernt. Jede Liste setzt ihren Theme-Hintergrund in SwiftUI.
  - Die zwei Listen ohne eigenen Hintergrund haben jetzt `scScreen()`: Projektdateien und 3D-Versionen.
- **Theme-Tokens:**
  - `AppTheme` hat optionale Tokens, jeweils dunkel und hell: Seitenleiste, Fläche, erhöhte Fläche, Text,
    Sekundär- und Tertiärtext, Rahmen.
  - Dazu kommen Schrift (`displayFont`: Serif oder Sans), Oberfläche (`finish: chrome`) und neutrale Bedienelemente.
  - Alte und eigene Themes laufen unverändert weiter, weil alle neuen Felder optional sind.
- **Vom Theme gesteuert:**
  - Textfarbe der ganzen App, Wortmarke, Begrüßung, Research-Titel und große Navigationstitel (Schrift).
  - Runde gefüllte Knöpfe (`GlassCircleButton`), Senden-Knopf, Logo und Tipp-Indikator.
  - Die festen Schwarz-/Weiß-Farben dieser Elemente sind entfernt.
- **Frese:**
  - Dunkel: 212121 / Seitenleiste 171717 / Flächen 2F2F2F / Text F5F5F5 / A0A0A0 / Rahmen 383838.
  - Hell: FFFFFF / F9F9F9 / F4F4F4 / 0D0D0D / 5D5D5D / E5E5E5.
  - Sans-Serif, neutrale Bedienelemente, keine fremden Logos.
- **Chromium (nur dunkel):**
  - Farben: 050505 / 101010 / 1C1C1E, Silber C0C0C0, helles Chrom F2F2F2, dunkles Chrom 555960.
  - Chrom-Verlauf auf Logo, Wortmarke, Senden- und Neu-Knopf und dem Rand der Auswahl in der Seitenleiste.
  - Gebürstetes Metall für den ausgewählten Chat, Chrom-Punkte im Tipp-Indikator (ruhen bei „Bewegung reduzieren“).
  - Das Logo ist dasselbe Zeichen, nur mit Chrom-Oberfläche. Kein neues Branding.
- **Übergänge:** Auswahl, eigenes Theme und Zurücksetzen wechseln animiert (`AnimationManager .theme`,
  respektiert „Bewegung reduzieren“).
- **Theme-Auswahl:**
  - Vorschaukarten aus den echten Tokens: Seitenleiste mit Wortmarke in der Theme-Schrift, Chat-Blase,
    Antwortzeilen, Eingabeleiste mit Senden-Knopf und Farbpalette.
  - Die große Vorschau zeigt Wortmarke und Palette.
- **Sync:** `themeID` und `customTheme` wurden schon über das Konto synchronisiert. Neue Themes brauchen dafür nichts.
- **Test `testThemeSwitchWithOpenSidebar`:**
  - Wechselt zur Laufzeit bei offener Seitenleiste: iOS System → Frese → Chromium → Graphit.
  - Vergleicht pro Theme die Pixelfarbe von Kopf und Liste der Seitenleiste mit der erwarteten Farbe.
  - Prüft zusätzlich Frese hell.
  - Screenshots `16-theme-*`.
  - **Ergebnis `f083d14` (beide Simulatoren):** Kopf und Liste exakt gleich und exakt die Theme-Farbe:
    iOS System 28/28/30, Frese 23/23/23, Chromium 16/16/16, Graphit 23/24/27, Frese hell 249/249/249.
    Der Wechsel erscheint ohne Verzögerung, sobald die App das neue Theme meldet.
  - Der erste Lauf (`7495a72`) war wegen zu großer Toleranz (8) nicht aussagekräftig. Jetzt gilt Toleranz 2, und
    der Test wartet auf das Theme, das die App über das Diagnose-Label meldet.
  - Andere UI-Tests scheitern weiter aus bekannten, älteren Gründen (siehe „Aktueller Fehler“):
    Seitenleisten-Tipp in `testCaptureAllScreens`, Fokus auf dem iPhone 17e, Haupt-Thread-Zeitüberschreitung in
    `testCaptureGenerativeComponents`.
- **Test `testCaptureThemePicker`** (Startparameter `-open-theme-picker`, nur UI-Tests): Screenshots der Theme-Auswahl
  in Frese dunkel, Frese hell und Chromium (`17-theme-picker`, `18-theme-picker-more`). Geprüft in `a71660d`:
  Vorschaukarten mit Seitenleiste, Blase, Antwortzeilen, Eingabeleiste und Palette, Frese und Chromium neben den
  bisherigen Themes. Danach: Die Wortmarke in den kleinen Karten wird verkleinert statt abgeschnitten.
- **Builds:** `a71660d` → `build-99` (197/197 Kit-Tests, IPA geprüft). Theme-Tests auf beiden Simulatoren grün.
- **Grenzen:**
  - Datei-Karten, Modellauswahl und Diagramme nutzen die allgemeinen Tokens (Fläche, Rahmen, Akzent).
  - Eine eigene Metallic-Gestaltung für jede dieser Komponenten gibt es noch nicht.

## 4h. Verknüpfungen: mehrere Anmeldeanbieter pro SmartCode-Konto (Auftrag „Multi-Provider Authentication“, 21.12.)
- **Datenmodell:**
  - Tabelle `user_identities` (Anbieter + Subject → permanente SmartCode-User-ID; je Anbieter ein Konto pro Nutzer).
  - Bestehende Google-Verknüpfungen (`users.google_sub`) werden per Migration übernommen (getestet).
  - Dazu: `link_tickets` (einmalig, 5 Minuten), `system_secrets` (Anbieter-Zugangsdaten, mit dem Vault-Schlüsselring
    versiegelt), `users.preferred_login`.
  - Der Rotationsbefehl `vault:rotate` versiegelt auch Anbieter-Zugangsdaten und Anbieter-Tokens neu.
- **Anbieter:**
  - Google (OIDC, PKCE, State, **neu: Nonce**), GitHub (OAuth-App, PKCE, State, Tokens erneuerbar), Discord (OAuth2,
    State; Discord dokumentiert kein PKCE), Apple (nativ über AuthenticationServices; der Server prüft die
    RS256-Signatur mit Apples Schlüsseln, Issuer, Audience = Bundle-ID, Ablauf und den SHA-256-Nonce).
  - Nur offizielle Endpunkte. Client-Secrets nie in der IPA, im Repo oder im Log.
- **Sicherheitsregeln (alle getestet):**
  - Keine automatische Verknüpfung über eine gleiche E-Mail-Adresse. Gibt es ein bestätigtes Konto mit dieser Adresse,
    lautet der Fehler `account_exists`, und es wird kein Konto angelegt.
  - Diese Regel gilt jetzt **auch für Google**. Früher wurde Google mit einem bestehenden Konto gleicher E-Mail
    verknüpft. Ein nie bestätigtes Konto gibt seine Adresse an den frei, der das Postfach beim Anbieter nachweist.
    Dabei wird nichts gelöscht und nichts verknüpft.
  - Verknüpfen geht nur mit angemeldeter Sitzung (Link-Ticket) plus Bestätigung durch den Anbieter.
  - Ein Ticket gilt nur einmal und nur für den Anbieter, für den es ausgestellt wurde.
  - Ist ein Anbieter-Konto bereits mit einem anderen SmartCode-Konto verknüpft, gibt es `identity_in_use` und keine
    Zusammenführung. Eine Zusammenführung von zwei Konten ist **nicht** implementiert.
  - Die letzte Anmeldemethode lässt sich nicht entfernen (409 `last_method`).
  - Beim Entfernen widerruft der Server die SmartCode-Berechtigung beim Anbieter, soweit das möglich ist (GitHub-Grant,
    Discord-Token). SmartCode-Konto und Anbieter-Konto bleiben bestehen.
  - Anbieter-Tokens werden nur gespeichert, wo eine Funktion sie braucht (GitHub, Discord). Sie liegen mit AES-256-GCM
    pro Nutzer versiegelt in der Datenbank. Google und Apple speichern keine Tokens.
- **Erweiterte Berechtigungen getrennt:**
  - Die GitHub-Anmeldung fragt nur `read:user user:email` ab. Die Berechtigung `repo workflow` kommt erst über
    „Zugriff auf Repositories erlauben“.
  - Damit gibt es Repository-Liste und Lesen von Dateien und Ordnern.
  - Bei Discord fragt die Anmeldung `identify email` ab, `guilds` erst über „Anzeigen meiner Server erlauben“.
- **Einrichtung ohne Serverzugang:**
  - Der Inhaber (ältestes bestätigtes Konto) trägt Client-ID und Secret in der App unter Verknüpfungen ›
    Anmeldeanbieter einrichten ein.
  - Das Secret wird versiegelt gespeichert, maskiert angezeigt und ist sofort aktiv.
  - Werte in `/etc/smartcode/.env` haben Vorrang.
- **App:**
  - Neuer Reiter Einstellungen › „Verknüpfungen“ mit offiziellem Symbol, Name, Status, Benutzername, Profilbild,
    E-Mail (bei Apple: „von Apple verborgen“), Verknüpfungsdatum und letzter Anmeldung.
  - Aktionen: Verbinden, Verbindung prüfen, Erneut anmelden, Kontoinformationen aktualisieren, Bevorzugt festlegen,
    Entfernen mit nativer Bestätigung.
  - Die Zeile „E-Mail & Passwort“ bietet „Passwort festlegen“ per Reset-Mail an.
  - Die Anmeldeseite zeigt Knöpfe nur für die Anbieter, die der Server wirklich anbietet.
  - Alles nutzt die Theme-Tokens (Frese, Chromium, hell und dunkel).
- **Tests:**
  - Backend: 11 neue Tests (`identity.test.ts`) mit Nachbauten der Anbieter-Endpunkte sowie einem echten RSA-Schlüssel
    für die Apple-Signatur.
  - Gesamt 104 Backend-Tests grün, Server-Stack-Test in CI grün (`f6454dc`).
  - UI-Test `testCaptureLinkedAccountsAndSignIn` mit Beispieldaten (nur `-uitesting`): grün auf beiden Simulatoren.
    Screenshots in Frese dunkel und hell, Chromium und iOS hell (`19-linked-accounts`, `20-sign-in-providers`)
    sind geprüft. Ohne die Apple-Funktion bleibt der Apple-Knopf ausgeblendet (geprüft).
  - App-Build `db14d67` → `build-102`: 197/197 Kit-Tests, IPA geprüft (`SmartCodeSignInWithApple = NO`).
- **Nicht getestet bzw. offen:**
  - **Echte Anmeldung bei GitHub, Discord und Apple:** Dafür fehlen die OAuth-Apps (Anleitung unten). Ohne Deploy läuft
    der neue Code auch noch nicht auf dem Server.
  - **Apple:** Braucht einen kostenpflichtigen Apple-Developer-Account (99 $/Jahr) für die Funktion „Mit Apple anmelden“.
    Ohne diesen Account ist der Knopf ausgeblendet (`SMARTCODE_SIGN_IN_WITH_APPLE = NO`). Widerruf über Apples
    REST-API (braucht einen .p8-Schlüssel) und Apples Server-Benachrichtigungen fehlen.
  - **GitHub:** Kein Schreibzugriff (Dateien bearbeiten, Commits, Pull Requests, Actions). Laut Auftrag nur mit
    SmartCode-Genehmigung, daher folgt das als eigener Schritt.
  - **Discord:** Bot-Projekte verwalten fehlt.
  - Kontozusammenführung, Gerätewechsel und Neuinstallation mit echten Anbietern sind nicht geprüft.

### Anleitung: Anbieter einrichten (alles kostenlos außer Apple)
- **GitHub:**
  1. github.com › Settings › Developer settings › OAuth Apps › New OAuth App.
  2. Homepage `https://api.aloune.com`, Callback `https://api.aloune.com/auth/github/callback`.
  3. „Generate a new client secret“, dann Client-ID und Secret in der App eintragen.
- **Discord:**
  1. discord.com/developers/applications › New Application › OAuth2.
  2. Redirect `https://api.aloune.com/auth/discord/callback` eintragen.
  3. Client-ID und Client-Secret in der App eintragen.
- **Google:** Bereits eingerichtet.
- **Apple:**
  1. Kostenpflichtiger Apple-Developer-Account.
  2. App-ID `app.smartcode.ios` mit „Sign in with Apple“.
  3. Signierte Builds mit `SMARTCODE_SIGN_IN_WITH_APPLE=YES` und der Berechtigung `com.apple.developer.applesignin`.
  4. Bundle-ID in der App eintragen.

## 4i. Reparatur: „Not Found“ bei Verknüpfungen, Server Connect, Tool-Registry (Auftrag 21.12., 14:52)
### Ursachen (geprüft)
- **„Not Found“ unter Verknüpfungen:**
  - Auf dem VPS läuft noch ein Backend ohne die neuen Routen. `GET /v1/auth/status` liefert dort nur
    `apple/google/passkeys` (ohne `github`/`discord`); den Abruf um 14:5x hat WebFetch geholt.
  - Damit ist `GET /v1/identities` auf dem Server unbekannt und liefert 404 „Not Found“. Der Code existierte nur im
    Repository: Der Deploy (Befehl auf dem VPS) wurde nicht ausgeführt bzw. nicht bestätigt.
  - Lösung: Deploy. Die App erkennt einen veralteten Server jetzt und sagt das klar (statt „Not Found“).
- **„Server verbinden“ im Chat war nur Generative UI:**
  - Das Modell hat eine Design-Vorschau-Karte erzeugt („Designvorschau … keine echte SSH-Verbindung“).
  - Server Connect (Auftrag F) war bis heute **nicht implementiert**: kein SSH-Dienst, keine Werkzeuge, keine Tabellen.
  - Die App gab den Modellen nur Konnektor-Werkzeuge (MCP), keine eigenen SmartCode-Werkzeuge.

### Umgesetzt
- **SSH Execution Service (Backend):**
  - Bibliothek `ssh2`. Läuft nur im Worker (Netz „egress“), als persistente Jobs `server.ssh` der Job-Engine.
  - Funktionen: Passwort, privater Schlüssel oder von SmartCode erzeugter Ed25519-Schlüssel; SFTP (Liste, Lesen,
    Schreiben); Exit-Codes; Zeitlimits; Ausgabe-Limits; eine kontrollierte Wiederverbindung nur für lesende Abfragen.
  - **Host-Key-Pinning:** Der Fingerabdruck wird beim Test gezeigt und beim Speichern festgelegt. Bei Änderung bricht
    die Verbindung ab.
  - **Netzwerkregel:** Interne, private, Loopback-, Link-Local- und CGNAT-Ziele sind gesperrt.
- **Speicherung und Zugriff:**
  - Tabellen `servers` und `server_actions` (Migrationen angehängt). Zugangsdaten mit dem Secure Vault versiegelt (pro
    Benutzer und Server), nie in Antworten, Logs oder Modell-Kontext.
  - Jeder Nutzer sieht nur seine Server (getestet).
  - Lesend über feste Befehle: `check`, `status`, `resources`, `services`, `docker`, `logs` (validierter Name),
    `files`, `download`.
- **Ändernde Aktionen:**
  - Nur über `POST …/actions` (pending, 30 Minuten gültig), danach die Genehmigung des Besitzers in der App.
  - Die Freigabe ist per SHA-256-Digest an Benutzer, Server und exakten Inhalt gebunden und läuft genau einmal
    (approved → running atomar).
  - Abgelehnt heißt: nichts läuft (getestet). Manipulierter Inhalt nach der Freigabe wird nicht ausgeführt (getestet).
  - Upload über SFTP nach Freigabe (getestet).
- **Hintergrund und Wiederherstellen:**
  - Genehmigte Aktionen laufen als Job weiter, auch wenn die App geschlossen ist. Ausgabe kommt als Job-Events,
    Ergebnis in `server_actions`.
  - Abgeschlossene Event-Streams werden jetzt beendet (Wiederherstellen nach dem Öffnen).
  - Einstellungen › Server › Detail zeigt Aktionen mit Status und Ausgabe.
- **Diagnose:**
  - `GET /v1/diagnostics` (angemeldet): Release (Git-Commit aus `deploy.sh`), Version, Startzeit, vorhandene Funktionen
    (identities, serverConnect, vault), Migrationsstand (angewendet/erwartet), Queue.
- **Tool-Registry (App, `SmartCodeTools`):**
  - Werkzeuge mit echter Backend-Funktion: `list_connected_servers`, `show_server_connection_form`,
    `test_ssh_connection`, `get_server_status`, `get_server_resources`, `list_server_services`,
    `list_docker_containers`, `read_server_logs`, `list_server_files`, `download_server_file`, `upload_server_file`,
    `request_server_action_approval`, `execute_approved_server_action`.
  - Angeboten nur, wenn das Backend Server Connect wirklich hat (Diagnose, 2 Minuten gecacht).
  - Sonst sagt der Systemprompt den konkreten Grund (nicht angemeldet / Server veraltet / Worker fehlt / nicht
    erreichbar). Modelle ohne Werkzeuge bekommen die Anweisung, das offen zu sagen.
- **Genehmigungskarte:** Für jede Aktion einzeln (kein „Immer erlauben“). Das Modell kann sich nicht selbst freigeben:
  `approve` ruft nur die App nach dem Tippen auf.
- **Verbindungsformular:** Nativ im Chat (vom Werkzeug geöffnet) und unter Einstellungen › Server. Felder: Name,
  Adresse, Port, Benutzer, Methode (SmartCode-Schlüssel / Passwort / privater Schlüssel). Knöpfe: Testen, Speichern
  (erst nach erfolgreichem Test), Abbrechen.
- **VPS-Helfer** `deploy/authorize-key.sh`: Trägt den von SmartCode erzeugten öffentlichen Schlüssel nach Rückfrage
  bei einem lokalen Benutzer ein. Ein kurzer Befehl in der VNC-Konsole statt den Schlüssel abzutippen.

### Tests
- **Backend:** 107 Tests grün plus 1 übersprungener. `serverConnect.test.ts` läuft gegen einen **echten sshd**
  (lokal und in CI): Formular-Ablauf, Host-Key, echte CPU-, RAM- und Plattenwerte, Docker-Abfrage (ohne Docker: leere
  Liste mit Grund), Dateien und Download.
- **Aktionen:** abgelehnt → Datei nicht angelegt; genehmigt → einmal ausgeführt mit Exit-Code 3 und echter Ausgabe;
  Ausgabe nachlesbar; zweite Freigabe abgelehnt; fremdes Konto kann nicht freigeben; manipulierter Befehl läuft nicht;
  Upload; geänderter Host-Key → Abbruch.
- **Erzeugter Schlüssel:** Erst abgelehnt, nach dem Eintragen in `authorized_keys` funktioniert er.
- **Server-CI-Stack-Test** grün (`b4b74ea`). Der Stack-Test hatte einen echten Fehler gefunden: Named Import aus dem
  CommonJS-Modul `ssh2` → behoben.
- **App-Build `b4b74ea` → `build-107`:** UI-Tests `testCaptureServerConnectForm` (Testen und Speichern bleiben ohne
  Eingaben bzw. ohne erfolgreichen Test gesperrt), `testCaptureLinkedAccountsAndSignIn` und
  `testThemeSwitchWithOpenSidebar` auf beiden Simulatoren grün. Screenshots `21-server-connect-form` geprüft.
- **Korrektur zu früheren Angaben:** Der CI-Job `backend-tests` (im iOS-Workflow) war seit mehreren Builds rot,
  obwohl ich „Backend-Tests grün“ gemeldet hatte. Grün waren die lokalen Läufe und der Server-Stack-Test.
  - Ursache: Die Testdateien liefen in CI parallel gegen dieselbe Datenbank und löschten sich gegenseitig die
    Tabellen. Lokal mit 2 Kernen trat das nicht auf.
  - Behoben mit `fileParallelism: false`, dazu Rechte für den SSH-Testnutzer und ein nicht-fataler
    Blender-Download (download.blender.org verweigert Runner zeitweise mit 403).
  - Seit `e0c0716` ist der Job grün: 108/108 Tests, mit echtem Blender und echtem sshd.
- **Nicht getestet** (braucht den Deploy und deinen VPS): Ende-zu-Ende vom echten iPhone-Chat zum Contabo-VPS.
  Chat-Werkzeugaufrufe mit echten KI-Modellen sind ebenfalls noch ungetestet.

## 4j. Anmeldeanbieter aktivieren (Auftrag 21.12., 18:23): Stand und Blocker je Anbieter
- **Produktiv geprüft (18:13):**
  - Deploy von `c4e963a` ist erfolgt (Foto der Konsole).
  - `GET /v1/auth/status` meldet `google: true`, `github: false`, `discord: false`, `apple: false`. Neue Routen
    erreichbar: `/auth/github/callback` antwortet ohne gültigen State mit einem Client-Fehler (Route vorhanden, keine
    Anmeldung ohne Start).
- **Code (fertig, getestet mit Nachbauten der Anbieter-Endpunkte):**
  - OAuth-Abläufe für GitHub (PKCE, State) und Discord (State) mit Token-Tausch auf dem Server, Profilabruf,
    Verknüpfen, Entfernen, erneute Anmeldung und Anmeldung in dasselbe Konto.
  - Apple: native Token-Prüfung (Signatur, Issuer, Audience, Nonce).
  - Ein Anbieter gilt als „eingerichtet“, sobald Client-ID und Secret vorhanden sind (Server-Umgebung oder Vault).
    Dann zeigt die App automatisch „Verbinden“ und den Anmeldeknopf.
- **Blocker GitHub:**
  - Es gibt keine OAuth-App. Anlegen kann sie nur der Kontoinhaber im Browser; GitHub bietet dafür keine API.
  - Werte: Homepage `https://api.aloune.com`, Callback `https://api.aloune.com/auth/github/callback`.
  - Danach Client-ID und Secret in der App (Einstellungen › Verknüpfungen › Anmeldeanbieter einrichten) eintragen. Sie
    werden im Vault versiegelt und sind ohne Neustart sofort aktiv.
- **Blocker Discord:**
  - Es gibt keine Anwendung im Developer Portal, auch die kann nur der Kontoinhaber anlegen.
  - Redirect: `https://api.aloune.com/auth/discord/callback`. Scopes der Anmeldung: `identify email`; `guilds` kommt
    erst nach eigener Erlaubnis. Kein Bot nötig.
- **Blocker Apple:**
  - Braucht ein kostenpflichtiges Apple-Developer-Programm (99 $/Jahr): App-ID `app.smartcode.ios` mit „Sign in with
    Apple“, ein Provisioning Profile mit `com.apple.developer.applesignin` und einen signierten Build.
  - Kostenlose Konten (SideStore) dürfen diese Berechtigung nicht verwenden.
  - Für den nativen Ablauf braucht das Backend nur die Bundle-ID. Team-ID, Key-ID und .p8-Schlüssel sind erst für den
    Widerruf über Apples REST-API nötig, eine Services-ID nur für Anmeldung im Web.
  - Kosten → Zustimmung des Nutzers nötig, offen.
- **Gefunden 19:29:** Beim Nutzer fehlt „Anmeldeanbieter einrichten“.
  - Grund: Als Inhaber galt automatisch das älteste bestätigte Konto. Auf dem VPS gibt es offenbar ein älteres Konto
    als das des Nutzers (z. B. ein früheres Testkonto).
  - Lösung: Der Inhaber lässt sich jetzt ausdrücklich festlegen, per `deploy/owner.sh` in der VNC-Konsole. Das Skript
    listet die bestätigten Konten nummeriert auf; man tippt eine Nummer und bestätigt mit „ja“ (Tabelle
    `system_settings`).
  - Ohne Festlegung gilt weiter das älteste Konto. Getestet.
- **Nicht getestet:** Echte Anmeldung mit GitHub und Discord, bis die Apps registriert und eingetragen sind.

### Aktueller Fehler (gefunden am 2026-12-20, teilweise behoben)
- **UI-Test `KeyboardChatTests.testDismissInAChatWithMessages`** schlug seit `4d44563` (Konto-Datenräume) fehl.
  Vorher, bei `dbd8fa2`, lief er durch. Ursache: Der Beispielchat öffnete erst nach dem Laden der Modelle, und Reste
  aus früheren Testläufen (Entwürfe) blieben erhalten.
  Behoben in `ee9ee72`: Der Chat öffnet sofort, und jeder Start nutzt einen sauberen Test-Datenraum.
  **Ergebnis `887189a`:** grün auf dem iPhone 17 Pro Max.
  Auf dem iPhone 17e scheitern Fokus-Tipps („Neither element nor any descendant has keyboard focus“) auch im
  Login-Test, der zuvor lief. Das spricht für eine Simulator-Störung.
- **Seitenleiste in den Screenshot-Tests:** Der Knopf ist antippbar (Diagnose: exists/hittable = true), aber der
  erste Tipp öffnet die Leiste manchmal nicht. Ein zweiter Tipp öffnet sie verzögert.
  Ob die echte App betroffen ist, ist offen. Der Nutzer wurde gebeten, es auf dem iPhone zu prüfen.
  Der Test wartet jetzt auf die offene Leiste und versucht es einmal erneut (Log-Zeile `SCREENSHOT-DEBUG sidebar …`).
  Ergebnis `bde9a0f`: Auch nach zwei Tipps und 4 s ist die Leiste zu. Später ist sie offen, der Titel-Knopf liegt
  dann außerhalb des Bildschirms. Die Zustandsänderung wird also stark verzögert sichtbar.
  Neu: `UITestDiagnostics` (nur bei -uitesting) misst die Haupt-Thread-Verzögerung und RootView-Neuaufbauten pro
  Sekunde. Der Test schreibt beides ins Log („SCREENSHOT-DEBUG before/after sidebar tap“).
- Hinweis zur CI: Der Schritt „Build for testing“ meldet auch bei Kompilierfehlern Erfolg.
  Immer `logs/build-for-testing.txt` im Branch `ci-screens` prüfen.

### Sicherheitsbefund (2026-12-20) – Blender-Worker auf dem VPS
Nur relevant, wenn `BLENDER_ON_VPS=true` gesetzt ist (Compose-Profil `blender`).
- Der Container `blender-worker` erbt `env_file: /etc/smartcode/.env` mit allen Server-Geheimnissen.
- Er hat das Datenverzeichnis aller Benutzer gemountet (`/var/lib/smartcode`) und Zugang zum internen Netz
  mit Postgres und Redis.
- KI-generierte bpy-Skripte laufen im selben Container unter derselben UID. `blenderEnv` leert zwar die
  Umgebung, aber `/proc/1/environ` des Worker-Prozesses bleibt lesbar. `unshare -rn` scheitert unter dem
  Standard-seccomp von Docker vermutlich, dann gibt es keine Netztrennung.
- **Status:** gemeldet, noch nicht behoben. Behebung zusammen mit dem Code Interpreter: eigener Sandbox-Runner,
  der nur Code und Dateien bekommt (siehe Abschnitt 5).

## 4k. Closed Beta 1.0 (Auftrag „Final Security Hardening & Closed Beta Release“ 1–28 und „Owner Activation & In-App Beta Administration“ 29–40, 21.12.)

**Umgesetzt und getestet (Backend):**
- Serverseitiges Beta-Gate (`Backend/src/betaRoutes.ts`, preHandler) für jede geschützte `/v1`-Route: Sitzung,
  Rolle, Wartung, Mindest-Build, Beta beendet, Zugang (aktiv/abgelaufen/gesperrt/widerrufen), Funktionsschalter, Limits.
- Einladungscodes `SC-BETA-XXXX-XXXX-XXXX-XXXX` (`betaStore.ts`): SHA-256 in der DB, einmalig/mehrfach/unbegrenzt,
  Code-Ablauf, Zugangsdauer, Gruppen, Funktionen und Limits pro Code; Einlösen transaktional mit Zeilensperre;
  Rate-Limit und Sperre nach 8 Fehlversuchen.
- Inhaber-Aktivierung: einmaliger `SC-OWNER-…`-Code nur über die Konsole, Hash, 24 h, kein neuer Code solange es
  einen Inhaber gibt; Wiederherstellung `smartcode owner-recover`. Rolle `users.role` an die Konto-ID gebunden.
  Migration übernimmt einen früher mit `owner.sh` gesetzten Inhaber; `owner.sh` ruft jetzt die Konsole auf.
- Verwaltung (`/v1/admin/beta/*`): Dashboard, Codes mit **E-Mail der Einlöser**, Erstellen (bis 50), **Umbenennen**,
  Beschreibung, aktivieren/deaktivieren, Gültigkeit, Aktivierungen, Ersatzcode, Widerruf (optional mit Zugang),
  **Löschen** (aus der Übersicht, vergebener Zugang bleibt); Tester mit Suche, **Umbenennen** (Name nur in der
  Verwaltung), verlängern/verkürzen/unbegrenzt, sperren (beendet Sitzungen), Zugang entfernen (Konto bleibt),
  Funktionen/Limits je Tester, Admin-Rolle (nur Inhaber), CSV; globale Einstellungen (nur Inhaber); Feedback.
- Registrierungen schließen gilt auch für Anmeldungen über Google/GitHub/Discord.
- Konsole `deploy/smartcode` (Node-CLI `dist/cli/admin.js` im api-Container): owner-code, owner-recover,
  beta create/list/inspect/rename/disable/enable/revoke/delete/users/stats, maintenance, interactive.
- Tests: `test/beta.test.ts` 7/7; gesamt lokal 114 bestanden/1 übersprungen; CI backend-tests grün (`7d10968`, `74f0625`).

**Umgesetzt (iOS), geprüft in `build-124` (Umfang siehe `TEST_RESULTS.md`):**
- `Settings/Beta.swift`: Gate („Willkommen bei SmartCode Beta“, Anmeldung, Code-Feld mit Live-Formatierung und
  Einfügen, Fehlertexte, Abmelden, Info), Beta-Bedingungen (fehlende Rechtsangaben als fehlend markiert),
  Wartungs- und Update-Bildschirm, Konto › Beta › „Aktivierungscode einlösen“ (Beta- und Inhaber-Code),
  „Beta & Feedback“ (Art, Bereich, Text, Zeitpunkt, Screenshot, Diagnose nach Ansicht).
- `Settings/BetaAdmin.swift`: Beta-Verwaltung (Face ID/Code), Übersicht mit Swift Charts und Server-Last
  (Live-Aktualisierung alle 20 s), Codes (E-Mails in der Liste, Wischen: Umbenennen/Löschen, Details, Erstellen,
  einmalige Anzeige mit Kopieren/Teilen), Tester, Feedback, globale Einstellungen.
- App sendet `X-SmartCode-Build`/`X-SmartCode-OS`; Gate nur bei Beta-Backend (alter Server → 404 → kein Gate).
- CI: SHA-256 der IPA in den Release-Notizen und als Datei; IPA-Prüfung auf Secrets und Debug-Dylib.
- Doku: `ADMIN_GUIDE.md`, `DEPLOYMENT.md`, `SECURITY.md`, `PRIVACY_DATA_MAP.md`, `KNOWN_ISSUES.md`,
  `BETA_RELEASE.md`, `TEST_RESULTS.md`.

**Nicht umgesetzt / Grenzen:** App Attest/DeviceCheck (mit SideStore nicht zuverlässig), TestFlight und Sign in with
Apple (99 $/Jahr, nicht freigegeben), serverseitige Re-Auth pro Admin-Aktion, App-seitiges Ausblenden aller
nicht-serverseitigen Funktionsschalter (bisher Server Connect, DeepSearch, 3D Studio). Details `KNOWN_ISSUES.md`.

**Produktion:** noch nicht deployt (braucht Freigabe; danach `smartcode owner-code`).

## 4l. Security Audit und Härtung (Auftrag „Final Security Audit, Maximum Protection & Production Hardening“, 22.12.)

20 Funde (0 kritisch, 2 hoch, 11 mittel, 6 niedrig, 1 Hinweis), alle im Code behoben und nachgetestet: `SECURITY_AUDIT.md`, `PENETRATION_TEST_RESULTS.md`.
- Backend: eine Adressregel für alle ausgehenden Verbindungen (`netPolicy.ts`), Bestätigung beim Verknüpfen, PKCE App↔Server, 2FA-Sperre pro Konto,
  zweiter Faktor für die Verwaltung (`/v1/admin/elevate`; seit 22.12. auf Wunsch aus, `ADMIN_SECOND_FACTOR`; sperrte auch den Discord-Bot aus), Limits gegen Überlastung, `securityRoutes.ts`.
- App: Security Center (`Settings/SecurityCenter.swift`), Code-Abfrage vor der Verwaltung, Release ohne Test-Schalter und Beispieldaten.
- Server: Redis-Passwort, Container mit Grenzen und schreibgeschützt, `security-setup.sh`, `security-check.sh`, `restore-test.sh`, `backup-export.sh`.
- Pipeline: `security.yml` (Gitleaks, npm audit, OSV, Semgrep, CodeQL, Trivy, zizmor, SBOM) blockiert Veröffentlichungen; signierter Herkunftsnachweis.

- Produktion am 22.12., 09:22 Uhr: Closed-Beta-Backend läuft (`/v1/beta/status` antwortet), die Härtung (ab `6d7acce`) noch nicht.
- Upgrade von `ff2798e` und von der ersten Beta (`de55d9a`) samt Rückfall wird bei jeder Server-Änderung echt getestet: `deploy/test/upgrade-test.sh`.

**Offen, braucht den Inhaber:** Deployment (Befehl in `DEPLOYMENT.md`), 2FA einrichten, `security-setup.sh` auf dem VPS, Geheimnisse erneuern, Schutz des Zweigs `main` in den
GitHub-Einstellungen (von hier nicht erlaubt), Entscheidung zu Verantwortlichem und Datenschutzkontakt.
**Grenzen:** App Attest/DeviceCheck und Signaturprüfung passen nicht zu SideStore (`SECURITY.md`); kein CodeQL für Swift, MobSF, ZAP, Lynis.

## 4m. Sitzung beim Start und Chat-Scrolling (Auftrag „Critical Session & Chat UI Stability Fix“, 22.12.)

**Fehler 1: „ausgeloggt“ beim Öffnen, nach Neustart wieder angemeldet.** Ursachen:
1. Der Zugangs-Token gilt 60 Minuten. `/v1/beta/status` beantwortete einen abgelaufenen Token mit `200 signedIn:false` statt `401`. Die App glaubte das und zeigte
   den Anmeldebildschirm, während sie im Hintergrund den Token erneuerte. Beim nächsten Start war er neu, alles sah normal aus. Mit dem alten Code nachgestellt.
2. Ging die Antwort der Token-Erneuerung verloren (Netzwechsel), war der alte Refresh-Token verbraucht: nach 30 s galt er als gestohlen, die Sitzung endete wirklich.
3. Ein nicht lesbarer Schlüsselbund galt als „kein Token“ und meldete ab. Startet iOS die App vor dem ersten Entsperren, sind auch die Einstellungen leer.
4. Beim Wechsel des Kontobereichs konnten zwei Erneuerungen gleichzeitig laufen; der Refresh-Token wurde nach dem Zugangs-Token gespeichert.

Lösung: `Core/SessionTokens.swift` (eine Erneuerung für die ganze App, vor Ablauf, nur ein klares Nein des Servers beendet die Sitzung), Zustände `AuthPhase`,
`AppLaunch`/`ProtectedStorage` (Start erst mit lesbarem Speicher), `BetaGate.screen` (Sitzung entscheidet über Anmeldung, Serverantwort über Zugang),
`rotateRefresh` (verlorene Antwort wiederholbar, solange die neuen Tokens unbenutzt sind; Diebstahl-Erkennung bleibt und reicht über mehrere Rotationen).

**Fehler 2: Chat springt.** Ursachen: drei `scrollTo`-Aufrufe (Text, neue Nachricht, Beginn/Ende) plus automatischer Anker der `ScrollView`, jeder mit eigener Animation,
auf geschätzten Zeilenhöhen eines `LazyVStack`. „Am Ende“ wurde aus einer unsichtbaren Zeile abgeleitet, die bei jedem Umbruch verschwand. Jede Textänderung baute die ganze Liste neu.

Lösung: `Core/ChatFollow.swift` (Entscheidung, getestet) und `Chat/ChatScroll.swift` (bewegt die native ScrollView, eine Position pro Bild, bis 120 Hz). Die letzten
Nachrichten haben exakte Höhen, nur ältere werden verzögert geladen. Zeilen aktualisieren sich einzeln, fertiger Text wird nicht neu formatiert.

Beim Messen zusätzlich gefunden und behoben:
- **Hänger beim Öffnen langer Chats** (nur in der neuen Steuerung, nie veröffentlicht): Verschieben mitten im Layout lud Zeilen, die Höhe änderte sich, von vorn.
  Bewegt wird nur noch im Bildtakt.
- **Antippen beendete das Mitscrollen:** Ein ruhender Finger zählte als Scrollen. Jetzt zählt nur die Richtung des Fingers.
- **Seitenleiste folgte jedem Textstück:** `ShareLink` braucht seinen Inhalt sofort. Jede Zeile hing dadurch am Text ihres Chats; pro Textstück wurden alle
  sichtbaren Chats als Markdown erzeugt und **als Datei geschrieben**. Inhalt entsteht jetzt erst beim Antippen (`SharedItem`). Die UI-Tests zählen die Neuaufbauten.
- **Jedes Textstück ging sofort in die Datenbank** und weckte alle Ansichten mit Chats. Laufender Text liegt jetzt in `LiveAnswer`, gespeichert wird alle zwei Sekunden,
  im Hintergrund sofort und am Ende.
- **Jeder Text wurde pro Änderung mehrfach umbrochen:** Bei Größenfragen ohne Breite maß `SelectableTextView` mit einer anderen Breite. Jetzt zählt die echte Breite,
  und ein wachsender Text ersetzt nur seine letzten Absätze (`changedFrom`, getestet in `StreamingTextTests`).

**Gemessen** (Simulator, 26 s Antwort): 138 → 1037 Bilder, Aussetzer 114 → 18, Neuaufbauten der Seitenleiste 244 → 18. Ergebnisse: `TEST_RESULTS.md`.

**Tests:** `SessionTokensTests`, `ChatFollowTests`, `SessionAppTests`, `UITests/StabilityTests.swift` (echte App, Test-Server und Test-KI nur im Debug-Build), `accounts.test.ts`, `beta.test.ts`.

## 4n. Denkstärke pro Modell und SmartCode-Stufen (Auftrag „Dynamic Model Intelligence & Thinking Selector“, 22.12.)

- **Button** neben „Senden“ (`Chat/ThinkingMenu.swift`), Menü darüber. Der Modell-Button oben ist unverändert. Ohne einstellbare Denkstärke kein Button.
- **Stufen** (`Core/ThinkingSupport.swift`): zuerst aus der Modellliste des Anbieters (Anthropic `capabilities.effort`, OpenRouter `reasoning.supported_efforts`,
  ChatGPT-Anmeldung `supported_reasoning_levels`), sonst Tabelle aus den Anbieter-Dokumentationen (Stand Dezember 2026). Unbekannte Modelle: keine Stufen.
  Eigene Modelle: Stufen in den Anbieter-Einstellungen von Hand wählbar.
- **Anfragen:** Chats gehen direkt vom iPhone zum Anbieter, nicht über das Backend. OpenAI `reasoning.effort`; Claude ab 4.6 `thinking: adaptive` + `output_config.effort`,
  Claude 4–4.5 `budget_tokens`; Gemini, Grok, DeepSeek, Mistral, Groq, Perplexity `reasoning_effort`; OpenRouter `reasoning.effort`.
  Nicht unterstützte Stufe → nächstniedrigere. Lehnt der Anbieter ab → Hinweis und neuer Versuch ohne. Backend-Aufgabe `llm.complete` kennt `reasoningEffort` ebenfalls.
- **SmartCode (Auto):** Instant (schnelles Modell, ohne Nachdenken), Auto, Thinking (starkes Modell, hoch), Pro (sehr hoch + zweiter Durchgang prüft und korrigiert),
  Max (Maximum + Prüfung; mehrteilige Aufgaben an mehrere Agenten). Zustimmungen, ausgeschlossene Anbieter, Kosten- und Agentenlimits gelten weiter.
  Die Prüfung bleibt bei Anbietern, die der Chat schon nutzt, und wechselt nie vom Abo zu bezahlter API.
- **Gespeichert** pro Modell, mit dem Konto synchronisiert (`thinkingByModel`, `smartTierRaw`, `thinkingOverrides`). Eine Änderung gilt ab der nächsten Nachricht.
- „Auto“ sendet bei Modellen, die von sich aus nicht nachdenken (z. B. Claude 4.5, Mistral Small), nichts – sonst würden Antworten unbemerkt teurer.
- **Nicht geprüft:** Anfragen an die echten Anbieter (keine Schlüssel hier). Getestet ist der tatsächliche Inhalt der Anfragen (`ThinkingTests`, `llm.test.ts`)
  und der Weg vom Button bis zur Anfrage in der App (`UITests/ThinkingTests.swift`).

## 4o. Denkstärke-Menü im Theme und neue Arbeitsanzeige (Auftrag „Dynamic Theme Fix & Advanced Thinking Activity UI“, 23.12.)

**Theme-Fehler im Denkstärke-Menü.** Ursache: Die Punkte und der Hinweis waren fest auf `Color.orange` gesetzt, Balken, Häkchen und Text auf `.primary`; das Menü lag auf der Seitenfarbe
und war in dunklen Themes kaum abgegrenzt. Jetzt kommt alles aus `AppTheme`: `markTint` (Akzent des Themes; ist er auf dem Hintergrund unsichtbar, die ruhige Textfarbe), `selection`, `text`,
`surface`. Eigene Themes eingeschlossen. Bedeutung der Hinweise und Abo-Logik unverändert.

**Arbeitsanzeige** (`Chat/ActivityTimeline.swift`): Eine Zeile über jeder Antwort – Symbol, Status, Zeit, Pfeil, kleines ✕. Antippen öffnet „Zusammenfassung“ im Chat. Danach „In 24 Sekunden abgeschlossen“.
- Die Zeile ist vom Senden bis nach der Antwort **dieselbe Ansicht** (`ChatRow`, benannt nach der Nachricht davor). Dadurch verschwindet am Ende nichts mehr unter dem Text,
  und die letzte Korrekturbewegung des Chats (bis 72 pt) entfällt.
- Ein Status bleibt mindestens eine halbe Sekunde stehen, damit nichts flackert. Die Arbeit selbst wartet nie.
- Öffnen hält das Mitscrollen an (`ChatScroll.hold`); passt die Zusammenfassung nicht unter die Zeile, rückt der Chat einmal so weit wie nötig.
  Ändert sich die Höhe oberhalb des sichtbaren Textes, bleibt der Text stehen (`shift`).

**Schritte** (`Core/WorkLog.swift`): entstehen nur aus Ereignissen der laufenden Arbeit – Modellwahl, gesendete Denkstufe, geladener Kontext, Statusmeldungen und Quellen des Anbieters, Werkzeuge,
DeepSearch-Phasen, Agenten-Ereignisse, Prüfdurchgang, erkannte Dateien. Zustände: wartend, läuft, fertig, fehlgeschlagen, abgebrochen, wartet auf Genehmigung. Keine Gedankengänge, keine Systemprompts;
Werkzeug-Details und Fehler laufen durch `Redactor`.

**Woher die Ereignisse kommen:** Chats gehen direkt vom iPhone zum Anbieter, nicht über das eigene Backend. „Backend-Ereignisse“ sind hier die Ereignisse des Anbieters. Arbeit bei geschlossener App läuft nur dort weiter,
wo der Anbieter Hintergrundaufträge kann (OpenAI mit API-Schlüssel) oder ein Worker Server recherchiert.

**Speicherung:** `StoredMessage.activityRaw` enthält `WorkLog` (alte Listen werden gelesen). Zeit und Schritte werden alle paar Sekunden gesichert. Nach einem Neustart läuft die Zeit weiter: bei einem Auftrag auf dem Server
einschließlich der Pause, sonst nur die echte Arbeitszeit. Synchronisierung über das neue Feld `activity` in `sync_messages` (höchstens 64 KB, ohne Eingaben und Ergebnisse der Werkzeuge; zählt zum Speicherplatz des Kontos).
Der Server meldet `features: ["activity"]`; ältere Server ignorieren das Feld, ältere Apps löschen es nicht.

**Dabei behoben:** Gestoppte Antworten galten bisher als fertig, weil ein abgebrochener Datenstrom ohne Fehler endet (`SmartEngine.execute`). Gescheiterte oder gestoppte Agentenläufe standen in der Seitenleiste als fertig.

## 4p. Zugangshilfe und Nutzungsbedingungen (Auftrag vom 23.12., 22:28)

**Zugangshilfe** (`Settings/AccessHelp.swift`, Einstellungen › Zugangshilfe, nur Inhaber, Face ID; auch auf der Seite jedes Testers): Liste aller Konten, oben die mit Problem (Anmeldung gesperrt, E-Mail nicht bestätigt,
Beta-Zugang fehlt/abgelaufen/gesperrt). Pro Person einmalige Links (60 Min.) zum Weitergeben: neues Passwort, neue E-Mail-Adresse, Zwei-Faktor ausschalten. Dazu: Link per E-Mail, Bestätigung erneut senden,
Anmeldesperre aufheben, alle Sitzungen beenden, offene Links ungültig machen.

Server (`Backend/src/accessHelp.ts`, `POST /v1/admin/accounts/:id/help`, `…/unlock`, `…/links/revoke`, nur Rolle `owner`, 30/Stunde, Protokoll ohne Link):
- Der Inhaber sieht oder setzt nie ein Passwort. Eigene Zwecke `reset_help`, `email_help`, `2fa_help`: ein weitergegebener Link beweist kein Postfach und bestätigt deshalb keine E-Mail-Adresse.
- Neue E-Mail-Adresse gilt erst nach Bestätigung im neuen Postfach. Zwei-Faktor-Link verlangt das Passwort. Das eigene Inhaberkonto ist ausgenommen.
- Bestätigte Adressen bekommen eine Nachricht, sobald ein Link erstellt wird. Bei jeder Adressänderung wird die alte Adresse informiert, alte Reset-Links werden ungültig.
- Kein zusätzlicher Code (Wunsch des Inhabers vom 22.12.); `ADMIN_SECOND_FACTOR` wirkt weiterhin, falls eingeschaltet.

**Nutzungsbedingungen** (`Settings/BetaTerms.swift`, `Documentation/BETA_TERMS.md`, Version 2): 12 kurze Punkte, Deutsch und Englisch. Lesbar bei der Registrierung, vor dem Start und in den Einstellungen. Alle werden einmal neu gefragt.
Die App sagt dem Server, welchen Text sie zeigen kann (`terms=2`); ältere Apps laufen mit Version 1 weiter und werden nie als Zustimmung zum neuen Text gezählt. Einfacher Entwurf ohne anwaltliche Prüfung,
**Betreiberangaben fehlen** (Punkt 12).

**Dabei behoben:** Einmalige Links und Anmeldecodes standen in den Protokollen von API und Caddy (Teil der Adresse hinter dem `?`). Beide schreiben jetzt nur noch den Pfad. Nach Änderungen am Caddyfile `CONFIG_REV` in
`docker-compose.prod.yml` erhöhen, sonst behält der laufende Container die alte Datei.
Chat: Schloss sich die Tastatur, während die Antwort kurz pausierte, galt das als „Nutzer scrollt hoch“ und der Chat lief nicht mehr mit (`ChatScroll.strayedAt`).

## 4q. Sprache: Englisch als Standard, Umschalter für alle (Auftrag vom 24.12., 09:58)

**App** (`Core/AppLanguage.swift`, `DesignSystem/LanguageText.swift`): Standard ist Englisch, unabhängig von der Sprache des iPhones. Zwei Flaggen (🇬🇧 English, 🇩🇪 Deutsch) oben vor der Anmeldung, auf allen Beta-Startbildschirmen
und über den Nutzungsbedingungen. Einstellungen › Sprache für jeden. Der Wechsel wirkt sofort ohne Neustart; nur Texte von iOS selbst (Berechtigungsfragen) folgen beim nächsten Start.
- `String(localized:)`, `Text("…")` und `Date.formatted(date:time:)` sind im App-Modul und im Kit überschrieben und lesen aus `AppLanguage`. Neue Texte brauchen nichts Besonderes. Nicht in `static let` ablegen, sonst bleibt die alte Sprache stehen.
- Diktat und Vorlesen richten sich bei Englisch weiter nach dem iPhone (sonst würde ein deutsches Diktat englisch erkannt), bei gewähltem Deutsch immer nach Deutsch.
- Eine Änderung in den iOS-Einstellungen (SmartCode › Sprache) wird beim nächsten Start übernommen.

**Server** (`Backend/src/serverText.ts`): Meldungen, Webseiten hinter E-Mail-Links und Sicherheitsprüfung auch auf Englisch. Die App schickt `Accept-Language`; ohne diesen Wert bleibt es Deutsch (ältere Apps). Links enthalten `l=de|en`.
E-Mails folgen der App-Sprache (`PATCH /v1/me`). Ein Test sucht im Quelltext nach deutschen Texten ohne Übersetzung. Inhalte von Nutzern werden nie übersetzt.
**Nur Deutsch bleiben:** Hinweise des Server-Skripts `deploy/security-check.sh` (nur Inhaber) und die Kopfzeile der Tester-CSV.

## 4r. Verschlüsselte App-Ressourcen (Auftrag vom 24.12., 15:05)

Beschreibung: `Documentation/SECURITY_HARDENING_2026-12.md`, Abschnitte 1b und 1c. Interne Anweisungen ändern: `Protected/rules.json` (Schlüsselnamen in `Core/ProtectedRules.swift`).
**Erledigt am 26.12. (Build 140, Schlüssel `r20261224`).** Bei einem neuen Serverschlüssel: Server ausrollen; `deploy.sh` gibt am Ende „App-Schlüssel (öffentlich): <kid>:<base64>“ aus. Diesen Wert als `Protected/resource-key.json` (`{"kid":…,"publicKey":…}`) einchecken.
Ohne die Datei bricht der iOS-Build absichtlich ab. Geht `keys/resources.json` auf dem Server verloren, lassen sich ausgelieferte Apps nach einer Neuinstallation nicht mehr freischalten (neuer Build nötig).
**O-MVLL:** geprüft, nicht im Release. Verschlüsselte Texte und umgebauter Ablauf beschädigen Anmeldung und Anbieter (2 Testfehler, 1 Absturz); Einzelheiten in `Documentation/SECURITY_HARDENING_2026-12.md`, Abschnitt 5.

## 5. Offene Aufgaben (nächste Schritte in dieser Reihenfolge)
1. **Kontext (optional später):** Eine Modell-Zusammenfassung der weggelassenen Nachrichten, gespeichert pro Chat
   (`fit(summary:)` ist dafür vorbereitet). Nur mit Kostenhinweis, da es eine zusätzliche Anfrage ist.
2. **Websuche:** Modelle ohne native Suche (kompatible Anbieter) könnten die Server-Suche (SearXNG auf dem VPS,
   kostenlos) als Werkzeug bekommen. Prüfen, ob SearXNG auf dem VPS läuft.
3. **Gedächtnis:** Vorschläge „Soll ich mir das merken?“ mit Zustimmung (heute nur manuell über „Merken“).
4. **Universeller Upload:** Typbeschränkungen im Picker entfernen, Ordner, Upload in Teilen zum VPS mit Quote,
   statische Analyse (ZIP/IPA/APK/PE) serverseitig ohne Ausführung.
5. **Code Interpreter:** `sandbox.exec` ist in der Produktion bewusst aus. Die Container haben keinen Docker-Socket,
   und das ist richtig so.
   Vorschlag (wartet auf Freigabe, da kritische Serveränderung):
   - Eigener **Sandbox-Runner** als systemd-Dienst auf dem Host, außerhalb von Compose. Er holt Jobs aus einer
     eigenen Redis-Queue und kennt nur das Redis-Passwort.
   - Jeder Job läuft in einem Wegwerf-Container: `--network none`, read-only, `cap-drop ALL`, eigene UID,
     Limits für CPU, RAM, PIDs und Zeit, leeres env, nur ein eigenes Arbeitsverzeichnis.
   - Image `smartcode-python` mit numpy, pandas, matplotlib, pillow, openpyxl, python-docx, python-pptx und
     reportlab. Ergebnisdateien gehen als Dateikarten in den Chat.
   - Blender sollte über denselben Runner laufen.
6. **EXE-Builds:** über GitHub Actions `windows-latest` im Repo des Nutzers
   (öffentliche Repos kostenlos, private zählen auf das Kontingent). Go/Rust-Cross-Compile auf dem VPS.
7. Danach Artifacts, Agenten, Voice, Automatisierungen, Performance und Benchmark (siehe Abschnitt 1).

## 6. Letzter erfolgreicher Build
- iOS: `4965f9c` → `build-139` (Sprach-Umschalter + Sicherheitshärtung; IPA analysiert, Werte in `TEST_RESULTS.md`).
- iOS: `b47eb06` → `build-135` (Zugangshilfe, Nutzungsbedingungen; 244/244 Logik-Tests, IPA geprüft, Details in `TEST_RESULTS.md`).
- iOS: `e31ebeb` → `build-133` (Arbeitsanzeige, Theme der Denkstärke; 244/244 Logik-Tests, IPA geprüft, Details in `TEST_RESULTS.md`).
- iOS: `48b1a70` → `build-131` (Sitzung, Chat-Scrolling, Denkstärke; 231/231 Logik-Tests, IPA geprüft, Details in `TEST_RESULTS.md`).
- iOS: `a2f4764` → `build-124` (Closed Beta; 197/197 Kit-Tests, reduzierte UI-Suite, IPA geprüft).
- iOS: `a71660d` → `build-99` (Theme Engine, Frese, Chromium; 197/197 Kit-Tests; IPA heruntergeladen und geprüft).
- iOS: Commit `773a83f` → Release `build-80`
  (https://github.com/toniblaszka-tech/SmartCode/releases/download/build-80/SmartCode.ipa, 7,5 MB).
  185/185 Kit-Tests bestanden, IPA heruntergeladen und geprüft.
  Davor: `ee9ee72` → `build-79` (170 Tests), `7425ddb` → `build-78` (165 Tests).
- Server-CI `6a8f07f`: nach Neustart grün. Der erste Lauf war an einer Runner-Störung gescheitert.

## 7. Nächster konkreter Arbeitsschritt
1. Rückmeldung vom echten iPhone zu `build-135`: Zugangshilfe mit einem Testkonto durchspielen; Arbeitsanzeige mit echten Anbietern, Websuche, DeepSearch, Agenten, Theme-Wechsel; Start nach längerer Pause.
2. Server-Deploy durch den Inhaber: ohne ihn funktionieren Zugangshilfe und neue Bedingungen nicht, und die Protokolle enthalten weiter die Links. Außerdem kommen die Zusammenfassungen nicht auf andere Geräte (Feld `activity`), außerdem offen seit `build-131` die Sitzungsreparatur auf dem Server.
3. Seltener Neuaufbau aller Chat-Zeilen (siehe `TEST_RESULTS.md`): Ursache suchen, sobald eine Messung sie zeigt.
4. „AttributeGraph: cycle detected“ beim Start (Debug).
5. Anmeldung: „Konto erstellen“ hat eine kleine Tippfläche, und ein Tipp beim Laden kann verloren gehen (im Test einmal gesehen).
6. Danach Abschnitt 5.
