# This week: PostgreSQL and row actions

**Meeting:** week of 3 November 2026  
**Presenter:** data engineering  
**By Friday:** the practice data lives in PostgreSQL, and a local screen can add, edit, revert, and delete a person, with one log row per click.

Nothing in the running H2 setup is changed until Wednesday’s work starts. Today’s meeting is the decision.

---

## What we tell the room

We already control structure. Liquibase applies each change once, and `schema_change_audit` records who applied it.

This week adds the missing half: the rows themselves. A person should be able to add, edit, undo, or delete a sample user without typing SQL, and every one of those actions should leave its own record.

The database for that work moves from the local H2 files to PostgreSQL. Liquibase stays the tool for tables and columns. The new screen is the tool for rows. A button click does not become a changeset.

---

## What “done” looks like on Friday

Show these five things, in this order:

1. PostgreSQL is running, with a database for local, dev, stage, and prod.
2. Asha and Ravi are in PostgreSQL `users`, matching the H2 copy.
3. The screen has four buttons: **Add**, **Edit**, **Revert**, **Delete**.
4. One click writes one new row in `data_action_log`, with who, when, the reason, and the row before and after.
5. Revert of the latest edit puts the previous name, email, and shipped time back, and writes its own log row.

The H2 files and changesets 1–5 stay untouched. They are the fallback if the PostgreSQL copy does not match.

---

## The week

| Day | Outcome the room can see | We do not do this day |
| --- | --- | --- |
| **Tuesday 3 Nov** | This plan is agreed. Scope for Friday is the five checks above. | No database cutover. No screen. |
| **Wednesday 4 Nov** | PostgreSQL 16 is up. Four empty databases exist. Liquibase has created `users`, the structure audit, and `data_action_log` on local. | Do not point the daily pipeline at PostgreSQL yet. Do not edit changesets 1–5. |
| **Thursday 5 Nov** | Asha and Ravi are copied. A side-by-side query shows the same two people in H2 and PostgreSQL. The pipeline’s local target is PostgreSQL. `show-change-log.sh` reads the structure audit from PostgreSQL. | Do not build the buttons yet. Do not drop the H2 files. |
| **Friday 6 Nov** | Demo of Add, Edit, Revert, and Delete on local. Each click is one log row. Prod still stops for `CONFIRM=yes`. | No login system, no other tables, no Redshift, no bulk load. |

Thursday is the risk day. Changeset 4 uses H2 `AUTO_INCREMENT`, so the current changelog cannot be replayed on PostgreSQL. New PostgreSQL changesets create the same tables. The old files stay as they are.

---

## What we are asking the room to accept

1. PostgreSQL replaces H2 for this practice project. Redshift stays a later warehouse topic, not this week.
2. Add, Edit, Revert, and Delete are four separate buttons on a new local screen. The H2 console cannot hold those buttons.
3. Row clicks are logged in `data_action_log`. They are not Liquibase changesets.
4. Only the latest action on a person can be reverted.
5. Friday’s demo is local. Dev and stage get the same screen path if Thursday finishes cleanly. Prod is shown as a preview that waits for `CONFIRM=yes`.

---

## Friday demo script

About ten minutes.

1. Open PostgreSQL and show Asha and Ravi.
2. Click **Edit** on Ravi, change the email, type a reason, save.
3. Show the new `data_action_log` row: action `EDIT`, before, after, who, when, reason.
4. Click **Revert** on that same row. Show the email restored and a second log row, `REVERT`.
5. Click **Add**, then **Delete** on the new person. Show two more log rows.
6. Show `schema_change_audit` and point out that none of these clicks appear there.

---

## If Wednesday or Thursday slips

Friday still has a demo. The fallback is the H2 database and the current pipeline, plus a walkthrough of this plan and a live PostgreSQL server even if the screen is not ready. We do not demo a half-connected pipeline against the wrong database.

---

## Left out of the Friday promise

- A login screen.
- Editing any table other than `users`.
- Uploads and bulk changes.
- Rewriting log history.
- A connection to Redshift.
- Turning each click into a changelog file.
