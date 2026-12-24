# Domain Model

## Recurring Tasks vs. Routines

These are intentionally separate models:

- **Ordinary recurring tasks (`TaskItem.recurrenceRule` with `recurrenceStart` and `exceptions`):** Repeat as actionable tasks in task lists or projects. Support priorities, deadlines, dependencies, attachments, and reminders.
- **Routines (`Routine`):** Dedicated habit/routine model with per-occurrence records in `exceptions`, streak calculation via `RecurrenceEngine.currentStreak(for:asOf:)`, optional duration, and independent tracking outside project progress.

## Local Time

`LocalDay` (a date) and `LocalDateTime` (a date and wall-clock time) carry no time zone. They are used wherever travel must not change the meaning: all-day deadlines, recurrence starts, and occurrence identity. `Date` remains the type for real instants such as `completedAt`, timed deadlines and calendar events.

## Deadline Representation

`Deadline` is a **value object** on `TaskItem`: `due` (`.moment(Date)` or `.day(LocalDay)`) and `isHard`.

- A timed deadline is overdue after its instant. An all-day deadline is overdue once its day has ended where the user is.
- It stays distinct from `ScheduledWorkBlock` and `CalendarEventSnapshot`, and reserves no time.

## Attachments & Documents

Large binary files are **not** stored inside task or project records. `AttachmentReference` stores metadata (`fileName`, `mimeType`, `byteSize`, `sha256Checksum`) plus a `localRelativePath` or `externalURL` suitable for future import/export and backup bundles.

## Activity History

`ActivityLogEntry` records lightweight audit metadata (`entityType`, `entityID`, `action`, `summary`, `actor`, `timestamp`). It is attached to source entities by ID rather than implementing full event sourcing. Operations that should generate entries in Phase 2+: task/project creation, status changes, completion/archiving, dependency edits, approved AI/automation changes, and calendar sync conflicts.

## Recurrence Semantics

- **Schedule-based.** Occurrences come from the rule and start, never from when the last one was completed.
- **Floating wall-clock time.** A 9:00 routine is at 9:00 wherever the user is, and across clock changes. Rules follow the Gregorian calendar.
- **Identity.** An occurrence is `OccurrenceID(ownerID, originalDay)`. Moving it, moving it again, completing it or travelling never changes that.
- **Moved occurrences** never replace another: two occurrences can share a day, and each is completed separately.
- **`RecurrenceException`** records what happened to one occurrence. Use `recordCompletion`, `recordSkip` and `recordReschedule`, which keep one record per occurrence.
- **End.** `RecurrenceRule.end` is `.onDay(LocalDay)`: the last day that can have an occurrence, inclusive, and the same day in every time zone. For a moved occurrence, its original day is what counts.
- **`completionHistory`** is older data without identity. Each timestamp completes one occurrence on its local day, an unmoved one first. New code should not add to it.
- **`anchorDayOfMonth`** is validated to `1...31` for monthly, quarterly and yearly rules, and clamps to short months. If the anchor falls before the start in the first month, the first occurrence is one interval later.
- **`selectedWeekdays`** with an interval above 1 counts calendar weeks from `RecurrenceEngine.firstWeekday` (default Monday). At least one weekday is required.
- **Skipped occurrences** still count toward `occurrenceLimit`, as `COUNT` does in RFC 5545.
- **Limits are explicit.** Asking for more than `maximumOccurrences` (default 10,000) throws `recurrenceExpansionLimitExceeded`. A rule's age costs nothing.
- **`.custom` is reserved.** It can be stored and round-trips unchanged, but expanding it throws `unsupportedCustomRecurrence`.

### Streaks

A missed day ends a streak. Explicit skips are ignored. Today's occurrences are pending until the local day ends, and count as soon as they are done.

## Completion and Archiving

These are independent. `status` says whether the work is done; `archivedAt` says whether the task is put away. Archiving never changes completion or project progress.

- `complete(at:)` sets the status and keeps the first completion time.
- `reopen(at:)` clears completion and takes the task out of the archive.
- `archive(at:)` and `unarchive(at:)` change only `archivedAt`.

`TaskItem.init` does not require `completedAt` when the status is `.completed`, so incomplete older data still loads.

Agreed for later phases, not implemented: archive seven days after completion (configurable), and ask before completing a parent with open subtasks.

## Project Progress

Archived tasks still count. In duration-weighted progress, a task without an estimate counts as the average of the estimated ones. If none has an estimate, all count equally.

## Validation

- Each type has `validate()`. Initializers and decoding both call it, so decoding throws `DomainError` for invalid data. `RecurrenceRule` and `RecurrenceException` initializers do not throw; they are validated on decoding and when added to a task or routine.
- Properties are mutable, so callers must call `validate()` again before saving an edited value.
- Rules between tasks need the full set: `DependencyValidator` finds dependency cycles. `TaskHierarchyValidator` finds parent cycles and dependencies between a task and its own ancestor or descendant. Use `validateAll` after an import.

## Codable Compatibility

No released version or stored data exists, but payloads written by Phase 1 still decode. New payloads cannot be read by Phase 1 code.

| Phase 1 payload | Now | Read as |
|---|---|---|
| All-day `Deadline.dueDate` instant | `dueDay`, `YYYY-MM-DD` | Local day of the instant |
| `Routine.startDate` instant | `start` local date and time | Wall-clock time of the instant |
| `RecurrenceRule.endDate` instant (also Phase 1.2) | `endDay` for new ends | Kept as an instant until converted; see below |
| `RecurrenceException.originalDate` / `overrideDate` | `originalDay` / `overrideStart` | Local day / wall-clock time |
| `TaskItem.status` = `archived` | `archivedAt` plus real status | Completed if `completedAt` exists, otherwise to do; archived at `archivedAt` or `updatedAt` |
| No `recurrenceStart` or `exceptions` on tasks | Added | No start; empty list |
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

- Except for recurrence ends and completions, older instants are read in `decoder.userInfo[.legacyTimeZone]`, or the current time zone if absent. Set it if data moves between time zones.
- An old archived task with no `completedAt` loads as not completed. Phase 1 never recorded the difference.
- To keep the old behavior of a `.custom` rule, change its frequency to `.everyXDays`. This should be the user's choice, because the rule never did what its key said.
- One invalid record fails the decoding of an array containing it. Import in Phase 2 must decode record by record and report rejects.
