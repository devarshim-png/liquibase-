#!/usr/bin/env bash
# Apply every pending Liquibase changeset to a database, then record who ran it and when.
#
# Usage:
#   pipeline/apply-db-changes.sh [local|dev|stage|prod|postgres|all]
#
# local     Practice file database (default).
# dev       Practice file database. Applies on its own.
# stage     Practice file database. Applies on its own.
# prod      Writes the SQL preview, then applies only when CONFIRM=yes.
# postgres  PostgreSQL database used by dataset schema and field actions.
# all       dev, then stage, then prod. Prod still waits for CONFIRM=yes.
#
# Who ran it:  LIQUIBASE_EXECUTED_BY, otherwise the Mac user and machine name.
# Override the target: LIQUIBASE_URL, LIQUIBASE_USERNAME, LIQUIBASE_PASSWORD.
# The sa/sa password is only for these local H2 files.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=postgres.sh
source "$ROOT/pipeline/postgres.sh"
CHANGELOG_DIR="$ROOT/liquibase-secure-6.0.0"
CHANGELOG_FILE="db.changelog-master.xml"
DB_KIND="h2"
LOG_DIR="$ROOT/logs"
PREVIEW_DIR="$LOG_DIR/preview"
LOCK_DIR="$LOG_DIR/.apply.lock"
ENV_NAME="${1:-local}"
USERNAME="${LIQUIBASE_USERNAME:-sa}"
PASSWORD="${LIQUIBASE_PASSWORD:-sa}"
IMAGE="${LIQUIBASE_IMAGE:-liquibase:4.33}"

mkdir -p "$LOG_DIR" "$PREVIEW_DIR" "$CHANGELOG_DIR/env"

if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  echo "Another database apply is already running." >&2
  exit 1
fi
cleanup() {
  rmdir "$LOCK_DIR" 2>/dev/null || true
}
trap cleanup EXIT

host_name="$(scutil --get LocalHostName 2>/dev/null || hostname -s 2>/dev/null || echo localhost)"
EXECUTED_BY="${LIQUIBASE_EXECUTED_BY:-${USER:-unknown}@${host_name}}"
RUN_TOKEN="$(uuidgen | tr '[:upper:]' '[:lower:]')"
RUN_AT="$(date +%Y-%m-%dT%H:%M:%S%z)"

case "$EXECUTED_BY" in
  *\'*)
    echo "LIQUIBASE_EXECUTED_BY cannot contain a single quote." >&2
    exit 1
    ;;
esac

configure_env() {
  local name="$1"
  case "$name" in
    postgres)
      DB_KIND="postgres"
      CHANGELOG_FILE="db.changelog-postgres.xml"
      TARGET_URL="${LIQUIBASE_URL:-$POSTGRES_URL}"
      USERNAME="${LIQUIBASE_USERNAME:-postgres}"
      PASSWORD="${LIQUIBASE_PASSWORD:-postgres}"
      ;;
    local)
      DB_KIND="h2"
      CHANGELOG_FILE="db.changelog-master.xml"
      TARGET_URL="${LIQUIBASE_URL:-jdbc:h2:file:/work/liquibase-secure-6.0.0/demo}"
      USERNAME="${LIQUIBASE_USERNAME:-sa}"
      PASSWORD="${LIQUIBASE_PASSWORD:-sa}"
      ;;
    dev)
      DB_KIND="h2"
      CHANGELOG_FILE="db.changelog-master.xml"
      TARGET_URL="${LIQUIBASE_URL:-jdbc:h2:file:/work/liquibase-secure-6.0.0/env/dev}"
      USERNAME="${LIQUIBASE_USERNAME:-sa}"
      PASSWORD="${LIQUIBASE_PASSWORD:-sa}"
      ;;
    stage)
      DB_KIND="h2"
      CHANGELOG_FILE="db.changelog-master.xml"
      TARGET_URL="${LIQUIBASE_URL:-jdbc:h2:file:/work/liquibase-secure-6.0.0/env/stage}"
      USERNAME="${LIQUIBASE_USERNAME:-sa}"
      PASSWORD="${LIQUIBASE_PASSWORD:-sa}"
      ;;
    prod)
      DB_KIND="h2"
      CHANGELOG_FILE="db.changelog-master.xml"
      TARGET_URL="${LIQUIBASE_URL:-jdbc:h2:file:/work/liquibase-secure-6.0.0/env/prod}"
      USERNAME="${LIQUIBASE_USERNAME:-sa}"
      PASSWORD="${LIQUIBASE_PASSWORD:-sa}"
      ;;
    *)
      echo "Unknown environment '$name'. Use local, dev, stage, prod, postgres, or all." >&2
      exit 1
      ;;
  esac
}

liquibase() {
  local url="$1"
  shift
  docker run --rm \
    -e LIQUIBASE_ANALYTICS_ENABLED=false \
    -e TZ=UTC \
    -v "$ROOT":/work \
    "$IMAGE" \
    --search-path=/work/liquibase-secure-6.0.0 \
    --changelog-file="$CHANGELOG_FILE" \
    --url="$url" \
    --username="$USERNAME" \
    --password="$PASSWORD" \
    "$@"
}

h2_shell() {
  local url="$1"
  local sql="$2"
  docker run --rm \
    -e TZ=UTC \
    -v "$ROOT":/work \
    --entrypoint java \
    "$IMAGE" \
    -cp /liquibase/internal/lib/h2.jar org.h2.tools.Shell \
    -url "$url" -user "$USERNAME" -password "$PASSWORD" \
    -sql "$sql"
}

h2_script() {
  local url="$1"
  local script_path="$2"
  docker run --rm \
    -e TZ=UTC \
    -v "$ROOT":/work \
    --entrypoint java \
    "$IMAGE" \
    -cp /liquibase/internal/lib/h2.jar org.h2.tools.RunScript \
    -url "$url" -user "$USERNAME" -password "$PASSWORD" \
    -script "$script_path"
}

deployment_ids() {
  local url="$1"
  local output
  if [[ "$DB_KIND" == "postgres" ]]; then
    if ! output="$(postgres_psql "$USERNAME" "$PASSWORD" -tA -c "SELECT deployment_id FROM databasechangelog;" 2>&1)"; then
      printf '%s' ""
      return 0
    fi
    grep -E '^[0-9]+$' <<<"$output" | sort -u | paste -sd, - || true
    return 0
  fi
  if ! output="$(h2_shell "$url" "SELECT DEPLOYMENT_ID FROM DATABASECHANGELOG;" 2>&1)"; then
    printf '%s' ""
    return
  fi
  if grep -q "not found" <<<"$output"; then
    printf '%s' ""
    return
  fi
  grep -E '^[0-9]+$' <<<"$output" | sort -u | paste -sd, - || true
}

sql_in_list() {
  local csv="$1"
  local quoted="'__none__'"
  local id
  if [[ -n "$csv" ]]; then
    IFS=',' read -r -a ids <<<"$csv"
    for id in "${ids[@]}"; do
      quoted+=",'${id}'"
    done
  fi
  printf '%s' "$quoted"
}

record_audit_postgres() {
  local env_name="$1"
  local old_ids="$2"
  local in_list sql_file csv
  in_list="$(sql_in_list "$old_ids")"
  sql_file="$LOG_DIR/.sync-${env_name}.sql"
  csv="$LOG_DIR/.last-audit-${env_name}.csv"

  cat >"$sql_file" <<EOF
INSERT INTO schema_change_audit (
    environment,
    changeset_id,
    changeset_author,
    executed_by,
    executed_at,
    filename,
    description,
    change_comment,
    exec_type,
    deployment_id,
    order_executed,
    actor_source,
    run_token
)
SELECT
    '${env_name}',
    d.id,
    d.author,
    CASE WHEN d.deployment_id IN (${in_list}) THEN d.author ELSE '${EXECUTED_BY}' END,
    d.dateexecuted,
    d.filename,
    d.description,
    d.comments,
    d.exectype,
    d.deployment_id,
    d.orderexecuted,
    CASE WHEN d.deployment_id IN (${in_list}) THEN 'backfill' ELSE 'pipeline' END,
    '${RUN_TOKEN}'
FROM databasechangelog d
WHERE NOT EXISTS (
    SELECT 1
    FROM schema_change_audit a
    WHERE a.environment = '${env_name}'
      AND a.order_executed = d.orderexecuted
);
EOF

  postgres_psql "$USERNAME" "$PASSWORD" -c "$(cat "$sql_file")"
  rm -f "$sql_file"

  postgres_psql "$USERNAME" "$PASSWORD" -q -A -F '|' -P footer=off -c \
    "SELECT executed_at AS \"EXECUTED_AT\", environment AS \"ENVIRONMENT\", executed_by AS \"EXECUTED_BY\", changeset_author AS \"CHANGESET_AUTHOR\", changeset_id AS \"CHANGESET_ID\", change_comment AS \"CHANGE_COMMENT\", description AS \"DESCRIPTION\", actor_source AS \"ACTOR_SOURCE\", order_executed AS \"ORDER_EXECUTED\" FROM schema_change_audit WHERE run_token = '${RUN_TOKEN}' ORDER BY order_executed;" \
    >"$csv"
}

record_audit() {
  local env_name="$1"
  local url="$2"
  local old_ids="$3"
  local in_list sql_file
  if [[ "$DB_KIND" == "postgres" ]]; then
    record_audit_postgres "$env_name" "$old_ids"
    return
  fi
  in_list="$(sql_in_list "$old_ids")"
  sql_file="$LOG_DIR/.sync-${env_name}.sql"

  cat >"$sql_file" <<EOF
INSERT INTO schema_change_audit (
    environment,
    changeset_id,
    changeset_author,
    executed_by,
    executed_at,
    filename,
    description,
    change_comment,
    exec_type,
    deployment_id,
    order_executed,
    actor_source,
    run_token
)
SELECT
    '${env_name}',
    d.ID,
    d.AUTHOR,
    CASE WHEN d.DEPLOYMENT_ID IN (${in_list}) THEN d.AUTHOR ELSE '${EXECUTED_BY}' END,
    d.DATEEXECUTED,
    d.FILENAME,
    d.DESCRIPTION,
    d.COMMENTS,
    d.EXECTYPE,
    d.DEPLOYMENT_ID,
    d.ORDEREXECUTED,
    CASE WHEN d.DEPLOYMENT_ID IN (${in_list}) THEN 'backfill' ELSE 'pipeline' END,
    '${RUN_TOKEN}'
FROM DATABASECHANGELOG d
WHERE NOT EXISTS (
    SELECT 1
    FROM schema_change_audit a
    WHERE a.environment = '${env_name}'
      AND a.order_executed = d.ORDEREXECUTED
);

CALL CSVWRITE(
    '/work/logs/.last-audit-${env_name}.csv',
    'SELECT EXECUTED_AT, ENVIRONMENT, EXECUTED_BY, CHANGESET_AUTHOR, CHANGESET_ID, CHANGE_COMMENT, DESCRIPTION, ACTOR_SOURCE, ORDER_EXECUTED FROM SCHEMA_CHANGE_AUDIT WHERE RUN_TOKEN = ''${RUN_TOKEN}'' ORDER BY ORDER_EXECUTED',
    'charset=UTF-8 fieldSeparator=| fieldDelimiter=" writeColumnHeader=true'
);
EOF

  h2_script "$url" "/work/logs/.sync-${env_name}.sql"
  rm -f "$sql_file"
}

append_logs() {
  local env_name="$1"
  local csv="$LOG_DIR/.last-audit-${env_name}.csv"
  local audit_log="$LOG_DIR/schema-change-audit.log"
  local run_log="$LOG_DIR/pipeline-runs.log"
  local applied=0

  if [[ ! -s "$csv" ]]; then
    echo "${RUN_AT} | who=${EXECUTED_BY} | env=${env_name} | applied=0 | status=already-current" >>"$run_log"
    echo "No pending changes. ${env_name} is already current."
    rm -f "$csv"
    return
  fi

  applied="$(python3 - "$csv" "$audit_log" <<'PY'
import csv, sys
src, dest = sys.argv[1], sys.argv[2]
count = 0
with open(src, newline="") as handle, open(dest, "a") as out:
    reader = csv.DictReader(handle, delimiter="|")
    for raw in reader:
        row = {(key or "").upper(): value for key, value in raw.items()}
        count += 1
        why = (row.get("CHANGE_COMMENT") or "").strip() or "-"
        what = (row.get("DESCRIPTION") or "").strip() or "-"
        out.write(
            f"{row['EXECUTED_AT']} UTC | env={row['ENVIRONMENT']} | who={row['EXECUTED_BY']} | "
            f"author={row['CHANGESET_AUTHOR']} | changeset={row['CHANGESET_ID']} | "
            f"why={why} | what={what} | source={row['ACTOR_SOURCE']}\n"
        )
print(count)
PY
)"

  if [[ "$applied" -eq 0 ]]; then
    echo "${RUN_AT} | who=${EXECUTED_BY} | env=${env_name} | applied=0 | status=already-current" >>"$run_log"
    echo "No pending changes. ${env_name} is already current."
  else
    echo "${RUN_AT} | who=${EXECUTED_BY} | env=${env_name} | applied=${applied} | status=ok" >>"$run_log"
    echo "Recorded ${applied} change(s) for ${env_name}. Log: logs/schema-change-audit.log"
  fi
  rm -f "$csv"
}

apply_one() {
  local env_name="$1"
  local url preview old_ids
  configure_env "$env_name"
  if [[ "$DB_KIND" == "postgres" ]]; then
    postgres_up
  fi
  url="$TARGET_URL"
  preview="$PREVIEW_DIR/${env_name}-$(date +%Y%m%dT%H%M%S).sql"

  echo "Previewing pending SQL for ${env_name}."
  liquibase "$url" updateSQL | tee "$preview"

  if [[ "$env_name" == "prod" && "${CONFIRM:-}" != "yes" ]]; then
    echo "${RUN_AT} | who=${EXECUTED_BY} | env=prod | applied=0 | status=waiting-for-approval" >>"$LOG_DIR/pipeline-runs.log"
    echo "Prod is waiting for approval. Review ${preview#"$ROOT"/} then run: CONFIRM=yes pipeline/apply-db-changes.sh prod" >&2
    exit 2
  fi

  old_ids="$(deployment_ids "$url")"
  echo "Applying pending changes to the whole ${env_name} database."
  liquibase "$url" update
  record_audit "$env_name" "$url" "$old_ids"
  append_logs "$env_name"
}

if [[ "$ENV_NAME" == "all" ]]; then
  apply_one dev
  apply_one stage
  apply_one prod
else
  apply_one "$ENV_NAME"
fi
