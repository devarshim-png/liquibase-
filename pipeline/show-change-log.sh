#!/usr/bin/env bash
# Show who changed the database and when.
#
# Usage:
#   pipeline/show-change-log.sh [local|dev|stage|prod|postgres]

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=postgres.sh
source "$ROOT/pipeline/postgres.sh"
ENV_NAME="${1:-local}"
USERNAME="${LIQUIBASE_USERNAME:-sa}"
PASSWORD="${LIQUIBASE_PASSWORD:-sa}"
IMAGE="${LIQUIBASE_IMAGE:-liquibase:4.33}"

if [[ "$ENV_NAME" == "postgres" ]]; then
  postgres_up
  echo "Who changed postgres, and when (times are UTC):"
  postgres_psql "${LIQUIBASE_USERNAME:-postgres}" "${LIQUIBASE_PASSWORD:-postgres}" -c \
    "SELECT order_executed, executed_at, executed_by, changeset_author, changeset_id, change_comment, actor_source FROM schema_change_audit ORDER BY order_executed;"
  if [[ -f "$ROOT/logs/schema-change-audit.log" ]]; then
    echo
    echo "File log (this environment):"
    grep "env=postgres " "$ROOT/logs/schema-change-audit.log" || true
  fi
  exit 0
fi

case "$ENV_NAME" in
  local) URL="jdbc:h2:file:/work/liquibase-secure-6.0.0/demo" ;;
  dev) URL="jdbc:h2:file:/work/liquibase-secure-6.0.0/env/dev" ;;
  stage) URL="jdbc:h2:file:/work/liquibase-secure-6.0.0/env/stage" ;;
  prod) URL="jdbc:h2:file:/work/liquibase-secure-6.0.0/env/prod" ;;
  *)
    echo "Unknown environment '$ENV_NAME'." >&2
    exit 1
    ;;
esac

if [[ -n "${LIQUIBASE_URL:-}" ]]; then
  URL="$LIQUIBASE_URL"
fi

echo "Who changed ${ENV_NAME}, and when (times are UTC):"
docker run --rm \
  -e TZ=UTC \
  -v "$ROOT":/work \
  --entrypoint java \
  "$IMAGE" \
  -cp /liquibase/internal/lib/h2.jar org.h2.tools.Shell \
  -url "$URL" -user "$USERNAME" -password "$PASSWORD" \
  -sql "SELECT ORDER_EXECUTED, EXECUTED_AT, EXECUTED_BY, CHANGESET_AUTHOR, CHANGESET_ID, CHANGE_COMMENT, ACTOR_SOURCE FROM SCHEMA_CHANGE_AUDIT ORDER BY ORDER_EXECUTED;"

if [[ -f "$ROOT/logs/schema-change-audit.log" ]]; then
  echo
  echo "File log (this environment):"
  grep "env=${ENV_NAME} " "$ROOT/logs/schema-change-audit.log" || true
fi
