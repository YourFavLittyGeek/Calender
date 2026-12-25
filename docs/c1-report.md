# Phase C1 report: data shapes

**Awaiting your review.** C2 has not begun.

The seven audit defects are fixed. Your schedule history, streaks and completed days now survive schedule changes and pauses.

How everything behaves is described once, in the [domain model](domain-model.md#schedule-history).

## Branch status

| Branch | Commit | Changed in C1 |
|---|---|---|
| `phase-c1/data-shapes` | See the commits below | Yes, not merged |
| `main` | `2bed3aefb3d82ca8e4b95e43076937bc0daf2f1a` | **No** |
| `phase-2/storage-evaluation` | `229ab1aa73435898ae483c9ba215082e2c3404be` | **No** |

| Commit | Content |
|---|---|
| `60af329` | Tests that reproduce the seven defects, all failing, and saved examples of what `main` writes |
| `2713208` | The new data shapes |
| `8a9f5f9` | A fix found while reviewing them, and the documents |
| The next one | This report |

## Your decisions

| Decision | Result |
|---|---|
| Schedule history | A change begins on the day you choose, by default today. Earlier days are never touched. An earlier day than today is refused |
| Pauses | First and last day included, or open. They neither add to a streak nor break it |
| Repeating tasks | Completing an occurrence completes only that one. `stopRepeating` is separate |
| Monthly rules | First to fourth or last weekday, last day, and last Monday-to-Friday day. The last Friday and the last business day are different values |

## Defects and their tests

Each test failed on `60af329` and passes now. They were then adapted to the new operations, keeping the same situations.

| Defect | Fix | Test in `DataShapeDefectTests` |
|---|---|---|
| **E1** A schedule change erased the streak and history | Schedule versions | `testE1ChangingAScheduleKeepsHistory` |
| **E2** Pausing erased the streak, and paused days counted as missed | Pauses with days | `testE2PausedDaysAreNeutral` |
| **E3** Completing a repeating task left open days behind | Refused while it repeats | `testE3CompletingARepeatingTask...` |
| **E4** A milestone moved a day when travelling | A local day | `testE4MilestoneDayDoesNotMove` |
| **E5** An all-day event blocked the wrong hours when travelling | Local days | `testE5AllDayEventBlocksItsOwnDay` |
| **E6** Archiving a project lost its completion | `archivedAt` beside the status | `testE6ArchivingAProjectKeepsItsCompletion` |
| **E7** An invalid work block stopped the app | Reported as an error | `testE7InvalidBlockDoesNotStopTheProcess` |

Also done, from the approved scope:

- Undo for a completed, skipped or moved day.
- Stricter checks before saving.
- A faster dependency check: 6,000 dependencies in 0.01 to 0.07 s. The audit measured 3.87 s.

One more defect was found and fixed during C1. If you moved a day, then changed the schedule, then completed the moved day, the record named the old schedule. `testCompletingAMovedOccurrenceRecordsTheVersionThatNowProducesIt` covers it.

## Test results

| Where | Result for `8a9f5f9` |
|---|---|
| **Linux CI**, Swift 6.2.4, in UTC and Tokyo | **122 of 122 pass** in each ([run](https://github.com/YourFavLittyGeek/Calender/actions/runs/51696926405)) |
| **macOS CI**, in UTC and New York | **Not run yet.** The job is waiting for a GitHub Mac (same run) |
| Linux in the development container, in UTC, New York and Kiritimati | 122 of 122 pass in each |

So the code is verified on Linux. It is not yet verified on macOS.

What the 122 tests cover, beyond the seven defects:

| Requirement | Test |
|---|---|
| Before, on and after the effective day | `testOccurrencesBeforeOnAndAfterTheEffectiveDay` |
| A change after days were completed | `testCompletedOccurrencesOnAndAfterTheEffectiveDayStay`, and for older data `testRecordsFromBeforeVersionsExistedKeepTheirSchedule` |
| Invalid or conflicting changes | `testInvalidChangesAreRefused`, `testPlannedChangeIsOnlyReplacedOnRequest`, `testCorruptScheduleHistoryIsRejected` |
| Pauses, streaks and resuming | Nine tests under "Pauses" in `ScheduleHistoryTests` |
| Undo after completing, skipping and moving | `testUndoAfterEachAction`, `testUndoAfterAScheduleChangeFollowsTheNewSchedule` |
| Monthly rules in leap years and across centuries | Every position in every month from 2000 to 2100, and around February in 1900, 2200, 2300 and 2400 |
| Older data without an implicit time zone | `MainPayloadTests`: 19 saved examples from `main`, and 12 time zones |
| All-day events while travelling | `testAllDayEventKeepsItsDaysInEveryZone`, and clock changes in New York and Santiago |
| Invalid scheduling input | `testInvalidTimesAreReportedForEveryQuery` |

**Random histories.** 300 simulated half-years of completing, skipping, moving, undoing, pausing, changing and stopping were compared with a separate day-by-day model. Occurrences, their schedule versions and streaks all agree.

**Deliberate faults.** 29 mistakes were put into the code one at a time, such as counting paused days as missed. The tests caught all 29. The first round missed three, which led to three new tests.

### Changes to the 70 existing tests

None was removed, and none expects a different result.

- Eight calls gained `try`, because the scheduling engine and `TaskItem.complete` can now refuse. `complete` also takes `today`.
- The random recurrence test now includes the new monthly rules.

## Choices to check

These follow from your decisions, but you did not state them:

1. **A pause cannot be backdated.** If you were ill last week, you skip those days one by one. Allowing it would let a pause repair a streak afterwards.
2. **A completed day counts as completed under the old schedule,** even if you change the schedule that same day. The new one then starts with its next day.
3. **Two overlapping pauses are refused,** not combined.
4. **Only a planned change can be replaced,** and only if you ask for it.
5. **Occurrence limits count per schedule.** "10 times" starts again after a change.

## Limits

- **Older data cannot say more than it recorded:**
  - An inactive routine is read as paused since its last edit.
  - An archived project is read as active and archived. Whether it was completed is unknown.
  - A repeating task that was completed as a whole still shows its open days, as before. It must be corrected before it can be saved.
- **Older dates need their time zone.** If the import does not supply it, loading fails with a clear error rather than guessing. Phase C1 has no import screen to ask you.
- **`validateForSaving()` must be called by whatever saves.** Nothing saves yet; that is for a later phase.
- **An operation cannot tell whether its day is one the rule produces.** The caller takes days from the recurrence engine. A record for any other day has no effect.
- **Some functions still default to the device's time zone:** `isOverdue`, both engines, and older initializers that take an instant. None of them reads saved data. They were like this before, and existing tests use them.
- "Last business day" does not know public holidays.
- The core has been tested as a library only. There is no app yet, so nothing was tried on a device.

## What the storage schema must change

The storage branch was not touched. When you allow it, `schema/proposed.sql` there needs:

| Table | Change |
|---|---|
| New `taskSchedule` and `routineSchedule` | One row per version: ID, owner, position, `effectiveFrom`, rule and start. Both are null when stopped. Unique position per owner. Begun versions may not be edited, except to convert an older end date |
| New `taskPause` and `routinePause` | ID, owner, first day, last day or null. The last day is not before the first. A trigger refuses overlaps |
| `task`, `routine` | `recurrenceRule`, `recurrenceStart` or `start`, and `recurrenceLegacyEndAt` move into the schedule tables. `routine.isActive` goes |
| `taskOccurrence`, `routineOccurrence` | Add `scheduleVersionID`, which must belong to the same owner. Undo deletes a row, so this must be allowed |
| `milestone` | `targetAt` becomes `targetDay`. Add `completedAt`, only when completed |
| `project` | Add `archivedAt`. Limit `status` to active, on hold and completed. A budget needs a currency |
| `category`, `project` | Colors must be `#RRGGBB` |
| Events and reminders, not in the schema yet | An event has either two instants or two days. A reminder has either a time or an offset |

- `monthlyPosition` is part of the rule's JSON and needs no column.
- A schedule change writes several rows, so they must be saved in one transaction.
- The first version has its owner's ID, so version IDs are unique only within tasks or within routines.

The [final storage report](https://github.com/YourFavLittyGeek/Calender/tree/phase-2/storage-evaluation) is still open and should include this. I paused it because C1 excluded that branch.

## Files changed

- **New:** `MonthlyPosition.swift`, `RecurrenceSchedule.swift`, `RepeatingItem.swift` and `Timeline.swift`; the tests `ScheduleHistoryTests`, `DataShapeDefectTests`, `MainPayloadTests` and `MainPayloads`; this report.
- **Domain:** `Enums`, `LocalTime`, `Logic`, `Models`, `ProjectAndRoutineModels`, `Validation`.
- **Engines and application:** `OccurrenceSequence`, `RecurrenceEngine`, `SchedulingEngine`, `Application`.
- **Tests:** `DomainIntegrityTests`, `RecurrencePropertyTests`, `SchedulingEngineTests`, `SchedulingPropertyTests`.
- **Other:** `Package.swift` (one test target uses one more of our modules), `README.md`, `architecture.md`, `domain-model.md`, `phase1-implementation.md`.

No dependency was added.
