"""Run one SQL statement on the practice PostgreSQL database."""

from __future__ import annotations

import os
import subprocess

from schema_version.service import SqlExecutor


class PostgresExecutor(SqlExecutor):
    def execute(self, sql: str) -> None:
        image = os.environ.get("POSTGRES_IMAGE", "postgres:16")
        port = os.environ.get("POSTGRES_PORT", "5433")
        user = os.environ.get("LIQUIBASE_USERNAME", "postgres")
        password = os.environ.get("LIQUIBASE_PASSWORD", "postgres")
        database = os.environ.get("POSTGRES_DB", "demo")
        result = subprocess.run(
            [
                "docker", "run", "--rm",
                "-e", f"PGPASSWORD={password}",
                "-e", "TZ=UTC",
                image,
                "psql", "-h", "host.docker.internal", "-p", port,
                "-U", user, "-d", database,
                "-v", "ON_ERROR_STOP=1",
                "-c", sql,
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        if result.returncode != 0:
            detail = (result.stderr or result.stdout or "PostgreSQL rejected the statement.").strip()
            raise RuntimeError(detail)
