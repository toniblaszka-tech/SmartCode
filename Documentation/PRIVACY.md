# Datenschutz

SmartCode ist **local first**. Es gibt keinen SmartCode-Cloud-Dienst, keine Analyse und kein Tracking.

## Welche Daten wohin gehen

| Daten | Ziel | Wann |
|---|---|---|
| Nachrichten, Anhänge, System-/Projektanweisungen, gemerkte Einträge (falls Memory an) | Der gewählte KI-Anbieter (OpenAI oder Anthropic) | Beim Senden |
| Anmeldedaten | Direkt bei OpenAI im System-Browser. SmartCode sieht das Passwort nie | Bei der Anmeldung |
| Projektdateien und Befehle | Eigener Worker Server | Nur bei ausdrücklich gestarteten Server-Jobs |

Bei OpenAI-Abo-Anfragen sendet SmartCode `store: false`, wie es der SIWC-Flow verlangt.
Für die Verarbeitung durch die Anbieter gelten deren Datenschutzbestimmungen.

## Auf dem Gerät

Chats, Projekte, Gedächtnis, Einstellungen, Nutzungsstatistik (ohne Inhalte) und Audit-Log (ohne Inhalte).

## Kontrolle durch Nutzer

- *Einstellungen › Gedächtnis*: an/aus, einsehen, bearbeiten, löschen
- *Einstellungen › Daten exportieren*: alle Chats, Projekte und Gedächtniseinträge als JSON (ohne Zugangsdaten)
- *Einstellungen › Daten löschen*: alles inkl. Konten und Schlüssel
- *Einstellungen › Auto Engine › Datenschutz*: Anbieter vom Auto-Modus ausschließen
- Zustimmung vor jedem Anbieterwechsel in einem bestehenden Chat

## App-Store-Datenschutzangaben (Vorschlag)

- Keine Daten zur Nachverfolgung.
- „Benutzerinhalte“ werden an den vom Nutzer gewählten KI-Anbieter übertragen, um die App-Funktion zu erbringen.
  Nicht mit der Identität verknüpft, nicht zur Nachverfolgung verwendet.
