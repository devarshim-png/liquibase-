"""Create, change, and revert tables. One YAML file per table, one central log."""

from __future__ import annotations

import copy
import fcntl
import json
import os
import re
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable

from schema_version.ulid import new_ulid
from schema_version.yamlio import dumps, loads

TABLE_NAME = re.compile(r"^[a-z][a-z0-9_]*$")
COLUMN_TYPE = re.compile(r"^[A-Z][A-Z0-9_]*(?:\([0-9]+(?:,[0-9]+)?\))?$")
UNSAFE = re.compile(r"[;\n\r]|--")

Clock = Callable[[], str]
IdFactory = Callable[[set[str]], str]


class VersionError(Exception):
    """The table files, the log, or the current definition rejected the command."""


class SqlExecutor:
    def execute(self, sql: str) -> None:
        raise NotImplementedError


class RecordingExecutor(SqlExecutor):
    def __init__(self, fail: bool = False) -> None:
        self.sql: list[str] = []
        self.fail = fail

    def execute(self, sql: str) -> None:
        if self.fail:
            raise RuntimeError("database rejected the statement")
        self.sql.append(sql)


def create_table(
    root: Path,
    *,
    table: str,
    columns: list[dict[str, Any]],
    primary_key: list[str],
    description: str,
    author: str,
    executor: SqlExecutor,
    clock: Clock | None = None,
    ids: IdFactory | None = None,
) -> str:
    table = _table_name(table)
    _author(author)
    _description(description)
    definition = _new_definition(columns, primary_key)
    sql = _create_sql(table, definition)
    operation = {"op": "create_table", "definition": copy.deepcopy(definition)}
    down = {"op": "clear_definition"}

    def build(known: set[str]) -> tuple[dict[str, Any], dict[str, Any], str, str]:
        if _table_path(root, table).exists():
            raise VersionError(f"Table file schema/tables/{table}.yaml already exists.")
        changeset = _changeset(
            known, "CREATE", description, author, sql, operation, _drop_sql(table), down, clock, ids
        )
        document = {
            "table": table,
            "current_version": changeset["changeset_id"],
            "definition": copy.deepcopy(definition),
            "changesets": [changeset],
        }
        return document, _log_entry(changeset, table, f"{table}.yaml"), sql, table

    return _change(root, None, table, build, executor)


def apply_change(
    root: Path,
    *,
    table: str,
    description: str,
    author: str,
    kind: str,
    spec: dict[str, Any],
    executor: SqlExecutor,
    clock: Clock | None = None,
    ids: IdFactory | None = None,
) -> str:
    table = _table_name(table)
    _author(author)
    _description(description)

    def build(known: set[str]) -> tuple[dict[str, Any], dict[str, Any], str, str]:
        document = _load_table(root, table)
        if document["definition"].get("dropped"):
            raise VersionError(f"Table {table} is dropped.")
        action, new_table, definition, sql, operation, down_sql, down_op = _plan(
            table, document["definition"], kind, spec
        )
        changeset = _changeset(
            known, action, description, author, sql, operation, down_sql, down_op, clock, ids
        )
        document["table"] = new_table
        document["definition"] = definition
        document["changesets"].append(changeset)
        document["current_version"] = changeset["changeset_id"]
        return document, _log_entry(changeset, new_table, f"{new_table}.yaml"), sql, new_table

    return _change(root, table, None, build, executor)


def revert_change(
    root: Path,
    changeset_id: str,
    *,
    author: str,
    executor: SqlExecutor,
    clock: Clock | None = None,
    ids: IdFactory | None = None,
) -> str:
    _author(author)
    if not changeset_id:
        raise VersionError("changeset_id is required.")

    def build(known: set[str]) -> tuple[dict[str, Any], dict[str, Any], str, str]:
        found = _find_changeset(root, changeset_id)
        if found is None:
            raise VersionError(f"Changeset {changeset_id} was not found.")
        path, document, changeset = found
        if _already_reverted(document, changeset_id):
            raise VersionError(f"Changeset {changeset_id} is already reverted.")
        table = document["table"]
        try:
            new_table, definition = _apply_op(
                table, document["definition"], changeset["down"]["operation"]
            )
        except VersionError as exc:
            raise VersionError(
                f"Table {table} is not in a state that can revert {changeset_id}. {exc}"
            ) from exc
        description = f"Reverted changeset {changeset_id}: {changeset['description']}"
        down = changeset["up"]
        revert = _changeset(
            known,
            "REVERT",
            description,
            author,
            changeset["down"]["sql"],
            changeset["down"]["operation"],
            down["sql"],
            down["operation"],
            clock,
            ids,
        )
        document["table"] = new_table
        document["definition"] = definition
        document["changesets"].append(revert)
        document["current_version"] = revert["changeset_id"]
        return document, _log_entry(revert, new_table, f"{new_table}.yaml"), changeset["down"]["sql"], new_table

    current = _find_changeset(root, changeset_id)
    if current is None:
        raise VersionError(f"Changeset {changeset_id} was not found.")
    old_table = current[1]["table"]
    return _change(root, old_table, None, build, executor)


def list_changes(root: Path, table: str) -> list[dict[str, Any]]:
    table = _table_name(table)
    document = _load_table(root, table)
    return copy.deepcopy(document["changesets"])


def validate(root: Path) -> None:
    documents = _load_documents(root)
    log_entries = _read_log(root)
    seen: dict[str, tuple[str, dict[str, Any]]] = {}
    for path, document in documents:
        expected = path.stem
        if document.get("table") != expected:
            raise VersionError(
                f"{path.name} says the table is {document.get('table')!r}, not {expected}."
            )
        changesets = document.get("changesets") or []
        if not changesets:
            raise VersionError(f"{path.name} has no changesets.")
        last = changesets[-1]["changeset_id"]
        if document.get("current_version") != last:
            raise VersionError(
                f"{path.name} current_version is {document.get('current_version')!r}; the last changeset is {last}."
            )
        for changeset in changesets:
            cid = changeset["changeset_id"]
            if cid in seen:
                raise VersionError(f"Changeset {cid} appears in more than one table file.")
            seen[cid] = (path.name, changeset)
    log_ids: dict[str, dict[str, Any]] = {}
    for entry in log_entries:
        cid = entry.get("changeset_id")
        if not cid or cid in log_ids:
            raise VersionError(f"Change log changeset {cid!r} is missing or repeated.")
        log_ids[cid] = entry
        if cid not in seen:
            raise VersionError(f"Change log changeset {cid} is not in a table file.")
        filename, changeset = seen[cid]
        for field in ("action", "description", "timestamp", "author"):
            if entry.get(field) != changeset.get(field):
                raise VersionError(f"Change log {field} for {cid} does not match {filename}.")
        if entry.get("status") != "applied":
            raise VersionError(f"Change log status for {cid} is not applied.")
        if entry.get("file") != filename and entry.get("table") == Path(filename).stem:
            raise VersionError(f"Change log file for {cid} does not match {filename}.")
    for cid, (filename, _changeset) in seen.items():
        if cid not in log_ids:
            raise VersionError(f"Changeset {cid} in {filename} is missing from schema/changelog.log.")


def _plan(
    table: str, definition: dict[str, Any], kind: str, spec: dict[str, Any]
) -> tuple[str, str, dict[str, Any], str, dict[str, Any], str, dict[str, Any]]:
    if kind == "add_column":
        column = _column(spec["name"], spec["type"], spec["nullable"], spec.get("default"))
        op = {"op": "add_column", "column": column}
        down = {"op": "drop_column", "name": column["name"], "expect": copy.deepcopy(column)}
        new_table, new_def = _apply_op(table, definition, op)
        return (
            "ALTER",
            new_table,
            new_def,
            _add_column_sql(table, column),
            op,
            _drop_column_sql(table, column["name"]),
            down,
        )
    if kind == "drop_column":
        name = _table_name(spec["name"])
        current = _require_column(definition, name)
        op = {"op": "drop_column", "name": name, "expect": copy.deepcopy(current)}
        down = {"op": "add_column", "column": copy.deepcopy(current)}
        new_table, new_def = _apply_op(table, definition, op)
        return (
            "ALTER",
            new_table,
            new_def,
            _drop_column_sql(table, name),
            op,
            _add_column_sql(table, current),
            down,
        )
    if kind == "alter_column":
        before = _require_column(definition, _table_name(spec["name"]))
        after = copy.deepcopy(before)
        if spec.get("type") is not None:
            after["type"] = _column_type(spec["type"])
        if spec.get("nullable") is not None:
            after["nullable"] = bool(spec["nullable"])
        if spec.get("drop_default"):
            after["default"] = None
        elif spec.get("default") is not None:
            after["default"] = _default_literal(spec["default"])
        if after == before:
            raise VersionError(f"Nothing changed on column {before['name']}.")
        op = {"op": "alter_column", "before": before, "after": after}
        down = {"op": "alter_column", "before": after, "after": before}
        new_table, new_def = _apply_op(table, definition, op)
        return (
            "ALTER",
            new_table,
            new_def,
            _alter_column_sql(table, before, after),
            op,
            _alter_column_sql(table, after, before),
            down,
        )
    if kind == "rename_column":
        old = _table_name(spec["old"])
        new = _table_name(spec["new"])
        _require_column(definition, old)
        op = {"op": "rename_column", "old": old, "new": new}
        down = {"op": "rename_column", "old": new, "new": old}
        new_table, new_def = _apply_op(table, definition, op)
        return (
            "ALTER",
            new_table,
            new_def,
            f"ALTER TABLE {_q(table)} RENAME COLUMN {_q(old)} TO {_q(new)};",
            op,
            f"ALTER TABLE {_q(table)} RENAME COLUMN {_q(new)} TO {_q(old)};",
            down,
        )
    if kind == "add_index":
        index = _index(spec["name"], spec["columns"], bool(spec.get("unique", False)))
        _require_columns(definition, index["columns"])
        op = {"op": "add_index", "index": index}
        down = {"op": "drop_index", "name": index["name"], "expect": copy.deepcopy(index)}
        new_table, new_def = _apply_op(table, definition, op)
        unique = "UNIQUE " if index["unique"] else ""
        cols = ", ".join(_q(name) for name in index["columns"])
        return (
            "ALTER",
            new_table,
            new_def,
            f"CREATE {unique}INDEX {_q(index['name'])} ON {_q(table)} ({cols});",
            op,
            f"DROP INDEX {_q(index['name'])};",
            down,
        )
    if kind == "drop_index":
        name = _table_name(spec["name"])
        index = _require_index(definition, name)
        op = {"op": "drop_index", "name": name, "expect": copy.deepcopy(index)}
        down = {"op": "add_index", "index": copy.deepcopy(index)}
        new_table, new_def = _apply_op(table, definition, op)
        unique = "UNIQUE " if index["unique"] else ""
        cols = ", ".join(_q(column) for column in index["columns"])
        return (
            "ALTER",
            new_table,
            new_def,
            f"DROP INDEX {_q(name)};",
            op,
            f"CREATE {unique}INDEX {_q(name)} ON {_q(table)} ({cols});",
            down,
        )
    if kind == "add_constraint":
        constraint = _constraint(spec)
        _require_columns(definition, constraint.get("columns") or [])
        op = {"op": "add_constraint", "constraint": constraint}
        down = {
            "op": "drop_constraint",
            "name": constraint["name"],
            "expect": copy.deepcopy(constraint),
        }
        new_table, new_def = _apply_op(table, definition, op)
        return (
            "ALTER",
            new_table,
            new_def,
            _add_constraint_sql(table, constraint),
            op,
            f"ALTER TABLE {_q(table)} DROP CONSTRAINT {_q(constraint['name'])};",
            down,
        )
    if kind == "drop_constraint":
        name = _table_name(spec["name"])
        constraint = _require_constraint(definition, name)
        op = {"op": "drop_constraint", "name": name, "expect": copy.deepcopy(constraint)}
        down = {"op": "add_constraint", "constraint": copy.deepcopy(constraint)}
        new_table, new_def = _apply_op(table, definition, op)
        return (
            "ALTER",
            new_table,
            new_def,
            f"ALTER TABLE {_q(table)} DROP CONSTRAINT {_q(name)};",
            op,
            _add_constraint_sql(table, constraint),
            down,
        )
    if kind == "rename_table":
        new_name = _table_name(spec["name"])
        if new_name == table:
            raise VersionError("The new table name is the same as the current name.")
        op = {"op": "rename_table", "old": table, "new": new_name}
        down = {"op": "rename_table", "old": new_name, "new": table}
        new_table, new_def = _apply_op(table, definition, op)
        return (
            "ALTER",
            new_table,
            new_def,
            f"ALTER TABLE {_q(table)} RENAME TO {_q(new_name)};",
            op,
            f"ALTER TABLE {_q(new_name)} RENAME TO {_q(table)};",
            down,
        )
    if kind == "drop_table":
        snapshot = copy.deepcopy(definition)
        op = {"op": "clear_definition"}
        down = {"op": "restore_definition", "definition": snapshot, "table": table}
        new_table, new_def = _apply_op(table, definition, op)
        return ("DROP", new_table, new_def, _drop_sql(table), op, _create_sql(table, snapshot), down)
    raise VersionError(f"Unknown change {kind}.")


def _apply_op(table: str, definition: dict[str, Any], op: dict[str, Any]) -> tuple[str, dict[str, Any]]:
    definition = copy.deepcopy(definition)
    kind = op["op"]
    if kind == "create_table":
        return table, copy.deepcopy(op["definition"])
    if kind == "restore_definition":
        return op.get("table", table), copy.deepcopy(op["definition"])
    if kind == "clear_definition":
        if definition.get("dropped"):
            raise VersionError("Table is already dropped.")
        return table, {
            "columns": [],
            "primary_key": [],
            "indexes": [],
            "constraints": [],
            "dropped": True,
        }
    if definition.get("dropped"):
        raise VersionError(f"Table {table} is dropped.")
    if kind == "add_column":
        column = op["column"]
        if any(item["name"] == column["name"] for item in definition["columns"]):
            raise VersionError(f"Column {column['name']} already exists.")
        definition["columns"].append(copy.deepcopy(column))
        return table, definition
    if kind == "drop_column":
        current = _require_column(definition, op["name"])
        if "expect" in op and current != op["expect"]:
            raise VersionError(f"Column {op['name']} no longer matches the changeset.")
        definition["columns"] = [item for item in definition["columns"] if item["name"] != op["name"]]
        definition["primary_key"] = [name for name in definition["primary_key"] if name != op["name"]]
        definition["indexes"] = [
            index
            for index in definition["indexes"]
            if op["name"] not in index["columns"]
        ]
        definition["constraints"] = [
            item
            for item in definition["constraints"]
            if op["name"] not in (item.get("columns") or [])
        ]
        return table, definition
    if kind == "alter_column":
        current = _require_column(definition, op["before"]["name"])
        if current != op["before"]:
            raise VersionError(f"Column {op['before']['name']} no longer matches the changeset.")
        definition["columns"] = [
            op["after"] if item["name"] == op["before"]["name"] else item for item in definition["columns"]
        ]
        return table, definition
    if kind == "rename_column":
        _require_column(definition, op["old"])
        if any(item["name"] == op["new"] for item in definition["columns"]):
            raise VersionError(f"Column {op['new']} already exists.")
        for item in definition["columns"]:
            if item["name"] == op["old"]:
                item["name"] = op["new"]
        definition["primary_key"] = [op["new"] if name == op["old"] else name for name in definition["primary_key"]]
        for index in definition["indexes"]:
            index["columns"] = [op["new"] if name == op["old"] else name for name in index["columns"]]
        for constraint in definition["constraints"]:
            if constraint.get("columns"):
                constraint["columns"] = [
                    op["new"] if name == op["old"] else name for name in constraint["columns"]
                ]
        return table, definition
    if kind == "add_index":
        index = op["index"]
        if any(item["name"] == index["name"] for item in definition["indexes"]):
            raise VersionError(f"Index {index['name']} already exists.")
        _require_columns(definition, index["columns"])
        definition["indexes"].append(copy.deepcopy(index))
        return table, definition
    if kind == "drop_index":
        current = _require_index(definition, op["name"])
        if "expect" in op and current != op["expect"]:
            raise VersionError(f"Index {op['name']} no longer matches the changeset.")
        definition["indexes"] = [item for item in definition["indexes"] if item["name"] != op["name"]]
        return table, definition
    if kind == "add_constraint":
        constraint = op["constraint"]
        if any(item["name"] == constraint["name"] for item in definition["constraints"]):
            raise VersionError(f"Constraint {constraint['name']} already exists.")
        _require_columns(definition, constraint.get("columns") or [])
        definition["constraints"].append(copy.deepcopy(constraint))
        return table, definition
    if kind == "drop_constraint":
        current = _require_constraint(definition, op["name"])
        if "expect" in op and current != op["expect"]:
            raise VersionError(f"Constraint {op['name']} no longer matches the changeset.")
        definition["constraints"] = [
            item for item in definition["constraints"] if item["name"] != op["name"]
        ]
        return table, definition
    if kind == "rename_table":
        if table != op["old"]:
            raise VersionError(f"Table is {table}, not {op['old']}.")
        return op["new"], definition
    raise VersionError(f"Unknown operation {kind}.")


def _change(root: Path, old_table: str | None, preset_new: str | None, build, executor: SqlExecutor) -> str:
    schema = root / "schema"
    schema.mkdir(parents=True, exist_ok=True)
    lock_path = schema / ".lock"
    with lock_path.open("a+") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        try:
            known = _known_ids(root)
            document, entry, sql, new_table = build(known)
            if preset_new is not None:
                new_table = preset_new
            if old_table is not None and _table_path(root, new_table).exists() and new_table != old_table:
                raise VersionError(f"Table file schema/tables/{new_table}.yaml already exists.")
            _commit(root, old_table, new_table, document, entry)
            try:
                executor.execute(sql)
            except Exception:
                _restore(root)
                raise
            _clear_backup(root)
            return document["current_version"]
        finally:
            fcntl.flock(lock.fileno(), fcntl.LOCK_UN)


def _commit(root: Path, old_table: str | None, new_table: str, document: dict[str, Any], entry: dict[str, Any]) -> None:
    tables = _tables_dir(root)
    tables.mkdir(parents=True, exist_ok=True)
    new_path = _table_path(root, new_table)
    old_path = _table_path(root, old_table) if old_table else None
    log_path = _log_path(root)
    backup = _backup_dir(root)
    if backup.exists():
        _clear_backup(root)
    backup.mkdir()
    if old_path and old_path.exists():
        (backup / "old.yaml").write_bytes(old_path.read_bytes())
        (backup / "old.name").write_text(old_path.name)
    if new_path.exists() and new_path != old_path:
        (backup / "new.yaml").write_bytes(new_path.read_bytes())
    if log_path.exists():
        (backup / "changelog.log").write_bytes(log_path.read_bytes())
    (backup / "new.name").write_text(new_path.name)
    body = dumps(document)
    log_line = json.dumps(entry, ensure_ascii=False, separators=(",", ":")) + "\n"
    tmp_table = new_path.with_suffix(".yaml.tmp")
    tmp_log = log_path.with_suffix(".log.tmp")
    tmp_table.write_text(body)
    previous_log = log_path.read_text() if log_path.exists() else ""
    tmp_log.write_text(previous_log + log_line)
    os.replace(tmp_table, new_path)
    try:
        os.replace(tmp_log, log_path)
    except Exception:
        _restore(root)
        raise
    if old_path and old_path != new_path and old_path.exists():
        old_path.unlink()


def _restore(root: Path) -> None:
    backup = _backup_dir(root)
    if not backup.exists():
        return
    new_name = (backup / "new.name").read_text().strip()
    new_path = _tables_dir(root) / new_name
    old_name_path = backup / "old.name"
    old_path = _tables_dir(root) / old_name_path.read_text().strip() if old_name_path.exists() else None
    log_path = _log_path(root)
    saved_log = backup / "changelog.log"
    if saved_log.exists():
        os.replace(saved_log, log_path)
    elif log_path.exists():
        log_path.unlink()
    if old_path is not None and (backup / "old.yaml").exists():
        old_path.write_bytes((backup / "old.yaml").read_bytes())
    if (backup / "new.yaml").exists():
        new_path.write_bytes((backup / "new.yaml").read_bytes())
    elif new_path.exists() and (old_path is None or new_path != old_path):
        new_path.unlink()
    _clear_backup(root)


def _clear_backup(root: Path) -> None:
    backup = _backup_dir(root)
    if not backup.exists():
        return
    for path in backup.iterdir():
        path.unlink()
    backup.rmdir()


def _changeset(
    known: set[str],
    action: str,
    description: str,
    author: str,
    up_sql: str,
    up_op: dict[str, Any],
    down_sql: str,
    down_op: dict[str, Any],
    clock: Clock | None,
    ids: IdFactory | None,
) -> dict[str, Any]:
    factory = ids or _unique_id
    changeset_id = factory(known)
    if changeset_id in known:
        raise VersionError(f"Changeset id {changeset_id} is already used.")
    known.add(changeset_id)
    return {
        "changeset_id": changeset_id,
        "action": action,
        "description": description,
        "timestamp": (clock or _now)(),
        "author": author,
        "up": {"sql": up_sql, "operation": copy.deepcopy(up_op)},
        "down": {"sql": down_sql, "operation": copy.deepcopy(down_op)},
    }


def _log_entry(changeset: dict[str, Any], table: str, filename: str) -> dict[str, Any]:
    return {
        "changeset_id": changeset["changeset_id"],
        "table": table,
        "file": filename,
        "action": changeset["action"],
        "description": changeset["description"],
        "timestamp": changeset["timestamp"],
        "author": changeset["author"],
        "status": "applied",
    }


def _unique_id(known: set[str]) -> str:
    for _ in range(5):
        changeset_id = new_ulid()
        if changeset_id not in known:
            return changeset_id
    raise VersionError("Could not generate a unique changeset id.")


def _now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _known_ids(root: Path) -> set[str]:
    found: set[str] = set()
    for _path, document in _load_documents(root):
        for changeset in document["changesets"]:
            found.add(changeset["changeset_id"])
    return found


def _find_changeset(root: Path, changeset_id: str) -> tuple[Path, dict[str, Any], dict[str, Any]] | None:
    for path, document in _load_documents(root):
        for changeset in document["changesets"]:
            if changeset["changeset_id"] == changeset_id:
                return path, document, changeset
    return None


def _already_reverted(document: dict[str, Any], changeset_id: str) -> bool:
    prefix = f"Reverted changeset {changeset_id}:"
    return any(
        changeset["action"] == "REVERT" and str(changeset["description"]).startswith(prefix)
        for changeset in document["changesets"]
    )


def _load_documents(root: Path) -> list[tuple[Path, dict[str, Any]]]:
    tables = _tables_dir(root)
    if not tables.exists():
        return []
    documents = []
    for path in sorted(tables.glob("*.yaml")):
        document = loads(path.read_text())
        if not isinstance(document, dict):
            raise VersionError(f"{path.name} is not a table document.")
        documents.append((path, document))
    return documents


def _load_table(root: Path, table: str) -> dict[str, Any]:
    path = _table_path(root, table)
    if not path.exists():
        raise VersionError(f"Table file schema/tables/{table}.yaml does not exist.")
    document = loads(path.read_text())
    if document.get("table") != table:
        raise VersionError(f"{path.name} says the table is {document.get('table')!r}.")
    return document


def _read_log(root: Path) -> list[dict[str, Any]]:
    path = _log_path(root)
    if not path.exists():
        return []
    entries = []
    for line_number, line in enumerate(path.read_text().splitlines(), start=1):
        if not line.strip():
            continue
        try:
            entry = json.loads(line)
        except json.JSONDecodeError as exc:
            raise VersionError(f"schema/changelog.log line {line_number} is not JSON.") from exc
        entries.append(entry)
    return entries


def _tables_dir(root: Path) -> Path:
    return root / "schema" / "tables"


def _table_path(root: Path, table: str) -> Path:
    return _tables_dir(root) / f"{table}.yaml"


def _log_path(root: Path) -> Path:
    return root / "schema" / "changelog.log"


def _backup_dir(root: Path) -> Path:
    return root / "schema" / ".commit-backup"


def _new_definition(columns: list[dict[str, Any]], primary_key: list[str]) -> dict[str, Any]:
    if not columns:
        raise VersionError("A table needs at least one column.")
    parsed = [_column(item["name"], item["type"], item["nullable"], item.get("default")) for item in columns]
    names = [item["name"] for item in parsed]
    if len(names) != len(set(names)):
        raise VersionError("Column names must be unique.")
    if not primary_key:
        raise VersionError("A table needs a primary key.")
    keys = [_table_name(name) for name in primary_key]
    missing = [name for name in keys if name not in names]
    if missing:
        raise VersionError(f"Primary key column {missing[0]} is not in the table.")
    for item in parsed:
        if item["name"] in keys:
            item["nullable"] = False
    return {
        "columns": parsed,
        "primary_key": keys,
        "indexes": [],
        "constraints": [],
        "dropped": False,
    }


def _column(name: str, column_type: str, nullable: bool, default: str | None) -> dict[str, Any]:
    return {
        "name": _table_name(name),
        "type": _column_type(column_type),
        "nullable": bool(nullable),
        "default": None if default is None else _default_literal(default),
    }


def _index(name: str, columns: list[str], unique: bool) -> dict[str, Any]:
    parsed = [_table_name(column) for column in columns]
    if not parsed:
        raise VersionError("An index needs at least one column.")
    return {"name": _table_name(name), "columns": parsed, "unique": unique}


def _constraint(spec: dict[str, Any]) -> dict[str, Any]:
    name = _table_name(spec["name"])
    kind = str(spec["type"]).upper()
    if kind == "UNIQUE":
        columns = [_table_name(column) for column in spec.get("columns") or []]
        if not columns:
            raise VersionError("A unique constraint needs at least one column.")
        return {"name": name, "type": "UNIQUE", "columns": columns, "expression": None}
    if kind == "CHECK":
        expression = str(spec.get("expression") or "")
        _description(expression)
        if not expression:
            raise VersionError("A check constraint needs an expression.")
        return {"name": name, "type": "CHECK", "columns": [], "expression": expression}
    raise VersionError("Constraint type must be UNIQUE or CHECK.")


def _require_column(definition: dict[str, Any], name: str) -> dict[str, Any]:
    for column in definition["columns"]:
        if column["name"] == name:
            return copy.deepcopy(column)
    raise VersionError(f"Column {name} is not in the table.")


def _require_columns(definition: dict[str, Any], names: list[str]) -> None:
    for name in names:
        _require_column(definition, name)


def _require_index(definition: dict[str, Any], name: str) -> dict[str, Any]:
    for index in definition["indexes"]:
        if index["name"] == name:
            return copy.deepcopy(index)
    raise VersionError(f"Index {name} is not in the table.")


def _require_constraint(definition: dict[str, Any], name: str) -> dict[str, Any]:
    for constraint in definition["constraints"]:
        if constraint["name"] == name:
            return copy.deepcopy(constraint)
    raise VersionError(f"Constraint {name} is not in the table.")


def _create_sql(table: str, definition: dict[str, Any]) -> str:
    parts = [_column_sql(column) for column in definition["columns"]]
    keys = ", ".join(_q(name) for name in definition["primary_key"])
    parts.append(f"PRIMARY KEY ({keys})")
    sql = f"CREATE TABLE {_q(table)} ({', '.join(parts)});"
    extras = []
    for index in definition["indexes"]:
        unique = "UNIQUE " if index["unique"] else ""
        cols = ", ".join(_q(name) for name in index["columns"])
        extras.append(f"CREATE {unique}INDEX {_q(index['name'])} ON {_q(table)} ({cols});")
    for constraint in definition["constraints"]:
        extras.append(_add_constraint_sql(table, constraint))
    return " ".join([sql, *extras])


def _column_sql(column: dict[str, Any]) -> str:
    parts = [_q(column["name"]), column["type"]]
    if column["default"] is not None:
        parts.append(f"DEFAULT {column['default']}")
    if not column["nullable"]:
        parts.append("NOT NULL")
    return " ".join(parts)


def _add_column_sql(table: str, column: dict[str, Any]) -> str:
    return f"ALTER TABLE {_q(table)} ADD COLUMN {_column_sql(column)};"


def _drop_column_sql(table: str, name: str) -> str:
    return f"ALTER TABLE {_q(table)} DROP COLUMN {_q(name)};"


def _drop_sql(table: str) -> str:
    return f"DROP TABLE {_q(table)};"


def _alter_column_sql(table: str, before: dict[str, Any], after: dict[str, Any]) -> str:
    statements = []
    column = _q(before["name"])
    if before["type"] != after["type"]:
        statements.append(
            f"ALTER TABLE {_q(table)} ALTER COLUMN {column} TYPE {after['type']};"
        )
    if before["nullable"] != after["nullable"]:
        null_sql = "DROP NOT NULL" if after["nullable"] else "SET NOT NULL"
        statements.append(f"ALTER TABLE {_q(table)} ALTER COLUMN {column} {null_sql};")
    if before["default"] != after["default"]:
        if after["default"] is None:
            statements.append(f"ALTER TABLE {_q(table)} ALTER COLUMN {column} DROP DEFAULT;")
        else:
            statements.append(
                f"ALTER TABLE {_q(table)} ALTER COLUMN {column} SET DEFAULT {after['default']};"
            )
    return " ".join(statements)


def _add_constraint_sql(table: str, constraint: dict[str, Any]) -> str:
    if constraint["type"] == "UNIQUE":
        cols = ", ".join(_q(name) for name in constraint["columns"])
        return f"ALTER TABLE {_q(table)} ADD CONSTRAINT {_q(constraint['name'])} UNIQUE ({cols});"
    return (
        f"ALTER TABLE {_q(table)} ADD CONSTRAINT {_q(constraint['name'])} "
        f"CHECK ({constraint['expression']});"
    )


def _q(name: str) -> str:
    _table_name(name)
    return '"' + name + '"'


def _table_name(name: str) -> str:
    if not isinstance(name, str) or not TABLE_NAME.fullmatch(name):
        raise VersionError(
            "Names must be lowercase snake_case: a letter, then letters, numbers, or underscores."
        )
    return name


def _column_type(value: str) -> str:
    text = value.strip().upper().replace(" ", "")
    if not COLUMN_TYPE.fullmatch(text):
        raise VersionError(f"Column type {value!r} is not supported.")
    return text


def _default_literal(value: str) -> str:
    if UNSAFE.search(value):
        raise VersionError("A default cannot contain a semicolon, a new line, or --.")
    return value.strip()


def _description(value: str) -> None:
    if not isinstance(value, str) or not value.strip():
        raise VersionError("A description is required.")
    if "\n" in value or "\r" in value:
        raise VersionError("A description must be one line.")


def _author(value: str) -> None:
    if not isinstance(value, str) or not value.strip():
        raise VersionError("An author is required.")
    if "\n" in value or "\r" in value or len(value) > 255:
        raise VersionError("Author must be one line of at most 255 characters.")
