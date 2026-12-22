#!/usr/bin/env bash
# Real end-to-end test of the production stack (used in CI on a fresh Ubuntu machine):
# deploy → HTTPS via Caddy → register/login → restart → backup → restore → failed update with rollback.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export APP_DIR="$ROOT" SKIP_FETCH=1
export SMARTCODE_ENV_FILE="${RUNNER_TEMP:-/tmp}/smartcode.env" SMARTCODE_DATA_DIR="${RUNNER_TEMP:-/tmp}/sc-data" BACKUP_DIR="${RUNNER_TEMP:-/tmp}/sc-backups"
mkdir -p "$SMARTCODE_DATA_DIR" "$BACKUP_DIR"; sudo chown 1000:1000 "$SMARTCODE_DATA_DIR"
cat > "$SMARTCODE_ENV_FILE" <<ENV
POSTGRES_PASSWORD=$(openssl rand -hex 16)
REGISTRATION=first-user-only
API_DOMAIN=localhost
ENV
. "$ROOT/deploy/lib.sh"
api() { curl -fsS --max-time 10 -H 'content-type: application/json' "$@"; }
ok() { printf 'STACK-TEST %s\n' "$*"; }
expect() { [ "$1" = "$2" ] || { printf 'STACK-TEST FAILED: %s (expected %s, got %s)\n' "$3" "$2" "$1"; exit 1; }; ok "$3"; }

"$ROOT/deploy/deploy.sh"
ok "deploy release=$(cat "$BACKUP_DIR/release")"

# The worker must become healthy through its heartbeat (it serves no HTTP).
for _ in $(seq 1 30); do
  st="$(docker inspect -f '{{.State.Health.Status}}' smartcode-worker-1 2>/dev/null || true)"
  [ "$st" = healthy ] && break; sleep 3
done
expect "$st" healthy "worker healthy via heartbeat"

# HTTPS through Caddy (internal CA for localhost – the real server gets Let's Encrypt).
curl -fsS -k --max-time 10 https://localhost/healthz | grep '"ok":true' >/dev/null
ok "https via caddy"
curl -fsS -k -I https://localhost/healthz | grep -i strict-transport-security >/dev/null
ok "hsts header"

REG="$(api -d '{"email":"owner@example.org","username":"owner","password":"correct horse battery","acceptTerms":true}' http://127.0.0.1:8787/v1/auth/register)"
expect "$(jq -r .user.emailVerified <<<"$REG")" true "register owner (no e-mail configured: owner counts as verified)"
expect "$(jq -r '.refreshToken | startswith("scr_")' <<<"$REG")" true "refresh token issued"
code=$(curl -s -o /dev/null -w '%{http_code}' -H 'content-type: application/json' -d '{"email":"intruder@example.org","username":"intruder","password":"another password 1","acceptTerms":true}' http://127.0.0.1:8787/v1/auth/register)
expect "$code" 403 "second registration closed (first-user-only)"
code=$(curl -s -o /dev/null -w '%{http_code}' -H 'content-type: application/json' -d '{"email":"owner@example.org","password":"wrong password 99"}' http://127.0.0.1:8787/v1/auth/login)
expect "$code" 401 "wrong password rejected"
# Brute force: the per-IP limit / account lock answers 429 before the 12th attempt
for _ in $(seq 1 11); do code=$(curl -s -o /dev/null -w '%{http_code}' -H 'content-type: application/json' -d '{"email":"owner@example.org","password":"wrong password 99"}' http://127.0.0.1:8787/v1/auth/login); done
expect "$code" 429 "brute-force protection"
# The real owner can still get in after the lock expires – here we clear it directly for the test
compose exec -T postgres psql -U smartcode -d smartcode -qc "UPDATE users SET failed_logins = 0, locked_until = NULL" >/dev/null
sleep 61   # per-IP login limit window

# Postgres and Redis must not be reachable from the host.
if timeout 3 bash -c 'echo > /dev/tcp/127.0.0.1/5432' 2>/dev/null; then echo "postgres exposed"; exit 1; fi
if timeout 3 bash -c 'echo > /dev/tcp/127.0.0.1/6379' 2>/dev/null; then echo "redis exposed"; exit 1; fi
ok "postgres/redis not exposed"

# Server restart: everything comes back by itself and data is kept.
compose down
compose up -d
wait_healthy 120
api -d '{"email":"owner@example.org","password":"correct horse battery"}' http://127.0.0.1:8787/v1/auth/login | grep token >/dev/null
ok "restart keeps data"

"$ROOT/deploy/backup.sh" daily
DUMP="$(ls -1t "$BACKUP_DIR"/db-daily-*.dump | head -1)"
sha256sum -c "$(ls -1t "$BACKUP_DIR"/SHA256-daily-* | head -1)" >/dev/null
ok "backup $(basename "$DUMP") checksum ok"

"$ROOT/deploy/restore-test.sh"
expect "$(jq -r .ok "$BACKUP_DIR/restore-test.json")" true "restore test into a separate database"
expect "$(compose exec -T postgres psql -U smartcode -d smartcode -qAtc "SELECT count(*) FROM pg_database WHERE datname = 'smartcode_restore_test'")" 0 "restore test cleans up"
# A damaged backup must be noticed.
head -c 2000 "$DUMP" > "$BACKUP_DIR/db-broken-20000101-000000.dump"
if "$ROOT/deploy/restore-test.sh" "$BACKUP_DIR/db-broken-20000101-000000.dump" >/dev/null 2>&1; then echo "damaged backup accepted"; exit 1; fi
rm -f "$BACKUP_DIR/db-broken-20000101-000000.dump"; ok "damaged backup rejected"
KEEP=("APP_DIR=$APP_DIR" "SMARTCODE_ENV_FILE=$SMARTCODE_ENV_FILE" "SMARTCODE_DATA_DIR=$SMARTCODE_DATA_DIR" "BACKUP_DIR=$BACKUP_DIR")
# Encrypted export: opens with the passphrase, holds the vault key, and shows nothing without it.
sudo env "${KEEP[@]}" EXPORT_PASSPHRASE='nur-fuer-den-ci-test' EXPORT_DIR="$BACKUP_DIR" "$ROOT/deploy/backup-export.sh"
EXPORT="$(sudo ls "$BACKUP_DIR"/smartcode-export-*.tar.gpg)"
sudo env "${KEEP[@]}" EXPORT_PASSPHRASE='nur-fuer-den-ci-test' "$ROOT/deploy/backup-export.sh" open "$EXPORT" "$BACKUP_DIR/opened" >/dev/null
sudo test -s "$BACKUP_DIR/opened/keys/vault.json" && sudo sh -c "cd '$BACKUP_DIR/opened' && sha256sum -c --quiet SHA256SUMS"; ok "encrypted export opens and is complete"
if sudo env "${KEEP[@]}" EXPORT_PASSPHRASE='falsche-passphrase!' "$ROOT/deploy/backup-export.sh" open "$EXPORT" "$BACKUP_DIR/wrong" >/dev/null 2>&1; then echo "wrong passphrase accepted"; exit 1; fi
if sudo grep -aq "POSTGRES_PASSWORD" "$EXPORT"; then echo "export not encrypted"; exit 1; fi
sudo rm -rf "$BACKUP_DIR/opened" "$BACKUP_DIR/wrong" "$EXPORT"; ok "wrong passphrase rejected"

# Containers: no root file system writes, limits set, queue needs its password, database not reachable from Caddy.
expect "$(docker inspect -f '{{.HostConfig.ReadonlyRootfs}} {{.HostConfig.Privileged}}' smartcode-api-1)" "true false" "api container read-only and unprivileged"
[ "$(docker inspect -f '{{.HostConfig.Memory}}' smartcode-worker-1)" -gt 0 ]; ok "worker has a memory limit"
expect "$(compose exec -T redis redis-cli ping 2>&1 | grep -c NOAUTH)" 1 "redis refuses access without password"
expect "$(compose exec -T redis ps -o user,args | grep '[r]edis-server' | awk '{print $1}' | sort -u)" redis "redis does not run as root"
if compose exec -T caddy sh -c 'nc -z -w 2 postgres 5432' 2>/dev/null; then echo "caddy reaches postgres"; exit 1; fi; ok "database separated from the public network"

# Change data after the backup (delete the account), then restore → account is back.
TOKEN=$(api -d '{"email":"owner@example.org","password":"correct horse battery"}' http://127.0.0.1:8787/v1/auth/login | jq -r .token)
curl -fsS -X DELETE -H "authorization: Bearer $TOKEN" -H "content-type: application/json" -d '{"password":"correct horse battery"}' http://127.0.0.1:8787/v1/me >/dev/null
code=$(curl -s -o /dev/null -w '%{http_code}' -H 'content-type: application/json' -d '{"email":"owner@example.org","password":"correct horse battery"}' http://127.0.0.1:8787/v1/auth/login)
expect "$code" 401 "account deleted"
"$ROOT/deploy/restore.sh" "$DUMP" --yes
api -d '{"email":"owner@example.org","password":"correct horse battery"}' http://127.0.0.1:8787/v1/auth/login | grep token >/dev/null
ok "restore brings the account back"

# A failing update must roll back to the running release.
GOOD="$(cat "$BACKUP_DIR/release")"
git -C "$ROOT" -c user.name=ci -c user.email=ci@example.org commit -q --allow-empty -m "broken release (test)"
if DEPLOY_HEALTH_URL=http://127.0.0.1:8787/does-not-exist HEALTH_TIMEOUT=30 "$ROOT/deploy/deploy.sh" | tee "$BACKUP_DIR/deploy-broken.log"; then echo "broken release was accepted"; exit 1; fi
grep "Rollback erfolgreich" "$BACKUP_DIR/deploy-broken.log" >/dev/null
expect "$(cat "$BACKUP_DIR/release")" "$GOOD" "release file still points to the good release"
wait_healthy 60
api -d '{"email":"owner@example.org","password":"correct horse battery"}' http://127.0.0.1:8787/v1/auth/login | grep token >/dev/null
ok "failed update rolled back to $GOOD"

"$ROOT/deploy/diskcheck.sh"; ok "diskcheck $(cat "$BACKUP_DIR/disk-status")"
"$ROOT/deploy/status.sh"
compose down -v
ok "ALL PASSED"
