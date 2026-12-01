#!/usr/bin/env bash
# One YAML file per table, and one line in schema/changelog.log per change.
# The SQL runs on the practice PostgreSQL database.
#
# Usage, from the project folder:
#   pipeline/table-version.sh create_table --table orders --column id:BIGINT:no --primary-key id --description "Create orders"
#   pipeline/table-version.sh apply_change --table orders --add-column email --type VARCHAR --nullable yes --description "added column email to orders"
#   pipeline/table-version.sh revert_change <changeset_id>
#   pipeline/table-version.sh list_changes orders
#   pipeline/table-version.sh validate

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
exec python3 -m schema_version.cli --root "$ROOT" "$@"
