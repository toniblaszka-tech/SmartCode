#!/usr/bin/env bash
# SmartCode - proves that the newest backup can really be restored (weekly timer; safe while running).
# Restores into a separate, empty database next to the live one, compares it and removes it again.
# The live database is only read.
#   restore-test.sh [dump]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
DUMP="${1:-$(find "$BACKUP_DIR" -maxdepth 1 -name 'db-*.dump' -printf '%T@ %p\n' | sort -rn | head -1 | cut -d' ' -f2-)}"
RESULT="$BACKUP_DIR/restore-test.json"
DB=smartcode_restore_test
psql_in() { compose exec -T postgres psql -U smartcode -d "$1" -qAtX -v ON_ERROR_STOP=1 -c "$2"; }
finish() { compose exec -T postgres dropdb -U smartcode --if-exists --force "$DB" >/dev/null 2>&1 || true; }
fail() { printf '{"at":"%s","ok":false,"detail":"%s"}\n' "$(date -Iseconds)" "$1" > "$RESULT"; log "FEHLER: $1"; exit 1; }
trap finish EXIT
[ -s "$DUMP" ] || fail "kein Backup gefunden"
SUMS="$BACKUP_DIR/SHA256-$(basename "$DUMP" .dump | sed 's/^db-//').txt"
if [ -s "$SUMS" ]; then grep -F "$(basename "$DUMP")" "$SUMS" | sha256sum -c --status || fail "Prüfsumme stimmt nicht"; fi
finish
compose exec -T postgres createdb -U smartcode "$DB"
compose exec -T postgres pg_restore -U smartcode -d "$DB" --no-owner --exit-on-error < "$DUMP" || fail "Wiederherstellung abgebrochen"
TABLES="$(psql_in "$DB" "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public'")"
USERS="$(psql_in "$DB" "SELECT count(*) FROM users")"
MIG="$(psql_in "$DB" "SELECT count(*) FROM schema_migrations")"
[ "$TABLES" -ge 10 ] && [ "$MIG" -ge 1 ] || fail "wiederhergestellte Datenbank ist unvollständig"
printf '{"at":"%s","ok":true,"dump":"%s","tables":%s,"accounts":%s}\n' "$(date -Iseconds)" "$(basename "$DUMP")" "$TABLES" "$USERS" > "$RESULT"
log "Wiederherstellung geprüft: $(basename "$DUMP") - $TABLES Tabellen, $USERS Konten"
