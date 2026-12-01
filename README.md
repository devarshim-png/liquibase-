# Database change control

**Audience:** client walkthrough, and the person who sets this up  
**Install on a new machine:** [INSTALL.md](INSTALL.md)  
**Open this copy again:** [Open an existing project](#open-an-existing-project)  
**Date:** 30 October 2026  
**What is running today:** Liquibase Open Source 4.33, through Docker. The practice history is a local file database. Dataset schema and field actions run on PostgreSQL.

This folder is the control for database structure changes. A change is written once, reviewed, then applied in order. The database keeps a record of who applied it and when. Running the same step again does not apply the same change a second time.

On this Mac the practice database already has five changes applied. The same steps below rebuild that result on a new machine.

---

## The problem, in plain words

The warehouse has about 150 schemas and 500 tables, and the same structure exists in three places: dev, stage, and prod.

Today a person can open a database and type a change by hand. Then someone has to remember to type it again in the next environment. Over time the three copies stop matching. A report works in one place and fails in another. When something breaks, nobody can answer three questions:

- What changed?
- Who changed it?
- When?

There is also no prepared way to undo the change, and nothing forces a second person to look at it before it reaches prod.

---

## What this gives you

| Need | What you get |
| --- | --- |
| One history | Every change is a small file in this folder. The same list is applied to each environment. |
| Apply once | Liquibase writes a row in a ledger table called `DATABASECHANGELOG`. A change that is already in the ledger is skipped. |
| Who and when | Each applied change is also written to `schema_change_audit`, and to `logs/schema-change-audit.log`. |
| Why | Every new change has a comment. The comment is stored with the log row. |
| A look before it runs | The apply step prints the exact SQL into `logs/preview/` before it changes the database. |
| A stop before prod | Prod applies only when someone sets `CONFIRM=yes` after that preview has been checked. |
| A way back | Each new change includes a rollback statement: the SQL that undoes it. |

Liquibase is the tool that applies the list and keeps the ledger. Docker is the way we run that tool, so the Mac does not need a separate Java install.

This controls **structure**: new tables, new columns, indexes, and small reference rows. Large data loads stay in the data pipeline. Analytical models stay in dbt.

---

## How a change moves

```text
1. Write one change in a new file
2. A second person reviews it
3. Apply it to the practice database (local), then dev, then stage
4. Check the result
5. Approve, then apply it to prod
6. The log records who applied it, when, and why
```

```text
changes/006-add-region.sql
        │
        ▼
pipeline/apply-db-changes.sh
        │
        ├── writes the SQL preview
        ├── applies only the changes that are not in the ledger yet
        └── adds one audit row per change
                │
                ├── database table: schema_change_audit
                └── file: logs/schema-change-audit.log
```

Four names are enough for the meeting:

| Word | Meaning |
| --- | --- |
| Changeset | One small change. It has an author, a number, a comment, and a rollback. |
| Changelog | The full list of changesets. Liquibase reads `db.changelog-master.xml`. |
| Environment | A copy of the database: local, dev, stage, or prod. |
| Ledger | The table inside the database that remembers which changesets have already run. |

---

## What is already on this machine

The practice database is `liquibase-secure-6.0.0/demo.mv.db`. These five changes are recorded:

| When (UTC) | Who applied it | Changeset | What it did |
| --- | --- | --- | --- |
| 2026-10-29 08:07 | your.name | 1 | Created the `users` table |
| 2026-10-29 08:09 | devarshi | 2 | Added the `shipped_at` column |
| 2026-10-29 09:48 | devarshi | 3 | Added two sample people, Asha and Ravi |
| 2026-10-30 07:26 | devarshi.m@MacBook-Pro-185 | 4 | Created the audit table |
| 2026-10-30 07:26 | devarshi.m@MacBook-Pro-185 | 5 | Created the “who changed this” view |

07:26 UTC is 12:56 India time. Changes 1–3 were applied before this audit existed, so the “who” on those rows is the person named on the changeset. Changes 4 and 5 record the Mac user who ran the pipeline.

A second run on 30 October reported: previously run 5, run 0. The database was already current.

---

## Open an existing project

Use this when the folder is already on the machine. Leave `lb-postgres` in place, and leave any changeset Liquibase has already applied as it was written.

1. Open Docker Desktop and wait until the engine is running.
2. In Terminal, go to this folder:

```bash
cd /Users/devarshi.m/Projects/Liquibase
```

3. Start the practice database. If it is already created, this only starts it. The data stays.

```bash
pipeline/postgres.sh
```

4. Apply SQL files added since the last visit. Files already in the ledger are skipped.

```bash
pipeline/apply-db-changes.sh postgres
```

5. Read what is already there.

```bash
LIQUIBASE_ROLE=developer pipeline/data-change.sh list
LIQUIBASE_ROLE=developer pipeline/data-change.sh log
pipeline/table-version.sh validate
```

`list` is the catalog. `log` is who did each action. `validate` checks `schema/tables/` against `schema/changelog.log`.

A developer stays on those two read commands. Set the person name so the log shows who opened it:

```bash
LIQUIBASE_ROLE=developer LIQUIBASE_EXECUTED_BY="Asha" \
  pipeline/data-change.sh log
```

A power user continues with a new id that `list` does not already show:

```bash
LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser LIQUIBASE_EXECUTED_BY="Your Name" \
  pipeline/data-change.sh add-schema --id 91 --name shipping --owner ops --description "Shipping facts"
```

A physical table that already has `schema/tables/orders.yaml` is changed in that same file:

```bash
pipeline/table-version.sh list_changes orders
pipeline/table-version.sh apply_change \
  --table orders \
  --add-column status \
  --type VARCHAR \
  --nullable yes \
  --description "added column status to orders" \
  --author "Your Name"
```

Or open the menu, then type a number. `17` is list. `18` is log. A power user is asked for the practice password `poweruser`.

```bash
pipeline/data-change.sh
```

The first-time setup for a new machine is the next section, and in [INSTALL.md](INSTALL.md).

---

## Set up the environment

Do these steps on a Mac with Docker Desktop. The commands are run in Terminal. The folder to use is the folder that contains this file. On this machine that folder is:

```text
/Users/devarshi.m/Projects/Liquibase
```

### 1. Install Docker Desktop

Install Docker Desktop and open it. Wait until it says the engine is running.

In Terminal:

```bash
docker version
```

Both the client and the server lines need a version number. If the server line is missing, Docker Desktop is not running yet.

### 2. Get the Liquibase image

```bash
docker pull liquibase:4.33
docker run --rm liquibase:4.33 --version
```

The version line should say `Liquibase Open Source 4.33.0`. The image already contains Java and the H2 database used for this practice setup. Leave the downloaded Mac app unused if macOS asks to move it to the Bin. This setup runs from Docker.

### 3. Open this folder

```bash
cd /Users/devarshi.m/Projects/Liquibase
chmod +x pipeline/*.sh
```

`chmod` only needs to be done once. It allows the pipeline scripts to run.

### 4. Apply the full list

```bash
pipeline/apply-db-changes.sh
```

That command, with no extra word, means the **local** practice database. It prints the SQL, applies every changeset that is not in the ledger yet, and writes the audit log.

Then read the log:

```bash
pipeline/show-change-log.sh
```

You should see one row per changeset, with the time, the person, the changeset number, and the comment.

### 5. See the tables in Terminal

Liquibase itself has no window. Read the practice file database from Terminal. The command finishes and releases the file, so the next apply can run.

```bash
docker run --rm \
  -v "$PWD":/work \
  --entrypoint java \
  liquibase:4.33 \
  -cp /liquibase/internal/lib/h2.jar org.h2.tools.Shell \
  -url "jdbc:h2:file:/work/liquibase-secure-6.0.0/demo" -user sa -password sa \
  -sql "SELECT * FROM users;"
```

Who changed that database, and when:

```bash
pipeline/show-change-log.sh
```

The password `sa` / `sa` is for this practice file only. A client database takes its password from a secret store.

### 6. Create dev, stage, and prod copies

These three are separate practice files on this Mac. They show the path a change takes. They are not the live warehouse.

```bash
pipeline/apply-db-changes.sh dev
pipeline/apply-db-changes.sh stage
```

Prod writes the SQL preview and then stops:

```bash
pipeline/apply-db-changes.sh prod
```

After the preview in `logs/preview/` has been checked:

```bash
CONFIRM=yes pipeline/apply-db-changes.sh prod
```

To do dev, stage, and the prod stop in one go:

```bash
pipeline/apply-db-changes.sh all
```

Prod still waits for `CONFIRM=yes`.

To read another environment:

```bash
pipeline/show-change-log.sh dev
pipeline/show-change-log.sh stage
pipeline/show-change-log.sh prod
```

---

## Who can change what

A developer can list the catalog and read who did what. Add, update, delete, and revert are refused, and that refusal is stored. A power user can do those four actions on a schema, a table, a field, or a stored query.

The practice logins are `lb_developer` / `developer` and `lb_poweruser` / `poweruser`. Neither login can change objects by itself. Liquibase applies the change. Give developers the developer login. Keep the power user password with the people who may change structure, and stop sharing the `postgres` password.

This catalog records actions taken through these commands. It does not copy in an existing warehouse of thousands of schemas.

## Add, update, delete, or revert

From this folder:

```bash
pipeline/postgres.sh
LIQUIBASE_ROLE=developer pipeline/data-change.sh list
```

A power user:

```bash
LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser \
  pipeline/data-change.sh add-schema --id 1 --name orders --owner analytics --description "Order facts"
LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser \
  pipeline/data-change.sh add-table --id 1 --schema-id 1 --name orders --description "Order facts"
LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser \
  pipeline/data-change.sh add-field --id 1 --schema-id 1 --name order_id --data-type BIGINT --nullable no
LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser \
  pipeline/data-change.sh add-query --id 1 --name open_orders --sql "SELECT id FROM orders WHERE status = 'open'"
```

The same four actions exist for each object: `update-schema`, `delete-schema`, `revert-schema`, and the same words with `table`, `field`, and `query`. `list` prints the catalog. `log` prints who did what. A stored query is one SQL statement with no semicolon. Liquibase records that statement. It does not run it against business tables.

Each action becomes a new file under `liquibase-secure-6.0.0/changes-postgres/`. Liquibase applies that file to PostgreSQL and writes:

- a row in `databasechangelog` (the Liquibase ledger: changeset, author, and time)
- a row in `schema_change_audit` (who ran the command, when, and why)
- a row in `data_action_log` (who, whether they were a developer or a power user, the object, the values before and after, and whether it was applied or rejected)
- a line in `logs/schema-change-audit.log`
- a line in `logs/data-actions.log` for the command itself, including list and log

The database is `demo` on port 5433. Port 5432 is left for any PostgreSQL already installed on the Mac. The user and password for this practice database are `postgres` / `postgres`.

To see the catalog yourself:

```bash
docker exec lb-postgres psql -U postgres -d demo -c "SELECT * FROM dataset_schema;"
docker exec lb-postgres psql -U postgres -d demo -c "SELECT * FROM dataset_table;"
docker exec lb-postgres psql -U postgres -d demo -c "SELECT * FROM dataset_field;"
docker exec lb-postgres psql -U postgres -d demo -c "SELECT * FROM dataset_query;"
docker exec lb-postgres psql -U postgres -d demo -c "SELECT * FROM v_who_did_what ORDER BY action_id;"
```

---

## Make the next structure change

From this folder:

```bash
pipeline/new-change.sh "why this change is needed"
```

That creates the next numbered file under `liquibase-secure-6.0.0/changes/`. Open it and replace the notes with the real SQL and the real rollback. One change per file.

Example of the shape:

```sql
--liquibase formatted sql

--changeset devarshi:6
--comment Store the region on each user
ALTER TABLE users ADD COLUMN region VARCHAR(100);
--rollback ALTER TABLE users DROP COLUMN region;
```

Then:

```bash
pipeline/apply-db-changes.sh
pipeline/show-change-log.sh
```

The new row appears at the bottom of the log. The person who ran the command is `who`. The name on the changeset is `author`. The comment is `why`. Times in the file are UTC.

To apply a change as soon as the file is saved, leave this running in a Terminal window:

```bash
pipeline/watch-db-changes.sh
```

Stop it with Ctrl+C. The watcher follows local, dev, or stage. Prod stays behind `CONFIRM=yes`.

The name recorded as “who” can be set for a demo:

```bash
LIQUIBASE_EXECUTED_BY="Priya Sharma" pipeline/apply-db-changes.sh
```

The changeset author can be set the same way when creating a file:

```bash
LIQUIBASE_AUTHOR=priya pipeline/new-change.sh "why this change is needed"
```

---

## Rules for the team

1. Add a new file for every change. A changeset that has already run stays as it was written.
2. Put one logical change in each changeset, with a comment and a rollback.
3. Read the SQL preview before applying in a shared environment.
4. Let this pipeline own the structure. A second migration tool pointed at the same tables will disagree about what has already run.
5. Use this for structure and small reference data. Use the data pipeline for bulk loads.
6. Keep the image tag at `liquibase:4.33`, so a later download cannot change the tool under a release.
7. In stage and prod, remove the right for ordinary users to create, alter, or drop tables. The weekly comparison then shows if someone changed a database outside this list.

---

## Where each piece lives

| Path | Role |
| --- | --- |
| `README.md` | This guide |
| `POC-Setup-Guide.md` | In-depth record of how the proof of concept was built, and how to set it up again |
| `liquibase-secure-6.0.0/db.changelog-master.xml` | The list for the practice file database |
| `liquibase-secure-6.0.0/db.changelog-postgres.xml` | The list Liquibase reads for PostgreSQL |
| `liquibase-secure-6.0.0/changelog.sql` | The first three changes, already applied |
| `liquibase-secure-6.0.0/changes/` | Structure changes for the practice file database |
| `liquibase-secure-6.0.0/changes-postgres/` | PostgreSQL audit, dataset schema, and each schema or field action |
| `liquibase-secure-6.0.0/demo.mv.db` | The local practice database |
| `liquibase-secure-6.0.0/env/` | The dev, stage, and prod practice files, created on first apply |
| `pipeline/postgres.sh` | Start the PostgreSQL database |
| `pipeline/data-change.sh` | Add, update, delete, or revert a schema, table, field, or stored query. A developer can only list and log. |
| `pipeline/apply-db-changes.sh` | Preview, apply, and write the audit |
| `pipeline/show-change-log.sh` | Print who changed the database, and when |
| `pipeline/new-change.sh` | Start the next changeset file |
| `pipeline/watch-db-changes.sh` | Apply when a changelog file is saved |
| `logs/schema-change-audit.log` | The same audit, as a text file |
| `logs/pipeline-runs.log` | One line each time the pipeline runs |
| `logs/preview/` | The SQL that was shown before each apply |
| `Liquibase-Client-Brief.md` | The earlier engineering note, including the issues hit on 29 October |

---

## If setup stops

| What you see | What to do |
| --- | --- |
| `docker version` has no server line | Open Docker Desktop and wait until it is running. |
| macOS says the Liquibase app cannot be opened | Leave that app unused. Use the `docker run liquibase:4.33` commands in this guide. |
| `Another database apply is already running` | Wait for the other Terminal window to finish. If it was closed mid-run, delete the empty folder `logs/.apply.lock` and run the command again. |
| Apply says the H2 database is locked | Another Terminal still has that file open. Close it, then run the apply command again. |
| A changeset fails | Liquibase does not mark a failed changeset as done. Fix that file only if it has never succeeded, then run apply again. |
| Someone edited a changeset that already succeeded | Leave it. Add a new changeset that makes the correction. Editing an applied changeset makes the next run stop, because the stored checksum no longer matches. |

---

## What this practice setup is

This Mac is the working demonstration: one changelog, four environments as local files, and an audit of who and when.

The client warehouse is Amazon Redshift. The same changelog and the same apply command are the target process there. Pointing this pipeline at Redshift needs three extra things that are not on this machine yet: the Redshift driver, the database address, and a password from AWS Secrets Manager. Until those are in place, `dev`, `stage`, and `prod` in this folder are practice copies, so the team can learn the path without touching the warehouse.

```bash
LIQUIBASE_URL="jdbc:redshift://your-cluster:5439/yourdb" \
LIQUIBASE_USERNAME="the-pipeline-user" \
LIQUIBASE_PASSWORD="from-the-secret-store" \
pipeline/apply-db-changes.sh dev
```

Use that form only after the driver is installed and the pipeline user is the one allowed to change structure.
