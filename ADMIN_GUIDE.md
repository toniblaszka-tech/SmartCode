# SmartCode – Admin-Handbuch (Closed Beta)

App und Serverkonsole arbeiten mit **derselben Datenbank und denselben Regeln**. Alles, was du in der App
unter **Einstellungen › Beta-Verwaltung** machst, siehst du auch in der Konsole – und umgekehrt.
Jede Änderung landet im Audit-Log des Servers (`audit_log`, Akteur `user:<id>` oder `console`).

## 1. Inhaber werden (einmalig)

1. Neues Backend deployen (siehe `DEPLOYMENT.md`).
2. Auf dem Server (a-Shell, eine Zeile):
   ```
   ssh -i ~/Documents/.ssh/id_ed25519 root@169.58.161.45 /opt/smartcode/deploy/smartcode owner-code
   ```
   Ausgabe: `SC-OWNER-XXXX-XXXX-XXXX-XXXX` – **einmalig, 24 Stunden gültig**, in der Datenbank nur als Hash.
3. In der App: **Einstellungen › Konto (dein Name) › Beta › Aktivierungscode einlösen** → Code eingeben.
4. **Empfohlen: Zwei-Faktor-Authentifizierung einrichten** (Einstellungen › dein Name). Sie schützt die Anmeldung; die Beta-Verwaltung fragt keinen Code ab.
   Meldest du dich mit Google, GitHub oder Discord an, lege vorher über „Passwort vergessen?“ ein Passwort fest.
5. Danach bist du Inhaber. Die Rolle hängt an deiner Konto-ID – sie bleibt nach Neuinstallation,
   Gerätewechsel oder Anmeldung mit Google/GitHub/Discord bestehen. Du brauchst keinen Beta-Code.

Solange ein Inhaber existiert, erzeugt `owner-code` **keinen** neuen Code.
**Wiederherstellung** (z. B. Konto verloren): nur über die Konsole
```
/opt/smartcode/deploy/smartcode owner-recover deine@mail.de
```
(fragt mit „ja/nein“ nach; überträgt die Rolle auf dieses Konto).

## 2. Einladungscodes

Format `SC-BETA-XXXX-XXXX-XXXX-XXXX` (16 Zufallszeichen ≈ 78 Bit, ohne verwechselbare Zeichen 0/O, 1/I/L).
Gespeichert wird nur ein SHA-256-Hash; der volle Code wird **nur einmal** beim Erstellen angezeigt.

**In der App:** Beta-Verwaltung › Einladungscodes › `+`
- Name, Beschreibung, Anzahl (1–50 Codes auf einmal)
- Aktivierungen: einmalig, 5, 10, unbegrenzt, benutzerdefiniert
- Code gültig: 24 h, 3/7/14/30/60/90 Tage, unbegrenzt, eigenes Datum
- Zugang nach Aktivierung: 7/14/30/60/90 Tage, unbegrenzt, benutzerdefiniert
- Testergruppe, eigene Limits, Funktionen für diese Tester
- Danach: **Kopieren** oder **Teilen** (Share-Sheet mit Einladungstext)

**In der Liste** siehst du je Code: Name, maskierten Code (`SC-BETA-••••-••••-••••-7KQ4`), Status,
Aktivierungen, Ablauf und **die E-Mail-Adressen der Konten, die den Code eingelöst haben**.
Wischen nach links (oder lange drücken): **Umbenennen** / **Löschen**.

**Details eines Codes:** umbenennen, Beschreibung, deaktivieren/aktivieren, Gültigkeit +7/+30 Tage oder −1 Tag,
Aktivierungen ändern, Ersatzcode erstellen (alter wird deaktiviert), widerrufen (nur Code oder Code + Zugang
der Tester), löschen.

- **Löschen** entfernt den Code aus der Übersicht und macht ihn unbrauchbar. Bereits vergebener Zugang bleibt.
- **Widerrufen mit Zugang** entzieht zusätzlich allen Testern, die ihn benutzt haben, den Zugang.
- Konten, Chats und Daten werden **nie** gelöscht.

**In der Konsole:**
```
smartcode beta create --name "Anna" --uses 1 --valid 7d --days 30
smartcode beta create --name "Gruppe A" --uses unlimited --valid 30d --days 60 --count 5 --group A
smartcode beta list
smartcode beta inspect <id>          # inkl. E-Mail der Einlöser
smartcode beta rename <id> Neuer Name
smartcode beta disable|enable <id>
smartcode beta revoke <id> [--access]
smartcode beta delete <id>
smartcode beta users [Suche]
smartcode beta stats
smartcode interactive                # Menü
```
(`smartcode` = `/opt/smartcode/deploy/smartcode`, als `smartcode` oder `root`.)

## 3. Tester

Beta-Verwaltung › Tester: Suche nach E-Mail, Benutzername oder Name. Pro Tester:
E-Mail, Anmeldemethoden, registriert, zuletzt aktiv, App-Build, iOS-Version, Beta-Status, Ablauf,
Einladung, Anzahl Aufgaben, Cloud-Speicher, Feedback-Anzahl.
**Nicht sichtbar:** Chats, Dateien, API-Schlüssel, Passwörter, Tokens.

Aktionen: **Umbenennen** (Anzeigename nur in der Verwaltung), +7/+30 Tage, −7 Tage, unbegrenzt,
Datum setzen, **Sperren** (meldet auf allen Geräten ab), entsperren, alle Sitzungen beenden,
**Beta-Zugang entfernen** (Konto bleibt), Funktionen je Tester, Administrator-Rolle (nur Inhaber).
CSV-Export über das Teilen-Symbol.

Ein gesperrter oder widerrufener Tester kann sich **nicht selbst** mit einem neuen Code wieder freischalten –
das geht nur über „Entsperren“.

## 4. Globale Einstellungen (nur Inhaber)

Beta-Verwaltung › Beta-Einstellungen & Funktionen:
- Beta aktiv / beenden – **Beenden öffnet nichts für die Öffentlichkeit**, danach haben nur Inhaber und Admins Zugriff
- Neue Registrierungen an/aus (gilt auch für Google/GitHub/Discord-Neuanmeldungen)
- Max. Tester, Enddatum
- Wartungsmodus mit Nachricht (Tester sehen sie, Inhaber/Admins arbeiten weiter)
- Versionen: Mindest-/empfohlener/neuester Build, Hinweise, kritisch
- Limits pro Tester: Aufgaben pro Tag, parallele Aufgaben
- Funktionen: Server Connect, GitHub, DeepSearch, Blender, Code-Interpreter, Hintergrundaufgaben und
  Cloud-Sync werden **vom Server erzwungen**; die übrigen werden in der App ausgeblendet.

Wartung auch per Konsole: `smartcode maintenance on "Update läuft"` / `smartcode maintenance off`.

## 5. Feedback

Tester: Einstellungen › Beta & Feedback (Fehler/Verbesserung/Funktionswunsch, Bereich, Text, Zeitpunkt,
Screenshot, Diagnosedaten nach Ansicht). Du: Beta-Verwaltung › Feedback, Status
Neu → In Prüfung → In Bearbeitung → Behoben → Geschlossen.

## 6. Rollen

| Rolle | Darf |
|---|---|
| Inhaber | alles, inkl. globale Einstellungen, Admins ernennen |
| Administrator | Codes, Tester, Feedback, Dashboard – keine globalen Einstellungen, kein Inhaber |
| Tester | App nutzen (mit gültigem Zugang) |

Normale Einladungscodes geben **nie** Admin-Rechte. Ein Admin kann sich nicht selbst befördern.
Die Beta-Verwaltung ist in der App zusätzlich mit Face ID/Code geschützt; die Rolle prüft immer der Server.

## 7. Security Center und Server-Prüfung

**App:** Beta-Verwaltung › Security Center. Zeigt nur gemessene Werte; was nicht gemessen wurde, heißt „Nicht verfügbar“.

**Einmal auf dem Server einrichten** (fragt vor jeder Änderung, fasst SSH-Zugang und Firewall-Regeln nicht an):
```
ssh -t -i ~/Documents/.ssh/id_ed25519 root@169.58.161.45 /opt/smartcode/deploy/security-setup.sh
```
Danach: Prüfung alle 6 Stunden, Wiederherstellungstest jeden Sonntag.

| Zweck | Befehl auf dem Server |
|---|---|
| Bericht ansehen (nur lesen) | `/opt/smartcode/deploy/security-check.sh` |
| Backup-Wiederherstellung prüfen | `/opt/smartcode/deploy/restore-test.sh` |
| Verschlüsselter Export für außerhalb | `/opt/smartcode/deploy/backup-export.sh` |
| 2FA verloren | `/opt/smartcode/deploy/smartcode 2fa-reset deine@mail` |

Den Export etwa monatlich machen, vom Server herunterladen und die Passphrase getrennt aufbewahren.
