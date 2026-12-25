# Core-to-UI binding matrix

Prompt 1 of the UI handover: what the interface can use from `Packages/Core`, and what is missing. Read-only: no Swift file was changed and no UI code written.

**Read at `358f236`** (C1 with C1.1, [pull request 3](https://github.com/YourFavLittyGeek/Calender/pull/3), not merged). **`main` has less**, see [the difference](#what-main-does-not-have).

Everything is a `Sendable` value type and uses only Foundation. The app is outside the package, so properties marked *read only* change only through the named functions.

## 1. Domain: models

| Type | What the interface binds to | Note |
|---|---|---|
| `TaskItem` | `title`, `notes`, `status` (todo, inProgress, completed), `priority` (low to urgent), `categoryID`, `projectID`, `parentTaskID`, `deadline`, `estimatedDuration`, `attachments`, `sensitivity`, `sortOrder` | *Read only:* `recurrenceRule`, `recurrenceStart`, `scheduleChanges`, `pauses`, `exceptions`. Actions: `complete(at:today:)`, `reopen`, `archive`, `unarchive`, `startRepeating` |
| `Deadline` | `due`: `.moment(Date)` or `.day(LocalDay)`; `isHard`; `isOverdue(asOf:in:)` | The only date a task itself has |
| `ScheduledWorkBlock` | `taskID`, `projectID`, `title`, `startDate`, `endDate`, `source` (manual, suggestedApproved) | The **scheduled time**. A separate record, and a task can have several |
| `TaskDependency` | `taskID`, `dependsOnTaskID` | |
| `Category` | `name`, `colorHex`, `iconName`, `isSystem`, `sortOrder` | Nine built in. Write `Domain.Category`, as the core tests do |
| `Project` | `title`, `summary`, `categoryID`, `colorHex`, `status` (active, onHold, completed), `progressMethod`, `manualProgress`, `budgetAmount`, `currencyCode`, `isTemplate` | `archive`, `unarchive`. No start or target date |
| `Milestone` | `projectID`, `title`, `targetDay`, `isCompleted` | `complete`, `reopen`. Not linked to tasks, and has no "hard" flag |
| `Routine` | `title`, `notes`, `categoryID`, `estimatedDuration` | *Read only:* `recurrenceRule`, `start`, `pauses`, `exceptions`, `completionHistory` |
| `CalendarEventSnapshot` | `title`, `timing` (`.timed`, `.allDay`), `isBusy`, `provider`, `syncState` | Type only. Nothing reads a real calendar |
| `WorkingHoursRule` | `weekday`, `isWorkingDay`, `startMinutes`, `endMinutes` | One period per weekday; `defaultMondayToFriday` is 9 to 17 |
| `Reminder` | target, `triggerDate` or `relativeOffset`, `isEnabled` | Type only. Nothing delivers it |
| `ActivityLogEntry` | `action`, `summary`, `actor`, `timestamp` | One line of text, no values before and after |
| `LocalDay`, `LocalDateTime` | A day, or a day and time, without a time zone | Use for day cells and occurrences, not `Date` |

### Dates

| Handover | Core | State |
|---|---|---|
| Scheduled time block | `ScheduledWorkBlock` | Exists |
| Due date | `TaskItem.deadline` | Exists |
| Defer or start date | | **Missing** |
| Planned day without a time (your decision D1) | | **Missing**, approved |

### Rules the interface must call

| Rule | Call |
|---|---|
| Valid parent, no parent cycle | `TaskHierarchyValidator.validateParent(_:for:in:dependencies:)` |
| Valid dependency | **Both** `DependencyValidator.validateAdding(_:to:)` (self, duplicate, cycle) and `TaskHierarchyValidator.validate(_:in:)` (parent and subtask) |
| A complete set | `TaskHierarchyValidator.validateAll` |
| Project progress, 0 to 1 | `ProjectProgressCalculator.progress(for:tasks:milestones:)` |
| Before every save | `validateForSaving()`, or `validate()` where a type has no other |

Deleted tasks are left out of progress; archived ones count. Subtasks count like any other task of the project.

### Errors (`DomainError`) and where they appear

| Place | Cases |
|---|---|
| Form fields | `emptyTitle`, `invalidDuration`, `invalidDateRange`, `invalidLocalDay`, `invalidTimeOfDay`, `invalidColor`, `invalidBudgetAmount`, `missingCurrency`, `invalidManualProgress`, `invalidWorkingHours`, `invalidReminderTime` |
| Subtasks and dependencies | `selfParent`, `parentCycle`, `selfDependency`, `duplicateDependency`, `dependencyCycle`, `dependencyWithinHierarchy` |
| Repetition editor | `invalidRecurrenceInterval`, `invalidOccurrenceLimit`, `invalidAnchorDayOfMonth`, `emptyWeekdaySelection`, `weekdaysNotUsed`, `invalidMonthlyPosition`, `conflictingRecurrenceEnd`, `missingRecurrenceStart`, `unsupportedCustomRecurrence` |
| Schedule changes and pauses | `scheduleChangeInPast`, `conflictingScheduleChange`, `scheduleStartsBeforeEffectiveDay`, `scheduleChangeWouldHideCompletion`, `occurrenceLimitBelongsToSeries`, `notRepeating`, `alreadyRepeating`, `alreadyStopped`, `invalidDayRange`, `overlappingPause`, `pauseInPast`, `unknownPause`, `pauseUnchanged`, `notPaused` |
| One occurrence | `noOccurrence`, `noOccurrenceRecord`, `occurrenceAlreadyCompleted`, `occurrenceSkipped`, `occurrencePaused`, `occurrenceInPast`, `notInPast`, `completionInFuture`, `occurrenceLimitReached`, `cannotCompleteRepeatingTask` |
| Damaged or older data, not an input error | `invalidScheduleHistory`, `unknownScheduleVersion`, `foreignOccurrenceRecord`, `duplicateOccurrenceRecord`, `missingOverrideDate`, `completionTimeWithoutCompletion`, `legacyTimeZoneRequired`, `recurrenceExpansionLimitExceeded` |

They carry values, not texts. The app needs one place that turns them into sentences.

## 2. Repetition

Reading, on `RecurrenceEngine(calendar:firstWeekday:)`:

| Need | Call |
|---|---|
| Occurrences in a range | `occurrences(for: routine, within:)`, `occurrences(for: task, within:)` |
| Preview of an unsaved rule | `occurrences(for: rule, start:within:…)`, also with `startDate:` |
| Streak | `currentStreak(for: routine, asOf:)`. Routines only |
| Completed, skipped, missed, paused, left of a limit | `seriesProgress(for:asOf:)` |
| Effect of a change before saving | `preview(from:to:asOf:)` |
| Correction of a past day | `proposeCorrection(of:asOf:_:)`, returns the changed item, the comparison and a history entry |

Changing, on `Routine` and `TaskItem` through `RepeatingItem`:

| Handover | Call |
|---|---|
| Complete | `completeOccurrence(on:today:at:)` |
| Skip | `skipOccurrence`. Neither adds to a streak nor breaks it, but uses one of a limit |
| "Only this occurrence" | `moveOccurrence(on:to:today:at:)` |
| "All future occurrences" | `changeSchedule(to:start:effectiveFrom:today:replacingUpcoming:at:)`. Show `scheduleChangeStart` first: if today is already completed, the change begins tomorrow |
| Undo one occurrence | `undoOccurrence` |
| Pause, resume, end | `pause`, `resume`, `stopRepeating` |
| Start counting again | `startNewSeries` |
| Past days | Only the `confirmPast…` functions, inside `proposeCorrection` |

- **"This" and "all future" for a past day** are not the same action: past days always need the comparison and a confirmation, and a schedule cannot change before today.
- **Travel:** occurrences are wall-clock times. 08:00 stays 08:00 in each time zone and across clock changes. There is **no travel mode to choose**, so the inspector must not show one.
- `.custom` frequency can be stored but not expanded. Do not offer it.

## 3. Scheduling

On `SchedulingEngine(calendar:)`; nothing here saves.

| Need | Call | Note |
|---|---|---|
| Working hours to draw | `workingWindows(within:rules:)` | Off-hours are the rest of the day |
| Busy time | `busyIntervals(within:events:workBlocks:)` | |
| Free time | `availableSlots(within:workingHours:events:workBlocks:minimumDuration:)` | |
| Suggestions | `suggestSlots(forTaskID:duration:within:…maxSuggestions:)` | First free places, in order |
| Conflicts | `conflicts(for:events:workBlocks:)` | Overlaps with events and blocks |

Three limits that matter on screen:

1. **Outside working hours is not a conflict** to the engine. Compare with `workingWindows` for that warning.
2. **Suggestions ignore the deadline, dependencies, priority and the present time.** The caller must begin the range now and end it at the deadline.
3. When moving a block, **leave it out of `workBlocks`**, or it conflicts with itself.

## 4. Application

| Protocol | Methods |
|---|---|
| `TaskRepositoryProtocol` | `fetchTasks`, `saveTask` |
| `ProjectRepositoryProtocol` | `fetchProjects`, `fetchMilestones(for:)`, `saveProject` |
| `RoutineRepositoryProtocol` | `fetchRoutines`, `saveRoutine` |
| `ActivityLogRepositoryProtocol` | `append`, `entries(for:)` |

`PlanningCoordinator`: `suggestSchedule(for:within:workingHours:events:workBlocks:defaultDuration:)`, `evaluateConflicts(for:events:workBlocks:)`, `routineOccurrences(for:within:)`, `taskOccurrences(for:within:)`.

**It cannot save anything.** Prompt 4 wants slots "committed through `PlanningCoordinator`"; there is no such function. No test covers this module.

## 5. Gaps

| # | Missing | Needed for | Where |
|---|---|---|---|
| 1 | Repositories for work blocks, dependencies, categories, working hours, reminders and events; saving milestones | Prompts 2 to 4 | Application (C2) |
| 2 | Saving several things together, such as an item and its history entry | Corrections, undo | Application (C2) |
| 3 | Committing an approved slot as a work block | Prompt 4 | Application (C2) |
| 4 | An in-memory store, for previews and tests | Prompt 2 | Application (C2) |
| 5 | A real store on the device | Any use of the app | Not decided (GRDB or SwiftData) |
| 6 | Planned day, and defer date | Today, inspector | Domain |
| 7 | "Blocked" and "ready" as a query; `dependsOnTaskID` alone does not say it | Rooms 0 and 1 | Domain |
| 8 | Lists for Today, Inbox and Overdue as tested functions, not in views | Prompt 3 | Application |
| 9 | Parser for typed entries | Quick capture | Application |
| 10 | Focus sessions | Prompts 3 and 5 | Not planned (class 4) |
| 11 | A light and a dark color for each stored color | Both themes | Design system |
| 12 | App project, and a CI job that builds it | Prompt 2 | Repository |

Undo in the same session needs nothing new: these are values, so the store can keep the earlier copy. Restoring it must also handle the history entry (gap 2).

## 6. Handover against earlier decisions

| Handover | Decided or found | Recommendation |
|---|---|---|
| Three swipe rooms, no tab bar | **D11, approved:** five tabs (Today, Tasks, Calendar, Projects, Routines) | **You decide.** See below |
| Areas: Work, Personal, Studio | Nine categories, and more can be added | Show categories, call them "Areas" if you like. No second concept |
| Routines only as streaks in Today | A section of their own | Needs a place to create, pause and review them |
| No place for Archive, Trash, all tasks | Trash for 30 days (D4), Archive | Reachable from the top menu |
| Focus, Live Activity | Class 4: not justified yet | Leave out |
| Seeded data | No mock data in production | Previews and tests only |
| Swipes everywhere | Every action also has a visible way | Buttons or menus next to each swipe |
| Six-point dots | 44 points to tap | Small dots, large invisible target |
| Page curl with Metal | Apple: views backed by UIKit "may not render into the filtered layer" | Last, optional, off with Reduce Motion |

**Swiping between rooms competes** with swiping rows, swiping back and moving between weeks. An axis lock separates horizontal from vertical, not two horizontal swipes.

**Contrast.** Text needs 4.5 to 1. The accents pass on black, but none passes on warm paper:

| | On `#000000` | On `#F8F7F4` |
|---|---|---|
| Cobalt `#3B82F6` | 5.7 | **3.4** |
| Sage `#10B981` | 8.3 | **2.4** |
| Violet `#8B5CF6` | 5.0 | **4.0** |
| Amber `#F59E0B` | 9.8 | **2.0** |
| Crimson `#EF4444` | 5.6 | **3.5** |

The light theme needs darker partners for text and icons (gap 11).

## What `main` does not have

| | `main` | With pull request 3 |
|---|---|---|
| Complete, skip or move an occurrence | `recordCompletion`, `recordSkip`, `recordReschedule` on the list of records. They do not check whether the day has an occurrence, is past or is already completed | The checked functions above |
| Undo an occurrence | Missing | `undoOccurrence` |
| Change a rule | Setting `recurrenceRule`, which also changes the past | `changeSchedule` keeps the past |
| Pause | `isActive`, on or off, without dates | Pauses with days |
| Past corrections, comparison, series counts | Missing | `proposeCorrection`, `preview`, `seriesProgress` |
| Archive | Tasks | Tasks and projects |
| Milestones | `targetDate`; no completion time | `targetDay`, `complete`, `reopen` |
| Last weekday or last day of a month, `validateForSaving` | Missing | Exists |

The exception sheet in Prompt 3 depends on this. Building it on `main` would mean writing it twice.

## Order

1. Decide on navigation, and on pull request 3.
2. **C2:** gaps 1 to 4, in the core, tested on Linux and in CI.
3. App project with a CI build (gap 12), then Prompt 2.
4. Prompts 3 and 4. Prompt 5 without Focus.

A build in CI can show that the interface compiles. How swipes, movement and haptics feel needs a Mac or an iPhone.
