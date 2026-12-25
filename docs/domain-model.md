# Domain Model

## Recurring Tasks vs. Routines

These are intentionally separate models:

- **Ordinary recurring tasks (`TaskItem`, made to repeat with `startRepeating`):** Repeat as actionable tasks in task lists or projects. Support priorities, deadlines, dependencies, attachments, and reminders.
- **Routines (`Routine`):** Dedicated habit/routine model with per-occurrence records in `exceptions`, streak calculation via `RecurrenceEngine.currentStreak(for:asOf:)`, optional duration, and independent tracking outside project progress.

## Local Time

`LocalDay` (a date) and `LocalDateTime` (a date and wall-clock time) carry no time zone. They are used wherever travel must not change the meaning: all-day deadlines, recurrence starts, and occurrence identity. They are also used for milestone days, all-day events, schedule versions and pauses. `Date` remains the type for real instants such as `completedAt`, timed deadlines and timed events.

Decoding never uses the device's time zone, and schedule operations take `today` from the caller. `isOverdue`, the engines and a few initializers that take an instant do default to the device's time zone, because they describe where the user is now.

## Planned Day

`TaskItem.plannedDay` is the day you want to do a task (D1). It takes no time and never makes a task overdue. Changing it changes neither the deadline nor any work block, and the other way round.

## Deadline Representation

`Deadline` is a **value object** on `TaskItem`: `due` (`.moment(Date)` or `.day(LocalDay)`) and `isHard`.

- A timed deadline is overdue after its instant. An all-day deadline is overdue once its day has ended where the user is.
- It stays distinct from `ScheduledWorkBlock` and `CalendarEventSnapshot`, and reserves no time.

## Attachments & Documents

Large binary files are **not** stored inside task or project records. `AttachmentReference` stores metadata (`fileName`, `mimeType`, `byteSize`, `sha256Checksum`) plus a `localRelativePath` or `externalURL` suitable for future import/export and backup bundles.

## Activity History

`ActivityLogEntry` records lightweight audit metadata (`entityType`, `entityID`, `action`, `summary`, `actor`, `timestamp`). It is attached to source entities by ID rather than implementing full event sourcing. Every `confirmPast…` operation returns an entry. Its `summary` holds the state before and after as text; there are no separate fields for them yet. Operations that should generate entries in Phase 2+: task/project creation, status changes, completion/archiving, dependency edits, approved AI/automation changes, and calendar sync conflicts.

## Schedule History

A `Routine` and a repeating `TaskItem` follow the same rules, through the `RepeatingItem` protocol. Their `schedule` holds every version they have had, and their pauses.

### Versions

- A `ScheduleVersion` has an ID, an `effectiveFrom` day, and a plan: a rule and its start. No plan means that the item does not repeat from that day on.
- A version applies until the day before the next one begins. So exactly one applies to any day, and versions cannot overlap. If two begin on the same day, the later one applies.
- `changeSchedule` starts a new version on `effectiveFrom`, by default today. Old versions are never edited.
- **A day before today is refused** (`scheduleChangeInPast`), because it would rewrite what happened.
- The rule's start must be on or after `effectiveFrom`.
- If another change is already planned for that day or later, the change is refused (`conflictingScheduleChange`) unless `replacingUpcoming` is true. Only versions that have not begun can be replaced.
- `end` and intervals count within one version. `occurrenceLimit` counts for the whole [series](#series-and-occurrence-limits).
- `.custom` rules cannot be chosen, only kept from older data. History after such a version can still be read.

### Changing the schedule today

`scheduleChangeStart` tells when a change would begin, and why:

| Situation | The new schedule begins |
|---|---|
| Something was already completed today, whether planned for today or moved to it | **Tomorrow.** Today stays with the old schedule, even if it is undone later |
| Today is still open | **Today.** Today's open occurrence is replaced by what the new schedule has today, which may be nothing |
| A later day was chosen | On that day. Until then, including today, the old schedule applies |

If the new schedule begins tomorrow, its rule may still have today as its start. This keeps the rhythm: "every Monday", chosen on a Monday, stays on Mondays.

### Previewing a change

`RecurrenceEngine.preview(from:to:asOf:)` compares an item with a changed copy. It shows the first day of the new schedule, today's occurrences, the streak and each series, before and after. The interface must show it before the user confirms a schedule change, a new series or anything in the past. To confirm, save the copy. For the past, [`proposeCorrection`](#correcting-the-past) does all of this.

### Series and occurrence limits

| Term | Meaning | In code |
|---|---|---|
| Schedule version | One rule and the days it applies to | `ScheduleVersion` |
| Series | Consecutive versions that count together | `RecurrenceSeries` |
| Total limit | How many occurrences the whole series can have | `RecurrenceSeries.occurrenceLimit` |
| Completed | Done, also ahead of time or on a paused day | `SeriesProgress.completed` |
| Used | Completed, skipped and missed ones | `SeriesProgress.used` |
| Remaining | The limit minus the used ones | `SeriesProgress.remaining` |

- `changeSchedule` and `stopRepeating` continue the series and its count. With a limit of 10 and 6 completed, 4 remain after any number of changes.
- What uses one of the limit, and what a streak does, is in [one table](#what-counts).
- A series therefore lasts longer by what was paused. An open pause uses nothing, however long it is.
- Something completed is never hidden. If a pause is removed later, its days count as missed, and the limit can end before a day that was completed since. That day stays, and nothing remains.
- An occurrence that stays with an old version on a day of the new one counts once.
- The limit cannot be changed by `changeSchedule` (`occurrenceLimitBelongsToSeries`). Leave it empty in the new rule to keep it.
- **`startNewSeries` starts counting again at zero**, with the new rule's own limit or none. What was done, and the streak, are kept. What was left of the old limit is given up.
- Under an older `.custom` rule only completed occurrences are known, so only those are counted.

### What counts

| Occurrence | Uses one of the limit | Streak |
|---|---|---|
| Completed | Yes | Adds one |
| Completed on a paused day | Yes | Adds one |
| Missed | Yes | Ends it |
| Skipped | Yes | No effect |
| On a paused day, not completed | **No** | No effect |
| Moved | Nothing extra | As above, on the day it was moved to |
| Not scheduled | No | No effect |

Example: a limit of 10, with 3 completed, 2 missed, 1 skipped, 2 paused and 1 completed during the pause. 7 are used and 3 remain.

An occurrence skipped before its day was paused stays skipped. A paused day cannot be skipped (`occurrencePaused`), because nothing is expected on it.

### Which version an occurrence belongs to

Every `RecurrenceOccurrence` of a routine or task has a `scheduleVersionID`. So does every record of a completed, skipped or moved occurrence. Records from older data get theirs before the first change.

| Occurrence | Version |
|---|---|
| Untouched | The one in effect on its original day |
| Completed | The one it was completed under, always. If a change takes effect on that day or earlier, it stays visible at its old time, and the new version adds no second one for that day |
| Moved, not completed | The one in effect on its original day. If it was moved to before that version replaced the old one, it stays with the old one |
| Skipped | Left out. The skip applies to its day, also under a new version |

Older `completionHistory` has no occurrence to tie to a version. A change that could hide one of these completions is refused; choose a later day.

### Pauses

- A `PausePeriod` has a first and last day, **both included**. Without a last day it lasts until `resume`.
- Open occurrences on paused days are left out. They are not missed, and do not count toward or break a streak.
- For a moved occurrence, the day it was moved to is what counts.
- An occurrence completed on a paused day stays visible with `isPaused`, and counts like any other completion.
- Overlapping pauses are refused, never combined. Pauses can directly follow each other.
- `resume(on:)` makes that day active again and keeps the earlier part of the pause on record.

**Past pauses.** A pause can also be recorded afterwards.

- `pause` and `resume` refuse a day before today (`pauseInPast`). `confirmPastPause` and `confirmPastResume` accept it.
- Occurrence records, completion times and schedule versions do not change. Only the streak, the limit and what counts as missed are calculated anew.
- A past pause can join two parts of a streak and give back missed occurrences of a limit. It never takes away a completed day.
- `confirmPastResume` corrects a mistake: it ends a past pause earlier, or removes it if that is its first day. The log entry keeps the original days.
- `confirmPastPauseChange` gives an existing pause other days. At least one day before today must change; otherwise it is refused with `notInPast`, and `pause` and `resume` are the right operations.

### Correcting the past

An occurrence is in the past if the day it takes place on is before today. For a moved one, that is the day it was moved to.

1. `completeOccurrence`, `skipOccurrence`, `moveOccurrence` and `undoOccurrence` refuse to change the past (`occurrenceInPast`).
2. `RecurrenceEngine.proposeCorrection` tries a `confirmPast…` operation on a copy. It returns the copy, the preview with the streak and the limit, and the activity entry. Nothing has changed yet.
3. The interface shows the preview. If the user agrees, the copy and the entry are saved together.

| Kept or recorded | Where |
|---|---|
| Identity, and the schedule version it belongs to | In the record, unchanged |
| When it was done, as the user states it | `completedAt`. Not in the future |
| When it was corrected | The entry's `timestamp`, and "Corrected on" in its summary |
| State before and after, with a completion time that is removed | The entry's `summary` |
| Effect on the streak and what remains of the limit | The entry's `summary` and the preview |

`proposeCorrection` also refuses what a single operation cannot notice:

- `noOccurrence`: the schedule has no occurrence on that day.
- `occurrenceLimitReached`: the correction would use more than the limit. Example: all 3 of 3 are used, and a paused day is to be completed afterwards.

### Operations

| Operation | Effect |
|---|---|
| `completeOccurrence` | Completes one occurrence. Repeating it keeps the first completion time |
| `skipOccurrence` | Leaves one out |
| `moveOccurrence` | Moves one to another day or time |
| `undoOccurrence` | Undoes the last of these. A moved occurrence that was then completed or skipped is still moved; undoing again returns it to its original day |
| `changeSchedule` | Uses another rule from a day on. The series and its count go on |
| `startNewSeries` | The same, but counting starts again |
| `stopRepeating` | Ends the repetition. The given day, by default today, is the first without occurrences. A later `changeSchedule` continues the series |
| `pause`, `resume` | From today on |
| `confirmPastPause`, `confirmPastResume`, `confirmPastPauseChange` | Pauses on past days, after confirmation |
| `confirmPastCompletion`, `confirmPastSkip`, `confirmPastMove`, `confirmPastUndo` | One past occurrence, after confirmation |
| `TaskItem.complete` | Completes the whole task. Refused while it repeats |

- A completed or skipped occurrence must be undone before another action, so that nothing is lost unnoticed.
- After an undo, the schedule in effect on that day decides what is there. If the change began the day after, that is the old schedule.
- An operation that is refused changes nothing.
- These operations cannot tell whether the rule produces a given day. Use days from `RecurrenceEngine.occurrences`. A record for any other day has no effect, except that a completed day of the rule beyond the limit is shown.
- A series whose `end` has passed must still be stopped before the task can be completed.
- An occurrence moved from before the stop to after it stays open.

## Recurrence Semantics

- **Schedule-based.** Occurrences come from the rule and start, never from when the last one was completed.
- **Floating wall-clock time.** A 9:00 routine is at 9:00 wherever the user is, and across clock changes. Rules follow the Gregorian calendar.
- **Identity.** An occurrence is `OccurrenceID(ownerID, originalDay)`. Moving it, moving it again, completing it or travelling never changes that.
- **Moved occurrences** never replace another: two occurrences can share a day, and each is completed separately.
- **`RecurrenceException`** records what happened to one occurrence. Only the operations above create them, one per occurrence.
- **End.** `RecurrenceRule.end` is `.onDay(LocalDay)`: the last day that can have an occurrence, inclusive, and the same day in every time zone. For a moved occurrence, its original day is what counts.
- **`completionHistory`** is older data without identity. Each timestamp completes one occurrence on its local day, an unmoved one first. New code should not add to it.
- **`anchorDayOfMonth`** is validated to `1...31` for monthly, quarterly and yearly rules, and clamps to short months. If the anchor falls before the start in the first month, the first occurrence is one interval later.
- **`monthlyPosition`** chooses a day by its place in the month, for monthly, quarterly and yearly rules, instead of `anchorDayOfMonth`:
  - `.weekday(.first ... .fourth or .last, weekday)`, such as the last Friday.
  - `.lastDay`, the 28th to 31st.
  - `.lastBusinessDay`, the last Monday-to-Friday day. This differs from the last Friday, and ignores public holidays.
- **`selectedWeekdays`** with an interval above 1 counts calendar weeks from `RecurrenceEngine.firstWeekday` (default Monday). At least one weekday is required.
- **`occurrenceLimit`** counts scheduled opportunities: [completed, missed and skipped ones](#what-counts). Schedule changes continue the count. `COUNT` in RFC 5545 has no pauses, so an export must write the last day instead.
- **Limits are explicit.** Asking for more than `maximumOccurrences` (default 10,000) throws `recurrenceExpansionLimitExceeded`. A rule's age costs nothing.
- **`.custom` is reserved.** It can be stored and round-trips unchanged, but expanding it throws `unsupportedCustomRecurrence`.

### Streaks

A missed day ends a streak. Whatever was completed counts, also on a paused day. Skipped occurrences and open ones on paused days are ignored. A schedule change or stop does not reset it. Today's occurrences are pending until the local day ends, and count as soon as they are done.

## Completion and Archiving

These are independent. `status` says whether the work is done; `archivedAt` says whether the task is put away. Archiving never changes completion or project progress.

- `complete(at:today:)` sets the status and keeps the first completion time.
- `reopen(at:)` clears completion and takes the task out of the archive.
- `archive(at:)` and `unarchive(at:)` change only `archivedAt`.

Projects work the same way: `Project.archivedAt` is separate from `status`. A `Milestone` has a `completedAt`.

`TaskItem.init` does not require `completedAt` when the status is `.completed`, so incomplete older data still loads.

Agreed for later phases, not implemented: archive seven days after completion (configurable), and ask before completing a parent with open subtasks.

## Project Progress

Archived tasks still count. In duration-weighted progress, a task without an estimate counts as the average of the estimated ones. If none has an estimate, all count equally.

## Validation

- Each type has `validate()`. Initializers and decoding both call it, so decoding throws `DomainError` for invalid data. `RecurrenceRule` and `RecurrenceException` initializers do not throw; they are validated on decoding and when added to a task or routine.
- Properties are mutable, so callers must call `validate()` again before saving an edited value.
- `validateForSaving()` is stricter, and is what must run before saving. Older data can break its rules, so it loads, but must be corrected first. It refuses:
  - weekdays on a rule that does not use them, and a repeating task with no start
  - records that belong to another item, repeat a day, or name an unknown schedule version
  - a completion time on something not completed, and a completed task that still repeats
  - a budget without a currency, and a color that is not `#RRGGBB`
  - a reminder with neither or both of a time and an offset
- `SchedulingEngine` throws for an event or work block with invalid times. It does not ignore it.
- Rules between tasks need the full set: `DependencyValidator` finds dependency cycles. `TaskHierarchyValidator` finds parent cycles and dependencies between a task and its own ancestor or descendant. Use `validateAll` after an import.

## Codable Compatibility

No released version or stored data exists, but payloads written by earlier phases still decode. New payloads may not be readable by earlier code.

| Older payload | Now | Read as |
|---|---|---|
| All-day `Deadline.dueDate` instant | `dueDay`, `YYYY-MM-DD` | Local day of the instant |
| `Routine.startDate` instant | `start` local date and time | Wall-clock time of the instant |
| `RecurrenceRule.endDate` instant (also Phase 1.2) | `endDay` for new ends | Kept as an instant until converted; see below |
| `RecurrenceException.originalDate` / `overrideDate` | `originalDay` / `overrideStart` | Local day / wall-clock time |
| `TaskItem.status` = `archived` | `archivedAt` plus real status | Completed if `completedAt` exists, otherwise to do; archived at `archivedAt` or `updatedAt` |
| No `recurrenceStart` or `exceptions` on tasks | Added | No start; empty list |
| `Routine.isActive` = false | An open pause | Paused from the local day of `updatedAt`. When it really began was never recorded. Occurrences before that count normally |
| `Milestone.targetDate` instant | `targetDay` | Local day of the instant. `completedAt` stays unknown |
| All-day event `startDate` and `endDate` instants | `firstDay` and `lastDay`, both included | Local days. An end at midnight excludes that day |
| `Project.status` = `archived` | `archivedAt` plus status | Active, archived at `updatedAt`. Whether it was completed was never recorded |
| One recurrence rule | Unchanged | The first schedule version, with the owner's ID |
| Built-in categories with random IDs | Fixed IDs | Kept as they are, not merged with the fixed set |
| `.custom` rules | Unchanged | Unchanged, but no longer expanded as "every N days" |
| Invalid values, including `selectedWeekdays` with no weekdays and a move with no new date | Rejected | Throws |

### Recurrence end instants

Phase 1 and 1.2 stored `endDate` as an instant, which could add or drop a final day when read in another time zone. It is not converted on decoding: the correct day depends on the time zone it was written in, which was never stored, and on the owner's start time.

- It decodes to `.legacyInstant`, behaves exactly as before, and is encoded again as the same `endDate`. New ends use the key `endDay`. A payload with both is rejected.
- `convertLegacyRecurrenceEnd(writtenIn:)`, on `Routine` and `TaskItem`, converts it once the time zone is known or the user confirms it. The result has the same occurrences as before in that time zone. An end at midnight therefore still excludes that day's 9:00 occurrence.
- Until converted, the last day can still depend on the time zone.

### Older completions

`completionHistory` is preserved and never converted. A timestamp does not say which time zone it was made in, or which occurrence it was for: 00:30 may belong to the day before, and two occurrences can share a day. The limitation is exact: a completion counts for whichever local day its instant falls on now, so travel can move it to a neighboring day and change a streak. Completions recorded in `exceptions` are not affected.

### Other notes

- **Older instants that stand for a local day need `decoder.userInfo[.legacyTimeZone]`**: the time zone in which the data was written. Without it, decoding throws `legacyTimeZoneRequired`. The device's time zone is never used. The result depends only on the data and that zone. Values that need none decode without it.
- Data without schedule changes or pauses is written exactly as before. `isActive` is still written for routines, and ignored if `pauses` is present.
- An old archived task with no `completedAt` loads as not completed. Phase 1 never recorded the difference.
- To keep the old behavior of a `.custom` rule, change its frequency to `.everyXDays`. This should be the user's choice, because the rule never did what its key said.
- One invalid record fails the decoding of an array containing it. Import in Phase 2 must decode record by record and report rejects.
