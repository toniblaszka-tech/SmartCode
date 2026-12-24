#!/usr/bin/env bash
# SmartCode – update with automatic rollback. Run as the deploy user:
#   deploy.sh [git-ref]     default: origin/main
# Steps: database backup → fetch code → build → start → health check → keep or roll back.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
REF="${1:-origin/main}"
cd "$APP_DIR"
mkdir -p "$STATE_DIR"
PREV="$(cat "$STATE_DIR/release" 2>/dev/null || true)"
PREV_COMMIT="${DEPLOY_PREV_COMMIT:-$(cat "$STATE_DIR/release-commit" 2>/dev/null || git rev-parse HEAD)}"

if [ -z "${DEPLOY_PREV_COMMIT:-}" ] && [ -n "$PREV" ] && grep -qx postgres <<<"$(compose ps --status running --services 2>/dev/null)"; then
  log "Sicherung vor dem Update"
  "$HERE/backup.sh" pre-deploy
fi

if [ "${SKIP_FETCH:-0}" != 1 ]; then
  log "Code holen: $REF"
  git fetch -q --tags origin
  BEFORE="$(git rev-parse HEAD)"
  git checkout -q --detach "$REF"
  # The new release may need its own version of these scripts: go on with that one (backup is already done).
  if [ "$(git rev-parse HEAD)" != "$BEFORE" ] && [ -z "${DEPLOY_PREV_COMMIT:-}" ]; then
    DEPLOY_PREV_COMMIT="$PREV_COMMIT" exec "$APP_DIR/deploy/deploy.sh" "$REF"
  fi
fi
REL="$(git rev-parse --short=12 HEAD)"
export RELEASE="$REL"

log "Baue Release $REL"
compose build --pull

# The Blender worker only gets its own folder; it must belong to the container user.
if [ "$(env_value BLENDER_ON_VPS)" = "true" ]; then
  docker run --rm --user 1000:1000 --network none --entrypoint mkdir -v "$SMARTCODE_DATA_DIR:/d" "smartcode-backend:$REL" -p /d/blender
fi

log "Starte Release $REL"
compose up -d --remove-orphans
if HEALTH_URL="${DEPLOY_HEALTH_URL:-$HEALTH_URL}" wait_healthy "${HEALTH_TIMEOUT:-120}"; then
  echo "$REL" > "$STATE_DIR/release"
  git rev-parse HEAD > "$STATE_DIR/release-commit"
  [ -n "$PREV" ] && [ "$PREV" != "$REL" ] && echo "$PREV" > "$STATE_DIR/release-previous"
  log "Release $REL läuft und ist gesund"
  # Public key for the encrypted resources of the app: goes into Protected/resource-key.json (not a secret).
  K="$(compose exec -T api node dist/cli/resourceKey.js 2>/dev/null || true)"
  [ -z "$K" ] || log "App-Schlüssel (öffentlich): $K"
  # Keep the last three backend images for rollbacks.
  docker images smartcode-backend --format '{{.Tag}}' | grep -vx latest | tail -n +4 | while read -r tag; do
    [ "$tag" = "$REL" ] || [ "$tag" = "$PREV" ] || docker rmi "smartcode-backend:$tag" >/dev/null 2>&1 || true
  done
  exit 0
fi

log "FEHLER: Release $REL wurde nicht gesund"
compose logs --tail 60 api worker 2>&1 | sed 's/^/   /' || true
if [ -n "$PREV" ]; then
  log "Rollback auf $PREV"
  git checkout -q --detach "$PREV_COMMIT" || true
  RELEASE="$PREV" compose up -d --no-build --remove-orphans
  if wait_healthy 120; then log "Rollback erfolgreich – $PREV läuft wieder"; else log "Rollback NICHT gesund – bitte prüfen"; fi
fi
exit 1
