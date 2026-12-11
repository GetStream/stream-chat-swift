#!/usr/bin/env bash
# Builds and runs the combined chat server (API on 3030, WebSocket on 8800, task worker) in the
# foreground, like `make -C projects/combined run`. Run it in the background or its own terminal.
#
#   SKIP_BUILD=1 server.sh     run the last build without rebuilding

set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin:$PATH"

ROOT="${STREAM_BACKEND_ROOT:-}"
[[ -n "$ROOT" && -d "$ROOT/projects/combined" ]] || { echo "error: set STREAM_BACKEND_ROOT to the chat backend checkout" >&2; exit 1; }

if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
  echo "Building the combined server..."
  make -C "$ROOT/projects/combined" build >/dev/null
fi

for port in 3030 8800; do
  if nc -z 127.0.0.1 "$port" 2>/dev/null; then
    echo "error: port $port is already in use; a chat server may already be running" >&2
    exit 1
  fi
done

cd "$ROOT"
export APP_CONFIG_FILE="${APP_CONFIG_FILE:-$ROOT/tests/configs/test.yaml}"
export CHAT_HISTORY_WINDOW_POLICY="${CHAT_HISTORY_WINDOW_POLICY:-$(cat tests/configs/profiles/history-window-qa.json)}"
echo "Starting: API http://127.0.0.1:3030, WebSocket ws://127.0.0.1:8800"
exec ./build/combined -testmode -with-websocket -with-task-worker
