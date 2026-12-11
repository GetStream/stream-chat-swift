#!/usr/bin/env bash
# Launches a Debug build of an iOS demo app in the simulator, pointed at the local backend.
#
#   ios-launch.sh --app <path/to/App.app> [--udid <UDID>] [--port 3031] [--reinstall]
#
# Uses the SDK's DEBUG-only mock server switch (BaseURL.swift): with the USE_MOCK_SERVER launch
# argument, REST goes to $MOCK_SERVER_HTTP_HOST:$MOCK_SERVER_PORT and the WebSocket to
# $MOCK_SERVER_WEBSOCKET_HOST:$MOCK_SERVER_PORT. No code change in the app.
# --reinstall deletes the app's data first (its offline cache and signed-in user), which you need
# the first time: the cache from the real backend would otherwise show next to local data.

set -euo pipefail

APP="" UDID="" PORT=3031 REINSTALL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --app) APP="$2"; shift 2 ;;
    --udid) UDID="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    --reinstall) REINSTALL=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[[ -d "$APP" ]] || { echo "error: --app must be a built .app (Debug, simulator)" >&2; exit 2; }
if [[ -z "$UDID" ]]; then
  UDID="$(xcrun simctl list devices booted | grep -oE '[0-9A-F-]{36}' | head -1)"
  [[ -n "$UDID" ]] || { echo "error: no booted simulator; boot one or pass --udid" >&2; exit 1; }
fi
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")"

nc -z 127.0.0.1 "$PORT" 2>/dev/null || echo "warning: nothing listens on 127.0.0.1:$PORT yet (start proxy.py)" >&2

xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
if [[ $REINSTALL -eq 1 ]]; then
  xcrun simctl uninstall "$UDID" "$BUNDLE_ID" 2>/dev/null || true
fi
xcrun simctl install "$UDID" "$APP"

# 127.0.0.1, not localhost: localhost tries IPv6 first and the server listens on IPv4 only.
SIMCTL_CHILD_MOCK_SERVER_HTTP_HOST="http://127.0.0.1" \
SIMCTL_CHILD_MOCK_SERVER_WEBSOCKET_HOST="ws://127.0.0.1" \
SIMCTL_CHILD_MOCK_SERVER_PORT="$PORT" \
  xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE_ID" USE_MOCK_SERVER
echo "Launched $BUNDLE_ID on $UDID against http://127.0.0.1:$PORT"
