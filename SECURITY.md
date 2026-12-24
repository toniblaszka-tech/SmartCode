# SmartCode – Sicherheit (Closed Beta)

Ausführliche Architektur: `Documentation/SECURITY.md`. Hier die Beta-relevanten Punkte und ihr Prüfstand.

Weitere Dokumente: `THREAT_MODEL.md`, `SECURITY_AUDIT.md`, `PENETRATION_TEST_RESULTS.md`, `INCIDENT_RESPONSE.md`.
SmartCode ist **nicht zu 100 % sicher** – kein System ist das. Eine Lücke melden: über „Beta & Feedback“ in der App.

## Was verschlüsselt ist – und was nicht

| Bestandteil | Schutz |
|---|---|
| Verbindungen App ↔ Server | TLS über Caddy (TLS 1.2/1.3), HSTS; Release-Builds der App nehmen nur HTTPS an |
| Anmelde-Tokens und API-Schlüssel auf dem iPhone | iOS-Schlüsselbund, nur dieses Gerät, nach dem ersten Entsperren |
| Chats und Dateien auf dem iPhone | iOS-Dateiverschlüsselung (Standardklasse: nach dem ersten Entsperren), kein eigenes Verfahren |
| API-Schlüssel, SSH-Zugänge, Anbieter-Tokens, 2FA-Geheimnisse auf dem Server | AES-256-GCM, gebunden an Konto und Eintrag, Schlüssel getrennt von der Datenbank |
| Chats und Projekte auf dem Server | **nicht** zusätzlich verschlüsselt; geschützt durch Zugriffsrechte. Wer root auf dem VPS hat, kann sie lesen |
| Backups auf dem Server | Rechte 600, ohne Schlüsseldateien; der Export ist mit GnuPG/AES-256 verschlüsselt |
| Interne KI-Anweisungen in der IPA | AES-256-GCM, neuer Schlüssel je Build; den Schlüssel gibt nur der Server an Konten mit Zugang heraus |
| Der Programmcode der IPA | **nicht verschlüsselt.** Das kann nur der App Store (FairPlay). Der Code ist lesbar, deshalb steht nichts Geheimes darin |

## Schutz der IPA – ehrlich eingeordnet

Umgesetzt: Release-Build ohne Test-Schalter, Beispieldaten und Debug-Symbole (die Pipeline prüft das), Suche nach Geheimnissen vor jeder
Veröffentlichung, SHA-256, signierter Herkunftsnachweis (`gh attestation verify SmartCode.ipa --repo toniblaszka-tech/SmartCode`), Stückliste (SBOM).

Bewusst nicht eingebaut:
- **App Attest / DeviceCheck:** brauchen eine App-ID mit bezahltem Entwicklerkonto. SideStore signiert mit wechselnder kostenloser ID neu.
- **Prüfung der eigenen Signatur, Jailbreak- und Debugger-Erkennung:** Durch das Neusignieren ist jede Installation „verändert“, die Prüfung würde alle
  ehrlichen Nutzer aussperren. Ein Angreifer entfernt sie in Minuten.
- **Verschleierung (Obfuscation):** versteckt nichts, was schützenswert wäre, erschwert aber die Fehlersuche.

Der wirksame Schutz liegt auf dem Server: Eine veränderte App bekommt keine zusätzlichen Rechte.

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
- Beta-Verwaltung und Security Center: Die Serverrolle entscheidet, ein zusätzlicher Code wird nicht verlangt (Entscheidung des Inhabers vom 22.12.2026).
  Mit `ADMIN_SECOND_FACTOR=true` in der Server-Konfiguration verlangt der Server zusätzlich einen frischen zweiten Faktor pro Sitzung (15 Minuten).
  Restrisiko ohne den Schalter: Wer eine angemeldete Sitzung eines Verwaltungskontos übernimmt, kann Codes und Tester verwalten. 2FA bei der Anmeldung bleibt davon unberührt
- Zugangsdaten der Anmeldeanbieter (Google, GitHub, Discord) ändert nur der Inhaber und immer mit frischem zweitem Faktor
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
- Server-Härtung prüft `deploy/security-check.sh` direkt auf dem VPS; sie läuft dort erst, wenn du sie einmal eingerichtet hast (`ADMIN_GUIDE.md` 7).
