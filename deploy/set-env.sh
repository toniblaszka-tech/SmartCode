#!/usr/bin/env bash
# SmartCode – set one value in /etc/smartcode/.env (run as root). Secrets are typed in hidden,
# so they never land in the shell history or in a chat.
#   set-env.sh API_DOMAIN api.example.com
#   set-env.sh MAIL_API_KEY            (asks for the value without showing it)
set -euo pipefail
FILE="${SMARTCODE_ENV_FILE:-/etc/smartcode/.env}"
KEY="${1:?Name angeben, z. B. API_DOMAIN}"
[[ "$KEY" =~ ^[A-Z][A-Z0-9_]*$ ]] || { echo "Ungültiger Name: $KEY"; exit 1; }
if [ $# -ge 2 ]; then VALUE="$2"; else read -r -s -p "Wert für $KEY (wird nicht angezeigt): " VALUE; echo; fi
[[ "$VALUE" != *$'\n'* ]] || { echo "Zeilenumbrüche sind nicht erlaubt"; exit 1; }
tmp="$(mktemp "$FILE.XXXX")"
grep -v -E "^${KEY}=" "$FILE" > "$tmp" || true
printf '%s=%s\n' "$KEY" "$VALUE" >> "$tmp"
chmod --reference="$FILE" "$tmp"; chown --reference="$FILE" "$tmp"
mv "$tmp" "$FILE"
case "$KEY" in *KEY*|*SECRET*|*PASSWORD*|*TOKEN*|SMTP_URL) shown="(${#VALUE} Zeichen, verborgen)";; *) shown="$VALUE";; esac
echo "$KEY gesetzt: $shown – wirksam nach: sudo -iu smartcode /opt/smartcode/deploy/deploy.sh"
