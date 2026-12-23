# SmartCode – Datenkarte (welche Daten wo liegen)

Stand: Closed Beta. Fehlende rechtliche Angaben (Betreiber, Impressum, Kontakt für Datenschutzanfragen,
vollständige Datenschutzerklärung) sind **noch nicht hinterlegt** und werden in der App ausdrücklich so
gekennzeichnet. Hier wird nichts erfunden.

| Daten | Ort | Schutz | Wer sieht es | Löschung |
|---|---|---|---|---|
| Konto (E-Mail, Benutzername, Profilbild) | Postgres `users` | Passwort als gesalzener scrypt-Hash, nie im Klartext | Nutzer; Inhaber/Admin: E-Mail, Benutzername | Konto löschen (Einstellungen › Konto) |
| Sitzungen | Postgres `sessions` | nur Token-Hashes | – | Abmelden, Sitzungen beenden |
| Verknüpfte Anbieter (Google/GitHub/Discord) | `user_identities` | Anbieter-Tokens AES-256-GCM versiegelt | Nutzer | Verknüpfung lösen / Konto löschen |
| Synchronisierte Chats, Projekte, Einstellungen | `sync_threads`, `sync_messages`, `sync_docs` | TLS, Zugriff nur für das eigene Konto | nur Nutzer (nicht in der Beta-Verwaltung) | Konto löschen |
| API-Schlüssel (Secure Vault) | `vault_secrets` | AES-256-GCM, Schlüsselring auf dem Server, nie in Logs/Prompts | nur Nutzer (maskiert) | Vault-Eintrag löschen (auch ohne Beta-Zugang möglich) |
| Server-Connect-Zugangsdaten | `servers` | versiegelt wie Vault | nur Nutzer | Server entfernen |
| Beta-Zugang (Status, Ablauf, Code-Bezug, Name in der Verwaltung) | `beta_access` | – | Inhaber/Admin | bleibt bis Kontolöschung (Kaskade) |
| Einladungscodes | `beta_codes` | nur SHA-256-Hash + letzte 4 Zeichen | Inhaber/Admin | „Löschen“ = aus Übersicht entfernt (Historie bleibt für Audit) |
| Einlösungen (wer, wann) | `beta_redemptions` | – | Inhaber/Admin (E-Mail des Einlösers) | Kaskade bei Kontolöschung |
| Fehlversuche | `beta_attempts` | nur Konto-ID + Zeit | – | automatisch nach 24 h |
| Aktivität (zuletzt aktiv, App-Build, iOS-Version) | `users.last_*` | höchstens alle 5 Min. aktualisiert | Inhaber/Admin | Kontolöschung |
| Feedback (Text, Screenshot, Diagnose) | `feedback` | nur was der Tester selbst sendet und vorher sieht | Inhaber/Admin | Kaskade bei Kontolöschung |
| Einmalige Links (Passwort, E-Mail, Zwei-Faktor) | `email_tokens` | nur SHA-256-Hash, einmalig, 60 Min. bis 24 h; nie in Protokollen | Zugangshilfe: Inhaber sieht den Link einmal beim Erstellen | Kaskade bei Kontolöschung |
| Zustimmung zu den Nutzungsbedingungen (Version, Zeit) | `users.terms_*` | – | – | Kontolöschung |
| Audit-Log | `audit_log` | Aktionen ohne Inhalte, Secrets werden geschwärzt | Server-Betreiber | Server-Aufbewahrung |
| Aufgaben (Jobs) | `jobs` | Ausgaben pro Konto isoliert | nur Nutzer; Verwaltung sieht nur Anzahl | Kontolöschung / Job-Aufräumen |

Nicht auf dem Server: ChatGPT-Abo-Anmeldungen, Bild-/PDF-Anhänge und Dateien über 3 MB (bleiben auf dem Gerät).

Die Zugangshilfe (nur Inhaber) zeigt zusätzlich: E-Mail bestätigt, Zwei-Faktor an/aus, Anmeldung gesperrt.

Die Beta-Verwaltung zeigt **keine** Chats, Dateien, Schlüssel, Passwörter oder Tokens. Der CSV-Export enthält
E-Mail, Benutzername, Rolle, Beta-Status, Daten, Einladung, zuletzt aktiv, App-Build und den Namen in der Verwaltung.
