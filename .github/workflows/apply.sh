#!/usr/bin/env bash
# Apply pending changesets. Skip when this environment has no connection yet.
set -euo pipefail

target="${TARGET_ENV:-database}"

if [[ -z "${LIQUIBASE_URL:-}" || -z "${LIQUIBASE_USERNAME:-}" || -z "${LIQUIBASE_PASSWORD:-}" ]]; then
  echo "::notice::Add LIQUIBASE_URL, LIQUIBASE_USERNAME, and LIQUIBASE_PASSWORD to the ${target} environment. Apply was skipped."
  {
    echo "### ${target} was not updated"
    echo "Add \`LIQUIBASE_URL\`, \`LIQUIBASE_USERNAME\`, and \`LIQUIBASE_PASSWORD\` to the **${target}** environment, then run this workflow again."
  } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  exit 0
fi

chmod +x pipeline/ci-liquibase.sh
pipeline/ci-liquibase.sh update
