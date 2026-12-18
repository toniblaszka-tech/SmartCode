#!/usr/bin/env bash
# SmartCode – restore a database backup (asks for confirmation; makes a safety backup first).
#   restore.sh /var/backups/smartcode/db-daily-YYYYmmdd-HHMMSS.dump [--yes]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
DUMP="${1:?Pfad zur .dump-Datei angeben}"
[ -s "$DUMP" ] || { echo "Datei nicht gefunden: $DUMP"; exit 1; }
if [ "${2:-}" != "--yes" ]; then
  printf 'Die aktuelle Datenbank wird durch %s ersetzt (vorher wird sie gesichert). Fortfahren? [ja/nein] ' "$(basename "$DUMP")"
  read -r a; [ "$a" = ja ] || { echo "abgebrochen"; exit 1; }
fi
"$HERE/backup.sh" pre-restore
compose stop api worker >/dev/null 2>&1 || true
compose exec -T postgres pg_restore -U smartcode -d smartcode --clean --if-exists --no-owner < "$DUMP"
compose start api worker >/dev/null
wait_healthy 120 && log "Wiederhergestellt aus $(basename "$DUMP")" || { log "API nach Wiederherstellung nicht gesund"; exit 1; }
