#!/usr/bin/env bash
# SmartCode – go back to the release before the current one (images are kept by deploy.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
PREV="$(cat "$STATE_DIR/release-previous" 2>/dev/null || true)"
[ -n "$PREV" ] || { echo "Kein vorheriges Release bekannt."; exit 1; }
docker image inspect "smartcode-backend:$PREV" >/dev/null 2>&1 || { echo "Image $PREV nicht mehr vorhanden."; exit 1; }
log "Rollback auf $PREV"
# The container settings belong to the release (its name is its commit).
git -C "$APP_DIR" checkout -q --detach "$PREV"
RELEASE="$PREV" compose up -d --no-build --remove-orphans
wait_healthy 120 && { cp "$STATE_DIR/release" "$STATE_DIR/release-previous" 2>/dev/null || true; echo "$PREV" > "$STATE_DIR/release"; git -C "$APP_DIR" rev-parse HEAD > "$STATE_DIR/release-commit"; log "läuft"; } || { log "nicht gesund"; exit 1; }
