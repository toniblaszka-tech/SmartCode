#!/usr/bin/env bash
# SmartCode - sets up the security checks on the server (run once as root, repeatable).
#   security-setup.sh           installs the timers (check every 6 h, restore test weekly), then asks before each change
# Does not touch SSH keys, the SSH port or existing firewall rules, so it cannot lock you out.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEPLOY_USER="${DEPLOY_USER:-smartcode}"
[ "$(id -u)" = 0 ] || { echo "Bitte als root ausführen."; exit 1; }
yes_no() { local a=""; [ -t 0 ] || { echo "$1 - übersprungen (kein Terminal, mit ssh -t starten)"; return 1; }; read -r -p "$1 [ja/nein] " a; [ "$a" = ja ]; }
command -v jq >/dev/null || apt-get install -y -q jq

# The check runs as root, so it runs from a root-owned copy - not from the folder the deploy user can write.
install -m 700 -o root -g root "$HERE/security-check.sh" /usr/local/sbin/smartcode-security-check
install -d -m 755 -o root -g root /var/lib/smartcode-status
cat > /etc/systemd/system/smartcode-security.service <<UNIT
[Unit]
Description=SmartCode security check (read-only)
After=docker.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/smartcode-security-check --write
Nice=10
UNIT
cat > /etc/systemd/system/smartcode-security.timer <<'UNIT'
[Unit]
Description=SmartCode security check every 6 hours

[Timer]
OnCalendar=*-*-* 00/6:20:00
RandomizedDelaySec=10m
Persistent=true

[Install]
WantedBy=timers.target
UNIT
cat > /etc/systemd/system/smartcode-restore-test.service <<UNIT
[Unit]
Description=SmartCode restore test of the newest backup
After=docker.service

[Service]
Type=oneshot
User=$DEPLOY_USER
ExecStart=$HERE/restore-test.sh
Nice=10
UNIT
cat > /etc/systemd/system/smartcode-restore-test.timer <<'UNIT'
[Unit]
Description=Weekly SmartCode restore test

[Timer]
OnCalendar=Sun *-*-* 04:30:00
Persistent=true

[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now smartcode-security.timer smartcode-restore-test.timer >/dev/null 2>&1
echo "Eingerichtet: Sicherheitsprüfung alle 6 Stunden, Wiederherstellungstest jeden Sonntag."

if [ "$(apt list --upgradable 2>/dev/null | grep -c -- '-security' || true)" -gt 0 ] && yes_no "Verfügbare Sicherheitsupdates jetzt installieren?"; then
  apt-get update -q && (unattended-upgrade -v 2>&1 | tail -5 || true)
fi
if systemctl is-active --quiet cockpit.socket 2>/dev/null && yes_no "Web-Verwaltung Cockpit (Port 9090) abschalten? SSH und VNC gehen weiter."; then
  systemctl disable --now cockpit.socket && echo "Cockpit ist aus. Wieder an: systemctl enable --now cockpit.socket"
fi
if yes_no "Jetzt prüfen, ob sich das neueste Backup wiederherstellen lässt (die laufende Datenbank bleibt unberührt)?"; then
  runuser -u "$DEPLOY_USER" -- "$HERE/restore-test.sh" || true
fi
/usr/local/sbin/smartcode-security-check --write
