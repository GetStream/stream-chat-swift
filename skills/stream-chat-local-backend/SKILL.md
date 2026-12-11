---
name: stream-chat-local-backend
description: Run Stream's chat Go backend (the GetStream/chat monorepo) on this Mac with Podman instead of Docker, seed it with demo data, and point the iOS demo apps (stream-chat-swift DemoApp, stream-chat-swiftui DemoAppSwiftUI) in the simulator at it. Use when asked to run the chat backend locally, test an iOS SDK feature against a backend branch that isn't deployed yet, try a new or changed endpoint end to end, set up Podman for the backend, or use the demo app against localhost.
---

# Stream Chat backend locally, with the iOS demo app

## Overview

Use this skill to test an iOS SDK change against a backend you run yourself, for
example a backend branch with an endpoint that isn't deployed yet. The end state:

- Postgres, a Valkey cluster and DynamoDB Local running in Podman
- the combined chat server (API, WebSocket and task worker) running from the
  backend checkout
- a small proxy giving the SDK one address for both REST and the WebSocket
- a demo app in the simulator signed in as a built-in demo user, talking only to
  the local server, with seeded channels and messages

## Portability

Keep this skill portable across Claude and Cursor:
- `SKILL.md` is the workflow contract. The scripts in `scripts/` do the
  mechanical parts and need only `bash`, `podman`, `go`/`make` (for the
  backend build), `python3` and `xcrun`. Paths like `scripts/infra.sh` are
  relative to this skill's folder (`skills/stream-chat-local-backend/` in the
  stream-chat-swift repo), not the repo root: run them by their full path.
- The skill lives in `skills/`; `.claude/skills/` and `.cursor/skills/` link to
  it, so both tools load the same files.
- Long-running processes (the server, the proxy) must run in the background or
  in their own terminal: use the host's background command support, or ask the
  user to open a terminal.
- Drive the simulator with whatever the host offers (Claude's iOS Simulator
  tool, `idb`, `axe`, or the user's hands). `scripts/ios-launch.sh` only needs
  `xcrun simctl`.

## Rules

- **Never sign in with real credentials.** Use the demo apps' built-in users.
  Their tokens are accepted locally only because `add-key.sh` turns off auth
  checks on the local test app.
- **Stop only what you started**, by its task or process id.
- **Don't change the backend checkout** (no `.env`, no edits, no commits).
  Everything here works from a clean checkout and lives in containers and in
  this skill's scripts.
- The local app's secret is a public test value from the backend repo
  (`tests/qa/env/local.env`), but still read it from there instead of pasting it
  into chat.
- Running the demo app against the local server replaces its signed-in user and
  offline cache. Say so before reinstalling an app the user is using.

## Inputs

Find these yourself; ask only when you can't:

- **Backend checkout:** the folder with `projects/combined` and `lib/migrations`
  (the private `GetStream/chat` repo, usually at `../chat` next to this one, as
  `Scripts/openapi_generate.sh` expects, or a worktree for the branch under
  test). Export it as `STREAM_BACKEND_ROOT`.
- **Demo app and its API key:** a Debug simulator build.
  - UIKit: scheme `DemoApp` in this repo. Its key is `apiKeyString` in
    `DemoApp/Shared/DemoUsers.swift`: `zcgvnykxsfm8` unless `CUSTOM_API_KEY`
    is set.
  - SwiftUI: scheme `DemoAppSwiftUI` in `stream-chat-swiftui`, key
    `apiKeyString` in `DemoAppSwiftUI/DemoUser.swift` (also `zcgvnykxsfm8`).
- **Simulator:** a booted one, or the one the host's simulator tool gives you.

## Workflow

### 1. Install and start the services

```bash
brew install podman          # once; podman-compose is not needed
export STREAM_BACKEND_ROOT=/path/to/chat
scripts/infra.sh up
```

`infra.sh up` creates the Podman machine on first run (6 CPUs, 8 GB, 40 GB
disk), then starts three containers named `chat-local-*`:

| Service | Ports | Note |
|---|---|---|
| Postgres 18.2 | 5432 and 5433 | 5433 is the read replica in `tests/configs/test.yaml`; the same database is published on both |
| Valkey 8.1 cluster | 7001-7006 | six nodes in one container |
| DynamoDB Local | 8001 | |

It uses only public images. The backend's own `make docker-up` needs the
`docker` CLI, a GitHub Container Registry login for its Valkey image and a
GitHub token to build its link preview service, none of which the server needs
to run. If a port is taken (a Homebrew Postgres, Docker Desktop), the script
names the process; stop it and run `up` again.

### 2. Create the databases

```bash
scripts/bootstrap.sh
```

Same steps as the backend's `make init-db`: recreates the five databases, runs
every migration with `build/chat-manager` (built on first run; `REBUILD=1` to
rebuild after pulling), resets DynamoDB and flushes Valkey. It deletes all local
chat data. The migrations seed a test app, id `31264`, whose key and secret are
`CHAT_QA_DEFAULT_APP_KEY` and `CHAT_QA_DEFAULT_APP_SECRET` in
`$STREAM_BACKEND_ROOT/tests/qa/env/local.env`.

### 3. Let the demo app's key and users in

```bash
scripts/add-key.sh zcgvnykxsfm8           # the demo apps' default key
```

Adds the demo app's API key to app `31264` and turns on development mode with
auth checks off, so the demo users' tokens (signed for the real Stream app) are
accepted. Run it again after every `bootstrap.sh`.

### 4. Run the server and the proxy

Both run in the foreground: start each in the background or its own terminal,
and keep their logs.

```bash
scripts/server.sh > server.log 2>&1        # builds, then serves 3030 (API) and 8800 (WebSocket)
python3 scripts/proxy.py > proxy.log 2>&1  # 127.0.0.1:3031 -> 8800 for WebSocket, 3030 for the rest
```

The server is ready when port 3030 and 8800 answer (about 5 s after the build).
The proxy exists because the server splits REST (3030) and the WebSocket (8800,
where REST requests with a body fail with `max payload size of 0B exceeded`),
while the SDK takes one host and port for both. Its log prints one line per
connection, `api` or `ws`, which is a quick way to see what the app is doing.

### 5. Seed demo data

```bash
set -a; . "$STREAM_BACKEND_ROOT/tests/qa/env/local.env"; set +a
python3 scripts/seed.py --key zcgvnykxsfm8 --secret "$CHAT_QA_DEFAULT_APP_SECRET" --user luke_skywalker
```

Creates the demo users that don't exist yet, four group channels and a direct
message for `--user`, and adds `--messages` (default 6) messages to each. Run it
again to add more messages; run it while the app is open to watch them arrive
over the WebSocket. For data the feature under test needs (threads, polls,
reminders), add calls next to the existing ones in `seed.py`, or call the API
with `curl` and a server token the same way.

### 6. Launch the demo app against it

Build the demo app for the simulator first, from the repo root (or with the
host's build tool):

```bash
xcodebuild build -project StreamChat.xcodeproj -scheme DemoApp \
  -destination 'id=<UDID>' -derivedDataPath derived_data
skills/stream-chat-local-backend/scripts/ios-launch.sh \
  --app derived_data/Build/Products/Debug-iphonesimulator/ChatSample.app --udid <UDID> --reinstall
```

For the SwiftUI demo, build `DemoAppSwiftUI` in stream-chat-swiftui and pass its
`.app` instead. If a build with a different SDK is already installed, rebuild:
an app built against another StreamChat framework crashes at launch.

The SDK's Debug builds read `USE_MOCK_SERVER` and the `MOCK_SERVER_*`
environment (`Sources/StreamChat/Config/BaseURL.swift`), so
no app code changes. `--reinstall` clears the app's offline cache and signed-in
user; use it the first time, or the channel list shows cached data from the real
backend next to the local data. Later launches can skip it.

Sign in as the user you seeded for (Luke Skywalker by default). Expect the
seeded channels, then use the feature under test.

### 7. Verify it is really local

- `proxy.log` shows `ws -> :8800 GET /api/v2/connect` and `api -> :3030` lines.
- The server log has access lines (`"component":"api_access"`) with
  `"apikey":"zcgvnykxsfm8","app_id":31264` for the calls the app made. Filter
  them with `grep '"component":"api_access"' server.log`.
- Seeded channel names show in the app; data from the real backend does not.

### 8. Stop

```bash
# stop server.sh and proxy.py by their task or process id
scripts/infra.sh stop        # stops the containers and the Podman machine, keeps the data
scripts/infra.sh rm          # only when asked: removes the containers and their data
```

Next time: `infra.sh up`, `server.sh`, `proxy.py`, `ios-launch.sh` (no
bootstrap or seed needed unless the backend has new migrations).

To point the demo app back at the real backend, relaunch it without the mock
switch (from Xcode, or `xcrun simctl launch <UDID> <bundle id>`), and reinstall
it if the local cache gets in the way.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| App closes at launch; crash report says `Symbol not found` in StreamChat | The `.app` is older than the StreamChat framework in the same derived data. Rebuild the demo app. |
| "Something went wrong" and an old channel list | The app is on the real backend's cache, or REST hit 8800. Launch with `--reinstall` and the proxy port 3031. |
| Server log: `panic ... websocket.(*Engine).State` on connect | The WebSocket went to 3030. Use the proxy port. |
| `the user <id> does not exist` | The user was never created locally. Sign in once in the app, or run `seed.py --user <id>`. |
| 401 / `signature is invalid` | `add-key.sh` wasn't run after the last `bootstrap.sh`. |
| `connection refused` on `[::1]` in the app log | `localhost` resolved to IPv6. Use 127.0.0.1 (ios-launch.sh does). |
| Warnings about `localhost:9191` in the server log | The link preview service isn't running. Harmless unless the feature needs link previews. |
| A migration fails in `bootstrap.sh` | Read the last lines it prints. If the branch added a migration that needs an extension or config the script lacks, compare with `tools/make/bootstrap/postgres.sh` in the checkout and update `bootstrap.sh`. |

Container names and the app id can be changed with `STREAM_LOCAL_PREFIX` and
`STREAM_LOCAL_APP_ID`, and the proxy and launch ports with the scripts' flags.
The service ports are fixed by `tests/configs/test.yaml`.
