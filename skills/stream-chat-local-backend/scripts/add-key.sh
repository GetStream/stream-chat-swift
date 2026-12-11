#!/usr/bin/env bash
# Lets a demo app sign in to the local backend with its own API key and its built-in user tokens.
#
#   add-key.sh <api-key> [<api-key> ...]
#
# Adds each key to the seeded test app (31264) with that app's secret, and turns on development
# mode with auth checks disabled, so tokens signed for the real Stream app (the demo apps' built-in
# users) are accepted without a valid signature. Local only. Run again after bootstrap.sh.

set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

[[ $# -gt 0 ]] || { echo "usage: $0 <api-key> [<api-key> ...]" >&2; exit 2; }
PG="${STREAM_LOCAL_PREFIX:-chat-local}-postgres"
APP_ID="${STREAM_LOCAL_APP_ID:-31264}"

for key in "$@"; do
  [[ "$key" =~ ^[a-z0-9]{6,30}$ ]] || { echo "error: '$key' does not look like an API key" >&2; exit 2; }
  podman exec "$PG" psql -v ON_ERROR_STOP=1 -q -U chat config -c "
    INSERT INTO core_api_access (updated_at, created_at, site_id, key, signed, secret)
    SELECT now(), now(), site_id, '$key', signed, secret FROM core_api_access
    WHERE site_id = $APP_ID AND deleted_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM core_api_access WHERE key = '$key')
    ORDER BY id LIMIT 1;"
  echo "Key $key -> app $APP_ID"
done
podman exec "$PG" psql -v ON_ERROR_STOP=1 -q -U chat config -c \
  "UPDATE core_site SET development_mode = true, chat_disable_auth = true WHERE id = $APP_ID;"
echo "App $APP_ID: development mode on, auth checks off."
