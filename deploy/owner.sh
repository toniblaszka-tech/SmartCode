#!/usr/bin/env bash
# Sets who owns this SmartCode server (may set up sign-in providers in the app).
# Lists the confirmed accounts with a number; you type the number and confirm. Nothing else changes.
#
#   /opt/smartcode/deploy/owner.sh      (as smartcode – right after a deploy – or as root)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=deploy/lib.sh
. "$HERE/lib.sh"

# Needs access to the database container (root or a member of the docker group, like the smartcode user).
docker info >/dev/null 2>&1 || { echo "Kein Zugriff auf Docker – bitte als smartcode oder root ausführen."; exit 1; }
psql_q() { compose exec -T postgres psql -U smartcode -d smartcode -At -F '|' -c "$1"; }

mapfile -t ROWS < <(psql_q "SELECT id, email, username, to_char(created_at, 'YYYY-MM-DD') FROM users WHERE email_verified_at IS NOT NULL ORDER BY created_at LIMIT 30")
[ "${#ROWS[@]}" -gt 0 ] || { echo "Keine bestätigten Konten gefunden."; exit 1; }
CURRENT="$(psql_q "SELECT value FROM system_settings WHERE name = 'owner_user_id'" 2>/dev/null || true)"

echo "Bestätigte Konten:"
i=1
for r in "${ROWS[@]}"; do
  IFS='|' read -r UID_ EMAIL NAME CREATED <<<"$r"
  MARK=""; [ "$UID_" = "$CURRENT" ] && MARK="  (Inhaber)"
  printf '  %2d) %s  %s  seit %s%s\n' "$i" "$EMAIL" "$NAME" "$CREATED" "$MARK"
  i=$((i + 1))
done
read -r -p "Nummer des Inhaber-Kontos: " N
[[ "$N" =~ ^[0-9]+$ ]] && [ "$N" -ge 1 ] && [ "$N" -le "${#ROWS[@]}" ] || { echo "Ungültige Nummer – nichts geändert."; exit 1; }
IFS='|' read -r UID_ EMAIL _ _ <<<"${ROWS[$((N - 1))]}"
read -r -p "$EMAIL als Inhaber festlegen? (ja/nein) " ANSWER
[ "$ANSWER" = "ja" ] || { echo "Abgebrochen – nichts geändert."; exit 0; }
[[ "$UID_" =~ ^[0-9a-f-]{36}$ ]] || { echo "Unerwartete Konto-ID – abgebrochen."; exit 1; }
psql_q "INSERT INTO system_settings (name, value) VALUES ('owner_user_id', '$UID_') ON CONFLICT (name) DO UPDATE SET value = EXCLUDED.value, updated_at = now()" >/dev/null
echo "Fertig: $EMAIL ist Inhaber. In der App unter Verknüpfungen erscheint jetzt der Punkt Anmeldeanbieter einrichten."
