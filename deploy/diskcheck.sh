#!/usr/bin/env bash
# SmartCode – warns (system log + status file) when the disk is filling up; prunes old build cache.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
USED="$(df --output=pcent / | tail -1 | tr -dc '0-9')"
STATUS="$BACKUP_DIR/disk-status"
if [ "$USED" -ge "${DISK_WARN_PERCENT:-85}" ]; then
  logger -t smartcode -p user.warning "Speicherplatz zu ${USED}% belegt"
  docker builder prune -f --filter 'until=168h' >/dev/null 2>&1 || true
  echo "warning $USED $(date -Iseconds)" > "$STATUS"
else
  echo "ok $USED $(date -Iseconds)" > "$STATUS"
fi
