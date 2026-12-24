# Phase 2 storage evaluation report

**Status: complete except for the macOS tests listed under [Still missing](#still-missing), which are paused at your request.** No production persistence exists, and `main` is unchanged.

## Recommendation

**Use GRDB.** This is provisional until the paused tests confirm it, but two of the rules agreed before testing already point the same way:

- **Reliability (rule 1).** SwiftData lost confirmed edits. Four processes made 1,000 edits to one task, every edit was reported as saved, and only 385 were kept. GRDB kept all 1,000.
- **Speed (rule 3).** At Heavy size, SwiftData missed three targets by more than twice where GRDB met them: Today, one project, and import.

You also chose conflict control over built-in iCloud sync, which is rule 4 and favors GRDB.

**What could still change this:** reworked SwiftData passing the conflict checks with a small workaround, *and* meeting the speed targets on real hardware. Both would be needed. I consider that unlikely.

**What GRDB costs:** one third-party dependency, SQL and mapping code to maintain, and a sync layer to build or adopt if you want iCloud later.

## What was compared

Both candidates sit behind the same protocol and run the same checks on the same synthetic data. Every check runs in its own process, so a crash counts as a failure and stops nothing else.

| Run | Machine | Contents |
|---|---|---|
| Linux | Cloud container, Swift 6.2, SQLite 3.45.1 | GRDB: all checks at Heavy size, and Stress timings |
| macOS, first | GitHub virtual M1, macOS 15.8.3, Swift 6.1.2 | Both at Typical size. **SwiftData before rework** |
| macOS, second | Same type of machine, 7 GB memory | GRDB: all checks at Heavy size. Timings at Heavy size for both. **SwiftData after rework** |

Heavy means 10,000 tasks, 150 projects, 3,000 dependencies and 40,000 occurrence records. GRDB is version 7.12.1.

**The rework.** The first SwiftData version was not a fair representative. I changed it to convert old data before removing the old columns, to store copies of linked identifiers so reads avoid loading objects one by one, and to find a project's dependencies differently after that query crashed. Its reliability has not been tested since.

## Reliability

| Requirement | GRDB, Heavy, Linux and macOS | SwiftData, Typical, before rework |
|---|---|---|
| **R1** Error at each of 201 steps, during import, and failed disk writes | Pass | Pass |
| **R2** 200 kills during writes, 20 imports with 19 interrupted | Pass | Pass |
| **R3** Migrate through three versions | Pass, 53,166 records | Pass, 3,241 records |
| **R3** Migrate Phase 1 payloads on devices in 7 time zones | Pass | **Fail**: data lost |
| **R4** Interrupt a migration, then reopen | Pass | **Fail**: 22 of 30 kills left missing data |
| **R5** Export, import, export again | Pass, identical bytes | Pass, identical bytes |
| **R6** Import with 19 invalid records of 14 kinds | Pass | Pass |
| **R7** Second editor told of a conflict, one after the other | Pass | Pass |
| **R7** Other connection saves in the middle of a write | Pass | **Fail**: both reported success, one lost |
| **R7** Four processes, 1,000 edits | Pass, with a finding below | **Fail**: 385 kept |
| **R7** Two connections create a parent cycle | Pass | **Fail**: both reported success |
| **R8** Roll back a deletion, then save something else | Pass | **Fail**: crash inside SwiftData |
| **R9** Phase 1 and 1.2 payloads, 7 time zones, both clock changes | Pass | Pass |
| Same search results | Pass | Pass |
| Back up while another process writes | Pass, 20 copies | **Fail**: no such feature found |

R1, R6 to R9, the old-payload migration, and the backup check always use Typical size or smaller. The rest ran at Heavy size for GRDB.

### SwiftData failures, investigated

- **Lost edits.** SwiftData has no public setting I could find that makes the version check part of the save. A quick search found only [developers asking for one](https://developer.apple.com/forums/thread/751480). A file lock around every write may fix it. That variant is written but untested, and it protects only code that uses the lock.
- **Migration.** My first version converted data *after* SwiftData had committed the schema change. When interrupted, the store counted as migrated, so the next launch removed the old columns and the data with them. **It opened normally, with no error.** The reworked order should avoid this. The trap itself remains for any future migration.
- **Rollback crash.** SwiftData stopped the app with `A ModelSnapshot must be initialized with a known-keys dictionary` after a read during a pending deletion. Two variants are ready to find out which step causes it.
- **Query crash.** Looking up dependencies through two links crashed the app rather than reporting an error. Reworked and no longer crashing. The exact cause was not isolated.
- **Constraint probe.** My first probe was flawed: an accepted change damaged the data for later steps. Only its first result is used, that a second record for one occurrence silently replaced the first.

### GRDB finding: a refused first write

When several processes open the store at once, a process's first write can fail with `no such table: task`. The cause is **an SQLite bug**, reproduced without GRDB in `tools/fts_schema_race.py`. It needs foreign keys, a full-text trigger, and another connection changing the schema first.

- It occurs in SQLite 3.45.1 and 3.51.2 and with the SQLite built into macOS 15.8.3, but not in 3.55.0.
- The write is refused, nothing is lost, and a retry works.
- An app with one process and one connection pool should not meet it. Widgets that write could.
- Reading one full-text row when the store opens prevented it in 40 of 40 runs. This is **not** in the tested candidate. I recommend it for production.

### Are the checks strict enough?

I broke the GRDB code in five ways: ignoring versions, making two kinds of write non-atomic, dropping migrated records, and using the device's time zone. The checks caught all five. One fault did nothing at first because no record matched its condition, so I corrected and reran it.

## Speed at Heavy size

Median and 95th percentile in milliseconds, 30 runs, second macOS run. **Bold** misses the target. These come from a shared virtual machine, so they compare the candidates and do not predict your Mac or iPhone.

| Benchmark | Target | GRDB median | GRDB p95 | SwiftData median | SwiftData p95 |
|---|---|---|---|---|---|
| B1 Today | 50 | 7.0 | 7.6 | **198** | **217** |
| B2 Filter, first 100 | 50 | 1.0 | 1.1 | 32 | 40 |
| B3 One project with 2,276 tasks | 100 | 29 | 30 | **809** | **866** |
| B5 Save one task | 20 | 0.4 | 0.8 | 1.3 | 1.7 |
| B6 Complete 201 tasks together | 100 | 20 | 28 | **159** | **186** |
| B7 Import everything | 10,000 | 2,747 | 3,211 | **61,535** | **78,613** |
| B8 Open the store | 200 | 3.6 | 10 | 6.3 | 12 |
| Export everything | none | 307 | 354 | 7,265 | 7,481 |

SwiftData's import has 9 runs, because it reached the 10-minute limit. Its peak memory was 616 MB against GRDB's 279 MB. In a new process, medians were 8.9 and 216 ms for Today, and 29 and 912 ms for one project.

### Search

All versions return the same results: they ignore case, accents and character width, in several scripts. Checked against an independent reference with ten queries.

| B4 version | GRDB median | GRDB p95 | SwiftData median | SwiftData p95 |
|---|---|---|---|---|
| **Baseline:** no extra storage | **140** | **157** | 79 | 86 |
| **Optimized:** stored simplified text | 9.2 | 10 | 46 | 58 |
| **Optimized:** full-text index | 1.5 | 1.7 | not available | not available |

The target is 100 ms. **SwiftData wins the baseline**, because GRDB calls a Swift function for every task there. GRDB needs one of the optimized versions, and the proposed schema includes both. The index cannot answer queries under three characters, so those use the stored text.

### GRDB at Stress size

100,000 tasks and 300,000 occurrence records, on Linux. **Do not compare these with the macOS numbers above**: the machine is different. There are no targets at this size.

| Benchmark | Median, ms |
|---|---|
| Today | 76 |
| Filter, first 100 | 4.5 |
| One project with about a fifth of all tasks | 876 |
| Search: baseline / stored text / index | 8,879 / 205 / 23 |
| Save one task | 0.5 |
| Complete 201 tasks together | 58 |
| Import everything | 46,767 |
| Open the store | 2.7 |
| Export everything | 3,882 |

Two findings:

- **A very large project is slow to load whole.** The app should load a project in parts, not all of its tasks at once.
- **My shared JSON reader was far too slow on Linux at this size.** Import did not finish in 13 minutes, because each search copied the whole file. It is fixed, and the import checks pass again on Linux. Both candidates use this reader and the macOS timings predate the fix, so the comparison is unaffected.

## Code size and maintenance

Lines without blanks and comments:

| Part | GRDB | SwiftData |
|---|---|---|
| Store operations | 284 | 356 |
| Models and mapping | 151 | 91, plus the models below |
| Schema and migrations | 107 | 61 |
| Model classes for three schema versions | none | 446 |
| **Total** | **542** | **954** |

SwiftData's total includes switches for the variants, so it is slightly too high. Its real cost is structural: **each schema version a migration can start from needs a full copy of the model classes.** GRDB adds only the new step.

GRDB asks for SQL knowledge, and mistakes in SQL text appear when the code runs, not when it compiles. SwiftData checks queries at compile time, yet one that compiled still crashed.

## Proposed production design

This is a proposal for GRDB. None of it is implemented.

### Schema

One SQLite file, in the app's own Application Support folder. The rules in the last column were tested in this evaluation, except where a row is marked **new**.

| Table | Main columns | Rules the database enforces |
|---|---|---|
| `category` | id, version, name, color, icon, order | Name not blank |
| `project` | id, version, title, status, progress method, budget as decimal text, currency | Title not blank; progress between 0 and 1; category must exist |
| `milestone` (**new**) | id, version, project, title, target date, done, order | Project must exist; deleted with it |
| `task` | rowKey, id, version, title, notes, searchText, status, priority, category, project, parent, `deadlineAt` or `deadlineDay`, recurrence, completed, archived, deleted | Links must exist; not its own parent; one kind of deadline at most; duration above 0; valid status and priority |
| `taskDependency` | id, task, dependsOn | Both tasks must exist; no pair twice; not on itself |
| `routine` | id, version, title, rule, start, completion history | Title not blank; category must exist |
| `occurrence` | id, task or routine, originalDay, kind, new start, completed, note | Exactly one owner; one record per owner and day; a moved occurrence has a new start |
| `activityLog` (**new**) | id, entity, action, actor, time | Append only, by trigger |
| `taskSearch` | Full-text index over `task.searchText` | Kept in step by triggers |

- **Local days and times are text** (`2026-03-08`, `2026-03-08T23:59:00`), so a time zone can never move them. Instants are floating-point seconds, which lose nothing.
- **Every editable record has a `version`.** It belongs to one database and is never exported.
- Scheduled blocks, calendar events and reminders get tables in the phases that use them.

### Which layer enforces what

"Database" means a buggy or outdated part of the app cannot break the rule.

| Rule | GRDB candidate | SwiftData candidate |
|---|---|---|
| A link points to a record that exists | Database | Framework for links; **nothing** for the copied identifiers beside them |
| No duplicate identifiers | Database, by refusing | Declared unique; the effect of a duplicate was not cleanly tested |
| One record per occurrence | Database, by refusing | **Silently replaces** the existing record |
| No duplicate dependency | Database, by refusing | Declared unique; not cleanly tested |
| A task is not its own parent | Database | App code; database not cleanly tested |
| No longer parent cycles | App code, inside the write transaction | App code, and a second connection can get past it |
| Dependency cycles, or dependencies between a task and its subtasks | App code. Tested in the importer only | Same |
| Valid title, status, priority and duration | Domain types and database | Domain types only |
| A project with tasks cannot be deleted | Database | Declared as a delete rule; not cleanly tested |
| No overwriting a newer version | Database: one statement checks and writes | App code: check, then save, with a gap between |
| Several changes succeed or fail together | Database transaction | One save |
| Recurrence days never move with the time zone | Domain types, stored as text | Same |
| Rejected imports are kept and reported | App code, shared | Same |

### Migration strategy

1. Numbered migrations, never edited after release. Each runs in one transaction, together with its foreign key check.
2. Data changes shape in two releases' worth of steps: add the new form and fill it, then remove the old one.
3. Before migrating, the app copies the database with SQLite's backup function and keeps the last good copy.
4. If a migration fails, the store stays at its old version. The app shows a recovery screen offering retry, export, or restore. It never deletes the store or starts empty.
5. **Old instants need their original time zone.** The migration refuses to guess it. The app asks once and suggests the device's zone. Old recurrence ends and completion history stay as written until the user confirms a conversion.
6. Every release keeps a small real database from the version before, and CI migrates it.

No production data exists yet, so the first release starts at version 1 with the final shape above. The old payload formats matter only for importing JSON.

### Backup, restore, import and export

| Need | Design |
|---|---|
| **Automatic backup** | SQLite's online backup, daily and before each migration or import. Each copy is checked with `integrity_check`. Keep 7 daily and 4 weekly copies |
| **Restore** | Check the copy, back up the current store, then swap files while the database is closed |
| **Export** | One JSON file with a format version, read in one transaction. The same content always gives the same bytes |
| **Import** | Read record by record, check links and cycles, show a preview of what will be added and what was set aside, then write in one transaction |
| **Rejected records** | Kept with the reason and the original content, and can be saved to a file |

Tested here: backup while another process writes, export and import, and rejection. **Not built or tested:** the backup schedule, restoring by swapping files, the preview, and merging an import into a store that already has data. Exports are unencrypted and contain sensitive tasks, so the app must say so.

## Proposed Phase 2 implementation plan

Each step ends with passing tests on macOS and Linux. **Nothing starts without your approval.**

1. **Package.** Add `Packages/Persistence` with GRDB pinned to an exact version. `Packages/Core` stays free of dependencies.
2. **Repository protocols.** Change them to carry versions, return filtered results instead of everything, and offer whole operations such as "complete this task and its subtasks".
3. **Schema and mapping,** with the tables above. Use new code: the experiment is reference only.
4. **Use cases.** Complete, archive after 7 days, delete, move, add a dependency, record an occurrence. Each validates, writes one transaction and logs the activity.
5. **Conflicts.** Report a conflict with both versions to the caller. The merge screen comes with the interface in Phase 3.
6. **Import, export, backup and restore.**
7. **Migration and failure tests,** carried over from this evaluation: failed writes, killed processes, old payloads and time zones.
8. **Performance check** on your M3 Mac at the Heavy size, and later on an iPhone.

Out of scope: iCloud, App Groups, widgets, calendar sync and the interface.

**Decisions for you before Phase 2 starts:**

1. Do you approve GRDB as the app's first third-party dependency?
2. May deleted tasks be removed for good after some time? I suggest 30 days.
3. Are 7 daily and 4 weekly backups right for you?

## Limitations

- **No real hardware.** All timings come from virtual machines. Nothing ran on an iPhone, iPad or your M3 Mac.
- **SwiftData's reliability results predate the rework** and use Typical size.
- SwiftData may be faster in more expert hands, import especially.
- A killed process is not a power failure. Power loss was not tested. In GRDB's default mode for this setup, a power failure can lose the last writes without damaging the store.
- One OS version was tested: macOS 15.8.3. SwiftData may behave differently on others.
- Neither candidate was tested with an interface, encryption or iCloud.

### Still missing

| Test, on a Mac | What it decides |
|---|---|
| Reworked SwiftData, reliability at Heavy size | Whether rule 1 excludes it for conflicts, migration and rollback |
| SwiftData variants: file lock, rollback, conversion order | Whether a small workaround exists |
| Heavy timings on your M3 Mac | Real numbers against the targets |
| SwiftData at Stress size | How it grows. No target depends on it |

## Reproduce it

Commands and layout are in [`Experiments/StorageEvaluation/README.md`](../Experiments/StorageEvaluation/README.md). Raw numbers, every run included, are in [`Experiments/StorageEvaluation/results`](../Experiments/StorageEvaluation/results/README.md). The data generator uses a fixed seed, so every machine tests the same records.
