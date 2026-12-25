# Product feature matrix

Checked against `main` at `2bed3ae` on 2026-12-25. Evidence is in [CLOUD_COMPATIBLE_AUDIT.md](CLOUD_COMPATIBLE_AUDIT.md); phases are in [CLOUD_COMPATIBLE_ROADMAP.md](CLOUD_COMPATIBLE_ROADMAP.md).

**No feature is usable yet, because there is no app.** "Verified" means the logic exists on `main` and tests cover it.

## Key

| Status | Meaning |
|---|---|
| Verified | Implemented and covered by tests that ran |
| Under-tested | Implemented, with a gap in tests or rules |
| Partial | Some of it exists, often only a data type |
| Defective | Exists, but gives wrong results |
| Designed | Described, or tried in an experiment. Not in the product |
| Missing | Neither |
| Decision | Waiting for you |

**Group:** A can be finished in the cloud. B can be built in the cloud, but needs a Mac for final checks. C needs macOS and Xcode. D needs a real device.

**Phase:** C phases are cloud work, S1 is storage, N phases are the native app. "You" means only you can do it.

## Totals

| Area | Features | Verified | Under-tested | Partial | Defective | Designed | Missing | Decision |
|---|---|---|---|---|---|---|---|---|
| Core and product logic | 73 | 19 | 1 | 8 | 6 | 11 | 28 | 0 |
| Assistant | 13 | 0 | 0 | 0 | 0 | 6 | 7 | 0 |
| Native app | 14 | 0 | 0 | 0 | 0 | 6 | 8 | 0 |
| Release readiness | 10 | 1 | 0 | 0 | 0 | 0 | 7 | 2 |

Rows are not equal in size, so do not turn these counts into one percentage.

Of the 90 unfinished rows, 66 are group A, 8 are B, 8 are C and 8 are D.

## Tasks

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| Independent and project tasks | Verified | `Domain/Models.swift` | Domain tests | — | A | done |
| Nested subtasks, any depth, no cycles | Verified | `Domain/Logic.swift` | Domain tests | — | A | done |
| Four priorities | Verified | `Domain/Enums.swift` | Domain tests | — | A | done |
| Built-in and custom categories | Partial | `Domain/Models.swift`; type only, no create, edit or delete rules | Built-in set | C2 | A | C3 |
| Deadline separate from work time | Verified | `Domain/Models.swift` | Domain tests | — | A | done |
| Overdue detection | Verified | `Domain/Models.swift` | Domain tests | — | A | done |
| Duration estimate | Verified | `Domain/Models.swift` | Domain tests | — | A | done |
| Several reminders per task | Partial | `Domain/Models.swift`; type only, accepts a reminder with no time | None | C1 | A | C1, C6 |
| Dependencies without cycles | Verified | `Domain/Logic.swift` | Domain tests | — | A | done |
| Blocked and ready-to-start tasks | Missing | — | — | C2 | A | C3 |
| Complete, reopen, archive one task | Verified | `Domain/Models.swift` | Domain tests | — | A | done |
| Complete a recurring task | **Defective** | `Domain/Models.swift`; marks the task done, future occurrences stay open | None | C1 | A | C1 |
| Cancelled status | Designed | Phase 0 plan | — | C1 | A | C3 |
| Ask about open subtasks when completing a parent | Designed | Domain model doc | — | C2 | A | C3 |
| Archive 7 days after completion | Designed | Domain model doc | — | C2 | A | C3 |
| Completed tasks last in the list | Missing | — | — | C2 | A | C4 |
| Notes | Verified | `Domain/Models.swift` | Round trip | — | A | done |
| Attachments | Partial | `Domain/Models.swift`; a reference only, no file handling | None | C8 | B | C8 |
| Duplicate a task or subtree | Missing | — | — | C3 | A | C3 |
| Task templates | Missing | — | — | C3 | A | C5 |
| Bulk editing | Missing | — | — | C2 | A | C3 |
| Trash, restore, permanent deletion | Designed | `deletedAt` field; tested schema on the storage branch | Schema only | C2 | A | C3 |
| Activity history | Partial | `Domain/ProjectAndRoutineModels.swift`; entry type and protocol, nothing writes entries | None | C2 | A | C3 |
| Undo | Missing | — | — | C2 | A | C3 |

## Search, filters and views

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| Text search | Designed | Tested in the storage experiment only | Experiment | C2 | A | C4 |
| Filter, sort and page through tasks | Missing | — | — | C2 | A | C4 |
| Tags | Missing | — | — | C2 | A | C4 |
| Saved filters and smart lists | Missing | — | — | C4 | A | C4 |
| Inbox | Missing | — | — | C4 | A | C4 |
| Today, rolling 24 hours | Missing | — | — | C3 | A | C4 |
| Upcoming, Deadline, Priority, All | Missing | — | — | C4 | A | C4 |
| Board grouping | Missing | — | — | C4 | A | C4 |
| Completed, Archived, Trash lists | Missing | — | — | C3 | A | C4 |
| Dashboard layout rules | Missing | — | — | C4 | A | C11 |

## Projects

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| Create and validate a project | Verified | `Domain/ProjectAndRoutineModels.swift` | Domain tests | — | A | done |
| Project status | **Defective** | `Domain/ProjectAndRoutineModels.swift`; `archived` replaces `completed`, so archiving loses completion | None | C1 | A | C1 |
| Milestones | **Defective** | `Domain/ProjectAndRoutineModels.swift`; the target date shifts a day when travelling | Round trip | C1 | A | C1 |
| Five progress methods | Verified | `Domain/Logic.swift` | Domain tests | — | A | done |
| Start and target dates | Designed | Phase 0 plan | — | C1 | A | C5 |
| Timeline and dependency calculation | Missing | — | — | C3 | A | C5 |
| Project templates | Partial | `Domain/ProjectAndRoutineModels.swift`; `isTemplate` flag only | None | C3 | A | C5 |
| Project notes | Partial | `Domain/ProjectAndRoutineModels.swift`; one summary text | Round trip | C2 | A | C5 |
| Budget | Under-tested | `Domain/ProjectAndRoutineModels.swift`; accepts an amount without a currency | Negative amounts | — | A | C5 |
| Expenses | Designed | Phase 0 plan | — | C2 | A | C5 |
| Archive and delete a project with its tasks | Missing | — | — | C3 | A | C5 |

## Routines and recurrence

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| Daily, weekly, monthly, quarterly, yearly, every N days | Verified | `RecurrenceEngine` | Property tests against a separate model | — | A | done |
| Selected weekdays, every N weeks | Verified | `RecurrenceEngine` | Property tests | — | A | done |
| First Monday, last Friday, last day | Designed | Reserved as `.custom`; throws when expanded | Refusal tested | C1 | A | C1 |
| Skip or move one occurrence | Verified | `RecurrenceEngine` | Property tests | — | A | done |
| Undo a completed or skipped occurrence | Missing | — | — | C1 | A | C1 |
| Change a schedule and keep its history | **Defective** | `RecurrenceEngine`; past completions disappear and the streak becomes 0 | None | C1 | A | C1 |
| Pause and resume | **Defective** | `Domain/ProjectAndRoutineModels.swift`; days while paused count as missed | None | C1 | A | C1 |
| Streaks | Verified | `RecurrenceEngine` | Property tests | — | A | done |
| Travel and clock changes | Verified | `RecurrenceEngine` | Ten zones | — | A | done |
| Completion rate, best streak, history | Missing | — | — | C1 | A | C6 |
| Routine templates | Missing | — | — | C5 | A | C6 |
| Which reminders to schedule next | Missing | — | — | C1 | A | C6 |

## Scheduling

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| Working hours by weekday | Verified | `SchedulingEngine` | Property tests | — | A | done |
| Breaks and several periods a day | Missing | — | — | — | A | C7 |
| Configurable week start | Partial | `RecurrenceEngine.firstWeekday`; `WeekStartDay` is unused | Engine only | — | A | C7 |
| Free time and conflicts | Verified | `SchedulingEngine` | Property tests | — | A | done |
| All-day events when travelling | **Defective** | `SchedulingEngine`; blocks hours on the wrong day | None | C1 | A | C1 |
| Suggest slots | Partial | `SchedulingEngine`; ignores deadline, priority and dependencies, never splits work | Basic rules | C3 | A | C7 |
| Reschedule unfinished work, by proposal | Missing | — | — | C2, C7 | A | C7 |
| Workload and capacity | Missing | — | — | C7 | A | C7 |
| Morning planning and evening review | Missing | — | — | C4, C7 | A | C7 |

## Data portability

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| JSON encoding, older payloads | Verified | `Domain` | Domain tests | — | A | done |
| Export and import of everything | Designed | Tested in the storage experiment only | Experiment | C2 | B | C8 |
| Merge an import, preview, resolve conflicts | Missing | — | — | C8 | A | C8 |
| CSV export | Missing | — | — | C8 | A | C8 |

## Automation

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| Triggers, conditions, actions | Designed | Phase 0 plan, one paragraph | — | C3, C4 | A | C9 |
| Proposals and approval | Designed | Phase 0 plan | — | C2 | A | C2, C9 |
| Execution history, failures, loop protection | Missing | — | — | C9 | A | C9 |

## Assistant

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| Provider-independent interface | Designed | Phase 0 plan | — | C2 | A | C10 |
| Privacy filter and preview | Designed | Phase 0 plan; `SensitivityLevel` on tasks only | — | C2 | A | C10 |
| Validated structured output | Designed | Phase 0 plan | — | C2 | A | C10 |
| Model routing and fallback | Missing | — | — | C10 | A | C10 |
| Rule-based task entry, no AI | Designed | Phase 0 plan | — | C3 | A | C10 |
| Break a goal into a project | Missing | — | — | C5, C10 | A | C10 |
| Priority and schedule advice | Missing | — | — | C7, C10 | A | C10 |
| Neglected and overdue projects, no AI needed | Missing | — | — | C5 | A | C7 |
| Daily and weekly summaries | Missing | — | — | C7 | A | C10 |
| Natural-language search | Missing | — | — | C4, C10 | A | C10 |
| Local model on your Mac | Designed | Phase 0 plan | — | C10 | C | N7 |
| Cloud model, your own key, optional | Designed | Phase 0 plan | — | C10 | B | N7 |
| Voice entry | Missing | — | — | N3 | D | N7 |

## Native app

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| Production database | Designed | Evaluated and proposed on the storage branch | Experiment | C1, C2 | B | S1 |
| Backup and restore | Designed | Proposed; backup copies tested in the experiment | Experiment | S1 | B | S1 |
| App project and navigation | Missing | — | — | C11 | C | N3 |
| Task, project and routine screens | Missing | — | — | N3 | C | N3 |
| Board, calendar and timeline screens | Missing | — | — | N3 | C | N6 |
| Themes, density, swipe actions | Missing | — | — | N3 | C | N3 |
| Customizable dashboard | Missing | — | — | C11 | C | N6 |
| Notifications | Missing | — | — | C6 | D | N4 |
| Apple Calendar | Designed | Phase 0 plan | — | N3 | D | N5 |
| Google Calendar, optional | Designed | Phase 0 plan | — | N5 | B | N8 |
| Widgets | Missing | — | — | N3 | D | N6 |
| Siri and App Intents | Missing | — | — | N3 | D | N6 |
| Keychain | Designed | Phase 0 plan | — | N3 | C | N7 |
| Optional iCloud sync | Designed | Phase 0 plan | — | S1 | D | N8 |

## Release readiness

| Feature | Status | Where, and what is lacking | Tests | Depends on | Group | Phase |
|---|---|---|---|---|---|---|
| Core tests on Linux and macOS | Verified | `.github/workflows/swift-core.yml` | 70 tests | — | A | done |
| Protected `main` | Missing | Checked: not protected | — | — | A | you |
| License decision | Decision | Public repository, no license | — | — | A | you |
| Localization | Missing | — | — | C11 | B | N3 |
| Accessibility | Missing | — | — | C11 | C | N3 |
| App name, icon, bundle ID | Decision | Deferred to Phase 3 by your decision | — | — | A | you |
| Signing and TestFlight | Missing | — | — | N3 | D | N3 |
| Privacy statement and permission texts | Missing | — | — | C11 | A | C11 |
| Crash and error reporting without tracking | Missing | — | — | C2 | B | N3 |
| Performance on real devices | Missing | — | — | N3 | D | N3 |
