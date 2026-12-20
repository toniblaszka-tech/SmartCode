#!/usr/bin/env bash
# SmartCode – database + file backup (daily via systemd timer; also before every deploy).
#   backup.sh [label]       keeps 14 daily and 5 pre-deploy backups
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
LABEL="${1:-daily}"
STAMP="$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP_DIR"
umask 077
DB="$BACKUP_DIR/db-$LABEL-$STAMP.dump"
compose exec -T postgres pg_dump -U smartcode -d smartcode -Fc > "$DB.part"
mv "$DB.part" "$DB"
# Verify the dump is readable before calling it a backup.
compose exec -T postgres pg_restore --list < "$DB" > /dev/null
FILES="$BACKUP_DIR/files-$LABEL-$STAMP.tar.gz"
if [ -d "$SMARTCODE_DATA_DIR" ]; then
  tar -C "$SMARTCODE_DATA_DIR" --exclude='./blender/*/tmp' --exclude='./users' --exclude='./keys/vault.json' -czf "$FILES.part" . 2>/dev/null || true
  [ -s "$FILES.part" ] && mv "$FILES.part" "$FILES" || rm -f "$FILES.part"
fi
sha256sum "$DB" ${FILES:+$( [ -f "$FILES" ] && echo "$FILES")} > "$BACKUP_DIR/SHA256-$LABEL-$STAMP.txt"
keep=$([ "$LABEL" = daily ] && echo 14 || echo 5)
for kind in db files SHA256; do
  ls -1t "$BACKUP_DIR"/"$kind"-"$LABEL"-* 2>/dev/null | tail -n +"$((keep + 1))" | xargs -r rm -f
done
log "Backup fertig: $(basename "$DB") ($(du -h "$DB" | cut -f1))"
date -Iseconds > "$BACKUP_DIR/last-success"
