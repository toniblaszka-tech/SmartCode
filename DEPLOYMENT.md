# SmartCode – Deployment (Closed Beta)

Server: Contabo-VPS, Ubuntu 24.04, Docker-Compose-Projekt `smartcode`
(api, worker, caddy, postgres, redis). Code `/opt/smartcode`, Konfiguration `/etc/smartcode/.env`,
Daten `/var/lib/smartcode`. Details zur Ersteinrichtung: `deploy/README.md`.

## Reihenfolge für das Beta-Release

> Wichtig: Sobald das neue Backend läuft, brauchen **alle** Konten außer dem Inhaber einen Beta-Zugang.
> Bis du den Inhaber-Code eingelöst hast, bist auch du ausgesperrt (dein Konto, Chats und Daten bleiben erhalten).

1. **Neue IPA installieren** (Build mit Beta-Gate, siehe Release `build-N` mit SHA-256 in den Release-Notizen).
   Gegen ein altes Backend ohne Beta läuft die neue App wie bisher (kein Gate).
2. **Backend deployen** (macht vorher automatisch ein Backup, Datenbank-Migrationen laufen beim Start):
   ```
   ssh -i ~/Documents/.ssh/id_ed25519 root@169.58.161.45 'su - smartcode -c "cd /opt/smartcode && git fetch -q origin && git checkout -q --detach origin/main && ./deploy/deploy.sh"'
   ```
   Der Teil mit `git fetch` und `git checkout` ist bei diesem Update nötig: Das alte Skript kennt das neue Redis-Passwort noch nicht
   und würde allein beim Bauen abbrechen (ohne Schaden). Das Passwort entsteht dabei automatisch.
   Ab dieser Version reicht `./deploy/deploy.sh`.
3. **Inhaber-Code erzeugen:**
   ```
   ssh -i ~/Documents/.ssh/id_ed25519 root@169.58.161.45 /opt/smartcode/deploy/smartcode owner-code
   ```
4. In der App: Einstellungen › Konto › Aktivierungscode einlösen.
   Das Gate zeigt ebenfalls ein Code-Feld – dort kannst du den `SC-OWNER-…`-Code direkt eingeben.
5. **Zwei-Faktor-Authentifizierung einrichten** (Einstellungen › dein Name). Ohne sie öffnen sich Beta-Verwaltung und Security Center nicht.
6. **Sicherheitsprüfung auf dem Server einrichten** (fragt vor jeder Änderung, fasst SSH-Zugang und Firewall-Regeln nicht an):
   ```
   ssh -t -i ~/Documents/.ssh/id_ed25519 root@169.58.161.45 /opt/smartcode/deploy/security-setup.sh
   ```
7. Einladungscodes erstellen (App oder `smartcode beta create …`) und verteilen.

## Prüfen, ob die richtige Version läuft

- `https://api.aloune.com/v1/beta/status` antwortet mit JSON (`phase`, `maintenance`, …) → Beta-Backend läuft.
  Ein `404` heißt: altes Backend.
- In der App: Einstellungen › Diagnose zeigt Release, Schema-Stand und Dienste (`/v1/diagnostics`).
- Auf dem Server: `/opt/smartcode/deploy/status.sh`.

## Rückweg

`deploy/rollback.sh` setzt Code und Container auf das vorige Release zurück; `deploy/restore.sh` spielt ein
Backup ein. Die neuen Tabellen (`beta_codes`, `beta_access`, `beta_redemptions`, `beta_attempts`, `feedback`)
und Spalten in `users` stören ein älteres Backend nicht.

## Wartung während eines Updates

```
/opt/smartcode/deploy/smartcode maintenance on "Update läuft, gleich zurück"
./deploy/deploy.sh
/opt/smartcode/deploy/smartcode maintenance off
```
Inhaber und Admins können während der Wartung weiterarbeiten.
