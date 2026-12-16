# SmartCode-Konto, Sync und Web-App

Mit einem SmartCode-Konto erscheinen dieselben Chats auf dem iPhone und im Browser am PC
(Windows, Mac, Linux). Dafür braucht es einen eigenen kleinen Server, der dauerhaft läuft.

## Was synchronisiert wird

| Daten | Sync |
|---|---|
| Chats (Titel, angeheftet, archiviert, gelöscht) | ja |
| Nachrichtentext, Modellname | ja |
| Bilder und PDF-Anhänge | nein, bleiben auf dem Gerät |
| ChatGPT-Anmeldung, API-Schlüssel | nein, niemals |
| Projekte, Gedächtnis, Einstellungen | noch nicht |

Konflikte: Die zuletzt gespeicherte Änderung gewinnt. Gelöschte Chats werden auf allen Geräten gelöscht.

## Einrichtung auf Render (am Handy machbar)

1. https://render.com/deploy?repo=https://github.com/toniblaszka-tech/SmartCode öffnen und mit GitHub anmelden.
2. Render liest `render.yaml` und schlägt vor:
   - **Web-Service `smartcode`** (Free)
   - **Datenbank `smartcode-db`** (Basic-256mb, ca. 6 $/Monat). Den Plan auf „Free“ zu ändern ist möglich,
     aber Render löscht kostenlose Datenbanken 30 Tage nach der Erstellung.
3. Auf **Deploy Blueprint** tippen und warten, bis der Service „Live“ ist (ca. 5–10 Minuten).
4. Die Adresse des Service kopieren, z. B. `https://smartcode-xxxx.onrender.com`.
5. In der iPhone-App: *Einstellungen › SmartCode-Konto & Sync*. Adresse eintragen, E-Mail und Passwort
   (mind. 10 Zeichen) wählen, dann **Konto erstellen**.
6. Am PC dieselbe Adresse im Browser öffnen und mit derselben E-Mail und demselben Passwort anmelden.

**Sicherheit:** Standardmäßig ist `REGISTRATION=first-user-only` gesetzt. Nur das erste Konto kann erstellt werden,
danach ist die Registrierung geschlossen. Fremde können sich also nicht auf deinem Server registrieren.

**Hinweis zum kostenlosen Webserver:** Ohne Anfragen schläft er nach 15 Minuten ein. Die erste Anfrage danach dauert
30–60 Sekunden. Der Sync wiederholt sich automatisch.

## Web-App am PC

- Chats lesen, suchen, umbenennen, anheften, archivieren, exportieren, löschen.
- Weiterschreiben mit eigenem **OpenAI- oder Anthropic-API-Schlüssel** (Zahnrad › API-Schlüssel). Die Schlüssel bleiben im
  Browser (localStorage) und gehen nur direkt an OpenAI bzw. Anthropic, nie an den SmartCode-Server.
- Das ChatGPT-Abo funktioniert nur in der iPhone-App. OpenAI erlaubt die Abo-Nutzung nur für lokal laufende
  Open-Source-Apps, nicht für gehostete Web-Apps.

## API

| Methode | Pfad | Zweck |
|---|---|---|
| GET | `/v1/auth/status` | Ist Registrierung offen? |
| POST | `/v1/auth/register` | Konto anlegen → Session-Token |
| POST | `/v1/auth/login` | Anmelden → Session-Token |
| POST | `/v1/auth/logout` | Session beenden |
| GET/DELETE | `/v1/me` | Konto anzeigen / löschen (inkl. aller Chats) |
| GET | `/v1/sync/changes?since=<cursor>` | Änderungen seit Cursor |
| POST | `/v1/sync/push` | Änderungen hochladen |

Sicherheit: Passwörter mit scrypt gehasht. Session-Tokens (`scs_…`) liegen nur gehasht in der Datenbank und laufen nach
90 Tagen ab. Anmeldeversuche sind auf 10 pro Minute begrenzt. Daten verschiedener Konten sind strikt getrennt
(per Test geprüft). Die Web-App läuft mit strikter Content-Security-Policy und bereinigt Markdown mit DOMPurify.
