# S1: the database

**Status:** merged on 25 December 2026, after passing its check in the iPhone simulator. **Speed on a real iPhone is not known yet.**

## In short

`Packages/Persistence` keeps everything in one SQLite file, through GRDB 7.12.1. `Packages/Core` still uses no outside code. GRDB is free (MIT license). Its license text must appear in the app's settings. No screen uses the database yet, because there is no app yet.

| Part | What it does |
|---|---|
| `DatabaseStore` | The real `PlanningRepository`. Same rules, history, undo and proposals as in [C2](c2-contracts.md) |
| `Backups` | Copies of everything: the newest 7 days, and before them the last day of each of 4 weeks |
| `export`, `importRecords` | Every record as readable text (JSON) |
| `kill-check` | Kills the database while it works. For Linux and Mac, not part of the app |

## Rules

- **All or nothing,** also if the app is killed or the iPhone is full. A saved change waits until the disk has it.
- **A failed update of the tables changes nothing.** The app must show the error and never start empty.
- **A database from a newer version** is not opened, and a damaged one is left as it is. Both are reported.
- **Deleting permanently** overwrites the text in the database file and its log. **Older backups still contain it** until they are replaced. With daily use that takes up to six weeks. The copy made before a restore stays until the next restore.

## Backups

- The app will ask for one each day. It counts only once it is complete and checked.
- Restoring checks the backup first and keeps the present state as an extra copy, so a restore can be taken back.
- **They are on the same iPhone.** They help against mistakes, not against losing it. For that, save an export elsewhere or use the backup of the iPhone.

## Export and import

- An export holds all tasks, projects, routines and so on, also from Archive and Trash. **It does not hold the history or proposals;** backups do.
- An export is not encrypted. Anyone with the file can read it.
- An import is one change, so it can be undone. It skips what is already there and stops if something with the same identity has other content.

## How it is stored

One table for all kinds: the content as JSON, and beside it what lists filter and sort by. This differs from the sketch in the comparison, which had a table for each kind. New optional details then need no change to the tables, and reading always goes through the checks in Domain. The price is slower reading, see below. The database itself also refuses links to things that do not exist.

## Tests

- **The same tests as for the simple store:** the contract, the actions of C3 and the lists of C4.
- **Every list compared with the simple store,** with random data of every kind.
- **Full disk** at 20 different moments, damaged and newer files, a failed update of the tables.
- **Kill check:** 200 kills while saving, 50 while restoring, and 20 times eight processes creating the database together. No confirmed change was lost, and nothing was half done.
- **24 deliberate breaks** of the database code. The tests noticed 20 at first and all 24 after four tests were added or sharpened.

80 tests, 57 of them shared with Core.

## Speed with 10,000 open tasks

Measured on the Linux server, **not on an iPhone**. It shows only what is slow compared with the rest.

| | Before | Now |
|---|---|---|
| **Today, first time after opening** | 448 ms | **2 ms** |
| **Today, afterwards** | 99 ms | **1 ms** |
| Open | 8 ms | 1 ms |
| First page of a project | 6 ms | 2 ms |
| Save one task | 16 ms | 1 ms |
| All tasks in one list | not measured | 230 ms |

"Now" is the speed test of the app, with the real build. The other rows did not change: they were measured with the test build before.

**Today is now well within its limit of 50 ms.** It used to read every task. Now it asks the database only for tasks that can matter that day, and for what belongs to their rows. With 10,000 tasks in the Inbox, 10,000 completed ones and 300 for today it takes 18 ms.

- For a task, the database now also keeps from when it matters (`startsAt`) and when it was completed (`endsAt`). Step 2 of the tables fills this in for existing tasks.
- A test compares Today with the slow way of reading everything, for 600 random tasks, on several days and in several time zones.
- 8 more rules were broken on purpose. The tests noticed 7 at first and all 8 after one was added.
- Another test makes sure that none of these questions reads every task again.

**Still slow with 10,000 tasks:** one list of all of them, as Areas shows it for now, and adding the first subtask after opening (about 0.6 s in the test build), because the check for circles reads all tasks.

## Not included

- iCloud, widgets, and encryption beyond that of the iPhone.
- Loss of power was not tested. The database is set to survive it.
- When backups are made, and the screens for backup, restore and export: with the app.
