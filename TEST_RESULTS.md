# SmartCode – Testergebnisse Closed Beta

Nur, was tatsächlich gelaufen ist. Stand 21.12.2026.

## Backend (Vitest, echte Postgres 16 / Redis / sshd)

Lokal: **11 Dateien, 114 bestanden, 1 übersprungen** (der übersprungene braucht einen echten OpenAI-Schlüssel).
CI-Job `backend-tests` für Commit `7d10968`: **grün**.

`test/beta.test.ts` (7 Tests) prüft:

| Fall | Ergebnis |
|---|---|
| Nur angemeldet, kein Code → geschützte Route 403 `beta_required`; `/v1/me` bleibt nutzbar | ✓ |
| Ohne Rolle keine Admin-Routen (403, protokolliert) | ✓ |
| Inhaber-Code nur als Hash gespeichert, einmalig, nicht als Beta-Code nutzbar, falscher Code abgelehnt | ✓ |
| Kein zweiter Inhaber-Code, solange ein Inhaber existiert; Rolle überlebt Anmeldung auf anderem Gerät | ✓ |
| Code-Erstellung: voller Code nur einmal, in DB und Listen nie im Klartext, maskiert | ✓ |
| Falscher Code / richtiger Code (Kleinschreibung, Leerzeichen) / Einmal-Code zweimal → `used_up` | ✓ |
| **Liste zeigt E-Mail des Einlösers**, Suche nach E-Mail | ✓ |
| **Code umbenennen**, **Tester umbenennen**, Testerliste ohne Passwort/Token/Secret | ✓ |
| **Code löschen**: aus Liste weg, vergebener Zugang bleibt | ✓ |
| Mehrfach-Code, Widerruf mit Zugang → `beta_revoked` | ✓ |
| Abgelaufener / deaktivierter / wieder aktivierter Code | ✓ |
| Max. Tester erreicht → `full` | ✓ |
| Zugang abgelaufen → `beta_expired`; verlängert → wieder frei | ✓ |
| Funktion global aus / pro Tester aus → 403 `feature_disabled` | ✓ |
| Tageslimit Aufgaben → 429 | ✓ |
| Wartungsmodus: Tester 503 mit Nachricht, Inhaber arbeitet weiter | ✓ |
| Mindest-Build → 426 | ✓ |
| Sperren beendet Sitzungen; gesperrter Tester kann sich nicht per neuem Code freischalten | ✓ |
| Admin: darf Codes, nicht globale Einstellungen, nicht Inhaber ändern, niemanden befördern | ✓ |
| Registrierung geschlossen → 403 | ✓ |
| Beta beendet → nur Inhaber/Admin, Einlösen `ended` | ✓ |
| Dashboard-Zahlen, Audit-Einträge vorhanden | ✓ |
| 4 gleichzeitige Einlösungen eines Einmal-Codes → genau 1 Erfolg, `uses` = 1 | ✓ |
| 8 falsche Codes → Sperre (429) | ✓ |
| Feedback mit PNG-Screenshot, Nicht-Bild abgelehnt, Status setzen, nur Admin sieht es | ✓ |
| Konsole: create/list/inspect (mit E-Mail)/rename/disable/enable/users/stats/maintenance/revoke --access/delete/owner-recover, Akteur `console` im Audit | ✓ |

Server-Workflow (Docker-Build der Images, shellcheck der Deploy-Skripte inkl. `deploy/smartcode`): **grün** für `7d10968`.

## Sicherheitsfund beim Prüfen (behoben in `59c94b3`)

Der Anmelde-Hook und das neue Beta-Gate prüften die rohe URL. Prozentkodierte Pfade (`/%761/...`) erreichten dieselben
Routen, ohne vom Hook erfasst zu werden. Jobs, Sync, Konto, Vault und Server prüfen die Anmeldung zusätzlich selbst;
ohne Anmeldung lesbar war nach Durchsicht der Routen nur `/v1/health` (Serverauslastung, Dienste). Der Fehler steckt auch in älteren Releases,
also bis zum Deploy auch in der Produktion. Jetzt zählt die zugeordnete Route; Regressionstests in
`beta.test.ts` und `jobIsolation.test.ts`.

## iOS (`build-124`, Commit `a2f4764`)

- Kit-Tests: 197/197. IPA heruntergeladen: Bundle-ID, Build-Nummer 124, SHA-256 und Tag-Commit stimmen.
- UI-Tests auf **einem** Simulator (iPhone 17 Pro Max): `testCaptureBetaGateAndCodes` und `LoginTests` bestanden.
- Die Beta-UI-Tests nutzen feste Beispieldaten, keinen Server.
- Nur **reduzierte** UI-Suite: GitHub hatte keine freien ARM-Runner, der Intel-Runner ist für alle Tests zu langsam.
  Die übrigen Screenshot- und Tastaturtests liefen für diesen Build nicht.
- Durch die Tests gefunden und behoben: unlesbarer Aktivieren-Knopf (Frese dunkel), vertauschte Zeichen beim
  schnellen Tippen, Build-Nummer stand immer auf 1.

## Nicht getestet

- Produktion: Das neue Backend ist **noch nicht** auf dem VPS deployt (wartet auf deine Freigabe).
- Tester-Details, Dashboard, Feedback, globale Einstellungen und Bedingungen in der App: kompiliert, aber ohne UI-Test.
- Echte Einlösung auf dem iPhone gegen den Produktionsserver.
