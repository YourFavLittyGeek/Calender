# Phase 1.2 report: core repair

**Status: approved, with one correction added after review (see [Travel correction](#travel-correction)).** Branch `phase-1.2/core-repair`, from `main` at `0c107aa`. The review covered the code at `ec7adff`, and the test results below are for that commit unless stated.

Phase 2 has not started: there is no persistence, UI, calendar, notification or AI code.

## Defects

Each regression test is in `DefectRegressionTests.swift` and is named after its defect. Commit `343ec7f` contains the tests without the fixes. There, all ten fail and the other 22 tests pass.

| # | Root cause | Fix |
|---|---|---|
| D1 All-day deadline overdue on its day | Stored as an instant and compared as one | An all-day deadline is a `LocalDay`, overdue after that day ends |
| D2 Streak drops to 0 during the day | Any open occurrence before "now" ended the streak | Only occurrences on past days can end it |
| D3 Occurrence moved earlier disappears | Expansion stopped at the window's end, before reaching the original date | Moves are looked up by their new day, then checked against the rule |
| D4 Occurrence before the start | The anchor day was applied to the start month without comparing it to the start | Begin at the next interval when the anchor falls before the start |
| D5 Silent stop after 5,000 steps | Every query walked from the start under a loop cap | Days are computed by index; too many results throws |
| D6 `.custom` acted as every N days | It shared a branch with `.daily` | Expanding throws; the stored rule is untouched |
| D7 Built-in categories get new IDs | A computed property made new values on each access | Permanent IDs and timestamps |
| D8 100% with unestimated work open | Tasks without an estimate had zero weight | They count as the average estimate |
| D9 Decoding skipped validation | Synthesized decoders bypass initializers | Decoders go through validation |
| D10 Archived counted as done | Archiving was a status that replaced completion | `archivedAt` is independent of `status` |

## Other required work

- **Occurrence identity:** owner plus original day. It survives moves, completion and travel. Two occurrences on one day stay separate.
- **Parent cycles:** rejected, along with dependencies between a task and its own ancestor or descendant.
- **Travel:** routines keep their wall-clock time, and completions stay on their original day.
- **Recurring tasks:** `TaskItem` gained `recurrenceStart` and `exceptions`; without them a recurring task could not be expanded.
- **Compatibility:** Phase 1 payloads still decode. The consequences are listed in [domain-model.md](domain-model.md#codable-compatibility).

No Expense, ProjectNote, CalendarLink, AutomationRule or ChangeProposal types were added.

## Hardening branch

Merged with its history as `a826597`. Its two failures had one cause: `startOfWeek(for:)` was added but never called. The merge commit contains that one-line correction, so both tests pass from there on. The recurrence engine was then rewritten; the branch's tests are kept and still pass.

One Phase 1 test changed what it asserts: moving an occurrence onto an occupied day now keeps both, as decided. Two others only gained an explicit time zone.

## Tests

60 tests, up from 16 on `main`.

| Where | Toolchain | Time zones | Result |
|---|---|---|---|
| Linux, development container | Swift 6.2 | UTC | 60 of 60 pass |
| Linux CI | Swift 6.2.4 | UTC, Tokyo | 60 of 60 pass |
| macOS CI (macos-15) | Swift 6.1.2 | UTC, New York | 60 of 60 pass |

Both CI results are for `ec7adff`, in [run 51655978661](https://github.com/YourFavLittyGeek/Calender/actions/runs/51655978661). The first macOS attempt was cancelled because GitHub had no runner available; no code ran. The re-run passed.

Before the last test was added, the other 59 also passed with the machine set to Tokyo, New York, Kiritimati and Santiago.

- **Property tests:** 600 random rules with skips and moves are compared with a separate day-by-day model; 200 check that split windows equal one large window; 200 check streaks. 300 random schedules check free time against working hours and busy time.
- **Clock changes:** daily occurrences across 2026 in five zones, including Lord Howe (30 minutes) and Santiago (skips midnight).
- **Do the tests detect mistakes?** Six deliberate bugs were introduced, one at a time. Each one failed at least one test.

## Travel correction

**Problem.** A daily rule ending on 10 March in New York ended on 11 March when read in Tokyo. One written in Tokyo ended on 9 March when read in Los Angeles. Cause: the end was stored as an instant.

**Fix.** New rules end on a local day, inclusive. Ends stored earlier are kept unchanged and converted only on request, with a stated time zone. Older completions are kept and never converted. The reasons are in [domain-model.md](domain-model.md#recurrence-end-instants).

**Tests.** `RecurrenceEndTests.swift` adds ten tests, for 70 in total:

- The end day is the same, and includes its occurrence, in ten zones from UTC-11 to UTC+14.
- It is also included when it falls on a clock change, in four zones that change their clocks.
- A payload written by `ec7adff` decodes and encodes back to identical text.
- Conversion leaves the occurrences unchanged in its own time zone, for 448 end instants at four times of day in each of ten zones.
- One test documents the limitation of older completions, next to recorded ones that stay stable.

## Remaining limitations

- Structured custom recurrence, such as "last Friday", does not exist yet.
- Recurrence ends stored before the travel correction keep their old behavior until converted.
- Completions stored only in `completionHistory` can still shift by a day when travelling. They are preserved, not converted.
- `.weekly` ignores `weekdays`; use `.selectedWeekdays`.
- Working hours cannot cross midnight.
- Edited values are checked only when `validate()` is called. Phase 2 use cases must call it before saving.
- One invalid record fails the decoding of a whole array. Phase 2 import must handle records one at a time.
- Decided but not built, because they belong to later phases: automatic archiving after seven days, and the question about open subtasks.
- Not tested: iOS and iPadOS builds. CI builds the package for macOS and Linux only.
