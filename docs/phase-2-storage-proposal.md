# Phase 2 proposal: SwiftData or GRDB

**Status: evaluation approved with amendments.** The evaluation runs on `phase-2/storage-evaluation` only. Production persistence is not approved. Results: [evaluation report](phase-2-storage-evaluation-report.md).

## Decisions and amendments

These were made after the proposal and before any result was known. Where they differ from the text below, they win.

Decisions:

1. Explicit conflict control matters more than built-in iCloud sync. Decision rule 4 therefore points to GRDB.
2. GRDB is acceptable as a dependency if the evidence supports it.
3. The evaluation does not wait for physical devices. An M3 Mac with 32 GB is available for a later run.
4. The Heavy dataset and targets below are the initial criteria.

Amendments:

1. Conflicts are detected by version, and tested across separate database connections and separate processes.
2. Migration tests check that recurrence days stay the same across time zones and clock changes, with Phase 1 and Phase 1.2 payloads.
3. Import and export tests cover identifiers, relationships, dependencies, recurrence history, completion states, duplicates and invalid references.
4. Both candidates must return the same search results. Baseline and optimized timings are reported separately.
5. The report states which layer enforces each integrity rule: the database or our code.
6. Writes and migrations are interrupted by errors, failed disk writes and killed processes.

Restrictions: no change to `main`, no persistence in the app, no merge of the experiment, and no CloudKit, App Groups or calendar sync. A failed mandatory test is investigated and documented, not hidden by a workaround.

## Recommendation

Approve a short, time-limited comparison, with throwaway code on its own branch. Decide by the rules below, fixed before any result is known.

**GRDB is the likely winner**, which differs from the initial preference for SwiftData. The stated requirements are no silent overwriting, atomic changes, reliable migration, and testable logic. Those are GRDB's strengths and SwiftData's reported weak points. SwiftData's main advantage is built-in iCloud sync, but it reportedly† does not allow control over conflicts, which this product requires. The evaluation must confirm this rather than assume it.

The cost of GRDB is one third-party dependency, more code to write, and a sync layer to build or adopt later.

The app sees only repository protocols and domain types, so either choice stays inside one module.

## Comparison

**Evidence is uneven.** Claims marked † are developer reports known only from search summaries: the pages could not be opened to check them, and some may be fixed in current OS versions. They are reasons to test, not findings. Unmarked statements without a link are engineering judgment.

| Criterion | SwiftData | GRDB (SQLite) | Better fit |
|---|---|---|---|
| **Integrity** | Rules mostly enforced in our code. Unique constraints are unavailable if CloudKit is used | Foreign keys, unique and check constraints enforced by the database | GRDB |
| **Transactions, atomic multi-record changes** | `transaction` and `rollback` exist. Reports of [edits surviving a rollback](https://developer.apple.com/forums/thread/810599)† and [crashes rolling back a parent's deletion](https://developer.apple.com/forums/thread/820173)† | One closure is one SQL transaction; an error undoes all of it | GRDB |
| **Relationships, nested subtasks** | Object relationships are convenient. Loading a whole subtree needs repeated queries or loading everything | Joins, and recursive queries that fetch a subtree or detect a cycle in one step | GRDB |
| **Queries and filters** | Type-checked predicates, SwiftUI integration, limited expressions | Full SQL, chosen indexes, full-text search, query plans we can inspect | GRDB; speed to be measured |
| **Migration** | Versioned schemas. Reports of [custom steps crashing](https://developer.apple.com/forums/thread/758874)† and [failing with CloudKit](https://developer.apple.com/forums/thread/744491)† | Named, ordered migrations, [each in its own transaction with foreign key checks](https://github.com/groue/GRDB.swift/blob/master/GRDB/Documentation.docc/Migrations.md) | GRDB |
| **Backup, JSON export/import** | JSON through domain types. File backup must handle several store files | Same JSON, plus SQLite's online backup to a single file | GRDB, slightly |
| **Offline** | Full | Full | Equal |
| **Future CloudKit** | Built in, with [schema restrictions](https://developer.apple.com/documentation/swiftdata/syncing-model-data-across-a-persons-devices) | None built in. Needs `CKSyncEngine` code or a library such as [SQLiteData](https://github.com/pointfreeco/sqlite-data) | SwiftData for effort |
| **Conflict handling** | Reported as [not customizable](https://developer.apple.com/forums/thread/751480)†, with the last writer winning† | Ours to define, so conflicts can be shown to the user. More work | GRDB |
| **Widgets, App Group** | Supported | [Documented](https://github.com/groue/GRDB.swift/blob/master/GRDB/Documentation.docc/DatabaseSharing.md), with setup we own | Equal; see below |
| **Testing** | Needs Apple platforms, so macOS CI only | Also builds on Linux, but Linux support is [not officially tested](https://github.com/groue/GRDB.swift#readme) | GRDB |
| **Maintenance** | No dependency, tied to OS versions; fixes arrive with OS updates | One mature dependency we can pin; more code of ours | Depends on priorities |

### App Group and widgets

Either store can be shared with a widget, and both face the same risk: iOS ends an app that holds a database lock while being suspended (`0xDEAD10CC`). GRDB documents the problem and how to reduce it; it is also reported for SwiftData†.

Proposal: do not add an App Group in Phase 2. When widgets arrive, the app can write a small snapshot file for them instead of sharing the database. The database location sits behind one setting, so it can move later.

### Conflicts already matter without sync

The app, a widget action and an import can all edit the same task. Whichever store wins, each save should check the version it read and report a conflict instead of overwriting.

## Evaluation plan

### Scope

A separate `Experiments/StorageEvaluation` package on branch `phase-2/storage-evaluation`. It is never merged; only the written results are. Both candidates implement the same small protocol for tasks, projects, dependencies, routines and occurrence records, and run the same tests.

GRDB would be added to that package only. Adding it to the app is a separate approval.

### Data

Generated from fixed seeds and clearly synthetic.

| | Typical | Heavy | Stress |
|---|---|---|---|
| Represents | One year of use | Several years | Far beyond expected use |
| Tasks | 1,000 | 10,000 | 100,000 |
| Projects | 20 | 150 | 1,000 |
| Subtask depth, up to | 3 | 6 | 10 |
| Dependencies | 200 | 3,000 | 30,000 |
| Routines | 10 | 40 | 100 |
| Occurrence records | 2,000 | 40,000 | 300,000 |
| Completed or archived tasks | 60% | 85% | 95% |

Notes vary from empty to 5 KB, in several scripts including right-to-left and emoji. Project sizes are uneven, with one project holding a fifth of all tasks.

### Benchmarks

| # | Operation | Target at Heavy |
|---|---|---|
| B1 | Today: overdue, due today and high priority | 50 ms |
| B2 | Filter by category, priority and status, sorted, first 100 | 50 ms |
| B3 | Load one project with its full task tree and dependencies | 100 ms |
| B4 | Text search in titles and notes | 100 ms |
| B5 | Save one edited task | 20 ms |
| B6 | Complete a parent with 200 descendants, in one atomic change | 100 ms |
| B7 | Import everything from JSON | 10 s |
| B8 | Open the store at launch | 200 ms |

Targets are proposals, not measurements. Each benchmark reports the median and 95th percentile of at least 30 runs, plus peak memory, in release builds. Cold and warm results are separate. Domain-type conversion is included, because the app will pay for it.

GitHub's macOS runners are shared machines, so their numbers are for comparing the two candidates only. Absolute targets need a real iPhone, ideally your oldest.

### Reliability tests

These count for more than speed.

| # | Test | Must hold |
|---|---|---|
| R1 | Error at every step of a multi-record change | All or nothing |
| R2 | Kill the process during writes, 200 times | Store opens, and no change is half applied |
| R3 | Migrate through three schema versions, including splitting a field and moving an array into its own table, at Heavy size | Every record is accounted for |
| R4 | Interrupt a migration, then reopen | It finishes or the old data is intact |
| R5 | Export, import into an empty store, export again | The two exports are identical |
| R6 | Import a file with some invalid records | Valid ones are saved, rejects are listed, and nothing is lost silently |
| R7 | Two contexts edit the same task | The second is told about the conflict |
| R8 | Delete a parent with children, then roll back | No crash, nothing changed |
| R9 | Phase 1 and 1.2 payloads, including legacy recurrence ends and completions | Stored and returned unchanged |

### Decision rules

1. A candidate that fails R1–R4, R7 or R8 without a small, documented workaround is out.
2. If one candidate remains, choose it.
3. If both remain, one that misses a Heavy target by more than twice, where the other meets it, is out.
4. If both still remain, **choose GRDB** if control over sync conflicts matters more than built-in sync, and SwiftData otherwise. This is your call (decision 1 below).
5. If neither passes, stop and report.

### Deliverables

A results document with raw numbers, test outcomes, lines of code for each candidate, a recommendation, and the proposed schema and Phase 2 plan. Then stop for approval before any production persistence.

### What cannot be checked here

- SwiftData cannot run on this Linux machine. Every SwiftData result comes from macOS CI, which has had long runner queues, or your Mac.
- iPhone and iPad performance, and suspension behavior, need a device.
- CloudKit behavior needs a paid Apple account. It is judged from documentation in this phase, not tested.

## Decisions for you

| # | Question | Suggested |
|---|---|---|
| 1 | Which matters more: control over sync conflicts, or built-in iCloud sync with less work? | Control, because you ruled out silent overwriting |
| 2 | Is one well-established third-party dependency acceptable if GRDB wins? | Yes |
| 3 | Do you have a Mac with Xcode, and which is your oldest iPhone? | Needed for real device numbers; the comparison can start without it |
| 4 | Are the Heavy size and targets realistic for you? | Yes |
