#!/usr/bin/env bash
# When a changeset file changes, apply it to the database and write the audit log.
#
# Usage:
#   pipeline/watch-db-changes.sh [local|dev|stage]
#
# Prod is not watched. Prod stays behind CONFIRM=yes in apply-db-changes.sh.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_NAME="${1:-local}"
CHANGELOG_DIR="$ROOT/liquibase-secure-6.0.0"

case "$ENV_NAME" in
  local|dev|stage) ;;
  *)
    echo "Watch local, dev, or stage. Prod needs CONFIRM=yes on apply-db-changes.sh." >&2
    exit 1
    ;;
esac

fingerprint() {
  find "$CHANGELOG_DIR/db.changelog-master.xml" "$CHANGELOG_DIR/changelog.sql" "$CHANGELOG_DIR/changes" \
    \( -name '*.sql' -o -name '*.xml' \) -print0 \
    | sort -z \
    | xargs -0 shasum -a 256
}

echo "Watching changelog changes. Environment: ${ENV_NAME}. Stop with Ctrl+C."
"$ROOT/pipeline/apply-db-changes.sh" "$ENV_NAME"
last="$(fingerprint)"

while true; do
  sleep 2
  now="$(fingerprint)"
  if [[ "$now" != "$last" ]]; then
    sleep 1
    now="$(fingerprint)"
    echo "Changelog changed. Applying to ${ENV_NAME}."
    "$ROOT/pipeline/apply-db-changes.sh" "$ENV_NAME"
    last="$(fingerprint)"
  fi
done
