#!/usr/bin/env bash
# PostgreSQL for dataset schema and field actions. Source this file from other scripts.
# Running it directly starts the database and waits until it accepts connections.

POSTGRES_CONTAINER="${POSTGRES_CONTAINER:-lb-postgres}"
POSTGRES_DB="${POSTGRES_DB:-demo}"
POSTGRES_PORT="${POSTGRES_PORT:-5433}"
POSTGRES_IMAGE="${POSTGRES_IMAGE:-postgres:16}"
POSTGRES_URL="jdbc:postgresql://host.docker.internal:${POSTGRES_PORT}/${POSTGRES_DB}"

postgres_run() {
  docker run -d --name "$POSTGRES_CONTAINER" \
    -e POSTGRES_USER=postgres \
    -e POSTGRES_PASSWORD=postgres \
    -e POSTGRES_DB="$POSTGRES_DB" \
    -p "${POSTGRES_PORT}:5432" \
    -v lb-postgres-data:/var/lib/postgresql/data \
    "$POSTGRES_IMAGE" >/dev/null
}

postgres_up() {
  if ! docker info >/dev/null 2>&1; then
    echo "Docker is not running. Open Docker Desktop and wait until the engine is ready." >&2
    return 1
  fi

  if docker ps -a --format '{{.Names}}' | grep -qx "$POSTGRES_CONTAINER"; then
    local published
    published="$(docker port "$POSTGRES_CONTAINER" 5432/tcp 2>/dev/null || true)"
    if [[ "$published" == *":${POSTGRES_PORT}"* ]]; then
      docker start "$POSTGRES_CONTAINER" >/dev/null
    else
      docker rm -f "$POSTGRES_CONTAINER" >/dev/null
      postgres_run
    fi
  else
    postgres_run
  fi

  local attempt
  for attempt in $(seq 1 30); do
    if docker exec "$POSTGRES_CONTAINER" pg_isready -U postgres -d "$POSTGRES_DB" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done

  echo "PostgreSQL did not become ready. Check: docker logs $POSTGRES_CONTAINER" >&2
  return 1
}

# postgres_psql USER PASS [psql args...]
postgres_psql() {
  local user="$1"
  local pass="$2"
  shift 2
  docker run --rm \
    -e PGPASSWORD="$pass" \
    -e TZ=UTC \
    "$POSTGRES_IMAGE" \
    psql -h host.docker.internal -p "$POSTGRES_PORT" -U "$user" -d "$POSTGRES_DB" \
    -v ON_ERROR_STOP=1 \
    "$@"
}

pipeline_actor() {
  local host_name
  host_name="$(scutil --get LocalHostName 2>/dev/null || hostname -s 2>/dev/null || echo localhost)"
  printf '%s' "${LIQUIBASE_EXECUTED_BY:-${USER:-unknown}@${host_name}}"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  postgres_up
  echo "PostgreSQL is ready. Database: ${POSTGRES_DB}. User: postgres. Port: ${POSTGRES_PORT}."
fi
