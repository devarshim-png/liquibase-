# Liquibase: recommendation, setup, and delivery record

**Date:** 29 October 2026  
**Environment:** macOS, Docker Desktop 4.93, Liquibase Open Source 4.33.0  
**Status:** Working. Changeset 1 was already recorded. Changeset 2 applied successfully on the corrected changelog.

This document has two parts. Part 1 is the client brief: what Liquibase is, why it is the right control for database change, and how the setup is done. Part 2 is the delivery record: the problems hit on this machine and the fix for each one.

---

# Part 1. Client brief

## 1. Purpose

Database structure changes (new tables, new columns, indexes, grants) need the same discipline as application code. They must be reviewed, applied in order, and applied once per environment. Liquibase is the tool that does that. It keeps a ledger inside the database and refuses to re-run a change that has already been recorded.

This brief recommends Liquibase for schema and small reference-data changes, and it documents the setup that is running locally today.

## 2. What Liquibase does

A developer writes each change as a **changeset** in a changelog file. A changeset has an author and an id. Liquibase runs `update`, compares those identities with a table called `DATABASECHANGELOG`, and applies only the changesets that are missing.

On this project the changelog is `liquibase-secure-6.0.0/changelog.sql`:

```sql
--liquibase formatted sql

--changeset your.name:1
CREATE TABLE users (
    id INT PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    email VARCHAR(255) NOT NULL UNIQUE
);

-- changeset devarshi:2
ALTER TABLE users ADD COLUMN shipped_at TIMESTAMP;
-- rollback ALTER TABLE users DROP COLUMN shipped_at;
```

The verified run reported:

- Previously run: 1 (the `users` table)
- Run: 1 (the `shipped_at` column)
- Result: `Liquibase command 'update' was executed successfully.`

A second `update` does not run those statements again. The ledger already contains them.

## 3. Why Liquibase

| Need | How Liquibase meets it |
| --- | --- |
| One history for every environment | The same changelog is applied to dev, test, and production. Each database records what it has already run. |
| Review before anything changes | `updateSQL` prints the SQL and does not execute it. |
| Protection against a silent edit | Each applied changeset stores a checksum. Editing it later stops the next release instead of shipping a different change under the same id. |
| Many database engines | One workflow covers PostgreSQL, Snowflake, SQL Server, Oracle, MariaDB, and others. Version 4.33 ships those drivers in the Docker image. |
| A change that can be reversed | Formatted SQL accepts an explicit `rollback` statement per changeset. |
| No install fight on a developer laptop | The Docker image contains Java and the drivers. The machine does not need a local Java runtime or a Mac installer. |

Liquibase belongs on the schema. It does not load fact tables, run transformations, or version event files. Pipelines move data. dbt builds analytical models. A schema registry versions Avro or Protobuf. Liquibase versions the database objects those systems depend on.

## 4. Pros and cons

### Pros

- The changelog is plain text and sits in source control next to the rest of the project.
- Apply order is explicit. A new environment can be built by running one command.
- Failed changes are not marked as done, so the next run retries them after the SQL is corrected.
- Contexts, labels, and preconditions can limit a change to one environment or block it when a check fails.
- The same changelog format can target more than one database product.
- `updateSQL` gives reviewers the exact SQL before it is applied.
- The Docker image removes the local Java install and avoids the macOS installer prompt.

### Cons

- There is no desktop application. Operators use Terminal.
- The team has to learn changeset rules. An applied changeset is not edited. The correction is a new changeset.
- Formatted SQL does not invent a rollback. Someone has to write the reverse statement. Dropping a table cannot be reversed automatically, because the previous data is gone.
- Liquibase is a poor place for large data loads. A changeset that updates millions of rows holds a transaction and the migration lock.
- It is more structure than a folder of numbered SQL files. Teams with one database and simple changes sometimes prefer Flyway.
- Liquibase Community 5 changed license and no longer bundles database drivers. This setup uses **4.33** so PostgreSQL, Snowflake, and H2 work immediately. A later move to 5.x means adding drivers on purpose.
- Two migration tools pointed at the same schema will disagree about what has run. One tool should own the history.

### How it compares

| Option | Choose it when |
| --- | --- |
| **Liquibase** | Several databases, environment filters, a reviewed changelog, and an audit trail inside the database. |
| **Flyway** | The team wants numbered SQL files and a shorter learning curve on one or two databases. |
| **Atlas** | The desired schema is declared, and the tool should generate the `ALTER` and flag destructive changes. |
| **schemachange** | The platform is Snowflake only. |
| **dbt** | The work is a transformation model, not the source schema. dbt complements Liquibase. It does not replace it. |

**Recommendation:** use Liquibase for reviewed schema changes. Keep bulk loads in the pipeline and analytical models in dbt.

## 5. How the setup is done

These steps reproduce the working local setup. They use Docker. They do not use the downloaded Mac installer.

### 5.1 Prerequisites

- Docker Desktop is installed and the engine is running.
- Confirm with `docker version`. Both client and server must report a version.

### 5.2 Download the image

```bash
docker pull liquibase:4.33
```

Confirm:

```bash
docker run --rm liquibase:4.33 --version
```

Expected result: `Liquibase Open Source 4.33.0 by Liquibase`, running on Java 21 inside the container.

### 5.3 Create the changelog

In the project directory, create `changelog.sql`:

```sql
--liquibase formatted sql

--changeset your.name:1
CREATE TABLE users (
    id INT PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    email VARCHAR(255) NOT NULL UNIQUE
);

-- changeset devarshi:2
ALTER TABLE users ADD COLUMN shipped_at TIMESTAMP;
-- rollback ALTER TABLE users DROP COLUMN shipped_at;
```

Rules for every later change:

1. Add a new changeset at the bottom.
2. Give it a new id.
3. Do not change a changeset that has already been applied.

### 5.4 Apply it

From the directory that contains `changelog.sql`:

```bash
docker run --rm \
  -v "$PWD":/liquibase/changelog \
  liquibase:4.33 \
  --search-path=/liquibase/changelog \
  --changelog-file=changelog.sql \
  --url="jdbc:h2:file:/liquibase/changelog/demo" \
  --username=sa \
  --password=sa \
  update
```

What this command does:

- `--rm` removes the container when the command finishes. The image stays on the machine.
- `-v` shows the project folder to the container.
- `--search-path` tells Liquibase to read that folder. Without it, version 4.33 does not see `changelog.sql`.
- The URL stores the database in `demo.mv.db` in the project folder, so the ledger survives after the container exits.
- `update` applies pending changesets and writes a row to `DATABASECHANGELOG` for each one.

To preview without changing the database, use the same command with `updateSQL` instead of `update`.

### 5.5 Show the result in Terminal

Liquibase has no interface of its own. Read the table from Terminal. The command finishes and releases the file.

```bash
docker run --rm \
  -v "$PWD":/work \
  --entrypoint java \
  liquibase:4.33 \
  -cp /liquibase/internal/lib/h2.jar org.h2.tools.Shell \
  -url "jdbc:h2:file:/work/liquibase-secure-6.0.0/demo" -user sa -password sa \
  -sql "SELECT * FROM users;"
```

The `sa` / `sa` password is for this local file database only. A client database should take its password from a secret store, not from a committed file.

### 5.6 Point the same changelog at PostgreSQL

```bash
docker run -d --name lb-postgres \
  -e POSTGRES_PASSWORD=postgres \
  -e POSTGRES_DB=demo \
  -p 5432:5432 \
  postgres:16
```

```bash
docker run --rm \
  -v "$PWD":/liquibase/changelog \
  liquibase:4.33 \
  --search-path=/liquibase/changelog \
  --changelog-file=changelog.sql \
  --url="jdbc:postgresql://host.docker.internal:5432/demo" \
  --username=postgres \
  --password=postgres \
  update
```

From inside the Liquibase container, the Mac is `host.docker.internal`, not `localhost`. Stop the database with `docker rm -f lb-postgres`.

## 6. Operating rules for the client team

1. One changelog owns the schema. Do not also run Flyway, Atlas, or hand-written scripts against the same objects.
2. Append changes. Never rewrite a changeset that has shipped.
3. Review `updateSQL` before `update` in a shared environment.
4. Keep one logical change in each changeset, with a rollback statement.
5. Use Liquibase for DDL and small reference data. Use the pipeline for bulk loads.
6. Pin the image tag (`liquibase:4.33`) so a later pull cannot change the tool underneath a release.

---

# Part 2. Delivery record

This is the path from a blocked install to a successful update on 29 October 2026. It is here so the same issues are not rediscovered.

## What was already true at the start

- Homebrew and Docker were installed.
- No Java runtime was installed. The Mac installer expects one. The Docker image does not.
- The project folder had no changelog yet.

## Issue 1. macOS refused to open the downloaded app

**What happened.** The browser download of Liquibase produced this dialog: *“liquibase” Not Opened. Apple could not verify “liquibase” is free of malware.* The buttons were **Done** and **Move to Bin**.

**What it meant.** The file had downloaded. macOS Gatekeeper then refused to launch that copy.

**Resolution.** The downloaded app was left unused. Liquibase was run from the image `liquibase:4.33`, which was already present locally. `docker run --rm liquibase:4.33 --version` returned Open Source 4.33.0 on Java 21. Drivers for PostgreSQL, Snowflake, H2, Oracle, SQL Server, and MariaDB were in the image.

## Issue 2. Looking for an application window

**What happened.** The normal way to “open” software on a Mac is to click an icon. Liquibase does not provide one.

**Resolution.** Liquibase is a command. `docker run --rm -it liquibase:4.33 --help` lists the commands. The database is inspected from Terminal, described in section 5.5.

## Issue 3. The second changeset named a table that did not exist

**What happened.** Changeset 1 created `users`. Changeset 2 ran `ALTER TABLE orders ADD COLUMN shipped_at TIMESTAMP`. H2 returned:

```text
JdbcSQLSyntaxErrorException
Table "ORDERS" not found
Migration failed for changeset changelog.sql::2::devarshi
```

**Why the first table survived.** Liquibase does not record a changeset that fails. Changeset 1 stayed in `DATABASECHANGELOG`. Changeset 2 did not.

**Resolution.** Changeset 2 was changed to `ALTER TABLE users`. It was safe to edit because it had never been recorded. The update was run again.

## Issue 4. The container could not see the changelog

**What happened.** A retry without a search path failed with `FileNotFoundException: The file changelog.sql was not found in the configured search path`. Version 4.33 does not automatically use the mounted folder.

**Resolution.** The command included `--search-path=/liquibase/changelog`.

## The run that succeeded

From `liquibase-secure-6.0.0`, with the corrected changelog and the search path set:

```text
Running Changeset: changelog.sql::2::devarshi

UPDATE SUMMARY
Run:                          1
Previously run:               1
Filtered out:                 0
-------------------------------
Total change sets:            2

Liquibase command 'update' was executed successfully.
```

The database file is `liquibase-secure-6.0.0/demo.mv.db`.

## Command to keep using

```bash
cd /Users/devarshi.m/Projects/Liquibase/liquibase-secure-6.0.0
docker run --rm \
  -v "$PWD":/liquibase/changelog \
  liquibase:4.33 \
  --search-path=/liquibase/changelog \
  --changelog-file=changelog.sql \
  --url="jdbc:h2:file:/liquibase/changelog/demo" \
  --username=sa \
  --password=sa \
  update
```

The next change is a new block at the bottom of `changelog.sql`, for example `devarshi:3`, followed by that same command.
