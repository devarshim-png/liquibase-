# Proof of concept: how it was built, and how to set it up again

**Date of this guide:** 16 November 2026  
**Folder:** the directory that contains this file  
**On this Mac:** `/Users/devarshi.m/Projects/Liquibase`  
**Tools that are actually running:** Docker Desktop, Liquibase Open Source 4.33, an H2 practice file, and PostgreSQL 16 in Docker on port 5433

This file is the build record. It explains why each piece exists, the order it was created, the problems that changed the design, and the commands that rebuild the same result. `README.md` is the shorter walkthrough for a client meeting. This guide is the in-depth setup.

---

## 1. What the proof of concept proves

The source document is the Confluence page saved as `CD Pipeline-291026-104506.pdf` (“Database Schema Versioning with Liquibase in CI/CD Pipeline”). The warehouse in that page has about 150 schemas and 500 tables, copied across dev, stage, and prod. Structure changes were being typed by hand in each environment. Nobody could answer what changed, who changed it, or when.

The proof of concept shows the control that page asks for, on this machine:

1. A change is a small SQL file with an author, an id, a comment, and a rollback.
2. Liquibase applies the files in order and writes a ledger row so the same file does not run twice.
3. One command applies every pending change to a whole database.
4. The database records who applied the change and when.
5. Add and Update are chosen commands. Each save becomes a new Liquibase file and is applied to PostgreSQL.
6. Prod is gated: the SQL is printed first, and the database changes only when `CONFIRM=yes`.

The live Redshift warehouse is not connected. The same changelog shape is what would later point at it, after a Redshift driver, a database address, and a password from a secret store are available.

---

## 2. What was already on the machine

Checked before any Liquibase command:

| Item | What was found |
| --- | --- |
| Docker Desktop | Installed. Client and server both reported a version. |
| Java on the Mac | Not installed. The downloaded Liquibase Mac app expects Java. |
| The downloaded Liquibase app | macOS Gatekeeper refused to open it (“Apple could not verify liquibase is free of malware”). |
| Docker image | `liquibase:4.33` was already present. It contains Java 21 and drivers for H2, PostgreSQL, Snowflake, Oracle, SQL Server, and MariaDB. |
| PostgreSQL 18 | Already installed at `/Library/PostgreSQL/18` and listening on port 5432. This was left untouched. |
| Git repository | This folder was not a git repository when the work started. |

Decision: run Liquibase only from `docker run liquibase:4.33`. Do not install Java on the Mac, and do not try to open the downloaded app.

Confirm the image:

```bash
docker version
docker pull liquibase:4.33
docker run --rm liquibase:4.33 --version
```

Expected version line: `Liquibase Open Source 4.33.0`.

---

## 3. Step 1 — the first database, on a local file

Date: 29 October 2026. The goal was one changelog, applied once, stored in a file that survives after the container exits.

### 3.1 The changelog

File: `liquibase-secure-6.0.0/changelog.sql`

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

-- changeset devarshi:3
INSERT INTO users (id, name, email, shipped_at) VALUES
    (1, 'Asha', 'asha@example.com', TIMESTAMP '2026-10-29 09:00:00'),
    (2, 'Ravi', 'ravi@example.com', NULL);
-- rollback DELETE FROM users WHERE id IN (1, 2);
```

Rules used from the first file onward:

- The first line must be `--liquibase formatted sql`.
- Each change starts with `--changeset author:id`.
- An id that has already been applied is never edited. A correction is a new id.
- `--comment` is the reason. `--rollback` is the SQL that undoes that change.

### 3.2 The apply command

Run from `liquibase-secure-6.0.0`:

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

What each part does:

| Piece | Why it is there |
| --- | --- |
| `--rm` | Deletes the container when the command finishes. The image stays. |
| `-v "$PWD":/liquibase/changelog` | Shows this folder to the container. |
| `--search-path` | Version 4.33 does not look in the mounted folder unless this is set. |
| `jdbc:h2:file:.../demo` | Stores the database in `demo.mv.db` in the project folder. |
| `sa` / `sa` | Password for this practice file only. |
| `update` | Applies missing changesets and writes `DATABASECHANGELOG`. |

The successful run reported: previously run 1 (the `users` table), run 1 (the `shipped_at` column). A second `update` ran nothing.

Changeset 3 was added after that and applied the same way. The ledger then held three rows.

### 3.3 Problems hit on 29 October, and the fix for each

These are written out so the same afternoon is not repeated.

**The Mac app would not open.** Gatekeeper blocked the downloaded binary. The Docker image was used instead. `docker run --rm liquibase:4.33 --version` returned Open Source 4.33.0 on Java 21.

**There is no application window.** Liquibase is a command. The database is inspected from Terminal with `pipeline/show-change-log.sh`, the H2 shell, and `psql`.

**Changeset 2 named a table that did not exist.** The SQL was `ALTER TABLE orders`. H2 returned `Table "ORDERS" not found` for changeset `changelog.sql::2::devarshi`. Liquibase does not record a failed changeset, so changeset 1 stayed in the ledger and changeset 2 did not. The file was corrected to `ALTER TABLE users` and `update` was run again. Editing was safe only because changeset 2 had never been recorded.

**The container could not see the changelog.** The error was `FileNotFoundException: The file changelog.sql was not found in the configured search path`. The command needed `--search-path=/liquibase/changelog`.

### 3.4 Seeing the H2 file from Terminal

```bash
cd /Users/devarshi.m/Projects/Liquibase
docker run --rm \
  -v "$PWD":/work \
  --entrypoint java \
  liquibase:4.33 \
  -cp /liquibase/internal/lib/h2.jar org.h2.tools.Shell \
  -url "jdbc:h2:file:/work/liquibase-secure-6.0.0/demo" -user sa -password sa \
  -sql "SELECT * FROM users;"
```

The user and password are `sa` / `sa`. The command finishes and releases the file. H2 allows one process to hold the file, so close any other Terminal that still has it open before the next apply.

The engineering note for this day is `Liquibase-Client-Brief.md`.

---

## 4. Step 2 — one command for the whole database, plus who and when

Date: 30 October 2026. The ask was an automation that applies every pending change to the whole database, and a log of who did it and when.

### 4.1 Why a master file was added

Liquibase Open Source 4.33 refuses `--include` and `--includeAll` inside a formatted SQL changelog unless a Liquibase Pro license key is set. The error is:

```text
Using 'includeAll' with formatted SQL requires a valid Liquibase Pro key.
```

The same include, written in XML, works on the open-source build. So the master list is XML, and each change stays a SQL file.

File: `liquibase-secure-6.0.0/db.changelog-master.xml`

- It includes `changelog.sql` (changesets 1–3, already applied, not edited).
- It includes every `.sql` file in `changes/`, in name order.

A new numbered file dropped into `changes/` is picked up by the next apply. Checksums of changesets 1–3 stay valid because those files were not rewritten.

### 4.2 The audit table

File: `liquibase-secure-6.0.0/changes/004-schema-change-audit.sql`

Changeset 4 creates `schema_change_audit`. Changeset 5 creates the view `v_who_changed_the_database`.

On H2 the id column is `BIGINT AUTO_INCREMENT`. That syntax is why this file is only on the H2 master. PostgreSQL rejects `AUTO_INCREMENT`, so the PostgreSQL copy of the same table was written later with `GENERATED BY DEFAULT AS IDENTITY`.

Columns that answer the audit question:

| Column | Meaning |
| --- | --- |
| `changeset_author` | Name written on the changeset |
| `executed_by` | Person or Mac account that ran the apply |
| `executed_at` | Time Liquibase applied it (UTC) |
| `change_comment` | The `--comment` line, which is why |
| `actor_source` | `pipeline` for this run, `backfill` for rows copied from the older ledger |
| `environment` | `local`, `dev`, `stage`, `prod`, or `postgres` |
| `order_executed` | The order inside that database |

Changesets 1–3 on the H2 file had no Mac user stored. Their audit rows were backfilled with the changeset author. Changesets 4 and 5 record `devarshi.m@MacBook-Pro-185`.

### 4.3 The apply script

File: `pipeline/apply-db-changes.sh`

One run does four things:

1. Prints the pending SQL with `updateSQL` and saves it under `logs/preview/`.
2. For `prod`, stops unless the command is `CONFIRM=yes pipeline/apply-db-changes.sh prod`.
3. Runs `update`, which applies only changesets missing from `DATABASECHANGELOG`.
4. Copies new ledger rows into `schema_change_audit`, and appends the same lines to `logs/schema-change-audit.log`.

Who is recorded: `LIQUIBASE_EXECUTED_BY` if it is set, otherwise the Mac user and the machine name.

The H2 targets are separate files:

| Command | Database file |
| --- | --- |
| `pipeline/apply-db-changes.sh` | `liquibase-secure-6.0.0/demo.mv.db` |
| `pipeline/apply-db-changes.sh dev` | `liquibase-secure-6.0.0/env/dev.mv.db` |
| `pipeline/apply-db-changes.sh stage` | `liquibase-secure-6.0.0/env/stage.mv.db` |
| `pipeline/apply-db-changes.sh prod` | `liquibase-secure-6.0.0/env/prod.mv.db` |

A second run against the H2 demo reported: previously run 5, run 0.

Other scripts added the same day:

| Script | Job |
| --- | --- |
| `pipeline/show-change-log.sh` | Print the audit table |
| `pipeline/new-change.sh "why"` | Create the next empty changeset file |
| `pipeline/watch-db-changes.sh` | Re-apply when a changelog file is saved. It follows local, dev, or stage. Prod stays behind `CONFIRM=yes`. |

`README.md` was written on 30 October as the client explanation of this H2 pipeline.

---

## 5. Step 3 — Add and Update, logged by Liquibase, on PostgreSQL

Date: 16 November 2026. The ask was a function that changes data according to the command selected (Add or Update), tracks every action, logs it through Liquibase, and uses PostgreSQL.

### 5.1 What already existed that morning

An earlier page wrote SQL straight into the H2 file and into a table called `data_action_log`. Those clicks did not create a Liquibase changeset, so `DATABASECHANGELOG` did not show them. That page is not part of the setup. `pipeline/data-change.sh` is the way a selected command creates a changeset and applies it to PostgreSQL.

### 5.2 Starting PostgreSQL without touching the copy already on the Mac

Port 5432 was already taken:

```text
postgres: /Library/PostgreSQL/18/bin/postgres -D /Library/PostgreSQL/18/data
```

The first Docker start asked for `0.0.0.0:5432` and failed with `bind: address already in use`. That system database was not modified.

The practice server is a separate container:

| Setting | Value |
| --- | --- |
| Image | `postgres:16` |
| Container name | `lb-postgres` |
| Host port | **5433** (container port 5432) |
| Database | `demo` |
| User / password | `postgres` / `postgres` |
| Volume | `lb-postgres-data` so the data survives a container restart |
| JDBC URL from another container | `jdbc:postgresql://host.docker.internal:5433/demo` |

`host.docker.internal` is the Mac, as seen from inside Docker. `localhost` inside the Liquibase container is the container itself, not the Mac.

Script: `pipeline/postgres.sh`. Running it starts the container, or starts it again if it is stopped. If an old container is bound to the wrong port, the script removes that container and creates one on 5433.

```bash
cd /Users/devarshi.m/Projects/Liquibase
pipeline/postgres.sh
```

Expected line: `PostgreSQL is ready. Database: demo. User: postgres. Port: 5433.`

### 5.3 A second changelog, because the H2 audit SQL cannot run on PostgreSQL

`changes/004-schema-change-audit.sql` uses `AUTO_INCREMENT`. That file is already applied on H2, so it was not edited. Editing it would change the checksum and the next H2 apply would stop.

PostgreSQL has its own master: `liquibase-secure-6.0.0/db.changelog-postgres.xml`

1. Include `changelog.sql` (changesets 1–3). Those three statements are valid on both databases.
2. Include every file in `changes-postgres/`, in name order.

The PostgreSQL audit file is `changes-postgres/004-schema-change-audit.sql`. It is the same table and view, with this id column:

```sql
audit_id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY
```

`pipeline/apply-db-changes.sh postgres` selects this master, this JDBC URL, and user `postgres`. After `update`, it reads `databasechangelog` with `psql` and inserts the new rows into `schema_change_audit`.

First successful PostgreSQL apply, 16 November 2026, 12:00 UTC:

```text
Run:            5
Previously run: 0
Total:          5
```

That created `users`, loaded Asha and Ravi, and created `schema_change_audit`.

### 5.4 How a selected command becomes a Liquibase changeset

Script: `pipeline/data-change.sh`

| Command | What it does |
| --- | --- |
| `add` | Inserts one person. Refuses an id that already exists. |
| `update` | Changes name, email, and/or `shipped_at` for an existing id. Reads the current row first so the rollback can put the old values back. |
| `list` | Shows `users`. |
| `log` | Shows `schema_change_audit`. |
| `log-action` | Records a rejected Add or Update. Used by the page when a save is refused. |

For Add and Update the script:

1. Starts PostgreSQL if it is down.
2. Applies the current changelog if `users` does not exist yet.
3. Calculates the next changeset number by scanning `changelog.sql` and `changes-postgres/*.sql`.
4. Writes a new file such as `changes-postgres/009-add-user-4.sql`.
5. Calls `pipeline/apply-db-changes.sh postgres`.

A data file contains two statements: the change to `users`, and one insert into `data_action_log`. Both sit in one changeset, so Liquibase records them together. Example from changeset 9:

```sql
--changeset devarshi:9
--comment Add user 4 Neel
INSERT INTO users (id, name, email, shipped_at) VALUES (4, 'Neel', 'neel@example.com', TIMESTAMP '2026-11-16 09:00:00');
INSERT INTO data_action_log (...)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Add', 'applied', 4, NULL, 'name=Neel / ...', 'Added Neel.');
--rollback DELETE FROM users WHERE id = 4;
--rollback DELETE FROM data_action_log WHERE record_id = 4 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added Neel.';
```

The action-log table itself is changeset 8: `changes-postgres/008-data-action-log.sql`. It had to exist before changeset 9 could insert into it.

Values typed by a person are rejected if they contain a new line, a semicolon, `--`, or `|`. That keeps one changeset from being split into extra statements.

### 5.5 The commands

Everything is done in Terminal. From the project folder:

```bash
pipeline/postgres.sh
pipeline/data-change.sh
```

With no extra word, the second command prints the menu and waits for a number: add, update, delete, or revert a dataset schema or a field, then list or log. The same actions can be passed on one line:

```bash
pipeline/data-change.sh add-schema --id 1 --name orders --owner analytics --description "Order facts"
pipeline/data-change.sh add-field --id 1 --schema-id 1 --name order_id --data-type BIGINT --nullable no
pipeline/data-change.sh list
pipeline/data-change.sh log
```

The script writes the changeset. It does not leave a window open. A refused command is still recorded, with the reason, through `log-action` and status `rejected`.

### 5.6 Three logs, and what each one is for

| Log | Written by | Question it answers |
| --- | --- | --- |
| `databasechangelog` inside PostgreSQL | Liquibase, on every successful changeset | Has this id already run, who authored it, and when did the tool apply it? |
| `schema_change_audit` and `logs/schema-change-audit.log` | `apply-db-changes.sh` after each apply | Who launched the apply, and when? |
| `data_action_log` and `logs/data-actions.log` | The changeset created by Add, Update, or a rejection | Which button was selected, what the row looked like before and after, and was it applied or rejected? |

Times stored by Liquibase and PostgreSQL are UTC. 12:04 UTC is 17:34 India time.

---

## 6. Rebuild the whole proof of concept on a clean machine

Do these in order. All commands assume the project folder is the current directory.

### 6.1 Install and check Docker

Install Docker Desktop, open it, and wait until the engine is running.

```bash
docker version
docker pull liquibase:4.33
docker pull postgres:16
docker run --rm liquibase:4.33 --version
```

### 6.2 Allow the scripts to run

```bash
chmod +x pipeline/*.sh
```

### 6.3 Apply the H2 practice history

This recreates the 29–30 October database: `users`, the two sample people, and the audit table.

```bash
pipeline/apply-db-changes.sh
pipeline/show-change-log.sh
```

The second command prints one row per changeset. A second apply should say the database is already current.

Optional copies of that same list:

```bash
pipeline/apply-db-changes.sh dev
pipeline/apply-db-changes.sh stage
pipeline/apply-db-changes.sh prod
```

The prod command writes `logs/preview/prod-*.sql` and then stops. To apply it:

```bash
CONFIRM=yes pipeline/apply-db-changes.sh prod
```

### 6.4 Start PostgreSQL and apply the same list there

```bash
pipeline/postgres.sh
pipeline/apply-db-changes.sh postgres
pipeline/show-change-log.sh postgres
```

You should see changesets 1 through 8 on a brand-new database (the three original changes, the audit table, the view, and `data_action_log`). If this folder already contains later files in `changes-postgres/`, those run too. That is the point of the master file: every pending file is applied in order.

Connect with any PostgreSQL client, or:

```bash
docker exec lb-postgres psql -U postgres -d demo -c "SELECT id, name, email, shipped_at FROM users ORDER BY id;"
docker exec lb-postgres psql -U postgres -d demo -c "SELECT id, author, filename, dateexecuted, comments FROM databasechangelog ORDER BY orderexecuted;"
docker exec lb-postgres psql -U postgres -d demo -c "SELECT order_executed, executed_at, executed_by, changeset_id, change_comment FROM schema_change_audit ORDER BY order_executed;"
docker exec lb-postgres psql -U postgres -d demo -c "SELECT action_id, executed_at, executed_by, button_selected, action_status, record_id, detail FROM data_action_log ORDER BY action_id;"
```

The container’s PostgreSQL listens on port 5432 inside Docker. From the Mac, use port 5433.

### 6.5 Change a row and watch the logs grow

Command line:

```bash
pipeline/data-change.sh add --id 5 --name Mira --email mira@example.com
pipeline/data-change.sh update --id 2 --email ravi.kumar@example.com
pipeline/data-change.sh list
pipeline/data-change.sh log
```

Each command adds one changeset file. Run the `databasechangelog`, `schema_change_audit`, and `data_action_log` queries from section 6.4 again. Each accepted command adds one new row in each log.

To record a different person on the command line:

```bash
LIQUIBASE_EXECUTED_BY="Priya Sharma" pipeline/data-change.sh update --id 3 --name "Meera Shah"
```

### 6.6 Add a structure change later

Structure changes for the H2 files go in `changes/`. Data changes for PostgreSQL are created by `data-change.sh` in `changes-postgres/`. A hand-written structure change for PostgreSQL also belongs in `changes-postgres/`, with the next free number:

```bash
pipeline/new-change.sh "why this structure change is needed"
```

That helper writes a skeleton. Put one SQL statement and a real rollback in the file, then:

```bash
pipeline/apply-db-changes.sh postgres
```

Do not change a file whose changeset is already in `databasechangelog`.

---

## 7. Map of the folder

| Path | Why it exists |
| --- | --- |
| `POC-Setup-Guide.md` | This build and setup record |
| `README.md` | Shorter guide for a client walkthrough |
| `Liquibase-Client-Brief.md` | 29 October decision record and the four install problems |
| `CD Pipeline-291026-104506.pdf` | The Confluence page that defined the business problem |
| `Data_Actions.md` | Earlier plan for row buttons. The running page now also writes a Liquibase changeset, which that plan had kept separate |
| `liquibase-secure-6.0.0/changelog.sql` | Changesets 1–3. Applied on H2 and on PostgreSQL. Do not edit |
| `liquibase-secure-6.0.0/db.changelog-master.xml` | Master list for the H2 files |
| `liquibase-secure-6.0.0/db.changelog-postgres.xml` | Master list for PostgreSQL |
| `liquibase-secure-6.0.0/changes/` | H2 changes from changeset 4 onward, including the H2 audit table |
| `liquibase-secure-6.0.0/changes-postgres/` | PostgreSQL audit, action log, and one file per Add or Update |
| `liquibase-secure-6.0.0/demo.mv.db` | H2 practice database |
| `liquibase-secure-6.0.0/env/` | H2 files for dev, stage, and prod |
| `pipeline/postgres.sh` | Start PostgreSQL 16 on port 5433 |
| `pipeline/apply-db-changes.sh` | Preview, apply, and write the who/when audit |
| `pipeline/data-change.sh` | Add, Update, list, and log |
| `pipeline/show-change-log.sh` | Print the who/when audit |
| `pipeline/new-change.sh` | Start the next changeset file |
| `pipeline/watch-db-changes.sh` | Apply when a changelog file is saved |
| `logs/schema-change-audit.log` | Copy of the who/when audit |
| `logs/data-actions.log` | Copy of button and command actions |
| `logs/pipeline-runs.log` | One line each time apply runs |
| `logs/preview/` | SQL printed before each apply |

`logs/` and the H2 `env/` files are listed in `.gitignore` because they are generated. The changeset SQL files are the history, so they stay in the project.

---

## 8. Changeset order on PostgreSQL

The number is the changeset id. The file name sorts in the same order, which is what `includeAll` uses.

| Id | File | What it did the first time |
| --- | --- | --- |
| 1 | `changelog.sql` | Created `users` |
| 2 | `changelog.sql` | Added `shipped_at` |
| 3 | `changelog.sql` | Inserted Asha and Ravi |
| 4 | `changes-postgres/004-schema-change-audit.sql` | Created `schema_change_audit` |
| 5 | same file | Created `v_who_changed_the_database` |
| 6 | `006-add-user-3.sql` | Inserted Meera |
| 7 | `007-update-user-2.sql` | Renamed Ravi to Ravi Kumar |
| 8 | `008-data-action-log.sql` | Created `data_action_log` |
| 9 | `009-add-user-4.sql` | Inserted Neel and the first action-log row |
| 10 and after | `010-….sql`, `011-….sql`, … | Later Add, Update, and rejected saves from the command line |

Ids 6 and 7 were applied before `data_action_log` existed, so they changed `users` only. From id 9 onward, a data changeset updates `users` and inserts the action row together.

H2 uses a different set of files after id 3. Its changeset 4 is the audit table with `AUTO_INCREMENT`. Its changeset 6 is `changes/006-data-action-log.sql`. Those ids are unique inside each database. They are not one shared list across H2 and PostgreSQL.

---

## 9. If setup stops

| What you see | What it means | What to do |
| --- | --- | --- |
| `docker version` has no server line | Docker Desktop is not running | Open Docker Desktop and wait |
| macOS will not open the Liquibase app | Gatekeeper | Leave that app unused. Use the Docker commands in this guide |
| `ports are not available` on 5432 | The Mac’s own PostgreSQL is on 5432 | Use this project’s default, port 5433. Do not stop the system database for this proof of concept |
| `PostgreSQL did not become ready` | The container did not pass `pg_isready` | `docker logs lb-postgres` |
| `Another database apply is already running` | `logs/.apply.lock` exists | Wait for the other Terminal to finish. If that window was closed mid-run, remove the empty folder `logs/.apply.lock` and run the command again |
| H2 says the database is locked | Another process still has the file open | Close that Terminal, then apply again |
| `Using 'include' with formatted SQL requires a valid Liquibase Pro key` | An include was written inside a `.sql` changelog | Keep includes in `db.changelog-master.xml` or `db.changelog-postgres.xml` |
| `Validation Failed` / checksum | A changeset that already ran was edited | Put the file back, or add a new changeset. Do not change the old id |
| Changeset fails | Liquibase does not mark a failure as done | Fix that file only if it has never succeeded, then apply again |
| `Id N is already in the database` | Add was selected for an existing person | Run the update command for that id |

---

## 10. Operating rules that keep the ledger true

1. One new file per change. The next number is one higher than the highest `--changeset author:id` already in that database’s files.
2. One logical change per changeset, with a comment and a rollback.
3. Read `logs/preview/` before applying in a shared environment.
4. This pipeline is the only tool that changes these objects. A second migration tool on the same tables will disagree about what has already run.
5. Use changesets for structure and for these small reference rows. Bulk loads stay in the data pipeline.
6. Keep the image tags pinned: `liquibase:4.33` and `postgres:16`.
7. The passwords in this guide (`sa` / `sa`, and `postgres` / `postgres`) are for the practice databases on this Mac. A client database takes its password from a secret store.
8. On stage and prod, remove ordinary users’ right to `CREATE`, `ALTER`, and `DROP`, so a change made outside this list shows up on a weekly comparison.

---

## 11. What this proof of concept is not

- It is not connected to the Redshift warehouse in the Confluence page. The PostgreSQL database is the stand-in that can be rebuilt on a laptop.
- It does not load fact tables or run dbt models.
- The H2 files and the PostgreSQL database are two ledgers. Applying to one does not change the other. Add and Update are wired to PostgreSQL.
- A changeset file is history. After `update` succeeds, that file stays as it was written.
