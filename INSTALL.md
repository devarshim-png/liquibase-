# Install this system on another machine

**Who this is for:** a person setting the project up on a new computer, or opening a copy that is already on the machine.  
**Where you work:** Terminal. There is no web page and no desktop app to open.  
**Time:** about 20 minutes the first time, most of it waiting for Docker to download two images. A later visit is a few commands.

The project is already on this computer? Use [Open a project that is already here](#open-a-project-that-is-already-here) and skip the install. A new computer starts at [What you will have at the end](#what-you-will-have-at-the-end).

Every command assumes your Terminal is inside the project folder.

---

## What you will have at the end

Two records of database changes, both on a practice PostgreSQL database:

| Piece | What it is | How you use it |
| --- | --- | --- |
| Liquibase catalog | One new SQL file for each add, update, delete, or revert of a schema, table, field, or stored query. Liquibase applies each file once and records who did it. | `pipeline/data-change.sh` |
| Table files | One YAML file per physical table, in `schema/tables/`. Later changes to that table are appended to the same file, and one line is added to `schema/changelog.log`. | `pipeline/table-version.sh` |

A developer can read. A power user can change. The practice database is PostgreSQL 16 in Docker, database `demo`, on port **5433**.

This does not connect to a live warehouse. Port **5432** is left alone, because another PostgreSQL may already be using it.

---

## Open a project that is already here

Use this when the folder is already on the machine and you want to continue. Do not pull the images again, do not delete `lb-postgres`, and do not edit a changeset file that Liquibase has already applied.

1. Open Docker Desktop and wait until the engine is running.
2. Open Terminal in the project folder:

```bash
cd /Users/devarshi.m/Projects/Liquibase
```

On another computer, use the path where that copy lives.

3. Start the practice database. If the container is already there, this only starts it. The data stays.

```bash
pipeline/postgres.sh
```

4. Apply any SQL files that were added since the last visit. Files that already ran are skipped.

```bash
pipeline/apply-db-changes.sh postgres
```

5. See what is already recorded.

```bash
LIQUIBASE_ROLE=developer pipeline/data-change.sh list
LIQUIBASE_ROLE=developer pipeline/data-change.sh log
pipeline/table-version.sh validate
```

`list` is the catalog of schemas, tables, fields, and stored queries. `log` is who did each action. `validate` checks that each file in `schema/tables/` still matches `schema/changelog.log`. If that folder only has the empty placeholder, `validate` still succeeds: no table file has been created yet.

6. Continue from here.

A developer stays on `list` and `log`. Put your own name in the log with `LIQUIBASE_EXECUTED_BY`:

```bash
LIQUIBASE_ROLE=developer LIQUIBASE_EXECUTED_BY="Asha" \
  pipeline/data-change.sh log
```

A power user changes the catalog. Use an id that `list` does not already show:

```bash
LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser LIQUIBASE_EXECUTED_BY="Your Name" \
  pipeline/data-change.sh add-schema --id 91 --name shipping --owner ops --description "Shipping facts"
```

A physical table that already has a file is changed in that same file, not with a new one. If `schema/tables/orders.yaml` exists:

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

If the file does not exist yet, create the table once with `create_table`, as in step 9 below.

To work from the menu instead of one long command:

```bash
pipeline/data-change.sh
```

It asks for the role, then a number. `17` is list. `18` is log. A power user is then asked for the practice password `poweruser`.

---

## 1. What must already be on the machine

| Need | Check |
| --- | --- |
| Docker Desktop | Installed, opened, and showing that the engine is running |
| Python 3.9 or newer | `python3 --version` prints a version |
| A terminal | Terminal on a Mac, or any bash terminal on Linux |

You do not install Java. You do not install the Liquibase app. If a browser download of Liquibase is blocked by macOS, leave that file unused. This project runs Liquibase from the Docker image `liquibase:4.33`.

---

## 2. Copy the project

Copy the whole folder, including `pipeline/`, `liquibase-secure-6.0.0/`, `schema_version/`, and `schema/`. The folder name can stay `Liquibase`.

Open Terminal and go into it. On the machine where this was built, that path is:

```bash
cd /Users/devarshi.m/Projects/Liquibase
```

On the new machine, use the path where you put the copy.

---

## 3. Check Docker and Python

```bash
docker version
python3 --version
```

`docker version` must show a client version and a server version. If the server section is missing, open Docker Desktop and wait until it is running, then try again.

`python3 --version` must be 3.9 or higher. The table-file commands use it. No extra Python packages are required.

---

## 4. Download the two images

```bash
docker pull liquibase:4.33
docker pull postgres:16
docker run --rm liquibase:4.33 --version
```

The last command should print `Liquibase Open Source 4.33.0`.

---

## 5. Allow the scripts to run

Do this once in the project folder:

```bash
chmod +x pipeline/*.sh
```

---

## 6. Apply the practice file database

This builds a small H2 file database in `liquibase-secure-6.0.0/demo.mv.db`. It is the first practice copy. It is separate from PostgreSQL.

```bash
pipeline/apply-db-changes.sh
pipeline/show-change-log.sh
```

The first command prints the SQL, applies every changeset that has not run yet, and writes who applied it. The second command prints that log. A second apply should report that nothing new ran.

Read the sample people:

```bash
docker run --rm \
  -v "$PWD":/work \
  --entrypoint java \
  liquibase:4.33 \
  -cp /liquibase/internal/lib/h2.jar org.h2.tools.Shell \
  -url "jdbc:h2:file:/work/liquibase-secure-6.0.0/demo" -user sa -password sa \
  -sql "SELECT * FROM users;"
```

The user and password `sa` / `sa` are for this practice file only.

Optional copies of the same list, still as files on this machine, not a live warehouse:

```bash
pipeline/apply-db-changes.sh dev
pipeline/apply-db-changes.sh stage
pipeline/apply-db-changes.sh prod
```

`prod` writes a preview in `logs/preview/` and stops. It changes that file database only when you run:

```bash
CONFIRM=yes pipeline/apply-db-changes.sh prod
```

---

## 7. Start PostgreSQL and apply the catalog

```bash
pipeline/postgres.sh
pipeline/apply-db-changes.sh postgres
pipeline/show-change-log.sh postgres
```

What this starts:

| Item | Value |
| --- | --- |
| Container name | `lb-postgres` |
| Image | `postgres:16` |
| Database | `demo` |
| Port on this machine | `5433` |
| User / password | `postgres` / `postgres` |

Port 5432 is not used. If this machine already has PostgreSQL, leave it running.

`apply-db-changes.sh postgres` creates the catalog tables, the action log, and two logins:

| Role | Login | Password | What they can do in the database |
| --- | --- | --- | --- |
| Developer | `lb_developer` | `developer` | Read. They cannot insert, update, or delete. |
| Power user | `lb_poweruser` | `poweruser` | The password the command checks before Liquibase writes. This login also cannot change objects by itself. |

These passwords are for the practice database. A real database takes its password from a secret store. Do not share the `postgres` password with developers. Give them `lb_developer`.

---

## 8. Check that the catalog answers who did what

```bash
LIQUIBASE_ROLE=developer pipeline/data-change.sh list
LIQUIBASE_ROLE=developer pipeline/data-change.sh log
```

`list` prints schemas, tables, fields, and stored queries. `log` prints who ran each action, whether they were a developer or a power user, and whether it was applied or refused.

A developer who tries to change something is refused, and that refusal is stored:

```bash
LIQUIBASE_ROLE=developer LIQUIBASE_EXECUTED_BY="Asha" \
  pipeline/data-change.sh add-schema --id 90 --name blocked --owner analytics --description "Should be refused"
```

The command should stop and say a developer is read only.

A power user can add a schema. Pick an id that `list` does not already show:

```bash
LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser LIQUIBASE_EXECUTED_BY="Your Name" \
  pipeline/data-change.sh add-schema --id 90 --name billing --owner finance --description "Billing facts"
```

Then:

```bash
LIQUIBASE_ROLE=developer pipeline/data-change.sh log
```

The new row should show your name, the role `poweruser`, and status applied.

The same four words work for a schema, a table, a field, and a stored query: `add`, `update`, `delete`, and `revert`. Examples:

```bash
LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser \
  pipeline/data-change.sh add-table --id 90 --schema-id 90 --name invoices --description "Invoices"

LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser \
  pipeline/data-change.sh add-field --id 90 --schema-id 90 --name amount --data-type DECIMAL --nullable no

LIQUIBASE_ROLE=poweruser LIQUIBASE_POWER_PASSWORD=poweruser \
  pipeline/data-change.sh add-query --id 90 --name open_invoices \
  --sql "SELECT id FROM invoices WHERE status = 'open'"
```

`LIQUIBASE_EXECUTED_BY` is the person written in the log. Set it to the name of whoever is at the keyboard, so several people on one machine stay distinct.

Each accepted command writes a new file under `liquibase-secure-6.0.0/changes-postgres/` and applies it once. A file that has already been applied is history. The next change is a new file. Do not edit an applied file.

With no extra words, the command asks for the role and then a number:

```bash
pipeline/data-change.sh
```

Type `17` or `list` to read, and `18` or `log` to see who did what. A power user is asked for the password `poweruser`.

---

## 9. Create a physical table and keep one file for it

This path creates a real table in PostgreSQL and a YAML file that holds every later change to that table.

```bash
pipeline/table-version.sh create_table \
  --table orders \
  --column id:BIGINT:no \
  --primary-key id \
  --description "Create orders" \
  --author "Your Name"
```

That writes `schema/tables/orders.yaml` and one line in `schema/changelog.log`, and runs `CREATE TABLE` on database `demo`.

Add a column in the same file:

```bash
pipeline/table-version.sh apply_change \
  --table orders \
  --add-column email \
  --type VARCHAR \
  --nullable yes \
  --description "added column email to orders" \
  --author "Your Name"
```

See the history, then check that the files agree:

```bash
pipeline/table-version.sh list_changes orders
pipeline/table-version.sh validate
```

`list_changes` prints a changeset id. To undo that column change, pass that id:

```bash
pipeline/table-version.sh revert_change THE_CHANGESET_ID --author "Your Name"
```

The original changeset stays in the file. A new changeset with action `REVERT` is appended. Its description starts with `Reverted changeset` and includes that id. Reverting the same id again is refused.

Other changes use the same command with one of these flags: `--drop-column`, `--alter-column`, `--rename-column` together with `--to`, `--add-index`, `--drop-index`, `--add-constraint`, `--drop-constraint`, `--rename-to`, or `--drop-table`. A column is written as `name:TYPE:yes` or `name:TYPE:no`, for example `amount:DECIMAL:no`. The type is uppercase.

If the table name `orders` is already taken on that database, pick another lowercase name such as `install_orders`. The file name will match that table name.

---

## 10. Confirm the install

All of these should succeed:

```bash
docker ps --filter name=lb-postgres --format '{{.Names}} {{.Ports}}'
pipeline/show-change-log.sh postgres
LIQUIBASE_ROLE=developer pipeline/data-change.sh list
pipeline/table-version.sh validate
python3 -m unittest tests.test_table_version
```

`docker ps` should show `lb-postgres` with `0.0.0.0:5433->5432/tcp`. The unit tests do not need the database. They check the table files and the log.

---

## If setup stops

| What you see | What to do |
| --- | --- |
| `docker version` has no server section | Open Docker Desktop and wait until the engine is running. |
| macOS will not open a downloaded Liquibase app | Leave that app unused. Use the Docker commands in this guide. |
| `ports are not available` on 5432 | Something else is on 5432. This project uses 5433. Do not stop the other database. |
| `PostgreSQL did not become ready` | Run `docker logs lb-postgres`. |
| `Another database apply is already running` | Wait for the other Terminal to finish. If that window was closed in the middle, remove the empty folder `logs/.apply.lock` and run the command again. |
| The H2 file is locked | Close the other Terminal that still has it open, then apply again. |
| `Validation Failed` or a checksum error | A changeset that already ran was edited. Put that file back, or add a new changeset. Do not change the old id. |
| A developer command says it is read only | That is the rule. Use `LIQUIBASE_ROLE=poweruser` and `LIQUIBASE_POWER_PASSWORD=poweruser` for a change. |
| `That password is not the power user password` | Use `poweruser` on this practice database, after step 7 has been applied. |
| `python3: command not found` | Install Python 3.9 or newer and open a new Terminal. |

---

## What not to install or change

- Do not install Java for this project.
- Do not point these commands at port 5432.
- Do not edit a SQL file under `liquibase-secure-6.0.0/changes-postgres/` after Liquibase has applied it.
- Do not create a second file for a table that already has `schema/tables/<table_name>.yaml`. Later changes belong in that file.
- Bulk data loads and dbt models stay outside this system. Liquibase and the table files record structure and these small catalog actions.

The longer story of how this proof of concept was built is in `POC-Setup-Guide.md`. The shorter client walkthrough is in `README.md`.
