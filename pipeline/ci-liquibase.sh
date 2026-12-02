#!/usr/bin/env bash
# Run one Liquibase command against db.changelog-postgres.xml.
# The database address and login come from the environment:
#   LIQUIBASE_URL, LIQUIBASE_USERNAME, LIQUIBASE_PASSWORD
#
# GitHub-hosted runners reach the temporary Postgres service through the host
# network. A remote dev, stage, or prod database uses the same path.

set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: pipeline/ci-liquibase.sh <liquibase-command> [args...]" >&2
  exit 1
fi

: "${LIQUIBASE_URL:?LIQUIBASE_URL is required}"
: "${LIQUIBASE_USERNAME:?LIQUIBASE_USERNAME is required}"
: "${LIQUIBASE_PASSWORD:?LIQUIBASE_PASSWORD is required}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

docker run --rm --network host \
  -e LIQUIBASE_ANALYTICS_ENABLED=false \
  -e TZ=UTC \
  -v "$ROOT":/work \
  liquibase:4.33 \
  --search-path=/work/liquibase-secure-6.0.0 \
  --changelog-file=db.changelog-postgres.xml \
  --url="$LIQUIBASE_URL" \
  --username="$LIQUIBASE_USERNAME" \
  --password="$LIQUIBASE_PASSWORD" \
  "$@"
