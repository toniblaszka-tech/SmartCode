#!/usr/bin/env bash
# SmartCode – one-time VPS preparation (Ubuntu/Debian). Run as root over SSH:
#   bash bootstrap.sh check          read-only inventory (changes nothing)
#   bash bootstrap.sh apply          install + configure (asks before anything destructive)
#   bash bootstrap.sh harden-ssh     disable password logins – ONLY after key login was tested
# Never overwrites existing data, services or configuration files; existing ones are reported.
set -euo pipefail

MODE="${1:-check}"
REPO_URL="${REPO_URL:-https://github.com/toniblaszka-tech/SmartCode.git}"
DEPLOY_USER="${DEPLOY_USER:-smartcode}"
APP_DIR="${APP_DIR:-/opt/smartcode}"
ENV_DIR=/etc/smartcode
DATA_DIR=/var/lib/smartcode
BACKUP_DIR=/var/backups/smartcode

say()  { printf '\n\033[1m== %s\033[0m\n' "$*"; }
info() { printf '   %s\n' "$*"; }
warn() { printf '   \033[33mWARNUNG:\033[0m %s\n' "$*"; }
die()  { printf '\n\033[31mABBRUCH:\033[0m %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

check() {
  say "System"
  if [ -r /etc/os-release ]; then . /etc/os-release; info "OS: ${PRETTY_NAME:-unbekannt}"; fi
  info "Kernel: $(uname -r)  Architektur: $(uname -m)"
  info "CPU-Kerne: $(nproc)  ($(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2 | sed 's/^ //'))"
  info "RAM: $(free -h | awk '/^Mem:/{print $2" gesamt, "$7" verfügbar"}')  Swap: $(free -h | awk '/^Swap:/{print $2}')"
  info "Speicher /: $(df -h / | awk 'NR==2{print $2" gesamt, "$4" frei ("$5" belegt)"}')"
  info "IPv4 der Netzwerkkarte: $(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | paste -sd' ' - || true)"
  say "Software"
  for c in docker git curl ufw fail2ban-client caddy nginx apache2 postgres psql redis-server; do
    if have "$c"; then info "$c: vorhanden"; fi
  done
  if have docker; then info "Docker: $(docker --version 2>/dev/null)"; docker compose version 2>/dev/null | sed 's/^/   /' || true; fi
  say "Laufende Dienste"
  systemctl list-units --type=service --state=running --no-legend 2>/dev/null | awk '{print "   "$1}' | head -40 || true
  if have docker; then docker ps --format '   Container: {{.Names}} ({{.Image}}) {{.Status}}' 2>/dev/null || true; fi
  say "Offene Ports (lauschend)"
  ss -tulpnH 2>/dev/null | awk '{print "   "$1" "$5" "$7}' | sort -u | head -40 || true
  say "Firewall"
  if have ufw; then ufw status verbose 2>/dev/null | sed 's/^/   /' || true; else info "ufw nicht installiert"; fi
  if have nft; then info "nftables-Regeln: $(nft list ruleset 2>/dev/null | grep -c 'rule\|chain' || true) Einträge"; fi
  say "SSH"
  if have sshd; then
    sshd -T 2>/dev/null | grep -Ei '^(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication) ' | sed 's/^/   /' || warn "sshd -T nicht lesbar (als root ausführen)"
  fi
  info "root authorized_keys: $( [ -s /root/.ssh/authorized_keys ] && grep -c . /root/.ssh/authorized_keys || echo 0) Schlüssel"
  say "Updates"
  if have apt-get; then
    apt-get -qq update >/dev/null 2>&1 || warn "apt update fehlgeschlagen"
    info "Ausstehende Pakete: $(apt list --upgradable 2>/dev/null | grep -c upgradable || true)"
    info "Davon Sicherheitsupdates: $(apt list --upgradable 2>/dev/null | grep -c -- '-security' || true)"
    [ -f /var/run/reboot-required ] && warn "Neustart erforderlich (Kernel-Update)"
  fi
  say "Ports 80/443 (für HTTPS benötigt)"
  if [ -n "$(ss -tlnH '( sport = :80 or sport = :443 )' 2>/dev/null)" ]; then
    warn "Port 80 oder 443 ist bereits belegt – bootstrap apply ändert daran nichts:"; ss -tlpnH '( sport = :80 or sport = :443 )' | sed 's/^/   /'
  else info "frei"; fi
  printf '\nFertig. Es wurde nichts verändert.\n'
}

apply() {
  [ "$(id -u)" = 0 ] || die "bitte als root ausführen"
  have apt-get || die "nur Ubuntu/Debian werden unterstützt"
  [ -s /root/.ssh/authorized_keys ] || die "Zuerst deinen SSH-Schlüssel hinterlegen (siehe Anleitung) – sonst könntest du dich später aussperren."

  say "Updates und Grundpakete"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  apt-get -y -q upgrade
  apt-get install -y -q ca-certificates curl git gnupg ufw fail2ban unattended-upgrades jq logrotate
  if [ ! -f /etc/apt/apt.conf.d/20auto-upgrades ]; then
    printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > /etc/apt/apt.conf.d/20auto-upgrades
  fi
  info "automatische Sicherheitsupdates: an"

  say "Docker Engine (offizielles Repository)"
  if have docker; then info "Docker bereits installiert – unverändert"; else
    . /etc/os-release
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${ID} ${VERSION_CODENAME} stable" > /etc/apt/sources.list.d/docker.list
    apt-get update -q
    apt-get install -y -q docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  fi
  if [ ! -f /etc/docker/daemon.json ]; then
    printf '{\n  "log-driver": "json-file",\n  "log-opts": { "max-size": "10m", "max-file": "5" },\n  "live-restore": true\n}\n' > /etc/docker/daemon.json
    systemctl restart docker
    info "Log-Rotation für Container: 10 MB × 5"
  else warn "/etc/docker/daemon.json existiert – nicht verändert"; fi
  systemctl enable --now docker >/dev/null

  say "Deployment-Benutzer '$DEPLOY_USER' (ohne sudo)"
  if id "$DEPLOY_USER" >/dev/null 2>&1; then info "existiert bereits"; else
    useradd --create-home --shell /bin/bash "$DEPLOY_USER"
  fi
  install -d -m 700 -o "$DEPLOY_USER" -g "$DEPLOY_USER" "/home/$DEPLOY_USER/.ssh"
  if [ ! -s "/home/$DEPLOY_USER/.ssh/authorized_keys" ]; then
    install -m 600 -o "$DEPLOY_USER" -g "$DEPLOY_USER" /root/.ssh/authorized_keys "/home/$DEPLOY_USER/.ssh/authorized_keys"
    info "dein SSH-Schlüssel wurde übernommen"
  fi
  usermod -aG docker "$DEPLOY_USER"
  warn "Mitglieder der Gruppe docker haben faktisch Root-Rechte über Container – nur für diesen Dienst-Benutzer."

  say "Verzeichnisse"
  install -d -m 750 -o "$DEPLOY_USER" -g "$DEPLOY_USER" "$APP_DIR" "$BACKUP_DIR"
  install -d -m 755 -o 1000 -g 1000 "$DATA_DIR"     # Container-Benutzer node (uid 1000)
  install -d -m 750 -o root -g "$DEPLOY_USER" "$ENV_DIR"
  if [ ! -f "$ENV_DIR/.env" ]; then
    umask 077
    cat > "$ENV_DIR/.env" <<ENV
# SmartCode Cloud Backend – Geheimnisse nur hier, niemals im Git-Repository.
POSTGRES_PASSWORD=$(openssl rand -hex 24)
REDIS_PASSWORD=$(openssl rand -hex 24)
REGISTRATION=first-user-only
SESSION_DAYS=90
WORKER_TOKEN_HASHES=
LLM_DAILY_BUDGET_USD=0
RESEARCH_ENABLED=true
# Erst nach DNS-Freigabe setzen, dann: deploy.sh (startet Caddy mit HTTPS)
API_DOMAIN=
PUBLIC_URL=
# E-Mail (Bestätigung, Passwort-Reset): none | resend | brevo | smtp
MAIL_PROVIDER=none
MAIL_API_KEY=
MAIL_FROM=
ENV
    chgrp "$DEPLOY_USER" "$ENV_DIR/.env"; chmod 640 "$ENV_DIR/.env"
    info "$ENV_DIR/.env mit zufälligem Datenbank-Passwort angelegt"
  else info "$ENV_DIR/.env existiert – unverändert"; fi

  say "Code"
  if [ -d "$APP_DIR/.git" ]; then info "Repository vorhanden – unverändert (Updates nur über deploy.sh)"; else
    (cd / && sudo -u "$DEPLOY_USER" git clone -q "$REPO_URL" "$APP_DIR")   # cwd must be readable by the deploy user
  fi

  say "Swap"
  if [ "$(swapon --noheadings | wc -l)" -eq 0 ] && [ ! -e /swapfile ]; then
    fallocate -l 4G /swapfile && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
    info "4 GB Swap angelegt"
  else info "Swap vorhanden – unverändert"; fi

  say "Firewall (ufw)"
  # awk reads all input (no early exit): with pipefail an early exit would kill sshd with SIGPIPE and abort the script.
  SSH_PORT="$(sshd -T 2>/dev/null | awk '/^port /{p=$2} END{print p}' || true)"; SSH_PORT="${SSH_PORT:-22}"
  ufw allow "$SSH_PORT/tcp" comment 'SSH' >/dev/null
  ufw allow 80/tcp comment 'HTTP for Lets Encrypt' >/dev/null   # ufw rejects apostrophes in comments
  ufw allow 443/tcp comment 'HTTPS' >/dev/null
  ufw allow 443/udp comment 'HTTP/3' >/dev/null
  if grep -q inactive <<<"$(ufw status)"; then ufw default deny incoming >/dev/null; ufw default allow outgoing >/dev/null; ufw --force enable >/dev/null; fi
  info "offen: $SSH_PORT (SSH), 80, 443 – alles andere eingehend gesperrt"
  info "Hinweis: Docker veröffentlicht nur Caddy (80/443); API auf 127.0.0.1, Datenbank und Redis ohne Port."

  say "fail2ban (SSH-Brute-Force-Schutz)"
  if [ ! -f /etc/fail2ban/jail.d/smartcode.local ]; then
    printf '[sshd]\nenabled = true\nmaxretry = 5\nbantime = 1h\nfindtime = 10m\n' > /etc/fail2ban/jail.d/smartcode.local
  fi
  systemctl enable --now fail2ban >/dev/null && systemctl restart fail2ban

  say "Zeitgesteuerte Aufgaben (Backup täglich, Speicherplatz stündlich)"
  for f in "$APP_DIR"/deploy/systemd/*.service "$APP_DIR"/deploy/systemd/*.timer; do
    [ -e "$f" ] || continue
    name="$(basename "$f")"
    if [ -e "/etc/systemd/system/$name" ]; then info "$name existiert – unverändert"; continue; fi
    sed "s#@APP_DIR@#$APP_DIR#g; s#@USER@#$DEPLOY_USER#g" "$f" > "/etc/systemd/system/$name"
  done
  systemctl daemon-reload
  systemctl enable --now smartcode-backup.timer smartcode-diskcheck.timer >/dev/null 2>&1 || warn "Timer konnten nicht aktiviert werden"

  say "Fertig"
  info "Nächster Schritt (als $DEPLOY_USER):  sudo -iu $DEPLOY_USER $APP_DIR/deploy/deploy.sh"
  info "Danach erst SSH härten:  bash $APP_DIR/deploy/bootstrap.sh harden-ssh"
  [ -f /var/run/reboot-required ] && warn "Ein Neustart ist nötig (reboot), danach starten alle Dienste automatisch."
  true
}

harden_ssh() {
  [ "$(id -u)" = 0 ] || die "bitte als root ausführen"
  [ -s "/home/$DEPLOY_USER/.ssh/authorized_keys" ] || die "für $DEPLOY_USER ist kein Schlüssel hinterlegt"
  printf 'Hast du dich in einem ZWEITEN Fenster erfolgreich mit dem Schlüssel angemeldet (ssh %s@<IP>)? [ja/nein] ' "$DEPLOY_USER"
  read -r answer
  [ "$answer" = "ja" ] || die "abgebrochen – erst die Schlüssel-Anmeldung testen"
  cat > /etc/ssh/sshd_config.d/10-smartcode.conf <<'CONF'
# SmartCode: nur noch Schlüssel-Anmeldungen (früher Treffer gilt, daher 10-)
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
MaxAuthTries 4
CONF
  sshd -t || { rm -f /etc/ssh/sshd_config.d/10-smartcode.conf; die "SSH-Konfiguration ungültig – nichts geändert"; }
  systemctl reload ssh 2>/dev/null || systemctl reload sshd
  info "Passwort-Anmeldung deaktiviert. Bestehende Sitzungen bleiben offen – teste jetzt erneut in einem neuen Fenster."
}

case "$MODE" in
  check) check ;;
  apply) check; apply ;;
  harden-ssh) harden_ssh ;;
  *) die "Modus: check | apply | harden-ssh" ;;
esac
