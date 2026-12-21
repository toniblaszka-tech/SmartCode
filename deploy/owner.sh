#!/usr/bin/env bash
# Owner of this SmartCode server. Since the closed beta the owner is activated with a one-time code:
#
#   /opt/smartcode/deploy/owner.sh                  creates the code (only while there is no owner)
#   /opt/smartcode/deploy/owner.sh recover <e-mail> moves the owner role to another account (recovery)
#
# In the app: Einstellungen > Konto > Aktivierungscode einlösen.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "${1:-}" = "recover" ]; then
  shift
  exec "$HERE/smartcode" owner-recover "$@"
fi
exec "$HERE/smartcode" owner-code
