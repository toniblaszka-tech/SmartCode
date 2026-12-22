#!/usr/bin/env bash
# SmartCode - security check of this machine. Reads only, changes nothing.
#   security-check.sh            readable report
#   security-check.sh --write    also writes host.json for the Security Center in the app (timer, every 6 h)
# The JSON holds states and numbers - no addresses of visitors, no secrets.
set -uo pipefail
APP_DIR="${APP_DIR:-/opt/smartcode}"
ENV_FILE="${SMARTCODE_ENV_FILE:-/etc/smartcode/.env}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/smartcode}"
STATUS_DIR="${SMARTCODE_STATUS_DIR:-/var/lib/smartcode-status}"
[ "$(id -u)" = 0 ] || { echo "Bitte als root ausführen."; exit 1; }
W=()
warn() { W+=("$(jq -nc --arg s "$1" --arg t "$2" '{severity:$s,text:$t}')"); }
num() { local v; v="$(tr -dc '0-9' <<<"${1:-}")"; echo "${v:-0}"; }
age_h() { [ -e "$1" ] && echo $(( ( $(date +%s) - $(stat -c %Y "$1") ) / 3600 )) || echo -1; }

# Updates
UPD="$(apt list --upgradable 2>/dev/null | grep -c upgradable || true)"
SEC="$(apt list --upgradable 2>/dev/null | grep -c -- '-security' || true)"
REBOOT=false; [ -f /var/run/reboot-required ] && REBOOT=true
AUTO=false; grep -q 'APT::Periodic::Unattended-Upgrade "1"' <<<"$(apt-config dump 2>/dev/null)" && AUTO=true
[ "$(num "$SEC")" -gt 0 ] && warn high "$SEC Sicherheitsupdates sind verfügbar."
[ "$REBOOT" = true ] && warn medium "Ein Neustart ist nötig, damit Updates wirken."
[ "$AUTO" = true ] || warn high "Automatische Sicherheitsupdates sind aus."

# SSH
SSHD="$(sshd -T 2>/dev/null || true)"
opt() { awk -v k="$1" '$1==k{print $2; exit}' <<<"$SSHD"; }
PWAUTH="$(opt passwordauthentication)"; ROOTLOGIN="$(opt permitrootlogin)"; KBD="$(opt kbdinteractiveauthentication)"
[ "$PWAUTH" = no ] || warn critical "SSH erlaubt Anmeldungen mit Passwort."
[ "$KBD" = no ] || warn high "SSH erlaubt interaktive Anmeldungen (Passwort-Umweg)."
[ "$ROOTLOGIN" = yes ] && warn high "SSH erlaubt root mit Passwort."
KEYS="$(cat /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys 2>/dev/null | grep -cE '^(ssh|ecdsa|sk-)' || true)"
SSHFAIL="$(journalctl -u ssh -u sshd --since '-24h' --no-pager 2>/dev/null | grep -cE 'Failed|Invalid user|authentication failure' || true)"
EXTRA="$(awk -F: '$3==0 && $1!="root"{print $1}' /etc/passwd | paste -sd, -)"
[ -z "$EXTRA" ] || warn critical "Weitere Konten mit root-Rechten: $EXTRA"
NOPW="$(awk -F: '($2==""){print $1}' /etc/shadow 2>/dev/null | paste -sd, -)"
[ -z "$NOPW" ] || warn critical "Konten ohne Passwort: $NOPW"

# Ports that listen on public addresses, and the firewall
UFWS="$(ufw status 2>/dev/null || true)"; DPORTS="$(docker ps --format '{{.Ports}}' 2>/dev/null || true)"
UFW=false; grep -q '^Status: active' <<<"$UFWS" && UFW=true
[ "$UFW" = true ] || warn critical "Die Firewall ist aus."
SSHPORT="$(opt port)"; SSHPORT="${SSHPORT:-22}"
PORTS="$(ss -tulnH 2>/dev/null | awk '{print $1" "$5}' | grep -vE ' (127\.|\[::1\]|\[?fe80|127\.0\.0\.5[34])' | sed -E 's/^(tcp|udp) .*:([0-9]+)$/\2\/\1/' | sort -un | paste -sd' ' -)"
OPEN=""
for p in $PORTS; do
  case "$p" in "$SSHPORT/tcp"|80/tcp|443/tcp|443/udp|68/udp|546/udp) continue;; esac
  # Listening, but does the firewall let it in? Docker publishes past ufw, so those always count.
  if grep -qE "^${p%/*}(/${p#*/})?[[:space:]]+ALLOW" <<<"$UFWS" || grep -qE "(0\.0\.0\.0|\[::\]):${p%/*}->" <<<"$DPORTS" || [ "$UFW" = false ]; then OPEN="$OPEN $p"; fi
done
OPEN="$(xargs <<<"$OPEN")"
[ -z "$OPEN" ] || warn high "Von außen erreichbar, aber nicht nötig: $OPEN"
COCKPIT=false; systemctl is-active --quiet cockpit.socket 2>/dev/null && COCKPIT=true
[ "$COCKPIT" = true ] && warn medium "Die Web-Verwaltung Cockpit (Port 9090) läuft. Wenn du sie nicht brauchst: security-setup.sh schaltet sie ab."

# Brute-force protection
F2B=false; BANNED=0; BANTOTAL=0
if systemctl is-active --quiet fail2ban; then
  F2B=true; S="$(fail2ban-client status sshd 2>/dev/null || true)"
  BANNED="$(num "$(grep 'Currently banned' <<<"$S")")"; BANTOTAL="$(num "$(grep 'Total banned' <<<"$S")")"
else warn high "fail2ban läuft nicht."; fi

# Docker
PRIV="$(docker ps -q 2>/dev/null | xargs -r docker inspect -f '{{.Name}} {{.HostConfig.Privileged}} {{range .Mounts}}{{.Source}} {{end}}' 2>/dev/null | grep -E ' true |docker\.sock' | awk '{print $1}' | paste -sd, -)"
[ -z "$PRIV" ] || warn critical "Container mit Vollzugriff auf den Server: $PRIV"
UNHEALTHY="$(docker ps --filter health=unhealthy --format '{{.Names}}' 2>/dev/null | paste -sd, -)"
[ -z "$UNHEALTHY" ] || warn high "Nicht gesunde Dienste: $UNHEALTHY"

# Secrets and keys
ENVMODE="$(stat -c %a "$ENV_FILE" 2>/dev/null || echo '')"
[ -z "$ENVMODE" ] || [ "${ENVMODE: -1}" = 0 ] || warn critical "Die Konfiguration mit Geheimnissen ist für alle lesbar ($ENVMODE)."
KEYMODE="$(stat -c %a /var/lib/smartcode/keys/vault.json 2>/dev/null || echo '')"
[ -z "$KEYMODE" ] || [ "$KEYMODE" = 600 ] || warn critical "Die Tresor-Schlüsseldatei ist nicht geschützt ($KEYMODE)."

# Backups
BAGE="$(age_h "$BACKUP_DIR/last-success")"; BLAST="$(cat "$BACKUP_DIR/last-success" 2>/dev/null || true)"
if [ "$BAGE" -lt 0 ]; then warn critical "Es gibt noch kein Backup."; elif [ "$BAGE" -gt 36 ]; then warn high "Das letzte Backup ist $BAGE Stunden alt."; fi
RT="$(cat "$BACKUP_DIR/restore-test.json" 2>/dev/null || true)"; jq -e . >/dev/null 2>&1 <<<"$RT" || RT=null
if [ "$RT" = null ]; then warn medium "Die Wiederherstellung wurde noch nie geprüft."; elif [ "$(jq -r .ok <<<"$RT")" != true ]; then warn critical "Die letzte Prüfung der Wiederherstellung ist fehlgeschlagen."; fi
EXP="$(cat "$BACKUP_DIR/last-export" 2>/dev/null || true)"; EAGE="$(age_h "$BACKUP_DIR/last-export")"
if [ "$EAGE" -lt 0 ] || [ "$EAGE" -gt 1080 ]; then warn medium "Kein aktuelles Backup außerhalb des Servers (backup-export.sh)."; fi

# Certificate
DOMAIN="$(grep -E '^API_DOMAIN=' "$ENV_FILE" 2>/dev/null | tail -1 | cut -d= -f2-)"
CERT=""; CDAYS=-1
if [ -n "$DOMAIN" ]; then
  CERT="$(timeout 10 openssl s_client -connect 127.0.0.1:443 -servername "$DOMAIN" </dev/null 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)"
  if [ -n "$CERT" ]; then CDAYS=$(( ( $(date -d "$CERT" +%s) - $(date +%s) ) / 86400 )); [ "$CDAYS" -ge 14 ] || warn high "Das HTTPS-Zertifikat läuft in $CDAYS Tagen ab."
  else warn high "Das HTTPS-Zertifikat konnte nicht gelesen werden."; fi
fi

DISK="$(num "$(df --output=pcent / | tail -1)")"; [ "$DISK" -lt 85 ] || warn high "Speicherplatz zu $DISK % belegt."

# Changes of security-relevant files since the last check
NOWSUM="$( { cat /etc/ssh/sshd_config /etc/ssh/sshd_config.d/* /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys /etc/passwd /etc/sudoers /etc/sudoers.d/* 2>/dev/null; ufw status 2>/dev/null; } | sha256sum | cut -d' ' -f1)"
CHANGED="$(cat "$STATUS_DIR/changed-at" 2>/dev/null || true)"
if [ "${1:-}" = --write ]; then
  install -d -m 755 -o root -g root "$STATUS_DIR"
  OLD="$(cat "$STATUS_DIR/.baseline" 2>/dev/null || true)"
  if [ -n "$OLD" ] && [ "$OLD" != "$NOWSUM" ]; then CHANGED="$(date -Iseconds)"; echo "$CHANGED" > "$STATUS_DIR/changed-at"; fi
  (umask 077; echo "$NOWSUM" > "$STATUS_DIR/.baseline")
fi
if [ -n "$CHANGED" ] && [ $(( ( $(date +%s) - $(date -d "$CHANGED" +%s) ) / 3600 )) -lt 72 ]; then
  warn medium "SSH-Zugänge, Benutzer oder Firewall wurden geändert ($(date -d "$CHANGED" '+%d.%m. %H:%M'))."; fi

WARN="$(printf '%s\n' "${W[@]:-}" | jq -sc '.')"
JSON="$(jq -n --arg at "$(date -Iseconds)" --argjson upd "$(num "$UPD")" --argjson sec "$(num "$SEC")" --argjson reboot "$REBOOT" --argjson auto "$AUTO" \
  --arg pw "$PWAUTH" --arg root "$ROOTLOGIN" --argjson keys "$(num "$KEYS")" --argjson sshfail "$(num "$SSHFAIL")" --argjson ufw "$UFW" --arg open "$OPEN" \
  --argjson f2b "$F2B" --argjson ban "$BANNED" --argjson bant "$BANTOTAL" --arg backup "$BLAST" --argjson rt "$RT" --arg exp "$EXP" \
  --arg cert "$CERT" --argjson cdays "$CDAYS" --argjson disk "$DISK" --argjson w "$WARN" '{at:$at,updates:$upd,securityUpdates:$sec,rebootRequired:$reboot,automaticUpdates:$auto,
  sshPassword:($pw!="no"),sshRoot:$root,sshKeys:$keys,sshFailures24h:$sshfail,firewall:$ufw,unneededPorts:$open,fail2ban:$f2b,bannedNow:$ban,bannedTotal:$bant,
  lastBackup:(if $backup=="" then null else $backup end),restoreTest:$rt,lastExport:(if $exp=="" then null else $exp end),
  certificateDays:(if $cert=="" then null else $cdays end),diskPercent:$disk,warnings:$w}')"
if [ "${1:-}" = --write ]; then
  echo "$JSON" > "$STATUS_DIR/host.json.new" && chmod 644 "$STATUS_DIR/host.json.new" && mv "$STATUS_DIR/host.json.new" "$STATUS_DIR/host.json"
fi
echo "== SmartCode Sicherheitsprüfung $(date '+%d.%m.%Y %H:%M')"
jq -r '"Updates: \(.updates) (Sicherheit \(.securityUpdates))   Neustart nötig: \(.rebootRequired)
SSH: Passwort \(if .sshPassword then "AN" else "aus" end), root \(.sshRoot), \(.sshKeys) Schlüssel, \(.sshFailures24h) Fehlversuche in 24 h
Firewall: \(if .firewall then "an" else "AUS" end)   Unnötig offen: \(if .unneededPorts=="" then "nichts" else .unneededPorts end)   fail2ban: \(.bannedNow) gesperrt, \(.bannedTotal) insgesamt
Backup: \(.lastBackup // "keins")   Wiederherstellung geprüft: \(.restoreTest.at // "nie")   Export: \(.lastExport // "nie")
Zertifikat: \(.certificateDays // "?") Tage   Speicher: \(.diskPercent) %"' <<<"$JSON"
echo "-- Hinweise"
jq -r 'if (.warnings|length)==0 then "keine" else .warnings[]|"[\(.severity)] \(.text)" end' <<<"$JSON"
