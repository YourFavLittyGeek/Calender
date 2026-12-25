# S1: which database?

**Status: GRDB approved on 25 December 2026.** What was built is described in [S1](s1-storage.md).

## Recommendation: GRDB

GRDB is a free, open-source library (MIT license) on top of SQLite, the database built into every iPhone. The alternative is Apple's SwiftData.

| | GRDB | SwiftData |
|---|---|---|
| **Reliability checks passed** | **33 of 33** | 23 of 33 |
| Today, 10,000 tasks (limit 50 ms) | **7 ms** | 198 ms |
| One large project (limit 100 ms) | **29 ms** | 809 ms |
| Complete 201 tasks together (limit 100 ms) | **20 ms** | 159 ms |
| Import everything (limit 10 s) | **2.7 s** | 62 s |
| Safe copy while the app is running | Yes | No supported way found |
| Code needed in the comparison | 542 lines | 954 lines |
| Comes from | An outside project | Apple |
| iCloud sync | Must be built or added later | Built in, with little control over conflicts |

Both ran the same checks on the same invented data, on a virtual Mac at GitHub. The times compare the two. **They do not predict your iPhone.**

## What SwiftData failed

1. **Lost changes.** Four processes saved 1,000 changes, all reported as saved. Only 431 were kept. GRDB kept all 1,000.
2. **Broken rules.** Two changes at the same moment could make two tasks wait for each other. Both were saved.
3. **A crash** when a deletion was cancelled and something else saved afterwards.
4. **Failed openings** when several processes updated an old database together.

Failures 1, 2 and 4 need several connections or processes at once. A simple app has only one, but widgets add more. The crash and the slow lists do not depend on that.

SwiftData might avoid some of this with a lock around every save. That was written but **never tested**. It would not make the lists faster.

By the rules agreed before testing, GRDB wins on speed alone (rule 3). It also wins on your own priority, control over conflicts (rule 4).

## What GRDB costs

- **The first outside code in the app.** It would be fixed to one exact version, and only one module would know about it.
- **iCloud sync is our work** if you want it later. Libraries for it exist.
- **More care with SQL.** Mistakes show up when the code runs, so tests must cover every query.

**Changing later stays possible:** the app knows only the [C2 contracts](c2-contracts.md), and a full export is planned.

## Not known yet

- **Speed on a real iPhone.** This is the most important open point, and S1 checks it.
- **Loss of power.** Killed processes were tested, a dead battery was not.
- The reading in [C4](c4-lists-and-entry.md) loads all current tasks for each list. With many tasks it may need narrower queries.

## If you approve: S1

1. A new package `Packages/Persistence` with GRDB. `Packages/Core` stays without outside code.
2. New tables. The sketch from the comparison is older than C2 to C4: it lacks planned days, Trash times, step-by-step undo, proposals and focus sessions.
3. **The same contract tests** that the test store passes, plus killed processes, failed writes and full storage.
4. Numbered updates of the database. If one fails, the old data stays, and the app never starts empty.
5. Automatic copies: 7 daily and 4 weekly. Full export and import.

**Accepted when** all contract tests pass in the iPhone simulator, no interrupted write leaves half a change, and an exported copy imports without differences. **Speed is accepted only on an iPhone.** If Today misses its limit there and cannot be improved, I stop and ask you.

Not included: iCloud, widgets, sharing data with other apps, and encryption beyond what the iPhone does itself.

## Where the numbers come from

- **Reliability:** commit `68d4fe0`, [run 51692745284](https://github.com/YourFavLittyGeek/Calender/actions/runs/51692745284), both candidates in their final form, 33 checks each.
- **Times:** commit `eb36724`, median of 30 runs (9 for SwiftData's import).

The [evaluation report](https://github.com/YourFavLittyGeek/Calender/blob/phase-2/storage-evaluation/docs/phase-2-storage-evaluation-report.md) still lists SwiftData's final reliability run as missing. It has since finished, and **this page is newer.** The run's files expire at GitHub, so [the results are kept here](s1-evidence/).
