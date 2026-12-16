# Sicherheit

## Maßnahmen

| Bereich | Umsetzung |
|---|---|
| Zugangsdaten | Keychain (`AfterFirstUnlockThisDeviceOnly`), kein iCloud-Sync, keine Passwörter, keine Schlüssel im Quellcode |
| OAuth | PKCE S256, frisches `state`/`nonce` pro Anmeldung, State-Prüfung, ID-Token-Signatur (JWKS) + `iss`/`aud`/`exp`/`nonce`, System-Browser-Sheet, Loopback-Listener nur auf 127.0.0.1 |
| Netzwerk | Nur HTTPS (ATS). Ausnahme nur für lokale Netze, damit der Worker in der Entwicklung erreichbar ist. Release-Builds verlangen HTTPS für den Worker |
| Lokale Daten | SwiftData mit iOS Data Protection, Nutzungs- und Audit-Dateien mit `completeFileProtection` |
| App-Sperre | Face ID / Touch ID / Code (LocalAuthentication). Aktivierung erfordert erfolgreiche Authentifizierung. Sperre beim Wechsel in den Hintergrund |
| Kosten | API-Nutzung standardmäßig aus; Zustimmung pro Anbieter; doppelte Prüfung (Router + Provider); Tages-, Monats-, Projekt- und Agentenlimits; automatischer Abbruch |
| Agenten | Validierte Pläne (Größe, Zyklen), Zeit- und Kostenlimits, Retry-Grenze, keine Planungsschleifen, Freigabe vor Plan-Ausführung und vor dem Schreiben von Dateien |
| Prompt Injection | Agenten-Systemprompts behandeln Datei-, Web- und Agenteninhalte als Daten. Kritische Aktionen nur nach Nutzerfreigabe. Dateipfade werden bereinigt |
| Datenweitergabe | Zustimmung, bevor ein Chat an einen anderen Anbieter geht. Tokens werden nie zwischen Anbietern geteilt |
| Logs | Audit-Log ohne Inhalte und Zugangsdaten. Der Redactor entfernt Schlüssel, Bearer-Tokens, JWTs und `password=`-Muster |
| Eingaben | Anhänge: Typ-Allowlist, Größenlimits, PDF-Signatur, UTF-8-Prüfung. Server: zod-Schemas |
| Memory | Opt-in. Speichert nur ausdrücklich gemerkte Einträge. Filtert Passwörter, Schlüssel, Kartennummern und IBANs |
| Worker | Siehe WORKERS.md (Token-Hashes, Rate Limiting, Container-Isolation, Image-Allowlist) |

## Schwachstellen melden

Bitte nicht öffentlich melden, sondern direkt an den Herausgeber (Kontakt in den App-Store-Angaben ergänzen).

## Offene Punkte

- Certificate Pinning für den Worker Server ist nicht umgesetzt (optional, wenn eine feste Domain feststeht).
- Ein Sicherheitsaudit des Swift-Codes nach dem ersten Build wird empfohlen.
