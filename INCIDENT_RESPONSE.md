# SmartCode – Notfallplan

`S` steht für `ssh -t -i ~/Documents/.ssh/id_ed25519 root@169.58.161.45`. Zuerst **stoppen**, dann **sichern**, dann **reparieren**.

## Sofort: Schaden begrenzen
| Was | Wie |
|---|---|
| Alle Tester aussperren | `S /opt/smartcode/deploy/smartcode maintenance on "Kurze Wartung"` |
| Server ganz vom Netz | `S 'cd /opt/smartcode && . deploy/lib.sh && compose stop caddy'` |
| Einen Tester sperren | App › Beta-Verwaltung › Tester › Sperren (beendet alle Sitzungen) |
| Eine Funktion abschalten | App › Beta-Verwaltung › Beta-Einstellungen |

## Beweise sichern (vor jeder Reparatur)
```
S 'cd /opt/smartcode && . deploy/lib.sh && compose logs --no-color > /root/vorfall-$(date +%F).log; ./deploy/backup.sh pre-deploy'
```

## Fall 1: Passwort oder Gerät des Inhabers weg
1. In der App auf einem anderen Gerät: Konto › Geräte › alle anderen abmelden, Passwort ändern.
2. Zweiter Faktor und Ersatzcodes weg: `S /opt/smartcode/deploy/smartcode 2fa-reset deine@mail`
3. Konto verloren: `S /opt/smartcode/deploy/smartcode owner-recover neue@mail`

## Fall 2: Ein Geheimnis ist öffentlich geworden
Beim Anbieter neu erzeugen, dann mit `S /opt/smartcode/deploy/set-env.sh NAME` (Eingabe unsichtbar) setzen und deployen.
Namen: `GOOGLE_CLIENT_SECRET`, `GITHUB_CLIENT_SECRET`, `DISCORD_CLIENT_SECRET`, `MAIL_API_KEY`.
Tresor-Schlüssel: `node dist/cli/vaultRotate.js` im api-Container verschlüsselt alles mit einem neuen Schlüssel. Wurde der alte Schlüssel
zusammen mit der Datenbank gestohlen, müssen die Nutzer ihre API-Schlüssel bei den Anbietern erneuern.

## Fall 3: Verdacht auf Einbruch in den Server
1. Caddy stoppen (oben), Beweise sichern, den verschlüsselten Export herunterladen.
2. Einen kompromittierten Server nicht reparieren, sondern neu aufsetzen (Fall 4).
3. Danach alle Geheimnisse aus Fall 2 erneuern, SSH-Schlüssel tauschen, alle Sitzungen beenden:
   `compose exec -T postgres psql -U smartcode -d smartcode -c 'DELETE FROM sessions'`

## Fall 4: Server weg oder Daten verloren
1. Neuer Server: `deploy/bootstrap.sh apply`, dann `deploy/backup-export.sh open DATEI /root/wieder`
2. `env` nach `/etc/smartcode/.env`, `redis-password` nach `/var/backups/smartcode/`, `keys/` nach `/var/lib/smartcode/keys` (Besitzer 1000, Rechte 600)
3. `deploy/deploy.sh`, dann `deploy/restore.sh /root/wieder/db.dump`
4. DNS von `api.aloune.com` auf die neue Adresse stellen

**Ohne `keys/` lassen sich API-Schlüssel und Serverzugänge der Nutzer nicht mehr entschlüsseln.** Sie stecken nur im verschlüsselten Export.

## Menschen informieren
Sind personenbezogene Daten betroffen, kann in der EU eine Meldung an die Datenschutzbehörde binnen 72 Stunden nötig sein (Art. 33 DSGVO), bei hohem
Risiko auch an die Betroffenen. Das ist keine Rechtsberatung. Verantwortlicher und Kontakt sind noch nicht hinterlegt.
