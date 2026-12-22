#!/usr/bin/env bash
# Real upgrade of an existing server (CI): old release with data → failed update (must roll back) → real update.
#   upgrade-test.sh [old-commit]    default: the release that ran in production before the hardening
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OLD="${1:-ff2798e}"
W="$(mktemp -d "${RUNNER_TEMP:-/tmp}/upgrade.XXXX")"
export APP_DIR="$W/app" SMARTCODE_ENV_FILE="$W/smartcode.env" SMARTCODE_DATA_DIR="$W/data" BACKUP_DIR="$W/backups" SMARTCODE_STATUS_DIR="$W/status"
NEW="$(git -C "$ROOT" rev-parse HEAD)"
git clone -q "$ROOT" "$APP_DIR"
git -C "$APP_DIR" checkout -q --detach "$OLD"
mkdir -p "$SMARTCODE_DATA_DIR" "$BACKUP_DIR"; sudo chown 1000:1000 "$SMARTCODE_DATA_DIR"
printf 'POSTGRES_PASSWORD=%s\nREGISTRATION=first-user-only\nAPI_DOMAIN=localhost\n' "$(openssl rand -hex 16)" > "$SMARTCODE_ENV_FILE"
ok() { printf 'UPGRADE-TEST %s\n' "$*"; }
fail() { printf 'UPGRADE-TEST FAILED: %s\n' "$*"; exit 1; }
login() { curl -fsS --max-time 10 -H 'content-type: application/json' -d '{"email":"owner@example.org","password":"correct horse battery"}' http://127.0.0.1:8787/v1/auth/login | grep token >/dev/null; }

(cd "$APP_DIR" && SKIP_FETCH=1 ./deploy/deploy.sh)
curl -fsS -H 'content-type: application/json' -d '{"email":"owner@example.org","username":"owner","password":"correct horse battery","acceptTerms":true}' http://127.0.0.1:8787/v1/auth/register >/dev/null
login; GOOD="$(cat "$BACKUP_DIR/release")"; ok "old release $GOOD runs with an account"

# The documented command: fetch the new scripts first, then run them.
update() { (cd "$APP_DIR" && git fetch -q origin && git checkout -q --detach "$NEW" && ./deploy/deploy.sh "$NEW"); }

if DEPLOY_HEALTH_URL=http://127.0.0.1:8787/does-not-exist HEALTH_TIMEOUT=30 update; then fail "broken update accepted"; fi
[ "$(cat "$BACKUP_DIR/release")" = "$GOOD" ] || fail "release file changed"
[ "$(git -C "$APP_DIR" rev-parse HEAD)" = "$(git -C "$ROOT" rev-parse "$OLD^{commit}")" ] || fail "code not rolled back"
login; ok "failed update rolls back to the old release, account still works"

update
[ "$(cat "$BACKUP_DIR/release")" = "$(git -C "$APP_DIR" rev-parse --short=12 "$NEW")" ] || fail "release file not updated"
login; ok "update keeps the account"
ls "$BACKUP_DIR"/db-pre-deploy-*.dump >/dev/null; ok "backup before the update exists"
docker exec smartcode-redis-1 redis-cli ping 2>&1 | grep NOAUTH >/dev/null; ok "redis has a password after the update"
for _ in $(seq 1 30); do st="$(docker inspect -f '{{.State.Health.Status}}' smartcode-worker-1)"; [ "$st" = healthy ] && break; sleep 3; done
[ "$st" = healthy ] || fail "worker is $st"; ok "worker healthy after the update"

# Going back by hand and forward again.
"$APP_DIR/deploy/rollback.sh"
[ "$(cat "$BACKUP_DIR/release")" = "$GOOD" ] || fail "rollback.sh did not go back"
login; ok "rollback.sh returns to the old release"
update; login; ok "update after a rollback"

# A plain deploy.sh hands over to the new version of itself.
git -C "$ROOT" branch -f upgrade-test-next "$NEW" >/dev/null
C="$(git -C "$ROOT" -c user.name=ci -c user.email=ci@example.org commit-tree "$NEW^{tree}" -p "$NEW" -m "next release (test)")"
git -C "$ROOT" branch -f upgrade-test-next "$C" >/dev/null
(cd "$APP_DIR" && ./deploy/deploy.sh origin/upgrade-test-next)
[ "$(cat "$BACKUP_DIR/release")" = "${C:0:12}" ] || fail "second update not active"
login; ok "next update with deploy.sh alone"
# shellcheck disable=SC1091
. "$APP_DIR/deploy/lib.sh"; compose down -v
git -C "$ROOT" branch -D upgrade-test-next >/dev/null
ok "ALL PASSED"
