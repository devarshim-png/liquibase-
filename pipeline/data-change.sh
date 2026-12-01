#!/usr/bin/env bash
# Add, update, delete, or revert a schema, table, field, or stored query.
# A developer can only list and read the log. A power user can change them.
# Every change is a Liquibase changeset, applied once, with who, role, and when.
#
# Usage:
#   pipeline/data-change.sh
#   LIQUIBASE_ROLE=developer pipeline/data-change.sh list
#   LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser \
#     pipeline/data-change.sh add-schema --id 1 --name orders --owner analytics

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=postgres.sh
source "$ROOT/pipeline/postgres.sh"

CHANGELOG_DIR="$ROOT/liquibase-secure-6.0.0"
ACTION_LOG="$ROOT/logs/data-actions.log"
AUTHOR="${LIQUIBASE_AUTHOR:-devarshi}"
EXECUTED_BY="$(pipeline_actor)"
ACTOR_ROLE=""
DB_USER="${LIQUIBASE_USERNAME:-postgres}"
DB_PASS="${LIQUIBASE_PASSWORD:-postgres}"

mkdir -p "$ROOT/logs" "$CHANGELOG_DIR/changes-postgres"

case "$AUTHOR" in
  *[!A-Za-z0-9._-]*)
    echo "LIQUIBASE_AUTHOR must be letters, numbers, dots, underscores, or hyphens." >&2
    exit 1
    ;;
esac
case "$EXECUTED_BY" in
  *\'*)
    echo "LIQUIBASE_EXECUTED_BY cannot contain a single quote." >&2
    exit 1
    ;;
esac

log_action() {
  local command_name="$1"
  local detail="$2"
  printf '%s | who=%s | role=%s | command=%s | %s\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "$EXECUTED_BY" \
    "${ACTOR_ROLE:-unassigned}" \
    "$command_name" \
    "$detail" >>"$ACTION_LOG"
}

sql_quote() {
  local escaped
  escaped="$(printf '%s' "$1" | sed "s/'/''/g")"
  printf "'%s'" "$escaped"
}

sql_text() {
  if [[ -z "$1" ]]; then
    printf 'NULL'
  else
    sql_quote "$1"
  fi
}

reject_unsafe() {
  local label="$1"
  local value="$2"
  if [[ "$value" == *$'\n'* || "$value" == *$'\r'* || "$value" == *";"* || "$value" == *"--"* || "$value" == *"|"* || "$value" == *" / "* ]]; then
    echo "${label} cannot contain a new line, semicolon, double hyphen, pipe, or ' / '." >&2
    exit 1
  fi
}

trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

prompt_value() {
  local __var="$1"
  local label="$2"
  local current="${3:-}"
  local value
  if [[ -n "$current" ]]; then
    printf -v "$__var" '%s' "$current"
    return
  fi
  if [[ ! -t 0 ]]; then
    echo "Missing ${label}." >&2
    exit 1
  fi
  read -r -p "${label}: " value
  printf -v "$__var" '%s' "$value"
}

require_id() {
  local id="$1"
  local label="${2:-Id}"
  if [[ ! "$id" =~ ^[0-9]+$ ]]; then
    echo "${label} must be a whole number." >&2
    exit 1
  fi
  if (( 10#$id < 1 || 10#$id > 999999999 )); then
    echo "${label} must be a whole number from 1 to 999999999." >&2
    exit 1
  fi
}

require_ident() {
  local label="$1"
  local value="$2"
  reject_unsafe "$label" "$value"
  if [[ ! "$value" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]]; then
    echo "${label} must start with a letter and use only letters, numbers, and underscores." >&2
    exit 1
  fi
  if (( ${#value} > 255 )); then
    echo "${label} must be 255 characters or fewer." >&2
    exit 1
  fi
}

require_description() {
  local value="$1"
  reject_unsafe "Description" "$value"
  if (( ${#value} > 1000 )); then
    echo "Description must be 1000 characters or fewer." >&2
    exit 1
  fi
}

require_sql() {
  local value="$1"
  reject_unsafe "SQL" "$value"
  if [[ -z "$value" ]]; then
    echo "SQL is required. One statement, with no semicolon." >&2
    exit 1
  fi
  if (( ${#value} > 2000 )); then
    echo "SQL must be 2000 characters or fewer." >&2
    exit 1
  fi
}

require_owner() {
  local value="$1"
  reject_unsafe "Owner" "$value"
  if [[ -z "$value" ]]; then
    echo "Owner is required." >&2
    exit 1
  fi
  if (( ${#value} > 255 )); then
    echo "Owner must be 255 characters or fewer." >&2
    exit 1
  fi
}

require_data_type() {
  local value="$1"
  case "$value" in
    VARCHAR|INTEGER|BIGINT|DECIMAL|BOOLEAN|DATE|TIMESTAMP|TEXT) ;;
    *)
      echo "Data type must be VARCHAR, INTEGER, BIGINT, DECIMAL, BOOLEAN, DATE, TIMESTAMP, or TEXT." >&2
      exit 1
      ;;
  esac
}

normalize_nullable() {
  local value
  value="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$value" in
    yes|y|true) printf 'yes' ;;
    no|n|false) printf 'no' ;;
    *)
      echo "Nullable must be yes or no." >&2
      exit 1
      ;;
  esac
}

next_changeset_id() {
  local files=("$CHANGELOG_DIR/changelog.sql")
  local current
  shopt -s nullglob
  files+=("$CHANGELOG_DIR"/changes-postgres/*.sql)
  shopt -u nullglob
  current="$(
    grep -h -E -- '--[[:space:]]*changeset[[:space:]]+[^:]+:[0-9]+' "${files[@]}" \
      | sed -E 's/.*:([0-9]+).*/\1/' \
      | sort -n \
      | tail -1
  )"
  printf '%s' "$(( ${current:-0} + 1 ))"
}

write_changeset() {
  local id="$1"
  local comment="$2"
  local statement="$3"
  local rollback="$4"
  local slug="$5"
  local seq file line
  seq="$(printf '%03d' "$id")"
  file="$CHANGELOG_DIR/changes-postgres/${seq}-${slug}.sql"
  if [[ -e "$file" ]]; then
    echo "Refusing to overwrite ${file#"$ROOT"/}" >&2
    exit 1
  fi
  {
    echo "--liquibase formatted sql"
    echo
    echo "--changeset ${AUTHOR}:${id}"
    echo "--comment ${comment}"
    echo "${statement}"
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      echo "--rollback ${line}"
    done <<<"$rollback"
  } >"$file"
  printf '%s' "$file"
}

apply_written() {
  local changeset_id="$1"
  local comment="$2"
  local statement="$3"
  local rollback="$4"
  local slug="$5"
  local command_name="$6"
  local detail="$7"
  local file
  file="$(write_changeset "$changeset_id" "$comment" "$statement" "$rollback" "$slug")"
  log_action "$command_name" "changeset=${AUTHOR}:${changeset_id} file=${file#"$ROOT"/} ${detail}"
  echo "Wrote ${file#"$ROOT"/}. Applying it through Liquibase."
  "$ROOT/pipeline/apply-db-changes.sh" postgres
}

action_insert() {
  local button="$1"
  local status="$2"
  local id="$3"
  local before="$4"
  local after="$5"
  local detail="$6"
  local entity="$7"
  local reverts="${8:-}"
  local before_sql="NULL" after_sql="NULL" id_sql="NULL" reverts_sql="NULL"
  [[ -n "$before" ]] && before_sql="$(sql_quote "$before")"
  [[ -n "$after" ]] && after_sql="$(sql_quote "$after")"
  [[ -n "$id" ]] && id_sql="$id"
  [[ -n "$reverts" ]] && reverts_sql="$reverts"
  cat <<EOF
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id, actor_role)
VALUES (CURRENT_TIMESTAMP, $(sql_quote "$EXECUTED_BY"), $(sql_quote "$button"), $(sql_quote "$status"), ${id_sql}, ${before_sql}, ${after_sql}, $(sql_quote "$detail"), $(sql_quote "$entity"), ${reverts_sql}, $(sql_quote "$ACTOR_ROLE"));
EOF
}

log_delete_sql() {
  local entity="$1"
  local id="$2"
  local button="$3"
  local status="$4"
  local detail="$5"
  local id_match="record_id IS NULL"
  [[ -n "$id" ]] && id_match="record_id = ${id}"
  printf "DELETE FROM data_action_log WHERE entity_kind = %s AND %s AND button_selected = %s AND action_status = %s AND detail = %s;" \
    "$(sql_quote "$entity")" \
    "$id_match" \
    "$(sql_quote "$button")" \
    "$(sql_quote "$status")" \
    "$(sql_quote "$detail")"
}

catalog_ready() {
  local query role
  query="$(postgres_psql "$DB_USER" "$DB_PASS" -tA -c "SELECT to_regclass('public.dataset_query');" 2>/dev/null || true)"
  role="$(postgres_psql "$DB_USER" "$DB_PASS" -tA -c "SELECT 1 FROM pg_roles WHERE rolname = 'lb_poweruser';" 2>/dev/null || true)"
  query="${query//[[:space:]]/}"
  role="${role//[[:space:]]/}"
  [[ "$query" == "dataset_query" && "$role" == "1" ]]
}

ensure_schema() {
  postgres_up
  if catalog_ready; then
    return
  fi
  echo "Loading catalog changes before this command."
  "$ROOT/pipeline/apply-db-changes.sh" postgres
}

resolve_role() {
  ACTOR_ROLE="$(printf '%s' "${LIQUIBASE_ROLE:-}" | tr '[:upper:]' '[:lower:]')"
  if [[ -z "$ACTOR_ROLE" ]]; then
    if [[ -t 0 ]]; then
      read -r -p "Role (developer or poweruser): " ACTOR_ROLE
      ACTOR_ROLE="$(printf '%s' "$ACTOR_ROLE" | tr '[:upper:]' '[:lower:]')"
    else
      ACTOR_ROLE="developer"
    fi
  fi
  case "$ACTOR_ROLE" in
    developer|poweruser) ;;
    *)
      echo "Role must be developer or poweruser." >&2
      exit 1
      ;;
  esac
  echo "Signed in as ${EXECUTED_BY} (${ACTOR_ROLE})."
}

confirm_poweruser() {
  local secret="${LIQUIBASE_POWER_PASSWORD:-}"
  ensure_schema
  if [[ -z "$secret" ]]; then
    if [[ ! -t 0 ]]; then
      echo "A power user command needs LIQUIBASE_POWER_PASSWORD." >&2
      exit 1
    fi
    read -r -s -p "Power user password: " secret
    echo
  fi
  if [[ -z "$secret" ]] || ! postgres_psql lb_poweruser "$secret" -tA -c "SELECT 1;" >/dev/null 2>&1; then
    echo "That password is not the power user password." >&2
    exit 1
  fi
}

record_rejection() {
  local button="$1"
  local entity="$2"
  local command_name="$3"
  local changeset_id detail statement rollback
  ensure_schema
  changeset_id="$(next_changeset_id)"
  detail="Developer cannot ${command_name}. Changeset ${changeset_id}."
  reject_unsafe "Detail" "$detail"
  statement="$(action_insert "$button" "rejected" "" "" "" "$detail" "$entity")"
  rollback="$(log_delete_sql "$entity" "" "$button" "rejected" "$detail")"
  apply_written "$changeset_id" "Rejected ${button} ${entity}" "$statement" "$rollback" \
    "log-rejected-${entity}-${changeset_id}" \
    "rejected" "role=${ACTOR_ROLE} detail=${detail}"
}

refuse_unless_poweruser() {
  local button="$1"
  local entity="$2"
  local command_name="$3"
  if [[ "$ACTOR_ROLE" == "poweruser" ]]; then
    return 0
  fi
  echo "Developer is read only. ${command_name} is limited to a power user." >&2
  record_rejection "$button" "$entity" "$command_name"
  exit 1
}

guard_write() {
  refuse_unless_poweruser "$1" "$2" "$3"
  confirm_poweruser
}

schema_exists() {
  local id="$1"
  local found
  found="$(postgres_psql "$DB_USER" "$DB_PASS" -tA -c "SELECT schema_id FROM dataset_schema WHERE schema_id = ${id};")"
  [[ -n "$found" ]]
}

field_exists() {
  local id="$1"
  local found
  found="$(postgres_psql "$DB_USER" "$DB_PASS" -tA -c "SELECT field_id FROM dataset_field WHERE field_id = ${id};")"
  [[ -n "$found" ]]
}

table_exists() {
  local id="$1"
  local found
  found="$(postgres_psql "$DB_USER" "$DB_PASS" -tA -c "SELECT table_id FROM dataset_table WHERE table_id = ${id};")"
  [[ -n "$found" ]]
}

query_exists() {
  local id="$1"
  local found
  found="$(postgres_psql "$DB_USER" "$DB_PASS" -tA -c "SELECT query_id FROM dataset_query WHERE query_id = ${id};")"
  [[ -n "$found" ]]
}

field_count() {
  local schema_id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -c "SELECT COUNT(*) FROM dataset_field WHERE schema_id = ${schema_id};"
}

table_count() {
  local schema_id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -c "SELECT COUNT(*) FROM dataset_table WHERE schema_id = ${schema_id};"
}

schema_name_conflict() {
  local name="$1"
  local except="$2"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -c \
    "SELECT schema_id FROM dataset_schema WHERE lower(name) = lower($(sql_quote "$name")) AND schema_id <> ${except};"
}

field_name_conflict() {
  local schema_id="$1"
  local name="$2"
  local except="$3"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -c \
    "SELECT field_id FROM dataset_field WHERE schema_id = ${schema_id} AND lower(field_name) = lower($(sql_quote "$name")) AND field_id <> ${except};"
}

fetch_schema() {
  local id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -F '|' -c \
    "SELECT name, COALESCE(description, ''), owner_name FROM dataset_schema WHERE schema_id = ${id};"
}

fetch_field() {
  local id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -F '|' -c \
    "SELECT schema_id, field_name, data_type, nullable_flag, COALESCE(description, '') FROM dataset_field WHERE field_id = ${id};"
}

fetch_table() {
  local id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -F '|' -c \
    "SELECT schema_id, table_name, COALESCE(description, '') FROM dataset_table WHERE table_id = ${id};"
}

fetch_query() {
  local id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -F '|' -c \
    "SELECT query_name, sql_text, COALESCE(description, '') FROM dataset_query WHERE query_id = ${id};"
}

table_name_conflict() {
  local schema_id="$1"
  local name="$2"
  local except="$3"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -c \
    "SELECT table_id FROM dataset_table WHERE schema_id = ${schema_id} AND lower(table_name) = lower($(sql_quote "$name")) AND table_id <> ${except};"
}

query_name_conflict() {
  local name="$1"
  local except="$2"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -c \
    "SELECT query_id FROM dataset_query WHERE lower(query_name) = lower($(sql_quote "$name")) AND query_id <> ${except};"
}

schema_snapshot_from() {
  printf 'name=%s / description=%s / owner=%s' "$1" "$2" "$3"
}

field_snapshot_from() {
  printf 'schema_id=%s / name=%s / data_type=%s / nullable=%s / description=%s' "$1" "$2" "$3" "$4" "$5"
}

table_snapshot_from() {
  printf 'schema_id=%s / name=%s / description=%s' "$1" "$2" "$3"
}

query_snapshot_from() {
  printf 'name=%s / sql=%s / description=%s' "$1" "$2" "$3"
}

parse_pairs() {
  local text="$1"
  local rest part key value
  SNAP_NAME=""
  SNAP_DESCRIPTION=""
  SNAP_OWNER=""
  SNAP_SCHEMA_ID=""
  SNAP_DATA_TYPE=""
  SNAP_NULLABLE=""
  SNAP_SQL=""
  rest="$text"
  while [[ -n "$rest" ]]; do
    if [[ "$rest" == *" / "* ]]; then
      part="${rest%% / *}"
      rest="${rest#* / }"
    else
      part="$rest"
      rest=""
    fi
    key="${part%%=*}"
    value="${part#*=}"
    case "$key" in
      name) SNAP_NAME="$value" ;;
      description) SNAP_DESCRIPTION="$value" ;;
      owner) SNAP_OWNER="$value" ;;
      schema_id) SNAP_SCHEMA_ID="$value" ;;
      data_type) SNAP_DATA_TYPE="$value" ;;
      nullable) SNAP_NULLABLE="$value" ;;
      sql) SNAP_SQL="$value" ;;
    esac
  done
}

parse_flags() {
  ID=""
  NAME=""
  DESCRIPTION=""
  OWNER=""
  SCHEMA_ID=""
  DATA_TYPE=""
  NULLABLE=""
  BUTTON=""
  STATUS=""
  DETAIL=""
  BEFORE=""
  AFTER=""
  ENTITY=""
  SQL_TEXT=""
  NAME_SET=0
  DESCRIPTION_SET=0
  OWNER_SET=0
  SCHEMA_ID_SET=0
  DATA_TYPE_SET=0
  NULLABLE_SET=0
  SQL_SET=0
  while [[ $# -gt 0 ]]; do
    if [[ $# -lt 2 ]]; then
      echo "Missing value for $1" >&2
      exit 1
    fi
    case "$1" in
      --id) ID="$2"; shift 2 ;;
      --name) NAME="$2"; NAME_SET=1; shift 2 ;;
      --description) DESCRIPTION="$2"; DESCRIPTION_SET=1; shift 2 ;;
      --owner) OWNER="$2"; OWNER_SET=1; shift 2 ;;
      --schema-id) SCHEMA_ID="$2"; SCHEMA_ID_SET=1; shift 2 ;;
      --data-type) DATA_TYPE="$2"; DATA_TYPE_SET=1; shift 2 ;;
      --nullable) NULLABLE="$2"; NULLABLE_SET=1; shift 2 ;;
      --sql) SQL_TEXT="$2"; SQL_SET=1; shift 2 ;;
      --button) BUTTON="$2"; shift 2 ;;
      --status) STATUS="$2"; shift 2 ;;
      --detail) DETAIL="$2"; shift 2 ;;
      --before) BEFORE="$2"; shift 2 ;;
      --after) AFTER="$2"; shift 2 ;;
      --entity) ENTITY="$2"; shift 2 ;;
      *)
        echo "Unknown option: $1" >&2
        exit 1
        ;;
    esac
  done
  ID="$(trim "$ID")"
  NAME="$(trim "$NAME")"
  DESCRIPTION="$(trim "$DESCRIPTION")"
  OWNER="$(trim "$OWNER")"
  SCHEMA_ID="$(trim "$SCHEMA_ID")"
  DATA_TYPE="$(trim "$DATA_TYPE")"
  NULLABLE="$(trim "$NULLABLE")"
  SQL_TEXT="$(trim "$SQL_TEXT")"
  if [[ -n "$DATA_TYPE" ]]; then
    DATA_TYPE="$(printf '%s' "$DATA_TYPE" | tr '[:lower:]' '[:upper:]')"
  fi
}

show_schema() {
  local id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -c \
    "SELECT schema_id, name, description, owner_name FROM dataset_schema WHERE schema_id = ${id};"
}

show_field() {
  local id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -c \
    "SELECT field_id, schema_id, field_name, data_type, nullable_flag, description FROM dataset_field WHERE field_id = ${id};"
}

show_table() {
  local id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -c \
    "SELECT table_id, schema_id, table_name, description FROM dataset_table WHERE table_id = ${id};"
}

show_query() {
  local id="$1"
  postgres_psql "$DB_USER" "$DB_PASS" -c \
    "SELECT query_id, query_name, sql_text, description FROM dataset_query WHERE query_id = ${id};"
}

cmd_ensure() {
  ensure_schema
}

cmd_list() {
  ensure_schema
  log_action "list" "showed schemas, tables, fields, and queries"
  echo "Dataset schemas:"
  postgres_psql "$DB_USER" "$DB_PASS" -c \
    "SELECT schema_id, name, description, owner_name FROM dataset_schema ORDER BY schema_id;"
  echo "Tables:"
  postgres_psql "$DB_USER" "$DB_PASS" -c \
    "SELECT t.table_id, t.schema_id, s.name AS schema_name, t.table_name, t.description
     FROM dataset_table t
     JOIN dataset_schema s ON s.schema_id = t.schema_id
     ORDER BY t.schema_id, t.table_id;"
  echo "Fields:"
  postgres_psql "$DB_USER" "$DB_PASS" -c \
    "SELECT f.field_id, f.schema_id, s.name AS schema_name, f.field_name, f.data_type, f.nullable_flag, f.description
     FROM dataset_field f
     JOIN dataset_schema s ON s.schema_id = f.schema_id
     ORDER BY f.schema_id, f.field_id;"
  echo "Stored queries:"
  postgres_psql "$DB_USER" "$DB_PASS" -c \
    "SELECT query_id, query_name, sql_text, description FROM dataset_query ORDER BY query_id;"
}

cmd_log() {
  ensure_schema
  log_action "log" "showed who did what"
  echo "Who did what:"
  postgres_psql "$DB_USER" "$DB_PASS" -c \
    "SELECT action_id, executed_at, executed_by, actor_role, button_selected, entity_kind, action_status, record_id, detail
     FROM v_who_did_what ORDER BY action_id;"
  "$ROOT/pipeline/show-change-log.sh" postgres
}

cmd_log_action() {
  parse_flags "$@"
  local button="${BUTTON:-Add}" status="${STATUS:-rejected}" detail="${DETAIL:-Action recorded.}" entity="${ENTITY:-schema}"
  ensure_schema
  if [[ -n "$ID" ]]; then
    require_id "$ID"
  fi
  reject_unsafe "Detail" "$detail"
  [[ -n "$BEFORE" ]] && reject_unsafe "Before" "$BEFORE"
  [[ -n "$AFTER" ]] && reject_unsafe "After" "$AFTER"
  case "$button" in
    Add|Update|Delete|Revert) ;;
    *)
      echo "Button must be Add, Update, Delete, or Revert." >&2
      exit 1
      ;;
  esac
  case "$status" in
    applied|rejected) ;;
    *)
      echo "Status must be applied or rejected." >&2
      exit 1
      ;;
  esac
  case "$entity" in
    schema|table|field|query) ;;
    *)
      echo "Entity must be schema, table, field, or query." >&2
      exit 1
      ;;
  esac
  local comment statement rollback changeset_id
  comment="${status} ${button} ${entity} ${ID:-unknown}"
  statement="$(action_insert "$button" "$status" "$ID" "$BEFORE" "$AFTER" "$detail" "$entity")"
  rollback="$(log_delete_sql "$entity" "$ID" "$button" "$status" "$detail")"
  changeset_id="$(next_changeset_id)"
  local button_slug
  button_slug="$(printf '%s' "$button" | tr '[:upper:]' '[:lower:]')"
  apply_written "$changeset_id" "$comment" "$statement" "$rollback" \
    "log-${status}-${button_slug}-${entity}-${ID:-0}" \
    "log-action" "button=${button} status=${status} entity=${entity} id=${ID:--} detail=${detail}"
}

cmd_add_schema() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Schema id" "$ID"
  prompt_value NAME "Schema name" "$NAME"
  prompt_value OWNER "Owner" "$OWNER"
  if [[ "$DESCRIPTION_SET" -eq 0 && -t 0 ]]; then
    read -r -p "Description (optional): " DESCRIPTION
    DESCRIPTION="$(trim "$DESCRIPTION")"
  fi
  require_id "$ID" "Schema id"
  require_ident "Schema name" "$NAME"
  require_owner "$OWNER"
  require_description "$DESCRIPTION"
  if schema_exists "$ID"; then
    echo "Schema ${ID} already exists. Select update to change it." >&2
    exit 1
  fi
  local conflict
  conflict="$(schema_name_conflict "$NAME" 0)"
  if [[ -n "$conflict" ]]; then
    echo "That schema name is already used." >&2
    exit 1
  fi

  local comment statement rollback changeset_id detail after
  changeset_id="$(next_changeset_id)"
  detail="Added schema ${NAME} (#${changeset_id})."
  after="$(schema_snapshot_from "$NAME" "$DESCRIPTION" "$OWNER")"
  statement="$(cat <<EOF
INSERT INTO dataset_schema (schema_id, name, description, owner_name) VALUES (${ID}, $(sql_quote "$NAME"), $(sql_text "$DESCRIPTION"), $(sql_quote "$OWNER"));
$(action_insert "Add" "applied" "$ID" "" "$after" "$detail" "schema")
EOF
)"
  rollback="$(cat <<EOF
DELETE FROM dataset_schema WHERE schema_id = ${ID};
$(log_delete_sql "schema" "$ID" "Add" "applied" "$detail")
EOF
)"
  comment="Add dataset schema ${ID} ${NAME}"
  apply_written "$changeset_id" "$comment" "$statement" "$rollback" "add-schema-${ID}" \
    "add-schema" "id=${ID} name=${NAME}"
  echo
  show_schema "$ID"
}

cmd_update_schema() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Schema id" "$ID"
  require_id "$ID" "Schema id"
  if ! schema_exists "$ID"; then
    echo "Schema ${ID} is not in the catalog. Select add to create it." >&2
    exit 1
  fi

  local current name_now desc_now owner_now
  current="$(fetch_schema "$ID")"
  IFS='|' read -r name_now desc_now owner_now <<<"$current"
  echo "Current schema ${ID}: name=${name_now}, description=${desc_now:-empty}, owner=${owner_now}"

  if [[ "$NAME_SET" -eq 0 && "$DESCRIPTION_SET" -eq 0 && "$OWNER_SET" -eq 0 && -t 0 ]]; then
    local entered
    read -r -p "New name (Enter to keep ${name_now}): " entered
    if [[ -n "$(trim "$entered")" ]]; then
      NAME="$(trim "$entered")"
      NAME_SET=1
    fi
    read -r -p "New description (Enter to keep ${desc_now:-empty}): " entered
    if [[ -n "$(trim "$entered")" ]]; then
      DESCRIPTION="$(trim "$entered")"
      DESCRIPTION_SET=1
    fi
    read -r -p "New owner (Enter to keep ${owner_now}): " entered
    if [[ -n "$(trim "$entered")" ]]; then
      OWNER="$(trim "$entered")"
      OWNER_SET=1
    fi
  fi

  local new_name="$name_now" new_desc="$desc_now" new_owner="$owner_now"
  if [[ "$NAME_SET" -eq 1 ]]; then
    require_ident "Schema name" "$NAME"
    new_name="$NAME"
  fi
  if [[ "$DESCRIPTION_SET" -eq 1 ]]; then
    require_description "$DESCRIPTION"
    new_desc="$DESCRIPTION"
  fi
  if [[ "$OWNER_SET" -eq 1 ]]; then
    require_owner "$OWNER"
    new_owner="$OWNER"
  fi
  if [[ "$NAME_SET" -eq 0 && "$DESCRIPTION_SET" -eq 0 && "$OWNER_SET" -eq 0 ]]; then
    echo "Provide a new name, description, or owner." >&2
    exit 1
  fi
  if [[ "$new_name" == "$name_now" && "$new_desc" == "$desc_now" && "$new_owner" == "$owner_now" ]]; then
    echo "Nothing changed on schema ${ID}." >&2
    exit 1
  fi
  local conflict
  conflict="$(schema_name_conflict "$new_name" "$ID")"
  if [[ -n "$conflict" ]]; then
    echo "That schema name is already used." >&2
    exit 1
  fi

  local comment statement rollback changeset_id detail before after
  changeset_id="$(next_changeset_id)"
  detail="Updated schema ${new_name} (#${changeset_id})."
  before="$(schema_snapshot_from "$name_now" "$desc_now" "$owner_now")"
  after="$(schema_snapshot_from "$new_name" "$new_desc" "$new_owner")"
  statement="$(cat <<EOF
UPDATE dataset_schema SET name = $(sql_quote "$new_name"), description = $(sql_text "$new_desc"), owner_name = $(sql_quote "$new_owner") WHERE schema_id = ${ID};
$(action_insert "Update" "applied" "$ID" "$before" "$after" "$detail" "schema")
EOF
)"
  rollback="$(cat <<EOF
UPDATE dataset_schema SET name = $(sql_quote "$name_now"), description = $(sql_text "$desc_now"), owner_name = $(sql_quote "$owner_now") WHERE schema_id = ${ID};
$(log_delete_sql "schema" "$ID" "Update" "applied" "$detail")
EOF
)"
  comment="Update dataset schema ${ID} ${new_name}"
  apply_written "$changeset_id" "$comment" "$statement" "$rollback" "update-schema-${ID}" \
    "update-schema" "id=${ID} name=${new_name}"
  echo
  show_schema "$ID"
}

cmd_delete_schema() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Schema id" "$ID"
  require_id "$ID" "Schema id"
  if ! schema_exists "$ID"; then
    echo "Schema ${ID} is not in the catalog." >&2
    exit 1
  fi
  local count tables current name_now desc_now owner_now
  count="$(field_count "$ID")"
  count="${count//[[:space:]]/}"
  tables="$(table_count "$ID")"
  tables="${tables//[[:space:]]/}"
  if [[ "$count" != "0" || "$tables" != "0" ]]; then
    echo "Delete the fields and tables on schema ${ID} before deleting the schema." >&2
    exit 1
  fi
  current="$(fetch_schema "$ID")"
  IFS='|' read -r name_now desc_now owner_now <<<"$current"

  local comment statement rollback changeset_id detail before
  changeset_id="$(next_changeset_id)"
  detail="Deleted schema ${name_now} (#${changeset_id})."
  before="$(schema_snapshot_from "$name_now" "$desc_now" "$owner_now")"
  statement="$(cat <<EOF
DELETE FROM dataset_schema WHERE schema_id = ${ID};
$(action_insert "Delete" "applied" "$ID" "$before" "" "$detail" "schema")
EOF
)"
  rollback="$(cat <<EOF
INSERT INTO dataset_schema (schema_id, name, description, owner_name) VALUES (${ID}, $(sql_quote "$name_now"), $(sql_text "$desc_now"), $(sql_quote "$owner_now"));
$(log_delete_sql "schema" "$ID" "Delete" "applied" "$detail")
EOF
)"
  comment="Delete dataset schema ${ID} ${name_now}"
  apply_written "$changeset_id" "$comment" "$statement" "$rollback" "delete-schema-${ID}" \
    "delete-schema" "id=${ID} name=${name_now}"
  echo "Schema ${ID} (${name_now}) was deleted."
}

require_field_inputs() {
  local for_update="$1"
  if [[ "$for_update" -eq 0 || "$SCHEMA_ID_SET" -eq 1 ]]; then
    require_id "$SCHEMA_ID" "Schema id"
    if ! schema_exists "$SCHEMA_ID"; then
      echo "Schema ${SCHEMA_ID} is not in the catalog. Add the dataset schema first." >&2
      exit 1
    fi
  fi
  if [[ "$for_update" -eq 0 || "$NAME_SET" -eq 1 ]]; then
    require_ident "Field name" "$NAME"
  fi
  if [[ "$for_update" -eq 0 || "$DATA_TYPE_SET" -eq 1 ]]; then
    require_data_type "$DATA_TYPE"
  fi
  if [[ "$for_update" -eq 0 || "$NULLABLE_SET" -eq 1 ]]; then
    NULLABLE="$(normalize_nullable "$NULLABLE")"
  fi
  if [[ "$DESCRIPTION_SET" -eq 1 || "$for_update" -eq 0 ]]; then
    require_description "$DESCRIPTION"
  fi
}

cmd_add_field() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Field id" "$ID"
  prompt_value SCHEMA_ID "Schema id" "$SCHEMA_ID"
  SCHEMA_ID_SET=1
  prompt_value NAME "Field name" "$NAME"
  NAME_SET=1
  prompt_value DATA_TYPE "Data type" "$DATA_TYPE"
  DATA_TYPE="$(printf '%s' "$DATA_TYPE" | tr '[:lower:]' '[:upper:]')"
  DATA_TYPE_SET=1
  prompt_value NULLABLE "Nullable (yes or no)" "$NULLABLE"
  NULLABLE_SET=1
  if [[ "$DESCRIPTION_SET" -eq 0 && -t 0 ]]; then
    read -r -p "Description (optional): " DESCRIPTION
    DESCRIPTION="$(trim "$DESCRIPTION")"
    DESCRIPTION_SET=1
  fi
  require_id "$ID" "Field id"
  require_field_inputs 0
  if field_exists "$ID"; then
    echo "Field ${ID} already exists. Select update to change it." >&2
    exit 1
  fi
  local conflict
  conflict="$(field_name_conflict "$SCHEMA_ID" "$NAME" 0)"
  if [[ -n "$conflict" ]]; then
    echo "That field name is already used on schema ${SCHEMA_ID}." >&2
    exit 1
  fi

  local comment statement rollback changeset_id detail after
  changeset_id="$(next_changeset_id)"
  detail="Added field ${NAME} (#${changeset_id})."
  after="$(field_snapshot_from "$SCHEMA_ID" "$NAME" "$DATA_TYPE" "$NULLABLE" "$DESCRIPTION")"
  statement="$(cat <<EOF
INSERT INTO dataset_field (field_id, schema_id, field_name, data_type, nullable_flag, description)
VALUES (${ID}, ${SCHEMA_ID}, $(sql_quote "$NAME"), $(sql_quote "$DATA_TYPE"), $(sql_quote "$NULLABLE"), $(sql_text "$DESCRIPTION"));
$(action_insert "Add" "applied" "$ID" "" "$after" "$detail" "field")
EOF
)"
  rollback="$(cat <<EOF
DELETE FROM dataset_field WHERE field_id = ${ID};
$(log_delete_sql "field" "$ID" "Add" "applied" "$detail")
EOF
)"
  comment="Add field ${ID} ${NAME} on schema ${SCHEMA_ID}"
  apply_written "$changeset_id" "$comment" "$statement" "$rollback" "add-field-${ID}" \
    "add-field" "id=${ID} schema=${SCHEMA_ID} name=${NAME} type=${DATA_TYPE}"
  echo
  show_field "$ID"
}

cmd_update_field() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Field id" "$ID"
  require_id "$ID" "Field id"
  if ! field_exists "$ID"; then
    echo "Field ${ID} is not in the catalog. Select add to create it." >&2
    exit 1
  fi

  local current schema_now name_now type_now null_now desc_now
  current="$(fetch_field "$ID")"
  IFS='|' read -r schema_now name_now type_now null_now desc_now <<<"$current"
  echo "Current field ${ID}: schema_id=${schema_now}, name=${name_now}, data_type=${type_now}, nullable=${null_now}, description=${desc_now:-empty}"

  if [[ "$SCHEMA_ID_SET" -eq 0 && "$NAME_SET" -eq 0 && "$DATA_TYPE_SET" -eq 0 && "$NULLABLE_SET" -eq 0 && "$DESCRIPTION_SET" -eq 0 && -t 0 ]]; then
    local entered
    read -r -p "New schema id (Enter to keep ${schema_now}): " entered
    if [[ -n "$(trim "$entered")" ]]; then SCHEMA_ID="$(trim "$entered")"; SCHEMA_ID_SET=1; fi
    read -r -p "New field name (Enter to keep ${name_now}): " entered
    if [[ -n "$(trim "$entered")" ]]; then NAME="$(trim "$entered")"; NAME_SET=1; fi
    read -r -p "New data type (Enter to keep ${type_now}): " entered
    if [[ -n "$(trim "$entered")" ]]; then
      DATA_TYPE="$(printf '%s' "$(trim "$entered")" | tr '[:lower:]' '[:upper:]')"
      DATA_TYPE_SET=1
    fi
    read -r -p "New nullable (Enter to keep ${null_now}): " entered
    if [[ -n "$(trim "$entered")" ]]; then NULLABLE="$(trim "$entered")"; NULLABLE_SET=1; fi
    read -r -p "New description (Enter to keep ${desc_now:-empty}): " entered
    if [[ -n "$(trim "$entered")" ]]; then DESCRIPTION="$(trim "$entered")"; DESCRIPTION_SET=1; fi
  fi

  local new_schema="$schema_now" new_name="$name_now" new_type="$type_now" new_null="$null_now" new_desc="$desc_now"
  if [[ "$SCHEMA_ID_SET" -eq 1 ]]; then
    require_id "$SCHEMA_ID" "Schema id"
    if ! schema_exists "$SCHEMA_ID"; then
      echo "Schema ${SCHEMA_ID} is not in the catalog." >&2
      exit 1
    fi
    new_schema="$SCHEMA_ID"
  fi
  if [[ "$NAME_SET" -eq 1 ]]; then
    require_ident "Field name" "$NAME"
    new_name="$NAME"
  fi
  if [[ "$DATA_TYPE_SET" -eq 1 ]]; then
    require_data_type "$DATA_TYPE"
    new_type="$DATA_TYPE"
  fi
  if [[ "$NULLABLE_SET" -eq 1 ]]; then
    new_null="$(normalize_nullable "$NULLABLE")"
  fi
  if [[ "$DESCRIPTION_SET" -eq 1 ]]; then
    require_description "$DESCRIPTION"
    new_desc="$DESCRIPTION"
  fi
  if [[ "$SCHEMA_ID_SET" -eq 0 && "$NAME_SET" -eq 0 && "$DATA_TYPE_SET" -eq 0 && "$NULLABLE_SET" -eq 0 && "$DESCRIPTION_SET" -eq 0 ]]; then
    echo "Provide a new schema id, name, data type, nullable flag, or description." >&2
    exit 1
  fi
  if [[ "$new_schema" == "$schema_now" && "$new_name" == "$name_now" && "$new_type" == "$type_now" && "$new_null" == "$null_now" && "$new_desc" == "$desc_now" ]]; then
    echo "Nothing changed on field ${ID}." >&2
    exit 1
  fi
  local conflict
  conflict="$(field_name_conflict "$new_schema" "$new_name" "$ID")"
  if [[ -n "$conflict" ]]; then
    echo "That field name is already used on schema ${new_schema}." >&2
    exit 1
  fi

  local comment statement rollback changeset_id detail before after
  changeset_id="$(next_changeset_id)"
  detail="Updated field ${new_name} (#${changeset_id})."
  before="$(field_snapshot_from "$schema_now" "$name_now" "$type_now" "$null_now" "$desc_now")"
  after="$(field_snapshot_from "$new_schema" "$new_name" "$new_type" "$new_null" "$new_desc")"
  statement="$(cat <<EOF
UPDATE dataset_field
SET schema_id = ${new_schema}, field_name = $(sql_quote "$new_name"), data_type = $(sql_quote "$new_type"), nullable_flag = $(sql_quote "$new_null"), description = $(sql_text "$new_desc")
WHERE field_id = ${ID};
$(action_insert "Update" "applied" "$ID" "$before" "$after" "$detail" "field")
EOF
)"
  rollback="$(cat <<EOF
UPDATE dataset_field
SET schema_id = ${schema_now}, field_name = $(sql_quote "$name_now"), data_type = $(sql_quote "$type_now"), nullable_flag = $(sql_quote "$null_now"), description = $(sql_text "$desc_now")
WHERE field_id = ${ID};
$(log_delete_sql "field" "$ID" "Update" "applied" "$detail")
EOF
)"
  comment="Update field ${ID} ${new_name}"
  apply_written "$changeset_id" "$comment" "$statement" "$rollback" "update-field-${ID}" \
    "update-field" "id=${ID} name=${new_name}"
  echo
  show_field "$ID"
}

cmd_delete_field() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Field id" "$ID"
  require_id "$ID" "Field id"
  if ! field_exists "$ID"; then
    echo "Field ${ID} is not in the catalog." >&2
    exit 1
  fi
  local current schema_now name_now type_now null_now desc_now
  current="$(fetch_field "$ID")"
  IFS='|' read -r schema_now name_now type_now null_now desc_now <<<"$current"

  local comment statement rollback changeset_id detail before
  changeset_id="$(next_changeset_id)"
  detail="Deleted field ${name_now} (#${changeset_id})."
  before="$(field_snapshot_from "$schema_now" "$name_now" "$type_now" "$null_now" "$desc_now")"
  statement="$(cat <<EOF
DELETE FROM dataset_field WHERE field_id = ${ID};
$(action_insert "Delete" "applied" "$ID" "$before" "" "$detail" "field")
EOF
)"
  rollback="$(cat <<EOF
INSERT INTO dataset_field (field_id, schema_id, field_name, data_type, nullable_flag, description)
VALUES (${ID}, ${schema_now}, $(sql_quote "$name_now"), $(sql_quote "$type_now"), $(sql_quote "$null_now"), $(sql_text "$desc_now"));
$(log_delete_sql "field" "$ID" "Delete" "applied" "$detail")
EOF
)"
  comment="Delete field ${ID} ${name_now}"
  apply_written "$changeset_id" "$comment" "$statement" "$rollback" "delete-field-${ID}" \
    "delete-field" "id=${ID} name=${name_now}"
  echo "Field ${ID} (${name_now}) was deleted."
}

cmd_add_table() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Table id" "$ID"
  prompt_value SCHEMA_ID "Schema id" "$SCHEMA_ID"
  SCHEMA_ID_SET=1
  prompt_value NAME "Table name" "$NAME"
  NAME_SET=1
  if [[ "$DESCRIPTION_SET" -eq 0 && -t 0 ]]; then
    read -r -p "Description (optional): " DESCRIPTION
    DESCRIPTION="$(trim "$DESCRIPTION")"
    DESCRIPTION_SET=1
  fi
  require_id "$ID" "Table id"
  require_id "$SCHEMA_ID" "Schema id"
  require_ident "Table name" "$NAME"
  require_description "$DESCRIPTION"
  if ! schema_exists "$SCHEMA_ID"; then
    echo "Schema ${SCHEMA_ID} is not in the catalog. Add the dataset schema first." >&2
    exit 1
  fi
  if table_exists "$ID"; then
    echo "Table ${ID} already exists. Select update to change it." >&2
    exit 1
  fi
  local conflict
  conflict="$(table_name_conflict "$SCHEMA_ID" "$NAME" 0)"
  if [[ -n "$conflict" ]]; then
    echo "That table name is already used on schema ${SCHEMA_ID}." >&2
    exit 1
  fi
  local changeset_id detail after statement rollback
  changeset_id="$(next_changeset_id)"
  detail="Added table ${NAME} (#${changeset_id})."
  after="$(table_snapshot_from "$SCHEMA_ID" "$NAME" "$DESCRIPTION")"
  statement="$(cat <<EOF
INSERT INTO dataset_table (table_id, schema_id, table_name, description) VALUES (${ID}, ${SCHEMA_ID}, $(sql_quote "$NAME"), $(sql_text "$DESCRIPTION"));
$(action_insert "Add" "applied" "$ID" "" "$after" "$detail" "table")
EOF
)"
  rollback="$(cat <<EOF
DELETE FROM dataset_table WHERE table_id = ${ID};
$(log_delete_sql "table" "$ID" "Add" "applied" "$detail")
EOF
)"
  apply_written "$changeset_id" "Add table ${ID} ${NAME}" "$statement" "$rollback" "add-table-${ID}" \
    "add-table" "id=${ID} schema=${SCHEMA_ID} name=${NAME}"
  echo
  show_table "$ID"
}

cmd_update_table() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Table id" "$ID"
  require_id "$ID" "Table id"
  if ! table_exists "$ID"; then
    echo "Table ${ID} is not in the catalog. Select add to create it." >&2
    exit 1
  fi
  local current schema_now name_now desc_now
  current="$(fetch_table "$ID")"
  IFS='|' read -r schema_now name_now desc_now <<<"$current"
  echo "Current table ${ID}: schema_id=${schema_now}, name=${name_now}, description=${desc_now:-empty}"
  if [[ "$SCHEMA_ID_SET" -eq 0 && "$NAME_SET" -eq 0 && "$DESCRIPTION_SET" -eq 0 && -t 0 ]]; then
    local entered
    read -r -p "New schema id (Enter to keep ${schema_now}): " entered
    if [[ -n "$(trim "$entered")" ]]; then SCHEMA_ID="$(trim "$entered")"; SCHEMA_ID_SET=1; fi
    read -r -p "New table name (Enter to keep ${name_now}): " entered
    if [[ -n "$(trim "$entered")" ]]; then NAME="$(trim "$entered")"; NAME_SET=1; fi
    read -r -p "New description (Enter to keep ${desc_now:-empty}): " entered
    if [[ -n "$(trim "$entered")" ]]; then DESCRIPTION="$(trim "$entered")"; DESCRIPTION_SET=1; fi
  fi
  local new_schema="$schema_now" new_name="$name_now" new_desc="$desc_now"
  if [[ "$SCHEMA_ID_SET" -eq 1 ]]; then
    require_id "$SCHEMA_ID" "Schema id"
    if ! schema_exists "$SCHEMA_ID"; then
      echo "Schema ${SCHEMA_ID} is not in the catalog." >&2
      exit 1
    fi
    new_schema="$SCHEMA_ID"
  fi
  if [[ "$NAME_SET" -eq 1 ]]; then
    require_ident "Table name" "$NAME"
    new_name="$NAME"
  fi
  if [[ "$DESCRIPTION_SET" -eq 1 ]]; then
    require_description "$DESCRIPTION"
    new_desc="$DESCRIPTION"
  fi
  if [[ "$SCHEMA_ID_SET" -eq 0 && "$NAME_SET" -eq 0 && "$DESCRIPTION_SET" -eq 0 ]]; then
    echo "Provide a new schema id, name, or description." >&2
    exit 1
  fi
  if [[ "$new_schema" == "$schema_now" && "$new_name" == "$name_now" && "$new_desc" == "$desc_now" ]]; then
    echo "Nothing changed on table ${ID}." >&2
    exit 1
  fi
  local conflict
  conflict="$(table_name_conflict "$new_schema" "$new_name" "$ID")"
  if [[ -n "$conflict" ]]; then
    echo "That table name is already used on schema ${new_schema}." >&2
    exit 1
  fi
  local changeset_id detail before after statement rollback
  changeset_id="$(next_changeset_id)"
  detail="Updated table ${new_name} (#${changeset_id})."
  before="$(table_snapshot_from "$schema_now" "$name_now" "$desc_now")"
  after="$(table_snapshot_from "$new_schema" "$new_name" "$new_desc")"
  statement="$(cat <<EOF
UPDATE dataset_table SET schema_id = ${new_schema}, table_name = $(sql_quote "$new_name"), description = $(sql_text "$new_desc") WHERE table_id = ${ID};
$(action_insert "Update" "applied" "$ID" "$before" "$after" "$detail" "table")
EOF
)"
  rollback="$(cat <<EOF
UPDATE dataset_table SET schema_id = ${schema_now}, table_name = $(sql_quote "$name_now"), description = $(sql_text "$desc_now") WHERE table_id = ${ID};
$(log_delete_sql "table" "$ID" "Update" "applied" "$detail")
EOF
)"
  apply_written "$changeset_id" "Update table ${ID} ${new_name}" "$statement" "$rollback" "update-table-${ID}" \
    "update-table" "id=${ID} name=${new_name}"
  echo
  show_table "$ID"
}

cmd_delete_table() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Table id" "$ID"
  require_id "$ID" "Table id"
  if ! table_exists "$ID"; then
    echo "Table ${ID} is not in the catalog." >&2
    exit 1
  fi
  local current schema_now name_now desc_now
  current="$(fetch_table "$ID")"
  IFS='|' read -r schema_now name_now desc_now <<<"$current"
  local changeset_id detail before statement rollback
  changeset_id="$(next_changeset_id)"
  detail="Deleted table ${name_now} (#${changeset_id})."
  before="$(table_snapshot_from "$schema_now" "$name_now" "$desc_now")"
  statement="$(cat <<EOF
DELETE FROM dataset_table WHERE table_id = ${ID};
$(action_insert "Delete" "applied" "$ID" "$before" "" "$detail" "table")
EOF
)"
  rollback="$(cat <<EOF
INSERT INTO dataset_table (table_id, schema_id, table_name, description) VALUES (${ID}, ${schema_now}, $(sql_quote "$name_now"), $(sql_text "$desc_now"));
$(log_delete_sql "table" "$ID" "Delete" "applied" "$detail")
EOF
)"
  apply_written "$changeset_id" "Delete table ${ID} ${name_now}" "$statement" "$rollback" "delete-table-${ID}" \
    "delete-table" "id=${ID} name=${name_now}"
  echo "Table ${ID} (${name_now}) was deleted."
}

cmd_add_query() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Query id" "$ID"
  prompt_value NAME "Query name" "$NAME"
  NAME_SET=1
  prompt_value SQL_TEXT "SQL" "$SQL_TEXT"
  SQL_SET=1
  if [[ "$DESCRIPTION_SET" -eq 0 && -t 0 ]]; then
    read -r -p "Description (optional): " DESCRIPTION
    DESCRIPTION="$(trim "$DESCRIPTION")"
    DESCRIPTION_SET=1
  fi
  require_id "$ID" "Query id"
  require_ident "Query name" "$NAME"
  require_sql "$SQL_TEXT"
  require_description "$DESCRIPTION"
  if query_exists "$ID"; then
    echo "Query ${ID} already exists. Select update to change it." >&2
    exit 1
  fi
  local conflict
  conflict="$(query_name_conflict "$NAME" 0)"
  if [[ -n "$conflict" ]]; then
    echo "That query name is already used." >&2
    exit 1
  fi
  local changeset_id detail after statement rollback
  changeset_id="$(next_changeset_id)"
  detail="Added query ${NAME} (#${changeset_id})."
  after="$(query_snapshot_from "$NAME" "$SQL_TEXT" "$DESCRIPTION")"
  statement="$(cat <<EOF
INSERT INTO dataset_query (query_id, query_name, sql_text, description) VALUES (${ID}, $(sql_quote "$NAME"), $(sql_quote "$SQL_TEXT"), $(sql_text "$DESCRIPTION"));
$(action_insert "Add" "applied" "$ID" "" "$after" "$detail" "query")
EOF
)"
  rollback="$(cat <<EOF
DELETE FROM dataset_query WHERE query_id = ${ID};
$(log_delete_sql "query" "$ID" "Add" "applied" "$detail")
EOF
)"
  apply_written "$changeset_id" "Add query ${ID} ${NAME}" "$statement" "$rollback" "add-query-${ID}" \
    "add-query" "id=${ID} name=${NAME}"
  echo
  show_query "$ID"
}

cmd_update_query() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Query id" "$ID"
  require_id "$ID" "Query id"
  if ! query_exists "$ID"; then
    echo "Query ${ID} is not in the catalog. Select add to create it." >&2
    exit 1
  fi
  local current name_now sql_now desc_now
  current="$(fetch_query "$ID")"
  IFS='|' read -r name_now sql_now desc_now <<<"$current"
  echo "Current query ${ID}: name=${name_now}, sql=${sql_now}, description=${desc_now:-empty}"
  if [[ "$NAME_SET" -eq 0 && "$SQL_SET" -eq 0 && "$DESCRIPTION_SET" -eq 0 && -t 0 ]]; then
    local entered
    read -r -p "New query name (Enter to keep ${name_now}): " entered
    if [[ -n "$(trim "$entered")" ]]; then NAME="$(trim "$entered")"; NAME_SET=1; fi
    read -r -p "New SQL (Enter to keep the current statement): " entered
    if [[ -n "$(trim "$entered")" ]]; then SQL_TEXT="$(trim "$entered")"; SQL_SET=1; fi
    read -r -p "New description (Enter to keep ${desc_now:-empty}): " entered
    if [[ -n "$(trim "$entered")" ]]; then DESCRIPTION="$(trim "$entered")"; DESCRIPTION_SET=1; fi
  fi
  local new_name="$name_now" new_sql="$sql_now" new_desc="$desc_now"
  if [[ "$NAME_SET" -eq 1 ]]; then
    require_ident "Query name" "$NAME"
    new_name="$NAME"
  fi
  if [[ "$SQL_SET" -eq 1 ]]; then
    require_sql "$SQL_TEXT"
    new_sql="$SQL_TEXT"
  fi
  if [[ "$DESCRIPTION_SET" -eq 1 ]]; then
    require_description "$DESCRIPTION"
    new_desc="$DESCRIPTION"
  fi
  if [[ "$NAME_SET" -eq 0 && "$SQL_SET" -eq 0 && "$DESCRIPTION_SET" -eq 0 ]]; then
    echo "Provide a new name, SQL statement, or description." >&2
    exit 1
  fi
  if [[ "$new_name" == "$name_now" && "$new_sql" == "$sql_now" && "$new_desc" == "$desc_now" ]]; then
    echo "Nothing changed on query ${ID}." >&2
    exit 1
  fi
  local conflict
  conflict="$(query_name_conflict "$new_name" "$ID")"
  if [[ -n "$conflict" ]]; then
    echo "That query name is already used." >&2
    exit 1
  fi
  local changeset_id detail before after statement rollback
  changeset_id="$(next_changeset_id)"
  detail="Updated query ${new_name} (#${changeset_id})."
  before="$(query_snapshot_from "$name_now" "$sql_now" "$desc_now")"
  after="$(query_snapshot_from "$new_name" "$new_sql" "$new_desc")"
  statement="$(cat <<EOF
UPDATE dataset_query SET query_name = $(sql_quote "$new_name"), sql_text = $(sql_quote "$new_sql"), description = $(sql_text "$new_desc") WHERE query_id = ${ID};
$(action_insert "Update" "applied" "$ID" "$before" "$after" "$detail" "query")
EOF
)"
  rollback="$(cat <<EOF
UPDATE dataset_query SET query_name = $(sql_quote "$name_now"), sql_text = $(sql_quote "$sql_now"), description = $(sql_text "$desc_now") WHERE query_id = ${ID};
$(log_delete_sql "query" "$ID" "Update" "applied" "$detail")
EOF
)"
  apply_written "$changeset_id" "Update query ${ID} ${new_name}" "$statement" "$rollback" "update-query-${ID}" \
    "update-query" "id=${ID} name=${new_name}"
  echo
  show_query "$ID"
}

cmd_delete_query() {
  parse_flags "$@"
  ensure_schema
  prompt_value ID "Query id" "$ID"
  require_id "$ID" "Query id"
  if ! query_exists "$ID"; then
    echo "Query ${ID} is not in the catalog." >&2
    exit 1
  fi
  local current name_now sql_now desc_now
  current="$(fetch_query "$ID")"
  IFS='|' read -r name_now sql_now desc_now <<<"$current"
  local changeset_id detail before statement rollback
  changeset_id="$(next_changeset_id)"
  detail="Deleted query ${name_now} (#${changeset_id})."
  before="$(query_snapshot_from "$name_now" "$sql_now" "$desc_now")"
  statement="$(cat <<EOF
DELETE FROM dataset_query WHERE query_id = ${ID};
$(action_insert "Delete" "applied" "$ID" "$before" "" "$detail" "query")
EOF
)"
  rollback="$(cat <<EOF
INSERT INTO dataset_query (query_id, query_name, sql_text, description) VALUES (${ID}, $(sql_quote "$name_now"), $(sql_quote "$sql_now"), $(sql_text "$desc_now"));
$(log_delete_sql "query" "$ID" "Delete" "applied" "$detail")
EOF
)"
  apply_written "$changeset_id" "Delete query ${ID} ${name_now}" "$statement" "$rollback" "delete-query-${ID}" \
    "delete-query" "id=${ID} name=${name_now}"
  echo "Query ${ID} (${name_now}) was deleted."
}

latest_action() {
  local entity="$1"
  local id="$2"
  postgres_psql "$DB_USER" "$DB_PASS" -tA -F '|' -c \
    "SELECT action_id, button_selected, COALESCE(before_values, ''), COALESCE(after_values, '') FROM data_action_log WHERE entity_kind = $(sql_quote "$entity") AND record_id = ${id} AND action_status = 'applied' ORDER BY action_id DESC LIMIT 1;"
}

schema_sql_from_snapshot() {
  local kind="$1"
  local id="$2"
  local snapshot="$3"
  parse_pairs "$snapshot"
  require_ident "Schema name" "$SNAP_NAME"
  require_owner "$SNAP_OWNER"
  require_description "$SNAP_DESCRIPTION"
  if [[ "$kind" == "insert" ]]; then
    printf 'INSERT INTO dataset_schema (schema_id, name, description, owner_name) VALUES (%s, %s, %s, %s);' \
      "$id" "$(sql_quote "$SNAP_NAME")" "$(sql_text "$SNAP_DESCRIPTION")" "$(sql_quote "$SNAP_OWNER")"
  else
    printf 'UPDATE dataset_schema SET name = %s, description = %s, owner_name = %s WHERE schema_id = %s;' \
      "$(sql_quote "$SNAP_NAME")" "$(sql_text "$SNAP_DESCRIPTION")" "$(sql_quote "$SNAP_OWNER")" "$id"
  fi
}

field_sql_from_snapshot() {
  local kind="$1"
  local id="$2"
  local snapshot="$3"
  parse_pairs "$snapshot"
  require_id "$SNAP_SCHEMA_ID" "Schema id"
  require_ident "Field name" "$SNAP_NAME"
  require_data_type "$SNAP_DATA_TYPE"
  SNAP_NULLABLE="$(normalize_nullable "$SNAP_NULLABLE")"
  require_description "$SNAP_DESCRIPTION"
  if ! schema_exists "$SNAP_SCHEMA_ID"; then
    echo "Schema ${SNAP_SCHEMA_ID} is not in the catalog, so this field cannot be restored." >&2
    exit 1
  fi
  if [[ "$kind" == "insert" ]]; then
    printf 'INSERT INTO dataset_field (field_id, schema_id, field_name, data_type, nullable_flag, description) VALUES (%s, %s, %s, %s, %s, %s);' \
      "$id" "$SNAP_SCHEMA_ID" "$(sql_quote "$SNAP_NAME")" "$(sql_quote "$SNAP_DATA_TYPE")" "$(sql_quote "$SNAP_NULLABLE")" "$(sql_text "$SNAP_DESCRIPTION")"
  else
    printf 'UPDATE dataset_field SET schema_id = %s, field_name = %s, data_type = %s, nullable_flag = %s, description = %s WHERE field_id = %s;' \
      "$SNAP_SCHEMA_ID" "$(sql_quote "$SNAP_NAME")" "$(sql_quote "$SNAP_DATA_TYPE")" "$(sql_quote "$SNAP_NULLABLE")" "$(sql_text "$SNAP_DESCRIPTION")" "$id"
  fi
}

table_sql_from_snapshot() {
  local kind="$1"
  local id="$2"
  local snapshot="$3"
  parse_pairs "$snapshot"
  require_id "$SNAP_SCHEMA_ID" "Schema id"
  require_ident "Table name" "$SNAP_NAME"
  require_description "$SNAP_DESCRIPTION"
  if ! schema_exists "$SNAP_SCHEMA_ID"; then
    echo "Schema ${SNAP_SCHEMA_ID} is not in the catalog, so this table cannot be restored." >&2
    exit 1
  fi
  if [[ "$kind" == "insert" ]]; then
    printf 'INSERT INTO dataset_table (table_id, schema_id, table_name, description) VALUES (%s, %s, %s, %s);' \
      "$id" "$SNAP_SCHEMA_ID" "$(sql_quote "$SNAP_NAME")" "$(sql_text "$SNAP_DESCRIPTION")"
  else
    printf 'UPDATE dataset_table SET schema_id = %s, table_name = %s, description = %s WHERE table_id = %s;' \
      "$SNAP_SCHEMA_ID" "$(sql_quote "$SNAP_NAME")" "$(sql_text "$SNAP_DESCRIPTION")" "$id"
  fi
}

query_sql_from_snapshot() {
  local kind="$1"
  local id="$2"
  local snapshot="$3"
  parse_pairs "$snapshot"
  require_ident "Query name" "$SNAP_NAME"
  require_sql "$SNAP_SQL"
  require_description "$SNAP_DESCRIPTION"
  if [[ "$kind" == "insert" ]]; then
    printf 'INSERT INTO dataset_query (query_id, query_name, sql_text, description) VALUES (%s, %s, %s, %s);' \
      "$id" "$(sql_quote "$SNAP_NAME")" "$(sql_quote "$SNAP_SQL")" "$(sql_text "$SNAP_DESCRIPTION")"
  else
    printf 'UPDATE dataset_query SET query_name = %s, sql_text = %s, description = %s WHERE query_id = %s;' \
      "$(sql_quote "$SNAP_NAME")" "$(sql_quote "$SNAP_SQL")" "$(sql_text "$SNAP_DESCRIPTION")" "$id"
  fi
}

cmd_revert() {
  local entity="$1"
  shift
  parse_flags "$@"
  ensure_schema
  local label
  case "$entity" in
    schema) label="Schema" ;;
    table) label="Table" ;;
    field) label="Field" ;;
    query) label="Query" ;;
    *)
      echo "Revert supports schema, table, field, or query." >&2
      exit 1
      ;;
  esac
  prompt_value ID "${label} id" "$ID"
  require_id "$ID" "${label} id"

  local latest action_id button before after
  latest="$(latest_action "$entity" "$ID" || true)"
  latest="${latest//$'\r'/}"
  if [[ -z "$latest" ]]; then
    echo "Nothing to revert for ${entity} ${ID}." >&2
    exit 1
  fi
  IFS='|' read -r action_id button before after <<<"$latest"
  if [[ -z "$action_id" || ! "$action_id" =~ ^[0-9]+$ ]]; then
    echo "The latest action for ${entity} ${ID} could not be read." >&2
    exit 1
  fi

  local undo="" current count tables conflict
  REVERT_BEFORE=""
  REVERT_AFTER=""
  if [[ "$entity" == "schema" ]]; then
    current="$(fetch_schema "$ID" || true)"
    if [[ -z "$before" ]]; then
      if [[ -z "$current" ]]; then
        echo "Schema ${ID} is already gone, so the latest add cannot be reverted." >&2
        exit 1
      fi
      count="$(field_count "$ID")"
      count="${count//[[:space:]]/}"
      tables="$(table_count "$ID")"
      tables="${tables//[[:space:]]/}"
      if [[ "$count" != "0" || "$tables" != "0" ]]; then
        echo "Revert would remove schema ${ID}, but it still has fields or tables. Delete or revert those first." >&2
        exit 1
      fi
      IFS='|' read -r name_now desc_now owner_now <<<"$current"
      REVERT_BEFORE="$(schema_snapshot_from "$name_now" "$desc_now" "$owner_now")"
      REVERT_AFTER=""
      undo="DELETE FROM dataset_schema WHERE schema_id = ${ID};"
    elif [[ -z "$after" ]]; then
      if [[ -n "$current" ]]; then
        echo "Schema ${ID} is already in the catalog, so the latest delete cannot be reverted." >&2
        exit 1
      fi
      parse_pairs "$before"
      require_ident "Schema name" "$SNAP_NAME"
      conflict="$(schema_name_conflict "$SNAP_NAME" 0)"
      if [[ -n "$conflict" ]]; then
        echo "That schema name is already used, so schema ${ID} cannot be restored." >&2
        exit 1
      fi
      REVERT_BEFORE=""
      REVERT_AFTER="$before"
      undo="$(schema_sql_from_snapshot insert "$ID" "$before")"
    else
      if [[ -z "$current" ]]; then
        echo "Schema ${ID} is not in the catalog, so the latest change cannot be reverted." >&2
        exit 1
      fi
      parse_pairs "$before"
      require_ident "Schema name" "$SNAP_NAME"
      conflict="$(schema_name_conflict "$SNAP_NAME" "$ID")"
      if [[ -n "$conflict" ]]; then
        echo "That schema name is already used, so schema ${ID} cannot be restored." >&2
        exit 1
      fi
      IFS='|' read -r name_now desc_now owner_now <<<"$current"
      REVERT_BEFORE="$(schema_snapshot_from "$name_now" "$desc_now" "$owner_now")"
      REVERT_AFTER="$before"
      undo="$(schema_sql_from_snapshot update "$ID" "$before")"
    fi
  elif [[ "$entity" == "field" ]]; then
    current="$(fetch_field "$ID" || true)"
    if [[ -z "$before" ]]; then
      if [[ -z "$current" ]]; then
        echo "Field ${ID} is already gone, so the latest add cannot be reverted." >&2
        exit 1
      fi
      IFS='|' read -r schema_now name_now type_now null_now desc_now <<<"$current"
      REVERT_BEFORE="$(field_snapshot_from "$schema_now" "$name_now" "$type_now" "$null_now" "$desc_now")"
      REVERT_AFTER=""
      undo="DELETE FROM dataset_field WHERE field_id = ${ID};"
    elif [[ -z "$after" ]]; then
      if [[ -n "$current" ]]; then
        echo "Field ${ID} is already in the catalog, so the latest delete cannot be reverted." >&2
        exit 1
      fi
      parse_pairs "$before"
      require_id "$SNAP_SCHEMA_ID" "Schema id"
      require_ident "Field name" "$SNAP_NAME"
      conflict="$(field_name_conflict "$SNAP_SCHEMA_ID" "$SNAP_NAME" 0)"
      if [[ -n "$conflict" ]]; then
        echo "That field name is already used on schema ${SNAP_SCHEMA_ID}, so field ${ID} cannot be restored." >&2
        exit 1
      fi
      REVERT_BEFORE=""
      REVERT_AFTER="$before"
      undo="$(field_sql_from_snapshot insert "$ID" "$before")"
    else
      if [[ -z "$current" ]]; then
        echo "Field ${ID} is not in the catalog, so the latest change cannot be reverted." >&2
        exit 1
      fi
      parse_pairs "$before"
      require_id "$SNAP_SCHEMA_ID" "Schema id"
      require_ident "Field name" "$SNAP_NAME"
      conflict="$(field_name_conflict "$SNAP_SCHEMA_ID" "$SNAP_NAME" "$ID")"
      if [[ -n "$conflict" ]]; then
        echo "That field name is already used on schema ${SNAP_SCHEMA_ID}, so field ${ID} cannot be restored." >&2
        exit 1
      fi
      IFS='|' read -r schema_now name_now type_now null_now desc_now <<<"$current"
      REVERT_BEFORE="$(field_snapshot_from "$schema_now" "$name_now" "$type_now" "$null_now" "$desc_now")"
      REVERT_AFTER="$before"
      undo="$(field_sql_from_snapshot update "$ID" "$before")"
    fi
  elif [[ "$entity" == "table" ]]; then
    current="$(fetch_table "$ID" || true)"
    if [[ -z "$before" ]]; then
      if [[ -z "$current" ]]; then
        echo "Table ${ID} is already gone, so the latest add cannot be reverted." >&2
        exit 1
      fi
      IFS='|' read -r schema_now name_now desc_now <<<"$current"
      REVERT_BEFORE="$(table_snapshot_from "$schema_now" "$name_now" "$desc_now")"
      REVERT_AFTER=""
      undo="DELETE FROM dataset_table WHERE table_id = ${ID};"
    elif [[ -z "$after" ]]; then
      if [[ -n "$current" ]]; then
        echo "Table ${ID} is already in the catalog, so the latest delete cannot be reverted." >&2
        exit 1
      fi
      parse_pairs "$before"
      require_id "$SNAP_SCHEMA_ID" "Schema id"
      require_ident "Table name" "$SNAP_NAME"
      conflict="$(table_name_conflict "$SNAP_SCHEMA_ID" "$SNAP_NAME" 0)"
      if [[ -n "$conflict" ]]; then
        echo "That table name is already used on schema ${SNAP_SCHEMA_ID}, so table ${ID} cannot be restored." >&2
        exit 1
      fi
      REVERT_BEFORE=""
      REVERT_AFTER="$before"
      undo="$(table_sql_from_snapshot insert "$ID" "$before")"
    else
      if [[ -z "$current" ]]; then
        echo "Table ${ID} is not in the catalog, so the latest change cannot be reverted." >&2
        exit 1
      fi
      parse_pairs "$before"
      require_id "$SNAP_SCHEMA_ID" "Schema id"
      require_ident "Table name" "$SNAP_NAME"
      conflict="$(table_name_conflict "$SNAP_SCHEMA_ID" "$SNAP_NAME" "$ID")"
      if [[ -n "$conflict" ]]; then
        echo "That table name is already used on schema ${SNAP_SCHEMA_ID}, so table ${ID} cannot be restored." >&2
        exit 1
      fi
      IFS='|' read -r schema_now name_now desc_now <<<"$current"
      REVERT_BEFORE="$(table_snapshot_from "$schema_now" "$name_now" "$desc_now")"
      REVERT_AFTER="$before"
      undo="$(table_sql_from_snapshot update "$ID" "$before")"
    fi
  elif [[ "$entity" == "query" ]]; then
    current="$(fetch_query "$ID" || true)"
    if [[ -z "$before" ]]; then
      if [[ -z "$current" ]]; then
        echo "Query ${ID} is already gone, so the latest add cannot be reverted." >&2
        exit 1
      fi
      IFS='|' read -r name_now sql_now desc_now <<<"$current"
      REVERT_BEFORE="$(query_snapshot_from "$name_now" "$sql_now" "$desc_now")"
      REVERT_AFTER=""
      undo="DELETE FROM dataset_query WHERE query_id = ${ID};"
    elif [[ -z "$after" ]]; then
      if [[ -n "$current" ]]; then
        echo "Query ${ID} is already in the catalog, so the latest delete cannot be reverted." >&2
        exit 1
      fi
      parse_pairs "$before"
      require_ident "Query name" "$SNAP_NAME"
      require_sql "$SNAP_SQL"
      conflict="$(query_name_conflict "$SNAP_NAME" 0)"
      if [[ -n "$conflict" ]]; then
        echo "That query name is already used, so query ${ID} cannot be restored." >&2
        exit 1
      fi
      REVERT_BEFORE=""
      REVERT_AFTER="$before"
      undo="$(query_sql_from_snapshot insert "$ID" "$before")"
    else
      if [[ -z "$current" ]]; then
        echo "Query ${ID} is not in the catalog, so the latest change cannot be reverted." >&2
        exit 1
      fi
      parse_pairs "$before"
      require_ident "Query name" "$SNAP_NAME"
      require_sql "$SNAP_SQL"
      conflict="$(query_name_conflict "$SNAP_NAME" "$ID")"
      if [[ -n "$conflict" ]]; then
        echo "That query name is already used, so query ${ID} cannot be restored." >&2
        exit 1
      fi
      IFS='|' read -r name_now sql_now desc_now <<<"$current"
      REVERT_BEFORE="$(query_snapshot_from "$name_now" "$sql_now" "$desc_now")"
      REVERT_AFTER="$before"
      undo="$(query_sql_from_snapshot update "$ID" "$before")"
    fi
  fi

  local comment statement rollback changeset_id detail
  changeset_id="$(next_changeset_id)"
  detail="Reverted ${button} on ${entity} ${ID} (#${changeset_id})."
  statement="$(cat <<EOF
${undo}
$(action_insert "Revert" "applied" "$ID" "$REVERT_BEFORE" "$REVERT_AFTER" "$detail" "$entity" "$action_id")
EOF
)"
  local log_delete restore_sql
  log_delete="DELETE FROM data_action_log WHERE entity_kind = $(sql_quote "$entity") AND record_id = ${ID} AND button_selected = 'Revert' AND reverts_action_id = ${action_id} AND detail = $(sql_quote "$detail");"
  if [[ -z "$before" ]]; then
    case "$entity" in
      schema) restore_sql="$(schema_sql_from_snapshot insert "$ID" "$REVERT_BEFORE")" ;;
      table) restore_sql="$(table_sql_from_snapshot insert "$ID" "$REVERT_BEFORE")" ;;
      field) restore_sql="$(field_sql_from_snapshot insert "$ID" "$REVERT_BEFORE")" ;;
      query) restore_sql="$(query_sql_from_snapshot insert "$ID" "$REVERT_BEFORE")" ;;
    esac
    rollback="${restore_sql}
${log_delete}"
  elif [[ -z "$after" ]]; then
    case "$entity" in
      schema) restore_sql="DELETE FROM dataset_schema WHERE schema_id = ${ID};" ;;
      table) restore_sql="DELETE FROM dataset_table WHERE table_id = ${ID};" ;;
      field) restore_sql="DELETE FROM dataset_field WHERE field_id = ${ID};" ;;
      query) restore_sql="DELETE FROM dataset_query WHERE query_id = ${ID};" ;;
    esac
    rollback="${restore_sql}
${log_delete}"
  else
    case "$entity" in
      schema) restore_sql="$(schema_sql_from_snapshot update "$ID" "$REVERT_BEFORE")" ;;
      table) restore_sql="$(table_sql_from_snapshot update "$ID" "$REVERT_BEFORE")" ;;
      field) restore_sql="$(field_sql_from_snapshot update "$ID" "$REVERT_BEFORE")" ;;
      query) restore_sql="$(query_sql_from_snapshot update "$ID" "$REVERT_BEFORE")" ;;
    esac
    rollback="${restore_sql}
${log_delete}"
  fi

  comment="Revert ${button} on ${entity} ${ID}"
  apply_written "$changeset_id" "$comment" "$statement" "$rollback" "revert-${entity}-${ID}" \
    "revert-${entity}" "id=${ID} undoes=${action_id} button=${button}"
  echo
  case "$entity" in
    schema)
      if schema_exists "$ID"; then show_schema "$ID"; else echo "Schema ${ID} is no longer in the catalog."; fi
      ;;
    table)
      if table_exists "$ID"; then show_table "$ID"; else echo "Table ${ID} is no longer in the catalog."; fi
      ;;
    field)
      if field_exists "$ID"; then show_field "$ID"; else echo "Field ${ID} is no longer in the catalog."; fi
      ;;
    query)
      if query_exists "$ID"; then show_query "$ID"; else echo "Query ${ID} is no longer in the catalog."; fi
      ;;
  esac
}

usage() {
  cat <<EOF
Developer can list and log. A power user can add, update, delete, and revert.
Set LIQUIBASE_ROLE=developer or LIQUIBASE_ROLE=poweruser.
A power user also sets LIQUIBASE_POWER_PASSWORD. The practice password is poweruser.

Select a command:
  1 or add-schema       Add a dataset schema
  2 or update-schema    Change a dataset schema
  3 or delete-schema    Delete a schema after its tables and fields are gone
  4 or revert-schema    Undo the latest action on a schema
  5 or add-table        Add a table on a schema
  6 or update-table     Change a table
  7 or delete-table     Delete a table
  8 or revert-table     Undo the latest action on a table
  9 or add-field        Add a field on a schema
  10 or update-field    Change a field
  11 or delete-field    Delete a field
  12 or revert-field    Undo the latest action on a field
  13 or add-query       Store a PostgreSQL statement
  14 or update-query    Change a stored statement
  15 or delete-query    Delete a stored statement
  16 or revert-query    Undo the latest action on a statement
  17 or list            Show schemas, tables, fields, and queries
  18 or log             Show who did what, and the Liquibase audit
  q                     Quit

Examples:
  LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser \\
    pipeline/data-change.sh add-schema --id 1 --name orders --owner analytics --description "Order facts"
  pipeline/data-change.sh add-table --id 1 --schema-id 1 --name orders --description "Order facts"
  pipeline/data-change.sh add-field --id 1 --schema-id 1 --name order_id --data-type BIGINT --nullable no
  pipeline/data-change.sh add-query --id 1 --name open_orders --sql "SELECT id FROM orders WHERE status = 'open'"
  pipeline/data-change.sh list
  LIQUIBASE_ROLE=developer pipeline/data-change.sh log
EOF
}

main() {
  resolve_role
  local choice="${1:-}"
  if [[ -z "$choice" ]]; then
    usage
    if [[ ! -t 0 ]]; then
      exit 1
    fi
    read -r -p "Command: " choice
  else
    shift
  fi

  case "$choice" in
    1|add-schema) guard_write Add schema add-schema; cmd_add_schema "$@" ;;
    2|update-schema) guard_write Update schema update-schema; cmd_update_schema "$@" ;;
    3|delete-schema) guard_write Delete schema delete-schema; cmd_delete_schema "$@" ;;
    4|revert-schema) guard_write Revert schema revert-schema; cmd_revert schema "$@" ;;
    5|add-table) guard_write Add table add-table; cmd_add_table "$@" ;;
    6|update-table) guard_write Update table update-table; cmd_update_table "$@" ;;
    7|delete-table) guard_write Delete table delete-table; cmd_delete_table "$@" ;;
    8|revert-table) guard_write Revert table revert-table; cmd_revert table "$@" ;;
    9|add-field) guard_write Add field add-field; cmd_add_field "$@" ;;
    10|update-field) guard_write Update field update-field; cmd_update_field "$@" ;;
    11|delete-field) guard_write Delete field delete-field; cmd_delete_field "$@" ;;
    12|revert-field) guard_write Revert field revert-field; cmd_revert field "$@" ;;
    13|add-query) guard_write Add query add-query; cmd_add_query "$@" ;;
    14|update-query) guard_write Update query update-query; cmd_update_query "$@" ;;
    15|delete-query) guard_write Delete query delete-query; cmd_delete_query "$@" ;;
    16|revert-query) guard_write Revert query revert-query; cmd_revert query "$@" ;;
    17|list) cmd_list ;;
    18|log) cmd_log ;;
    ensure) guard_write Update schema ensure; cmd_ensure ;;
    log-action) guard_write Add schema log-action; cmd_log_action "$@" ;;
    q|quit|exit) exit 0 ;;
    -h|--help|help) usage ;;
    *)
      echo "Unknown command: ${choice}" >&2
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
