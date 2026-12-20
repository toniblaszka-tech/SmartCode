# SmartCode – Entwicklungsstand

Zentrale Übergabedatei. Sie wird nach jeder abgeschlossenen Phase aktualisiert, damit nach einem Nutzungslimit,
Kontext-Reset, Modellwechsel oder einer neuen Sitzung direkt weitergearbeitet werden kann.

**Stand:** 2026-12-20 · **Fokus:** nur iOS-App + bestehendes Contabo-Backend (Windows AI Studio zurückgestellt)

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

### Aktueller Fehler (gefunden am 2026-12-20)
- **UI-Test `KeyboardChatTests.testDismissInAChatWithMessages` schlägt seit `4d44563` fehl** (Konto-Datenräume).
  Vorher, bei `dbd8fa2`, lief er durch. In den Screenshots öffnen sich weder die Seitenleiste noch der Beispielchat,
  obwohl die Testdaten vorhanden sind (Projekt „Shop“ sichtbar). Der Workflow wertet UI-Tests nicht als Fehler,
  deshalb blieb die CI grün.
  Erste Maßnahmen (Commit nach 7425ddb):
  - Der Beispielchat öffnet vor dem Laden der Modelle.
  - Jeder UI-Test-Start löscht den Test-Datenraum (Einstellungen, Entwürfe, Keychain), wie früher der
    In-Memory-Zustand.
  - Diagnose-Ausgaben (`SCREENSHOT-DEBUG`) in ScreenshotTests und KeyboardChatTests.
  Nächster Schritt: Log `logs/test-*.txt` im Branch `ci-screens` auswerten.
  Danach prüfen, ob die Seitenleiste auch in der echten App betroffen ist (bisher keine Meldung vom Nutzer).

## 4b. Phase 6a – Universeller Datei-Upload, Teil 1: Gerät (in Arbeit)
- **Picker:** Jede Datei und jeder Ordner ist auswählbar (`[.item, .folder]`, vorher nur PDF/Text).
  Mehrfachauswahl wie bisher. Drag & Drop von Dateien auf das Eingabefeld.
- **Bis 200 MB pro Datei** (vorher 25 MB).
  - PDFs gehen unverändert mit, Bilder als JPEG.
  - Text jeder Endung bis 400 KB geht inline (`.cs`, `.tsx`, `.toml`, `.gradle` …).
  - Alles andere wird statisch analysiert (`FileInspector`), ohne Ausführung.
- **`FileInspector` (SmartCodeKit, Core/FileInspector.swift):**
  - ZIP-Familie: Struktur, Projekttyp, Textinhalte mit Manifesten zuerst. Warnung bei Path Traversal und
    ZIP-Bomb-Verdacht.
  - IPA: Info.plist, Rechte, Frameworks, Extensions, Profil, Entitlements.
  - APK/AAB: DEX, ABIs, Flutter/React Native/Unity, Signatur.
  - JAR: Manifest, plugin.yml, Mods.
  - DOCX/XLSX/PPTX: Text, Tabellen, Folien.
  - PE (EXE/DLL/MSI): Architektur, GUI/Konsole, .NET, importierte DLLs, Versionsinfo, Installer- und
    Toolchain-Erkennung (NSIS, Inno, PyInstaller, Go, Rust, Electron, UPX, Qt, Tauri), Overlay, Signatur.
  - ELF, Mach-O, gzip/tar.gz, tar, ar/DEB, RAR/7z/DMG/OLE (Typ).
  - 3D: GLB, FBX, BLEND, STL. Medien: Typ.
  - Unbekannte Formate: Magic Bytes und lesbare Strings. Bei allem: SHA-256.
- `ZipReader.list` liest nur das Inhaltsverzeichnis. `ZipReader.extract` packt einzelne Einträge aus, mit Größen-
  und Verhältnisgrenze.
- Die Analyse läuft im Hintergrund-Thread. Der Anhang zeigt „Wird analysiert …“, danach Größe und erkannten Typ.
  Senden wartet, bis alles analysiert ist.
- **OpenAI:** Textanhänge gehen jetzt als `input_text` statt `input_file`, wie bei Claude und kompatiblen
  Anbietern. `input_file` akzeptiert nur bestimmte Typen.
- Tests: `FileInspectorTests` mit 15 Tests (ZIP, Traversal, Listing ohne Entpacken, IPA, APK, DOCX, XLSX, PE, ELF,
  gzip, GLB, Unbekannt, Budget, Baum, Ordner) und `AppLogicTests.testAttachmentValidation`.
- **Noch offen in Phase 6:**
  - Teil 2 Server: Originaldateien in Teilen hochladen (fortsetzbar, Quote pro Nutzer) und dort mit
    Werkzeugen analysieren (RAR/7z/DMG entpacken, APK-Manifest dekodieren).
  - Datei-Explorer für hochgeladene Projekte (Bearbeiten, Archive erstellen, Versionen).
  - Teilen aus anderen Apps (Share Extension, neues Target).
  - Speicherverwaltung.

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
- iOS: Commit `773a83f` → Release `build-80`
  (https://github.com/toniblaszka-tech/SmartCode/releases/download/build-80/SmartCode.ipa, 7,5 MB).
  185/185 Kit-Tests bestanden, IPA heruntergeladen und geprüft.
  Davor: `ee9ee72` → `build-79` (170 Tests), `7425ddb` → `build-78` (165 Tests).
- Server-CI `6a8f07f`: nach Neustart grün. Der erste Lauf war an einer Runner-Störung gescheitert.

## 7. Nächster konkreter Arbeitsschritt
CI für Phase 2b prüfen und die UI-Test-Diagnose auswerten (Abschnitt „Aktueller Fehler“). Danach Phase 6: universeller Datei-Upload, beginnend mit dem Entfernen der Typbeschränkung
im Document Picker und dem Upload beliebiger Dateien in den Chat.
