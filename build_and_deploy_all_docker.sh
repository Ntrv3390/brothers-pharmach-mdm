#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER_DIR="${SERVER_DIR:-$ROOT_DIR/hmdm-server}"
ANDROID_DIR="${ANDROID_DIR:-$ROOT_DIR/hmdm-android}"
COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.yml}"

# Controls
FORCE_RECREATE_VOLUMES="${FORCE_RECREATE_VOLUMES:-0}"
RUN_ANDROID_APK_DEPLOY="${RUN_ANDROID_APK_DEPLOY:-0}"
RUN_DEMO_SQL="${RUN_DEMO_SQL:-0}"
DEMO_SQL_FILE="${DEMO_SQL_FILE:-insert_demo_data_h0001.sql}"

# APK deploy settings (used only when RUN_ANDROID_APK_DEPLOY=1)
APK_NAME="${APK_NAME:-brother-pharmach-mdm.apk}"
PKG_NAME="${PKG_NAME:-com.brother.pharmach.mdm.launcher}"
APK_BASE_URL="${APK_BASE_URL:-https://brothers-mdm.com/files}"

# DB settings (fallbacks match docker-compose defaults)
DB_NAME="${DB_NAME:-hmdm}"
DB_USER="${DB_USER:-hmdm}"
DB_PASSWORD="${DB_PASSWORD:-hmdm}"

if [ ! -d "$SERVER_DIR" ]; then
  echo "Error: missing server directory: $SERVER_DIR"
  exit 1
fi

if [ ! -f "$SERVER_DIR/$COMPOSE_FILE" ]; then
  echo "Error: missing compose file: $SERVER_DIR/$COMPOSE_FILE"
  exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "Error: docker is not installed or not in PATH"
  exit 1
fi

if ! docker info >/dev/null 2>&1; then
  echo "Error: docker daemon is not reachable. Start Docker Desktop first."
  exit 1
fi

# Load optional env files so script behavior matches compose defaults.
if [ -f "$ROOT_DIR/.env" ]; then
  set -a
  # shellcheck disable=SC1090
  . "$ROOT_DIR/.env"
  set +a
fi
if [ -f "$SERVER_DIR/.env" ]; then
  set -a
  # shellcheck disable=SC1090
  . "$SERVER_DIR/.env"
  set +a
fi

CLOUDFLARED_CONFIG_DIR="${CLOUDFLARED_CONFIG_DIR:-./cloudflared}"
if [[ "$CLOUDFLARED_CONFIG_DIR" = /* ]]; then
  CF_DIR="$CLOUDFLARED_CONFIG_DIR"
else
  CF_DIR="$SERVER_DIR/$CLOUDFLARED_CONFIG_DIR"
fi

if [ ! -f "$CF_DIR/config.yml" ]; then
  echo "Error: cloudflared config not found at $CF_DIR/config.yml"
  echo "Create cloudflared/config.yml and tunnel credentials JSON first."
  exit 1
fi

echo "=== Step 1/5: Build and start Docker services ==="
cd "$SERVER_DIR"

if [ "$FORCE_RECREATE_VOLUMES" = "1" ]; then
  echo "FORCE_RECREATE_VOLUMES=1: recreating volumes (this resets DB data)."
  docker compose -f "$COMPOSE_FILE" down -v
fi

docker compose -f "$COMPOSE_FILE" up -d --build

echo "=== Step 2/5: Wait for PostgreSQL, hmdm, and cloudflared ==="
wait_for_health() {
  local service_name="$1"
  local timeout_seconds="$2"
  local waited=0

  while [ "$waited" -lt "$timeout_seconds" ]; do
    local status
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$service_name" 2>/dev/null || true)"

    if [ "$status" = "healthy" ] || [ "$status" = "running" ]; then
      echo "  $service_name status: $status"
      return 0
    fi

    sleep 3
    waited=$((waited + 3))
  done

  echo "Error: timed out waiting for $service_name health/status"
  docker compose -f "$COMPOSE_FILE" ps
  return 1
}

wait_for_health hmdm-postgres 120
wait_for_health hmdm-server 180
wait_for_health hmdm-cloudflared 60

echo "=== Step 3/5: Optional Android APK build + deploy to Docker volume ==="
if [ "$RUN_ANDROID_APK_DEPLOY" = "1" ]; then
  if [ ! -d "$ANDROID_DIR" ]; then
    echo "Error: Android project directory not found: $ANDROID_DIR"
    exit 1
  fi

  pushd "$ANDROID_DIR" >/dev/null
  ./gradlew assembleRelease
  popd >/dev/null

  APK_PATH="$ANDROID_DIR/app/build/outputs/apk/opensource/release/app-opensource-release.apk"
  if [ ! -f "$APK_PATH" ]; then
    echo "Error: APK not found at $APK_PATH"
    exit 1
  fi

  if command -v python3 >/dev/null 2>&1; then
    APK_HASH="$(python3 -c "import hashlib, base64, sys; print(base64.urlsafe_b64encode(hashlib.sha256(open(sys.argv[1], 'rb').read()).digest()).decode('utf-8'))" "$APK_PATH")"
  else
    echo "Error: python3 is required for APK hash generation"
    exit 1
  fi

  docker cp "$APK_PATH" "hmdm-server:/opt/hmdm/files/$APK_NAME"

  APP_VERSION="6.31-release-$(date +%s)"
  APK_URL="$APK_BASE_URL/$APK_NAME?v=$(date +%s)"

  docker exec -e PGPASSWORD="$DB_PASSWORD" hmdm-postgres psql \
    -U "$DB_USER" \
    -d "$DB_NAME" \
    -v ON_ERROR_STOP=1 \
    -c "UPDATE applicationversions SET url = '$APK_URL', apkhash = '$APK_HASH', version = '$APP_VERSION' WHERE applicationid = (SELECT id FROM applications WHERE pkg = '$PKG_NAME' LIMIT 1);"

  echo "APK deployed and applicationversions updated."
else
  echo "Skipping APK deploy (RUN_ANDROID_APK_DEPLOY=0)."
fi

echo "=== Step 4/5: Optional demo SQL seed ==="
if [ "$RUN_DEMO_SQL" = "1" ]; then
  if [ ! -f "$SERVER_DIR/$DEMO_SQL_FILE" ]; then
    echo "Error: demo SQL file not found: $SERVER_DIR/$DEMO_SQL_FILE"
    exit 1
  fi

  docker exec -i -e PGPASSWORD="$DB_PASSWORD" hmdm-postgres psql \
    -U "$DB_USER" \
    -d "$DB_NAME" \
    -v ON_ERROR_STOP=1 < "$SERVER_DIR/$DEMO_SQL_FILE"

  echo "Applied demo SQL: $DEMO_SQL_FILE"
else
  echo "Skipping demo SQL (RUN_DEMO_SQL=0)."
fi

echo "=== Step 5/5: Final status ==="
docker compose -f "$COMPOSE_FILE" ps

echo "Done. Docker deployment workflow completed."
