# Next phase: C1, data shapes

**Awaiting your approval. No code has been written.** Background: [audit](CLOUD_COMPATIBLE_AUDIT.md#2-defects), [roadmap](CLOUD_COMPATIBLE_ROADMAP.md).

## Why this one

Five of the seven defects cannot be fixed in the logic alone, because the information was never recorded. If a routine keeps only its latest rule, last month's schedule is gone. Today the fix is a contained change to a few types. Once a database holds your real history, it costs a migration, and what was lost stays lost.

Everything else builds on these types, including the database schema proposed on the storage branch.

## Branch

`phase-c1/data-shapes`, from `main`.

## Decisions I need

| # | Question | My recommendation |
|---|---|---|
| 1 | When you change a routine's schedule, what happens to the past? | It stays as it was. The new schedule starts on a day you choose, normally today |
| 2 | Do paused days affect a streak? | No. They neither add to it nor break it |
| 3 | What does "complete" mean for a repeating task? | It completes that day only. "Stop repeating" is a separate action |
| 4 | Which extra monthly rules? | First to fourth or last weekday (such as last Friday), last day, and last weekday of the month |

## Scope

| Item | Change |
|---|---|
| **E1** Schedule history | A routine or repeating task holds a list of schedules, each with its first day. Exactly one applies to any day |
| **E2** Pauses | Pauses have a first and last day. An open one means "paused now". Past history stays visible |
| **E3** Repeating tasks | Completing the whole task is refused while it repeats. Completing one day, and ending the series, are separate operations |
| **E4** Milestones | The target becomes a `LocalDay`. A completion time is added |
| **E5** All-day events | They keep local days, and block the right hours wherever you are |
| **E6** Projects | `archivedAt` becomes separate from status, as tasks already do |
| **E7** Bad intervals | The scheduling engine reports an invalid block instead of stopping the app |
| **Rules** | The four kinds from decision 4, as structured values. Stored `.custom` rules stay untouched and are still refused |
| **Undo a day** | A completed, skipped or moved occurrence can be cleared |
| **Validation** | The gaps listed in the audit, except those covered above |
| **Speed** | Checking many dependencies takes one pass, not one per dependency |
| **Old data** | Every payload that decodes today still decodes. A single rule becomes the first schedule. An old milestone date or all-day event is read in the time zone supplied for old data |

## Files likely to change

| File | Reason |
|---|---|
| `Sources/Domain/ProjectAndRoutineModels.swift` | Routine, rule, milestone, project |
| `Sources/Domain/Models.swift` | Task, calendar event, reminder |
| `Sources/Domain/Enums.swift` | Errors, project status |
| `Sources/Domain/Logic.swift` | Faster dependency check |
| `Sources/RecurrenceEngine/*.swift` | Several schedules, pauses, new monthly rules |
| `Sources/SchedulingEngine/SchedulingEngine.swift` | All-day events, invalid blocks |
| `Sources/Application/Application.swift` | Only if a changed type requires it |
| `Tests/**` | New tests and fixtures |
| `docs/domain-model.md`, `docs/architecture.md`, `README.md` | Match the code, and fix the outdated statements from the audit |

New types go in their own files. The two large files are not reorganized otherwise.

## Tests

1. **First, a failing test for each of E1–E7,** committed before the fixes.
2. **Recurrence compared with the day-by-day model,** extended with schedule changes, pauses and the new rules, on random input.
3. **New monthly rules** checked against every month from 2000 to 2100 by a separate simple search.
4. **Old payloads:** one saved example of every type as `main` writes it today, decoded and compared.
5. **Travel:** milestones and all-day events in at least ten time zones and across clock changes.
6. **The faster dependency check** gives the same answer as the old one on random graphs, and handles 6,000 dependencies in under half a second on Linux.
7. **All 70 existing tests pass.** Any test whose rule your decisions change is listed in the report with the reason.
8. **Deliberate faults:** each new rule is broken once to confirm that a test fails.

They run on Linux and macOS CI, in two time zones each. No manual test is needed.

## Done when

- The seven defects are fixed, with the tests above passing in CI.
- Editing or pausing a routine leaves its past occurrences exactly as they were.
- The documents describe the new behavior.
- A report separates what was implemented, tested and verified, and lists what the storage schema must change.

## Not included

- Any database, GRDB, SwiftData, or change to the storage branch.
- New repository protocols or use cases (C2 and C3).
- Statistics, templates, tags, expenses, project dates or the cancelled status.
- Interface, calendar access, notifications, automation or AI.
- New dependencies, and any merge to `main`.

## Risks

| Risk | Answer |
|---|---|
| Breaking recurrence, the best-tested part | The separate model stays the judge, and no old test is removed |
| Too many options for schedules | Schedules cannot overlap, and there is one way to add one |
| Moved occurrences near a schedule change | They keep the day they came from, which decides their schedule |
| Occurrence limits after a change | Each schedule counts its own. The report will say so |

**Complexity: medium.** Mac: CI only.
