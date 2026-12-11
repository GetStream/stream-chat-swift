#!/usr/bin/env bash
# Creates the databases, runs every migration and resets DynamoDB and Valkey, like the
# backend's `make init-db` (tools/make/bootstrap/*.sh), but against the Podman containers
# from infra.sh. Deletes all local chat data. Run it after `infra.sh up`, and again after
# pulling backend changes that add migrations.

set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

die() { echo "error: $*" >&2; exit 1; }

ROOT="${STREAM_BACKEND_ROOT:-}"
[[ -n "$ROOT" && -d "$ROOT/lib/migrations" ]] || die "set STREAM_BACKEND_ROOT to the chat backend checkout"
PREFIX="${STREAM_LOCAL_PREFIX:-chat-local}"
PG="$PREFIX-postgres"
VALKEY="$PREFIX-valkey"
podman container exists "$PG" || die "$PG does not exist. Run infra.sh up first."

export APP_CONFIG_FILE="${APP_CONFIG_FILE:-$ROOT/tests/configs/test.yaml}"
CHAT_MANAGER="$ROOT/build/chat-manager"
if [[ ! -x "$CHAT_MANAGER" || "${REBUILD:-0}" == "1" ]]; then
  echo "Building chat-manager..."
  make -C "$ROOT/projects/chat-manager" build >/dev/null
fi

psql_in() { podman exec "$PG" psql -v ON_ERROR_STOP=1 -q -U chat "$@"; }

echo "Recreating the databases..."
podman exec "$PG" sh -c '
  for d in chat chat_messages config warehouse feeds; do dropdb -U chat --if-exists --force $d; done
  for d in chat chat_messages config warehouse feeds; do createdb -U chat $d; done'
psql_in chat_messages -c 'CREATE EXTENSION unaccent' \
  -c 'CREATE TEXT SEARCH CONFIGURATION unaccent_simple ( COPY = simple )' \
  -c 'ALTER TEXT SEARCH CONFIGURATION unaccent_simple ALTER MAPPING FOR hword, hword_part, word WITH unaccent, simple'

echo "Running migrations..."
log="$(mktemp)"
(
  cd "$ROOT/lib"
  "$CHAT_MANAGER" -testmode goose-migrate --db chat --no-confirm up &
  "$CHAT_MANAGER" -testmode goose-migrate --db config --no-confirm up &
  "$CHAT_MANAGER" -testmode goose-migrate --db warehouse --no-confirm up &
  "$CHAT_MANAGER" -testmode goose-migrate --db feeds --no-confirm up &
  "$CHAT_MANAGER" -testmode goose-migrate --db chat_messages --db-type pg2 --no-confirm up &
  failed=0
  for job in $(jobs -p); do wait "$job" || failed=1; done
  exit $failed
) >"$log" 2>&1 || { tail -30 "$log" >&2; die "a migration failed (full log: $log)"; }
rm -f "$log"

psql_in chat -c 'ALTER TABLE channel_members ADD COLUMN IF NOT EXISTS last_updated timestamptz, ADD COLUMN IF NOT EXISTS channel_group text, ADD COLUMN IF NOT EXISTS channel_touched_at timestamptz'
psql_in config -c "UPDATE core_site SET chat_search_backend = 'sql_v2' WHERE id = 31264" -f /pg/sql/videoregistry_fixtures.sql >/dev/null

echo "Resetting DynamoDB..."
"$CHAT_MANAGER" -testmode dynamo reset-schemas >/dev/null

echo "Flushing Valkey..."
for p in 7001 7002 7003 7004 7005 7006; do
  podman exec "$VALKEY" valkey-cli -p "$p" flushall >/dev/null 2>&1 || true
done

echo "Bootstrap done. The seeded test app is 31264; its key and secret are in tests/qa/env/local.env."
