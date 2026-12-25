# Phase C1 report: data shapes

**Awaiting your final approval.** Your three review decisions are implemented, and Phase C1.1 corrects the rules for limits, streaks and the past. C2 has not begun, and nothing was merged.

## C1.1: policy corrections

Branch `phase-c1.1/policy-corrections`, begun from C1 at `e1393cc`. The C1 branch itself is unchanged.

### What contradicted your policy

| In C1 | Now |
|---|---|
| Paused days used up the limit, so a paused series ended early | Paused days use nothing, and the series goes on for longer |
| A day completed during a pause did not count toward the streak. A past pause could shorten a streak | It counts for the streak and the limit |
| Completing, skipping, moving or undoing a past occurrence needed no confirmation and left no trace | Refused, unless it goes through a separate, logged correction |
| A past pause could be shortened or removed, but not given other days | It can be given other days |

Found while checking the rest of the implementation, and also fixed:

- **A completed day could disappear.** If a pause was removed after later days had been completed, the limit ended before them and they were hidden, with their streak. They now stay.
- **Older completions without an occurrence** were ignored on paused days when counting the limit. They now count.
- **A paused day could be skipped.** That made no sense, and would now use up one of the limit. It is refused.

The other parts needed no correction: schedule versions, changes on the same day, saving and loading, and the scheduling engine. **The saved format is exactly the one of C1.**

### Exact behavior

It is described in the domain model: [what counts](domain-model.md#what-counts) and [correcting the past](domain-model.md#correcting-the-past). Your example is a test: 3 completed, 2 missed, 1 skipped, 2 paused and 1 completed during the pause leave 3 of 10.

### Tests

- **The new tests were first run against unchanged C1 code** (`f3cceab`): 14 of 23 failed, all about paused days. The other nine describe rules that C1 already followed.
- Eight tests came with the new operations. They use functions that C1 does not have, so there they cannot even be built.
- All 31 are in `PolicyCorrectionTests`, numbered like your list: `testLimit01` to `testLimit10`, `testStreak01` to `testStreak10`, `testSafety01` to `testSafety06`.

| Check of the code in `2bf4742` | Result |
|---|---|
| Linux in the development container: UTC, New York, Tokyo, Kiritimati, Santiago | **171 of 171 pass** in each |
| Linux CI: UTC and Tokyo | **171 of 171 pass** in each ([run](https://github.com/YourFavLittyGeek/Calender/actions/runs/51705827783)) |
| macOS CI: UTC and New York | On the final commit of this branch, see below |
| Random histories | 300 simulated half-years agree with a separate day-by-day model, which now uses the new rules, past corrections and changed pauses |
| Deliberate faults | 62 mistakes were put into the code one at a time, 21 of them about C1.1. The tests catch all 62. A 63rd showed that one calculation had no effect, so it was removed |

**The macOS run and the final commit:** the commit after `2bf4742` changes only documents, and the complete CI is started for it by hand. This file cannot contain the ID of its own commit or the result of its own run. Both are in the message that accompanies this report, and in the [list of runs for this branch](https://github.com/YourFavLittyGeek/Calender/actions/workflows/swift-core.yml?query=branch%3Aphase-c1.1%2Fpolicy-corrections). **If the macOS job there has not passed, C1.1 is not verified on macOS.**

**Speed:** a streak over ten years and ten schedules takes 0.03 s, and series progress 0.02 s. C1 took 0.02 s and 0.01 s.

**Tests that expected the old rules** and were changed:

- `testPastPauseBeforeDuringAndAfterCompletedOccurrences`: completed days in a past pause now count, so two results are 7 instead of 6 and 0.
- `testLimitAcrossSeveralChangesAStopAndEachKindOfOccurrence`: 6 remain instead of 4, because two days were paused.
- `testCompletedOccurrenceOnAPausedDayStaysVisible`: a streak of 6 instead of 5.
- `testOlderCompletionOnAPausedDayCompletesOnlyOne`: a streak of 1 instead of 0.
- Calls that complete, skip, move or undo now also say which day today is. `testHistoryWithChangesPausesAndUndoMatchesNaiveModel` is split into three parts that can run side by side, with the same 300 histories.

### Remaining limits of C1.1

- **The core cannot know that the user agreed.** `proposeCorrection` changes nothing, and saving its result is the confirmation. The `confirmPast…` operations can still be called directly.
- **An activity entry holds the state before and after as text,** not in separate fields. Fields for both values, and undo from an entry, are planned for C2.
- **One correction at a time.** Several can follow each other, each with its own entry.
- **The plain operations cannot check the limit,** as in C1. The caller uses only occurrences that the engine lists.
- **More can be used than the limit allows** if a pause is removed after later days were completed. Nothing remains then, and nothing is hidden.

### Files changed in C1.1

- **New:** `LimitCount.swift`, `ProposedCorrection.swift`, `PolicyCorrectionTests.swift`.
- **Domain:** `Enums` (new errors), `ProjectAndRoutineModels` (one helper), `RecurrenceSchedule` (changing a pause), `RepeatingItem`.
- **RecurrenceEngine:** `RecurrenceEngine`, `SeriesProgress`, `Timeline`.
- **Tests:** `RecurrencePropertyTests`, `ReviewDecisionTests`, `ScheduleHistoryTests`, `DataShapeDefectTests`.
- **Documents:** this report, `domain-model.md`, `architecture.md`, `README.md`.

No dependency, storage or interface was added.

# The original C1 report

What follows describes C1 at `4a08aea`. Statements that C1.1 replaced are marked.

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
| `8f67d4c` to `47acc72` | The first version of this report |
| `4a08aea` | Your three review decisions, with tests |
| The commits after it | Documents only |

## Your review decisions

### 1. Past pauses

- A pause can begin on a past day, and can be open.
- The normal operation still refuses a past day. A separate one, `confirmPastPause`, is the confirmation.
- A preview first shows the streak before and after.
- Records, completion times and schedule versions stay exactly as they were. Only the streak is calculated anew.
- It returns an entry for the activity history, with the days and when they were recorded.
- **I added one thing:** a past pause can also be shortened or removed, with the same confirmation and entry. Otherwise a mistake could never be corrected.

### 2. Changes on the same day

- If something was completed today, today stays with the old schedule and the new one begins tomorrow.
- If today is still open, the new schedule begins today, as you decided before, or on a later day you choose.
- `scheduleChangeStart` states the day and the reason. The preview shows today's occurrences before and after.

### 3. Limits for the whole series

- Your example is a test: 10 in total, 6 completed, the weekday changes, 4 remain.
- Versions, series, total limit, completed and remaining are separate values. See the [table](domain-model.md#series-and-occurrence-limits).
- `startNewSeries` is the separate way to start counting again. The preview shows what is given up.

### Tests for them

All are in `ReviewDecisionTests`.

| Decision | Tests |
|---|---|
| 1 | `testPastPauseNeedsConfirmationAndIsLogged`, `testPastPauseBeforeDuringAndAfterCompletedOccurrences`, `testPastPauseAcrossAScheduleChangeKeepsVersions`, `testPastPauseCanBeOpenAndIsCheckedLikeAnyOther`, `testAMistakenPastPauseCanBeCorrected`, `testPastPauseOfATask` |
| 2, completed | `testChangeAfterTodayWasCompletedBeginsTomorrow`, `testChangeAfterTodayWasCompletedKeepsTheRhythm`, `testAnOccurrenceMovedToTodayAndCompletedCountsAsToday` |
| 2, open | `testChangeWhileTodayIsOpenBeginsTodayOrWhenAsked` |
| 3 | `testFourOfTenRemainAfterChangingTheWeekday`, `testLimitAcrossSeveralChangesAStopAndEachKindOfOccurrence`, `testDaysCompletedAheadCountOnce`, `testLimitCannotChangeWithTheSchedule`, `testStartingANewSeriesRestartsTheCountOnly`, `testLimitWithEndDatesAndOlderCompletions` |

## Your earlier decisions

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

| Where | Result for `4a08aea` |
|---|---|
| **Linux CI**, Swift 6.2.4, in UTC and Tokyo | **138 of 138 pass** in each ([run](https://github.com/YourFavLittyGeek/Calender/actions/runs/51699344762)) |
| **macOS CI**, in UTC and New York | **138 of 138 pass** in each (same run, second attempt; the first found no free GitHub Mac) |
| Linux in the development container, in UTC, Tokyo, New York and Kiritimati | 138 of 138 pass in each |

So this version is verified on Linux and macOS.

What the 138 tests cover, beyond the seven defects and the review decisions:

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

**Random histories.** 300 simulated half-years of completing, skipping, moving, undoing, pausing, changing and stopping were compared with a separate day-by-day model. It now includes past pauses, new series and limits. Occurrences, their schedule versions, streaks and series progress all agree.

**Deliberate faults.** 41 mistakes were put into the code one at a time, such as counting paused days as missed. The tests caught all 41, 12 of them about the review decisions. An earlier round missed three, which led to three new tests.

### Changes to the 70 existing tests

None was removed, and none expects a different result.

- Eight calls gained `try`, because the scheduling engine and `TaskItem.complete` can now refuse. `complete` also takes `today`.
- The random recurrence test now includes the new monthly rules.

### Changes to C1's own tests after your review

Three expected something your decisions changed:

- `testOccurrenceLimitCountsPerVersion` is now `testOccurrenceLimitCountsForTheWholeSeries`.
- `testUndoAfterAScheduleChangeFollowsTheNewSchedule`: undoing today brings back the old schedule's occurrence, because the new one begins tomorrow.
- `testCorruptScheduleHistoryIsRejected`: a rule may now start one day before its version begins. Two days are still refused.

## Choices to check

These follow from your decisions, but you did not state them:

1. *Replaced by C1.1: paused days do not.* **Missed, skipped and paused days use up a limit.** "10 times" means 10 planned occurrences, not 10 completed ones. In your example nothing was missed, so it does not decide this.
2. *Replaced by C1.1: it counts.* **A day completed during a pause does not count toward the streak.** So a past pause over completed days can shorten a streak. The preview shows it.
3. **The limit itself can only change with a new series.** Raising 10 to 15 without starting over is not possible yet.
4. **Two overlapping pauses are refused,** not combined.
5. **Only a planned change can be replaced,** and only if you ask for it.

## Limits

- **Older data cannot say more than it recorded:**
  - An inactive routine is read as paused since its last edit.
  - An archived project is read as active and archived. Whether it was completed is unknown.
  - A repeating task that was completed as a whole still shows its open days, as before. It must be corrected before it can be saved.
- **Older dates need their time zone.** If the import does not supply it, loading fails with a clear error rather than guessing. Phase C1 has no import screen to ask you.
- **The interface must show the preview.** The core makes a past pause a separate, deliberate call, but cannot know what the user saw.
- **Activity entries are returned, not stored.** Nothing is stored yet. Whatever saves the item must save the entry with it.
- *Replaced by C1.1: they need it, and are logged.* **Other past edits need no confirmation.** Completing, skipping or undoing a single past day can also change a streak, and is not logged yet.
- **`validateForSaving()` must be called by whatever saves.** Nothing saves yet; that is for a later phase.
- **An operation cannot tell whether its day is one the rule produces.** The caller takes days from the recurrence engine. A record for any other day has no effect.
- **Some functions still default to the device's time zone:** `isOverdue`, both engines, and older initializers that take an instant. None of them reads saved data. They were like this before, and existing tests use them.
- "Last business day" does not know public holidays.
- The core has been tested as a library only. There is no app yet, so nothing was tried on a device.

## What the storage schema must change

The storage branch was not touched. When you allow it, `schema/proposed.sql` there needs:

| Table | Change |
|---|---|
| New `taskSchedule` and `routineSchedule` | One row per version: ID, owner, position, `effectiveFrom`, rule, start and `startsNewSeries`. Rule and start are null when stopped. All versions of a series have the same limit. Unique position per owner. Begun versions may not be edited, except to convert an older end date |
| New `taskPause` and `routinePause` | ID, owner, first day, last day or null. The last day is not before the first. A trigger refuses overlaps. Past pauses may be added, changed and removed |
| `task`, `routine` | `recurrenceRule`, `recurrenceStart` or `start`, and `recurrenceLegacyEndAt` move into the schedule tables. `routine.isActive` goes |
| `taskOccurrence`, `routineOccurrence` | Add `scheduleVersionID`, which must belong to the same owner. Undo deletes a row, so this must be allowed |
| `milestone` | `targetAt` becomes `targetDay`. Add `completedAt`, only when completed |
| `project` | Add `archivedAt`. Limit `status` to active, on hold and completed. A budget needs a currency |
| `category`, `project` | Colors must be `#RRGGBB` |
| Events and reminders, not in the schema yet | An event has either two instants or two days. A reminder has either a time or an offset |

- `monthlyPosition` is part of the rule's JSON and needs no column.
- A schedule change writes several rows, so they must be saved in one transaction. A past pause or correction and its activity entry too.
- Counts and remaining occurrences are calculated and need no column.
- The first version has its owner's ID, so version IDs are unique only within tasks or within routines.

The [final storage report](https://github.com/YourFavLittyGeek/Calender/tree/phase-2/storage-evaluation) is still open and should include this. I paused it because C1 excluded that branch.

## Files changed

- **New:** `MonthlyPosition.swift`, `RecurrenceSchedule.swift`, `RepeatingItem.swift`, `Timeline.swift` and `SeriesProgress.swift`; the tests `ScheduleHistoryTests`, `ReviewDecisionTests`, `DataShapeDefectTests`, `MainPayloadTests` and `MainPayloads`; this report.
- **Domain:** `Enums`, `LocalTime`, `Logic`, `Models`, `ProjectAndRoutineModels`, `Validation`.
- **Engines and application:** `OccurrenceSequence`, `RecurrenceEngine`, `SchedulingEngine`, `Application`.
- **Tests:** `DomainIntegrityTests`, `RecurrencePropertyTests`, `SchedulingEngineTests`, `SchedulingPropertyTests`.
- **Other:** `Package.swift` (one test target uses one more of our modules), `README.md`, `architecture.md`, `domain-model.md`, `phase1-implementation.md`.

No dependency was added.
