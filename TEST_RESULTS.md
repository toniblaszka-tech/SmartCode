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

## iOS

Wird nach dem CI-Lauf ergänzt (Build, Kit-Tests, UI-Test `testCaptureBetaGateAndCodes` mit Screenshots
von Gate, Code-Liste mit E-Mails und Wisch-Aktionen Umbenennen/Löschen).

## Nicht getestet

- Produktion: Das neue Backend ist **noch nicht** auf dem VPS deployt (wartet auf deine Freigabe).
- Echte Einlösung auf dem iPhone gegen den Produktionsserver.
