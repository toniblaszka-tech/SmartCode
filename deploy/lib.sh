# shellcheck shell=bash
# Shared settings for the SmartCode server scripts (sourced, not executed).
APP_DIR="${APP_DIR:-/opt/smartcode}"
SMARTCODE_ENV_FILE="${SMARTCODE_ENV_FILE:-/etc/smartcode/.env}"
SMARTCODE_DATA_DIR="${SMARTCODE_DATA_DIR:-/var/lib/smartcode}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/smartcode}"
STATE_DIR="${STATE_DIR:-$BACKUP_DIR}"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:8787/healthz}"
export SMARTCODE_ENV_FILE SMARTCODE_DATA_DIR
SMARTCODE_STATUS_DIR="${SMARTCODE_STATUS_DIR:-/var/lib/smartcode-status}"
export SMARTCODE_STATUS_DIR

env_value() { grep -E "^$1=" "$SMARTCODE_ENV_FILE" 2>/dev/null | tail -1 | cut -d= -f2- ; }

# Password of the internal queue (Redis). Created once; the deploy user cannot write /etc/smartcode/.env,
# so it lives in its own file (600) unless REDIS_PASSWORD is set there.
redis_password() {
  local v f="$STATE_DIR/redis-password"
  v="$(env_value REDIS_PASSWORD)"
  if [ -z "$v" ]; then
    mkdir -p "$STATE_DIR"
    [ -s "$f" ] || (umask 077; openssl rand -hex 24 > "$f")
    v="$(cat "$f")"
  fi
  printf '%s' "$v"
}

profiles() {
  local p=()
  [ -n "$(env_value API_DOMAIN)" ] && p+=(--profile https)
  [ "$(env_value BLENDER_ON_VPS)" = "true" ] && p+=(--profile blender)
  [ "${#p[@]}" -gt 0 ] && printf '%s\n' "${p[@]}"
  return 0
}

compose() {
  local args=() line
  # Only non-empty lines: an empty argument would become `docker compose ""` (unknown command).
  while IFS= read -r line; do [ -n "$line" ] && args+=("$line"); done < <(profiles)
  REDIS_PASSWORD="$(redis_password)" docker compose -p smartcode -f "$APP_DIR/deploy/docker-compose.prod.yml" --env-file "$SMARTCODE_ENV_FILE" "${args[@]}" "$@"
}

# Healthy = three answers in a row, 3 s apart (a container in a restart loop can answer once by chance).
wait_healthy() {
  local timeout="${1:-120}" t=0 ok=0
  while [ "$ok" -lt 3 ]; do
    if curl -fsS --max-time 5 "$HEALTH_URL" >/dev/null 2>&1; then ok=$((ok + 1)); else ok=0; fi
    [ "$ok" -ge 3 ] && break
    t=$((t + 3)); [ "$t" -ge "$timeout" ] && return 1; sleep 3
  done
}

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
