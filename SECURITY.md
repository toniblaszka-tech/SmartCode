# SmartCode – Sicherheit (Closed Beta)

Ausführliche Architektur: `Documentation/SECURITY.md`. Hier die Beta-relevanten Punkte und ihr Prüfstand.

## Zugriffskontrolle auf dem Server

Jede geschützte `/v1`-Route läuft durch einen `preHandler` (`Backend/src/betaRoutes.ts`) nach der Anmeldung:

1. Sitzung gültig (sonst 401) – Konto bestätigt
2. Inhaber/Admin? → weiter (keine Beta nötig)
3. Wartungsmodus → 503 mit Nachricht
4. Mindest-Build (Header `X-SmartCode-Build`; nur ein Hinweis, keine Sicherheitsgrenze) → 426
5. Beta beendet → 403 (`beta_ended`) – öffnet nie etwas für die Öffentlichkeit
6. Beta-Zugang aktiv und nicht abgelaufen → sonst 403 (`beta_required`/`beta_expired`/`beta_suspended`/`beta_revoked`)
7. Funktion global und für den Tester freigegeben → sonst 403 (`feature_disabled`)
8. Limits (Aufgaben pro Tag, parallel) → 429

Ausgenommen (ohne Beta nutzbar): Anmeldung/Registrierung, eigenes Konto (`/v1/me`, Export, Löschung),
Beta-Status/Einlösen/Bedingungen, Feedback, Inhaber-Aktivierung, Verknüpfungen, Diagnose, Löschen eigener
Vault-Einträge. Admin-Routen prüfen ihre Rolle selbst (abgelehnte Versuche werden protokolliert).

Getestet in `Backend/test/beta.test.ts` (echte Postgres-Datenbank).

## Codes

- Einladungscodes: 16 Zeichen aus 30 (≈ 78 Bit), `crypto.randomInt`; in der DB nur SHA-256 (mit Kontext-Präfix) und letzte 4 Zeichen
- Einlösen in einer Transaktion mit `SELECT … FOR UPDATE` → zwei Personen können die letzte Aktivierung nicht gleichzeitig nehmen (getestet mit 4 parallelen Einlösungen)
- Rate-Limit pro IP (10 / 10 Min.) und Sperre nach 8 falschen Codes pro Konto und Stunde
- Inhaber-Code: eigenes Präfix `SC-OWNER`, nur Hash, 24 h gültig, einmalig, nur solange kein Inhaber existiert, nur über die Serverkonsole erzeugbar; ein Beta-Code-Endpunkt akzeptiert ihn nicht

## Rollen

- Rolle `owner`/`admin` in `users.role`, an die Konto-ID gebunden (übersteht Neuinstallation und Anbieterwechsel)
- Nur der Inhaber ändert globale Einstellungen und Admin-Rollen; Admins können Inhaber und andere Admins nicht ändern; niemand kann sich selbst befördern
- Normale Einladungscodes geben nie Rechte
- In der App zusätzlich Face ID/Gerätecode vor der Beta-Verwaltung (lokaler Schutz, die Entscheidung trifft der Server)

## Geheimnisse

- Keine Client-Secrets in IPA oder Repository. CI prüft die IPA vor der Veröffentlichung auf typische Secret-Muster (Google, GitHub, OpenAI/Anthropic, AWS, Slack, private Schlüssel) und Debug-Dylibs; SHA-256 der IPA in den Release-Notizen.
- Git-Historie am 21.12. auf dieselben Muster geprüft: einziger Treffer ist ein absichtlich ungültiger Test-Schlüsselkopf in `serverConnect.test.ts`.
- Vom Nutzer geleakte Werte (altes Root-Passwort, Google-Client-Secret, Discord-Client-Secret im Screenshot) liegen nicht im Repo, müssen aber beim Anbieter rotiert werden.

## Ehrliche Grenzen

- **App Attest / DeviceCheck** sind mit unsignierten, per SideStore installierten IPAs (kostenlose Apple-ID) nicht zuverlässig nutzbar. Nicht eingebaut.
- Funktionen, die direkt vom iPhone mit **eigenen API-Schlüsseln** laufen (normaler Chat zu OpenAI/Anthropic usw.), kann der Server nicht erzwingen. Die App blendet sie ohne Beta-Zugang aus (Gate-Bildschirm); wer die App manipuliert, kann sie mit eigenen Schlüsseln trotzdem nutzen – serverseitige Funktionen nicht.
- Der Mindest-Build ist ein Hinweis (Header kann gefälscht werden).
- Server-Härtung (z. B. ob Cockpit auf Port 9090 öffentlich erreichbar ist) ist noch nicht geprüft – siehe `KNOWN_ISSUES.md`.
