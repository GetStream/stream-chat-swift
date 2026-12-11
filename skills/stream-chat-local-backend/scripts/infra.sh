#!/usr/bin/env bash
# Starts, stops or shows the local services the chat backend needs, as Podman containers.
#
#   infra.sh up       start the Podman machine and the containers (creates them on first run)
#   infra.sh status   show the machine, the containers and whether each port answers
#   infra.sh stop     stop the containers and the Podman machine (data is kept)
#   infra.sh rm       remove the containers (the database is deleted)
#
# Only public images are used. The backend's own compose file needs a GitHub Container
# Registry login for its Valkey image, and builds services the chat server doesn't need.

set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

PREFIX="${STREAM_LOCAL_PREFIX:-chat-local}"
PG="$PREFIX-postgres"
VALKEY="$PREFIX-valkey"
DYNAMO="$PREFIX-dynamodb"
CONTAINERS=("$PG" "$VALKEY" "$DYNAMO")

die() { echo "error: $*" >&2; exit 1; }

require_podman() {
  command -v podman >/dev/null 2>&1 || die "podman is not installed. Run: brew install podman"
}

machine_running() {
  podman machine inspect --format '{{.State}}' 2>/dev/null | grep -qx running
}

start_machine() {
  if ! podman machine inspect >/dev/null 2>&1; then
    echo "Creating the Podman machine (6 CPUs, 8 GB memory, 40 GB disk)..."
    podman machine init --cpus 6 --memory 8192 --disk-size 40
  fi
  if ! machine_running; then
    echo "Starting the Podman machine..."
    podman machine start >/dev/null
  fi
}

exists() { podman container exists "$1"; }

port_in_use_by_other() {
  # Prints the process listening on a TCP port, unless it is Podman's port forwarder.
  { lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null || true; } | awk 'NR>1 && $1 !~ /gvproxy|podman|krunkit|vfkit/ {print $1" (pid "$2")"; exit}'
}

check_ports() {
  local busy=""
  for port in 5432 5433 7001 7002 7003 7004 7005 7006 8001; do
    local owner
    owner="$(port_in_use_by_other "$port")"
    [[ -n "$owner" ]] && busy+="  port $port is used by $owner"$'\n'
  done
  [[ -z "$busy" ]] || die "these ports are taken by something other than Podman:"$'\n'"$busy""Stop it (for example a Homebrew Postgres or Docker Desktop) and run this again."
}

create_postgres() {
  local backend_root="$1"
  # 5433 is the read replica in tests/configs/test.yaml, which sends every read there.
  # Publishing the primary on both ports gives the server one database for reads and writes.
  podman run -d --name "$PG" \
    -p 5432:5432 -p 5433:5432 \
    -e POSTGRES_USER=chat -e POSTGRES_PASSWORD=chat -e POSTGRES_HOST_AUTH_METHOD=trust \
    -v "$backend_root/lib/sql:/pg/sql:ro" \
    docker.io/library/postgres:18.2 \
    postgres -c wal_level=logical -c max_replication_slots=100 \
      -c default-text-search-config=simple -c max_connections=500 -c shared_buffers=512MB >/dev/null
}

create_valkey() {
  # A six-node cluster (three primaries, three replicas) on 7001-7006, inside one container.
  podman run -d --name "$VALKEY" -p 7001-7006:7001-7006 docker.io/valkey/valkey:8.1 sh -c '
    nodes=""
    for p in 7001 7002 7003 7004 7005 7006; do
      mkdir -p /d/$p
      valkey-server --port $p --dir /d/$p --cluster-enabled yes --cluster-config-file nodes.conf \
        --cluster-announce-ip 127.0.0.1 --protected-mode no --save "" --appendonly no --daemonize yes
      nodes="$nodes 127.0.0.1:$p"
    done
    sleep 2
    if ! valkey-cli -p 7001 cluster info | grep -q cluster_state:ok; then
      valkey-cli --cluster create $nodes --cluster-replicas 1 --cluster-yes
    fi
    tail -f /dev/null' >/dev/null
}

create_dynamo() {
  podman run -d --name "$DYNAMO" -p 8001:8000 docker.io/amazon/dynamodb-local:1.18.0 \
    -jar DynamoDBLocal.jar -sharedDb >/dev/null
}

wait_for() {
  local what="$1"; shift
  for _ in $(seq 1 60); do
    if "$@" >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  die "$what did not become ready within a minute. Logs: podman logs $what"
}

up() {
  local backend_root="${STREAM_BACKEND_ROOT:-}"
  [[ -n "$backend_root" ]] || die "set STREAM_BACKEND_ROOT to the chat backend checkout (the folder with lib/ and projects/)"
  [[ -d "$backend_root/lib/sql" ]] || die "$backend_root does not look like the chat backend checkout (no lib/sql)"
  require_podman
  start_machine
  local created=0
  for c in "${CONTAINERS[@]}"; do exists "$c" || created=1; done
  [[ $created -eq 0 ]] || check_ports
  exists "$PG" || { echo "Creating $PG..."; create_postgres "$backend_root"; }
  exists "$VALKEY" || { echo "Creating $VALKEY..."; create_valkey; }
  exists "$DYNAMO" || { echo "Creating $DYNAMO..."; create_dynamo; }
  podman start "${CONTAINERS[@]}" >/dev/null
  wait_for "$PG" podman exec "$PG" pg_isready -U chat
  wait_for "$VALKEY" sh -c "podman exec $VALKEY valkey-cli -p 7001 cluster info | grep -q cluster_state:ok"
  wait_for "$DYNAMO" curl -s -o /dev/null http://localhost:8001
  echo "Services are up: Postgres 5432 (and 5433), Valkey cluster 7001-7006, DynamoDB 8001."
}

status() {
  require_podman
  if machine_running; then echo "Podman machine: running"; else echo "Podman machine: stopped"; return 0; fi
  podman ps -a --filter "name=^$PREFIX-" --format '{{.Names}}\t{{.Status}}'
  for port in 5432 5433 7001 8001 3030; do
    if nc -z localhost "$port" 2>/dev/null; then echo "port $port: open"; else echo "port $port: closed"; fi
  done
}

stop() {
  require_podman
  machine_running || { echo "Podman machine is already stopped."; return 0; }
  podman stop -t 2 "${CONTAINERS[@]}" >/dev/null 2>&1 || true
  podman machine stop >/dev/null
  echo "Stopped the containers and the Podman machine. Data is kept."
}

remove() {
  require_podman
  machine_running || start_machine
  podman rm -f -v "${CONTAINERS[@]}" >/dev/null 2>&1 || true
  echo "Removed ${CONTAINERS[*]}."
}

case "${1:-}" in
  up) up ;;
  status) status ;;
  stop) stop ;;
  rm) remove ;;
  *) echo "usage: $0 up|status|stop|rm" >&2; exit 2 ;;
esac
