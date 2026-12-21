#!/usr/bin/env bash
# Server Connect: lets SmartCode log in to THIS server with the key SmartCode generated for it.
# Adds the public key of a server you added in the app ("SmartCode key") to a local user's
# ~/.ssh/authorized_keys – after showing it and asking for confirmation. Nothing else is changed.
#
#   sudo /opt/smartcode/deploy/authorize-key.sh            # newest SmartCode key, its SSH user
#   sudo /opt/smartcode/deploy/authorize-key.sh <server-id>
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=deploy/lib.sh
. "$HERE/lib.sh"

[ "$(id -u)" -eq 0 ] || { echo "Bitte mit root bzw. sudo ausführen."; exit 1; }
ID="${1:-}"
if [ -n "$ID" ] && ! [[ "$ID" =~ ^[0-9a-fA-F-]{36}$ ]]; then echo "Ungültige Server-ID."; exit 1; fi

WHERE="auth_method = 'generated' AND public_key IS NOT NULL"
[ -n "$ID" ] && WHERE="$WHERE AND id = '$ID'"
ROW="$(compose exec -T postgres psql -U smartcode -d smartcode -At -F '|' \
  -c "SELECT id, name, username, public_key FROM servers WHERE $WHERE ORDER BY created_at DESC LIMIT 1")"
[ -n "$ROW" ] || { echo "Kein SmartCode-Schlüssel gefunden. Lege den Server zuerst in der App mit der Option SmartCode-Schlüssel an."; exit 1; }

IFS='|' read -r SID NAME USERNAME PUBKEY <<<"$ROW"
[[ "$PUBKEY" =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+\ [A-Za-z0-9@._-]+$ ]] || { echo "Unerwartetes Schlüsselformat – abgebrochen."; exit 1; }
id "$USERNAME" >/dev/null 2>&1 || { echo "Den Benutzer $USERNAME gibt es auf diesem Server nicht."; exit 1; }

HOME_DIR="$(getent passwd "$USERNAME" | cut -d: -f6)"
FILE="$HOME_DIR/.ssh/authorized_keys"
echo "Server in der App: $NAME ($SID)"
echo "Benutzer:          $USERNAME"
echo "Schlüssel:         $(printf '%s\n' "$PUBKEY" | ssh-keygen -lf - 2>/dev/null || echo "$PUBKEY")"
if grep -qF "$PUBKEY" "$FILE" 2>/dev/null; then echo "Der Schlüssel ist bereits eingetragen."; exit 0; fi
read -r -p "Diesen Schlüssel für $USERNAME erlauben? (ja/nein) " ANSWER
[ "$ANSWER" = "ja" ] || { echo "Abgebrochen – nichts geändert."; exit 0; }

install -d -m 700 -o "$USERNAME" -g "$(id -gn "$USERNAME")" "$HOME_DIR/.ssh"
touch "$FILE"
printf '%s\n' "$PUBKEY" >> "$FILE"
chown "$USERNAME":"$(id -gn "$USERNAME")" "$FILE"
chmod 600 "$FILE"
echo "Eingetragen. Teste jetzt in der App die Verbindung."
