"""Commands: create_table, apply_change, revert_change, list_changes, validate."""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from schema_version.postgres import PostgresExecutor
from schema_version.service import (
    VersionError,
    apply_change,
    create_table,
    list_changes,
    revert_change,
    validate,
)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="One definition file per database table.")
    parser.add_argument("--root", default=".", help="Project folder that contains schema/")
    commands = parser.add_subparsers(dest="command", required=True)

    create = commands.add_parser("create_table")
    create.add_argument("--table", required=True)
    create.add_argument("--column", action="append", required=True, help="name:TYPE:yes|no[:default]")
    create.add_argument("--primary-key", action="append", required=True)
    create.add_argument("--description", required=True)
    create.add_argument("--author")

    change = commands.add_parser("apply_change")
    change.add_argument("--table", required=True)
    change.add_argument("--description", required=True)
    change.add_argument("--author")
    change.add_argument("--add-column")
    change.add_argument("--drop-column")
    change.add_argument("--alter-column")
    change.add_argument("--rename-column")
    change.add_argument("--to")
    change.add_argument("--type")
    change.add_argument("--nullable", choices=("yes", "no"))
    change.add_argument("--default")
    change.add_argument("--drop-default", action="store_true")
    change.add_argument("--add-index")
    change.add_argument("--drop-index")
    change.add_argument("--columns")
    change.add_argument("--unique", action="store_true")
    change.add_argument("--add-constraint")
    change.add_argument("--drop-constraint")
    change.add_argument("--constraint-type", choices=("UNIQUE", "CHECK"))
    change.add_argument("--expression")
    change.add_argument("--rename-to")
    change.add_argument("--drop-table", action="store_true")

    revert = commands.add_parser("revert_change")
    revert.add_argument("changeset_id")
    revert.add_argument("--author")

    listing = commands.add_parser("list_changes")
    listing.add_argument("table")

    commands.add_parser("validate")

    args = parser.parse_args(argv)
    root = Path(args.root).resolve()
    author = _author(getattr(args, "author", None))
    try:
        if args.command == "create_table":
            changeset_id = create_table(
                root,
                table=args.table,
                columns=[_parse_column(item) for item in args.column],
                primary_key=args.primary_key,
                description=args.description,
                author=author,
                executor=PostgresExecutor(),
            )
            print(f"Created schema/tables/{args.table}.yaml ({changeset_id}).")
        elif args.command == "apply_change":
            kind, spec = _change_spec(args)
            changeset_id = apply_change(
                root,
                table=args.table,
                description=args.description,
                author=author,
                kind=kind,
                spec=spec,
                executor=PostgresExecutor(),
            )
            print(f"Recorded {changeset_id}.")
        elif args.command == "revert_change":
            changeset_id = revert_change(
                root, args.changeset_id, author=author, executor=PostgresExecutor()
            )
            print(f"Reverted {args.changeset_id} as {changeset_id}.")
        elif args.command == "list_changes":
            for changeset in list_changes(root, args.table):
                print(
                    f"{changeset['timestamp']}  {changeset['changeset_id']}  "
                    f"{changeset['action']}  {changeset['author']}  {changeset['description']}"
                )
        elif args.command == "validate":
            validate(root)
            print("schema/tables and schema/changelog.log match.")
        return 0
    except (VersionError, RuntimeError) as exc:
        print(str(exc), file=sys.stderr)
        return 1


def _author(value: str | None) -> str:
    return value or os.environ.get("LIQUIBASE_EXECUTED_BY") or os.environ.get("USER") or "unknown"


def _parse_column(text: str) -> dict:
    parts = text.split(":")
    if len(parts) not in {3, 4}:
        raise VersionError("A column looks like name:TYPE:yes or name:TYPE:no:0.")
    name, column_type, nullable = parts[0], parts[1], parts[2]
    if nullable not in {"yes", "no"}:
        raise VersionError("Nullable must be yes or no.")
    default = parts[3] if len(parts) == 4 else None
    return {"name": name, "type": column_type, "nullable": nullable == "yes", "default": default}


def _change_spec(args: argparse.Namespace) -> tuple[str, dict]:
    chosen = [
        bool(args.add_column),
        bool(args.drop_column),
        bool(args.alter_column),
        bool(args.rename_column),
        bool(args.add_index),
        bool(args.drop_index),
        bool(args.add_constraint),
        bool(args.drop_constraint),
        bool(args.rename_to),
        bool(args.drop_table),
    ]
    if sum(chosen) != 1:
        raise VersionError("Choose one change: add or drop a column, index, or constraint, alter, rename, or drop the table.")
    if args.add_column:
        if not args.type or args.nullable is None:
            raise VersionError("Adding a column needs --type and --nullable.")
        return "add_column", {
            "name": args.add_column,
            "type": args.type,
            "nullable": args.nullable == "yes",
            "default": args.default,
        }
    if args.drop_column:
        return "drop_column", {"name": args.drop_column}
    if args.alter_column:
        return "alter_column", {
            "name": args.alter_column,
            "type": args.type,
            "nullable": None if args.nullable is None else args.nullable == "yes",
            "default": args.default,
            "drop_default": args.drop_default,
        }
    if args.rename_column:
        if not args.to:
            raise VersionError("Renaming a column needs --to.")
        return "rename_column", {"old": args.rename_column, "new": args.to}
    if args.add_index:
        return "add_index", {
            "name": args.add_index,
            "columns": _csv(args.columns),
            "unique": args.unique,
        }
    if args.drop_index:
        return "drop_index", {"name": args.drop_index}
    if args.add_constraint:
        return "add_constraint", {
            "name": args.add_constraint,
            "type": args.constraint_type or "",
            "columns": _csv(args.columns),
            "expression": args.expression,
        }
    if args.drop_constraint:
        return "drop_constraint", {"name": args.drop_constraint}
    if args.rename_to:
        return "rename_table", {"name": args.rename_to}
    return "drop_table", {}


def _csv(value: str | None) -> list[str]:
    if not value:
        return []
    return [part.strip() for part in value.split(",") if part.strip()]


if __name__ == "__main__":
    raise SystemExit(main())
