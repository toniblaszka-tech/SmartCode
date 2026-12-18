#!/usr/bin/env bash
# SmartCode – short server status for the deploy user.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
echo "Release:   $(cat "$STATE_DIR/release" 2>/dev/null || echo –)"
echo "Health:    $(curl -fsS --max-time 5 "$HEALTH_URL" 2>/dev/null || echo 'nicht erreichbar')"
echo "Backup:    $(cat "$BACKUP_DIR/last-success" 2>/dev/null || echo 'noch keins')"
echo "Disk:      $(cat "$BACKUP_DIR/disk-status" 2>/dev/null || df -h / | awk 'NR==2{print $5}')"
echo "HTTPS:     $(env_value API_DOMAIN | sed 's/^$/noch nicht eingerichtet/')"
compose ps --format 'table {{.Service}}\t{{.Status}}'
