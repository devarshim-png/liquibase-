"""Table files, reverts, renames, and the central log."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from schema_version.service import (
    VersionError,
    RecordingExecutor,
    apply_change,
    create_table,
    revert_change,
    validate,
)
from schema_version.yamlio import dumps, loads


def _clock() -> str:
    return "2026-11-24T11:27:00Z"


def _ids(prefix: str):
    counter = {"n": 0}

    def factory(known: set[str]) -> str:
        counter["n"] += 1
        value = f"{prefix}{counter['n']:02d}"
        if value in known:
            raise AssertionError(value)
        return value

    return factory


class TableVersionTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.executor = RecordingExecutor()

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_create_table_uses_the_table_name_as_the_file_name(self) -> None:
        create_table(
            self.root,
            table="users",
            columns=[{"name": "id", "type": "BIGINT", "nullable": False}],
            primary_key=["id"],
            description="Create users",
            author="ada",
            executor=self.executor,
            clock=_clock,
            ids=_ids("01HX7K"),
        )
        path = self.root / "schema" / "tables" / "users.yaml"
        self.assertTrue(path.is_file())
        self.assertEqual(list((self.root / "schema" / "tables").glob("*.yaml")), [path])
        document = loads(path.read_text())
        self.assertEqual(document["table"], "users")
        self.assertEqual(document["current_version"], document["changesets"][-1]["changeset_id"])
        self.assertEqual(document["definition"]["columns"][0]["name"], "id")
        self.assertIn("CREATE TABLE", self.executor.sql[0])
        validate(self.root)

    def test_alter_appends_to_the_same_file(self) -> None:
        self._users()
        original = loads((self.root / "schema" / "tables" / "users.yaml").read_text())
        first = copy_changeset(original["changesets"][0])
        apply_change(
            self.root,
            table="users",
            description="added column email to users",
            author="ada",
            kind="add_column",
            spec={"name": "email", "type": "VARCHAR", "nullable": True, "default": None},
            executor=self.executor,
            clock=_clock,
            ids=_ids("01HX7M"),
        )
        files = list((self.root / "schema" / "tables").glob("*.yaml"))
        self.assertEqual([path.name for path in files], ["users.yaml"])
        document = loads(files[0].read_text())
        self.assertEqual(copy_changeset(document["changesets"][0]), first)
        self.assertEqual([column["name"] for column in document["definition"]["columns"]], ["id", "email"])
        self.assertEqual(document["changesets"][1]["action"], "ALTER")
        self.assertEqual(document["current_version"], document["changesets"][1]["changeset_id"])
        validate(self.root)

    def test_revert_records_a_new_changeset_and_names_the_original_id(self) -> None:
        self._users()
        added = apply_change(
            self.root,
            table="users",
            description="added column email to users",
            author="ada",
            kind="add_column",
            spec={"name": "email", "type": "VARCHAR", "nullable": True, "default": None},
            executor=self.executor,
            clock=_clock,
            ids=_ids("01HX7M"),
        )
        before = loads((self.root / "schema" / "tables" / "users.yaml").read_text())
        original = copy_changeset(before["changesets"][1])
        revert_change(
            self.root,
            added,
            author="ada",
            executor=self.executor,
            clock=_clock,
            ids=_ids("01HX7N"),
        )
        document = loads((self.root / "schema" / "tables" / "users.yaml").read_text())
        self.assertEqual(copy_changeset(document["changesets"][1]), original)
        revert = document["changesets"][-1]
        self.assertEqual(revert["action"], "REVERT")
        self.assertIn(added, revert["description"])
        self.assertTrue(revert["description"].startswith(f"Reverted changeset {added}:"))
        self.assertEqual([column["name"] for column in document["definition"]["columns"]], ["id"])
        self.assertIn("DROP COLUMN", self.executor.sql[-1])
        validate(self.root)

    def test_second_revert_of_the_same_changeset_is_rejected(self) -> None:
        self._users()
        added = apply_change(
            self.root,
            table="users",
            description="added column email to users",
            author="ada",
            kind="add_column",
            spec={"name": "email", "type": "VARCHAR", "nullable": True, "default": None},
            executor=self.executor,
            clock=_clock,
            ids=_ids("01HX7M"),
        )
        revert_change(self.root, added, author="ada", executor=self.executor, clock=_clock, ids=_ids("01HX7N"))
        with self.assertRaises(VersionError) as caught:
            revert_change(self.root, added, author="ada", executor=self.executor, clock=_clock, ids=_ids("01HX7P"))
        self.assertIn("already reverted", str(caught.exception))
        document = loads((self.root / "schema" / "tables" / "users.yaml").read_text())
        self.assertEqual(len(document["changesets"]), 3)

    def test_rename_replaces_the_file_and_keeps_the_history(self) -> None:
        self._users()
        apply_change(
            self.root,
            table="users",
            description="rename users to accounts",
            author="ada",
            kind="rename_table",
            spec={"name": "accounts"},
            executor=self.executor,
            clock=_clock,
            ids=_ids("01HX7M"),
        )
        tables = self.root / "schema" / "tables"
        self.assertFalse((tables / "users.yaml").exists())
        document = loads((tables / "accounts.yaml").read_text())
        self.assertEqual(document["table"], "accounts")
        self.assertEqual(document["changesets"][0]["action"], "CREATE")
        self.assertEqual(document["changesets"][-1]["action"], "ALTER")
        self.assertIn("RENAME TO", self.executor.sql[-1])
        validate(self.root)

    def test_log_and_table_file_share_changeset_ids(self) -> None:
        self._users()
        apply_change(
            self.root,
            table="users",
            description="added column email to users",
            author="ada",
            kind="add_column",
            spec={"name": "email", "type": "VARCHAR", "nullable": True, "default": None},
            executor=self.executor,
            clock=_clock,
            ids=_ids("01HX7M"),
        )
        document = loads((self.root / "schema" / "tables" / "users.yaml").read_text())
        log_lines = [
            json.loads(line)
            for line in (self.root / "schema" / "changelog.log").read_text().splitlines()
        ]
        self.assertEqual(
            [entry["changeset_id"] for entry in log_lines],
            [changeset["changeset_id"] for changeset in document["changesets"]],
        )
        self.assertEqual(log_lines[-1]["file"], "users.yaml")
        self.assertEqual(log_lines[-1]["table"], "users")
        self.assertEqual(log_lines[-1]["status"], "applied")
        validate(self.root)

    def test_database_failure_rolls_back_the_file_and_the_log(self) -> None:
        failing = RecordingExecutor(fail=True)
        with self.assertRaises(RuntimeError):
            create_table(
                self.root,
                table="users",
                columns=[{"name": "id", "type": "BIGINT", "nullable": False}],
                primary_key=["id"],
                description="Create users",
                author="ada",
                executor=failing,
                clock=_clock,
                ids=_ids("01HX7K"),
            )
        self.assertEqual(list((self.root / "schema" / "tables").glob("*.yaml")), [])
        self.assertFalse((self.root / "schema" / "changelog.log").exists())

    def test_yaml_round_trip(self) -> None:
        document = {
            "table": "users",
            "current_version": "01HX7K01",
            "definition": {
                "columns": [
                    {"name": "id", "type": "BIGINT", "nullable": False, "default": None},
                ],
                "primary_key": ["id"],
                "indexes": [],
                "constraints": [],
                "dropped": False,
            },
            "changesets": [
                {
                    "changeset_id": "01HX7K01",
                    "action": "CREATE",
                    "description": "Create users",
                    "timestamp": "2026-11-24T11:27:00Z",
                    "author": "ada",
                    "up": {"sql": "CREATE TABLE \"users\" (\"id\" BIGINT NOT NULL);", "operation": {"op": "create_table"}},
                    "down": {"sql": "DROP TABLE \"users\";", "operation": {"op": "clear_definition"}},
                }
            ],
        }
        self.assertEqual(loads(dumps(document)), document)

    def _users(self) -> str:
        return create_table(
            self.root,
            table="users",
            columns=[{"name": "id", "type": "BIGINT", "nullable": False}],
            primary_key=["id"],
            description="Create users",
            author="ada",
            executor=self.executor,
            clock=_clock,
            ids=_ids("01HX7K"),
        )


def copy_changeset(changeset: dict) -> dict:
    return json.loads(json.dumps(changeset))


if __name__ == "__main__":
    unittest.main()
