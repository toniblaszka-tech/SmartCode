# SmartCode Cloud Backend auf dem Contabo-VPS

Ein Server für Konten, Synchronisierung und Hintergrundaufgaben. Er läuft vollständig mit Docker und
Open-Source-Software (PostgreSQL, Redis, Caddy mit kostenlosem Let's-Encrypt-HTTPS). Es entstehen
keine zusätzlichen Kosten außer dem VPS selbst.

## Aufbau

| Dienst | Aufgabe | Von außen erreichbar |
|---|---|---|
| caddy | HTTPS (Let's Encrypt), leitet an die API weiter | ja, 80/443 – erst nach DNS-Freigabe |
| api | Konten, Synchronisierung, Aufträge, Dateien | nein (nur 127.0.0.1:8787) |
| worker | Hintergrundaufgaben (KI, Recherche) | nein |
| postgres | Datenbank | nein (internes Netz ohne Internet) |
| redis | Warteschlange | nein (internes Netz ohne Internet) |
| blender-worker | optional, Blender AI auf dem VPS | nein (kein Internet) |

Pfade auf dem Server: Code `/opt/smartcode`, Geheimnisse `/etc/smartcode/.env`, Daten
`/var/lib/smartcode`, Sicherungen `/var/backups/smartcode`.

## Einmalige Schritte

### 1. Root-Passwort ändern
Im Contabo-Kundenbereich ein neues Passwort setzen, falls das alte irgendwo notiert oder geteilt wurde.

### 2. SSH-Schlüssel auf dem Windows-PC erstellen
PowerShell öffnen (Windows-Taste → „PowerShell“):

```powershell
ssh-keygen -t ed25519 -C "toni-pc"
```

Dreimal Enter drücken (eine Passphrase ist empfehlenswert). Danach den öffentlichen Schlüssel auf den
Server kopieren – dabei wird ein letztes Mal das Root-Passwort abgefragt:

```powershell
type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh root@169.58.161.45 "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
```

Test: `ssh root@169.58.161.45` muss jetzt ohne Passwort funktionieren.

### 3. Server prüfen und einrichten

```bash
curl -fsSLO https://raw.githubusercontent.com/toniblaszka-tech/SmartCode/main/deploy/bootstrap.sh
bash bootstrap.sh check     # nur lesen: Linux-Version, CPU, RAM, Speicher, Dienste, Ports, Firewall, SSH, Updates
bash bootstrap.sh apply     # Updates, Docker, Firewall, fail2ban, Benutzer „smartcode“, Backups
```

`apply` überschreibt nichts Vorhandenes und meldet bestehende Dienste und Konfigurationen.

### 4. Backend starten

```bash
sudo -iu smartcode /opt/smartcode/deploy/deploy.sh
```

### 5. SSH härten – erst nach erfolgreichem Test
In einem **zweiten** PowerShell-Fenster `ssh smartcode@169.58.161.45` testen. Erst wenn das klappt:

```bash
bash /opt/smartcode/deploy/bootstrap.sh harden-ssh
```

Danach sind nur noch Schlüssel-Anmeldungen möglich.

### 6. Domain und HTTPS (nach deiner Freigabe)
Beim Anbieter der Domain diese DNS-Einträge anlegen:

| Typ | Name | Wert | TTL |
|---|---|---|---|
| A | api | 169.58.161.45 | 3600 |

`auth`, `studio` und `admin` folgen erst, wenn die zugehörigen Dienste existieren. Anschließend in
`/etc/smartcode/.env` setzen und neu ausrollen:

```
API_DOMAIN=api.aloune.com

```

Caddy holt das Zertifikat dann automatisch und erneuert es selbst.

### 7. E-Mail-Versand (für Verifizierung und Passwort-Reset)
Empfehlung: **Brevo** (kostenlos bis 300 E-Mails/Tag) oder **Resend** (kostenlos bis 3.000/Monat, 100/Tag).
Beim Anbieter die Absenderdomain hinzufügen. Der Anbieter zeigt dir dann die genauen SPF-, DKIM- und
DMARC-Einträge an, die du übernimmst. DMARC zum Start:

| Typ | Name | Wert |
|---|---|---|
| TXT | _dmarc | `v=DMARC1; p=none; rua=mailto:deine@adresse.de` |

Den API-Schlüssel nur in `/etc/smartcode/.env` eintragen, niemals in die App oder ins Repository.

## Betrieb

| Befehl (als smartcode) | Wirkung |
|---|---|
| `deploy/deploy.sh [commit]` | Sicherung → Update → Health Check → bei Fehler automatisch zurück |
| `deploy/rollback.sh` | zurück auf das vorherige Release |
| `deploy/backup.sh` | Sicherung jetzt (täglich automatisch 03:30, 14 Tage aufbewahrt) |
| `deploy/restore.sh <datei>` | Datenbank aus einer Sicherung wiederherstellen (fragt nach) |
| `deploy/status.sh` | Release, Health, letzte Sicherung, Speicher, Container |

- Automatische Neustarts: alle Container `restart: unless-stopped`, Docker startet beim Booten.
- Log-Rotation: 10 MB × 5 je Container. Speicherplatz wird stündlich geprüft (Warnung ab 85 %).
- Sicherheitsupdates des Systems: automatisch (unattended-upgrades).
- Die Sicherungen liegen auf demselben Server. Eine Kopie außerhalb (z. B. auf dem PC) ist empfohlen
  und kommt später.

## Ausrollen über GitHub (optional)
Workflow „Server“ → *Run workflow* → „deploy“ anhaken. Das läuft nur nach erfolgreichem Stack-Test und
deiner Bestätigung in der Umgebung `production`. Benötigte Secrets: `DEPLOY_HOST`, `DEPLOY_SSH_KEY`
(eigener Deploy-Schlüssel) und `DEPLOY_KNOWN_HOSTS`.

## Anmeldung mit Google (optional, kostenlos)

1. https://console.cloud.google.com → neues Projekt „SmartCode“.
2. **APIs & Dienste › OAuth-Zustimmungsbildschirm** (Google Auth Platform): App-Name „SmartCode“, Support-E-Mail,
   Zielgruppe **Extern**, Bereiche `openid`, `email`, `profile` → veröffentlichen („In Produktion“).
3. **Anmeldedaten › OAuth-Client-ID erstellen** → Typ **Webanwendung**,
   autorisierte Weiterleitungs-URI: `https://api.aloune.com/auth/google/callback`.
4. Client-ID und Client-Secret auf dem Server eintragen (das Secret wird verdeckt abgefragt):

```bash
ssh -t root@SERVER "/opt/smartcode/deploy/set-env.sh GOOGLE_CLIENT_ID <client-id> && /opt/smartcode/deploy/set-env.sh GOOGLE_CLIENT_SECRET"
```

Danach `deploy.sh`. Der Google-Button erscheint in App und Website erst, wenn beides gesetzt ist.
Ein Google-Konto mit derselben E-Mail wie ein bestehendes SmartCode-Konto wird **nicht** automatisch verknüpft:
Man meldet sich wie gewohnt an und verbindet Google unter Einstellungen › Verknüpfungen.

### „Mit GitHub anmelden“ und „Mit Discord anmelden“ (genauso wie Google)

GitHub: github.com/settings/developers › OAuth Apps › New OAuth App. Homepage URL `https://api.aloune.com`,
Authorization callback URL `https://api.aloune.com/auth/github/callback`. Dann „Generate a new client secret“.

Discord: discord.com/developers/applications › New Application › OAuth2. Redirect
`https://api.aloune.com/auth/discord/callback` eintragen, Client ID und Secret (Reset Secret) kopieren. Bot und
Berechtigungen sind nicht nötig (die Anmeldung fragt nur `identify email` ab).

Auf dem Server als root (das Secret wird verdeckt abgefragt, danach wird seine Länge angezeigt):

```bash
/opt/smartcode/deploy/set-env.sh GITHUB_CLIENT_ID <client-id>
/opt/smartcode/deploy/set-env.sh GITHUB_CLIENT_SECRET
/opt/smartcode/deploy/set-env.sh DISCORD_CLIENT_ID <client-id>
/opt/smartcode/deploy/set-env.sh DISCORD_CLIENT_SECRET
sudo -iu smartcode /opt/smartcode/deploy/deploy.sh
```

Alternativ trägt der Inhaber des Servers die Werte in der App ein (Einstellungen › Verknüpfungen ›
Anmeldeanbieter einrichten; Inhaber festlegen mit `deploy/owner.sh`). Werte aus `.env` haben Vorrang.
