#!/usr/bin/env bash
# SmartCode - one encrypted file with everything needed to rebuild the server elsewhere: newest database
# backup, files, configuration (.env) and the vault keys. Run as root; asks for a passphrase (not shown).
#   backup-export.sh                 creates /root/smartcode-export-DATE.tar.gpg
#   backup-export.sh open FILE DIR   decrypts and unpacks it into DIR
# Encryption: GnuPG, AES-256 with integrity protection, key from the passphrase (S2K SHA-512, 65 million rounds).
# WITHOUT THE PASSPHRASE THE FILE IS WORTHLESS. Copy it off the server (another machine or cloud storage).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
[ "$(id -u)" = 0 ] || { echo "Bitte als root ausführen."; exit 1; }
command -v gpg >/dev/null || { echo "gpg fehlt: apt-get install -y gnupg"; exit 1; }
ask() { if [ -n "${EXPORT_PASSPHRASE:-}" ]; then P="$EXPORT_PASSPHRASE"; else read -r -s -p "$1" P; echo; fi; }
GPG=(gpg --batch --yes --quiet --pinentry-mode loopback --passphrase-fd 3)

if [ "${1:-}" = open ]; then
  FILE="${2:?Datei angeben}"; DIR="${3:?Zielordner angeben}"
  ask "Passphrase: "
  install -d -m 700 "$DIR"
  "${GPG[@]}" --decrypt "$FILE" 3<<<"$P" | tar -x -C "$DIR"
  echo "Entpackt nach $DIR. Datenbank: deploy/restore.sh $DIR/db.dump"
  exit 0
fi

ask "Neue Passphrase (mindestens 14 Zeichen, gut aufbewahren): "; ONE="$P"
[ "${#ONE}" -ge 14 ] || { echo "Zu kurz."; exit 1; }
ask "Passphrase wiederholen: "; [ "$P" = "$ONE" ] || { echo "Stimmt nicht überein."; exit 1; }
T="$(mktemp -d)"; chmod 700 "$T"; trap 'rm -rf "$T"' EXIT
DUMP="$(find "$BACKUP_DIR" -maxdepth 1 -name 'db-*.dump' -printf '%T@ %p\n' | sort -rn | head -1 | cut -d' ' -f2-)"
[ -s "$DUMP" ] || { echo "Noch kein Backup vorhanden."; exit 1; }
cp "$DUMP" "$T/db.dump"
FILES="${DUMP%.dump}.tar.gz"; FILES="${FILES/\/db-/\/files-}"; [ ! -s "$FILES" ] || cp "$FILES" "$T/files.tar.gz"
cp "$SMARTCODE_ENV_FILE" "$T/env"
[ ! -s "$STATE_DIR/redis-password" ] || cp "$STATE_DIR/redis-password" "$T/redis-password"
[ ! -d "$SMARTCODE_DATA_DIR/keys" ] || cp -R "$SMARTCODE_DATA_DIR/keys" "$T/keys"
(cd "$T" && find . -type f ! -name SHA256SUMS -exec sha256sum {} + > SHA256SUMS)
OUT="${EXPORT_DIR:-/root}/smartcode-export-$(date +%Y%m%d-%H%M).tar.gpg"
umask 077
tar -c -C "$T" . | "${GPG[@]}" --symmetric --cipher-algo AES256 --s2k-digest-algo SHA512 --s2k-count 65011712 -o "$OUT" 3<<<"$ONE"
# Never trust an export that was not opened again.
"${GPG[@]}" --decrypt "$OUT" 3<<<"$ONE" | tar -x -O ./SHA256SUMS | cmp -s - "$T/SHA256SUMS" || { rm -f "$OUT"; echo "Prüfung fehlgeschlagen."; exit 1; }
date -Iseconds > "$STATE_DIR/last-export"
echo "Fertig und geprüft: $OUT ($(du -h "$OUT" | cut -f1))"
