# SmartCode – Bekannte Einschränkungen (Closed Beta)

## Braucht eine Entscheidung oder Kosten
- **Sign in with Apple und TestFlight** brauchen das Apple Developer Program (99 $/Jahr) – nicht freigegeben, daher nicht aktiv.
- **App Attest / DeviceCheck**: mit SideStore-Installationen nicht zuverlässig, nicht eingebaut.

## Grenzen der Durchsetzung
- Chat mit eigenen API-Schlüsseln läuft direkt vom iPhone zum Anbieter; ohne Beta-Zugang blendet die App alles hinter dem Gate aus, der Server kann diese Anfragen aber nicht sehen.
- Funktionsschalter ohne Server-Bezug (z. B. Bildgenerierung, Sprachmodus, Artefakte, Generative UI, Automationen) werden in dieser Version **noch nicht überall** in der App ausgeblendet. Ausgeblendet werden bisher: Server Connect, DeepSearch, 3D Studio (Einstellungen). Server-seitig erzwungen: Server Connect, GitHub, DeepSearch-Aufgaben, Blender, Code-Interpreter, Hintergrundaufgaben, Cloud-Sync.
- „Max. Tester“ zählt Konten mit aktivem Zugang; Inhaber und Admins zählen nicht.
- Die Web-Oberfläche des Backends hat kein Code-Eingabefeld; Tester lösen Codes in der App ein.
- 2FA für Admin-Aktionen: es gilt die normale Zwei-Faktor-Anmeldung des Kontos (Einstellungen › Konto › Sicherheit); eine zusätzliche Re-Authentifizierung pro Admin-Aktion gibt es serverseitig noch nicht, in der App schützt Face ID/Gerätecode den Zugang zur Beta-Verwaltung.

## Kleinigkeiten
- `build-124`: Papierkorb-Symbol der Wischaktion im dunklen Frese-Theme kaum sichtbar (Beschriftung lesbar); im Code behoben, im nächsten Build.
- Ein eigener Enddatum-/Mindest-Build-Wert wirkt sofort nach dem Speichern.

## Server
- Nicht geprüft: ob die Contabo-Weboberfläche auf Port 9090 (vermutlich Cockpit) öffentlich erreichbar ist.
- Rotieren beim Anbieter (Werte waren sichtbar): Discord-Client-Secret, Google-Client-Secret, altes Root-Passwort.

## Noch offen aus früheren Aufträgen
- Server Connect: Ende-zu-Ende vom iPhone zum eigenen VPS noch nicht durchgeführt (Schlüssel autorisieren mit `deploy/authorize-key.sh`).
- GitHub-Schreibaktionen, Discord-Bots, Kontenzusammenführung, EXE-Builds, Chunk-Uploads.
