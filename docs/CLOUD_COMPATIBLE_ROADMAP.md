# Cloud-compatible roadmap

Proposed 2026-12-25. **Nothing here starts without your approval, one phase at a time.** Reasons are in the [audit](CLOUD_COMPATIBLE_AUDIT.md), features in the [matrix](PRODUCT_FEATURE_MATRIX.md).

C phases are cloud work, S1 is storage, and N phases are the native app. N3 to N8 match phases 3 to 8 of the Phase 0 plan.

## The order

```
C1 Data shapes ─► C2 Contracts ─► C3 Task lifecycle ─► C4 Views and search ─► C11 Interface spec ─► N3 First app
                       │                 │                   │
                       │                 ├─► C5 Projects     └─► C9 Automation ─► C10 Assistant
                       │                 ├─► C6 Routines and reminders
                       │                 └─► C7 Scheduling and workload
                       ├─► S1 Database (needs your decision)
                       └─► C8 Import and export
```

**Shortest path to an app you can use:** C1, C2, C3, C4, S1, C8, C11, then N3. The other C phases add value but do not block it. If you get a Mac early, go to N3 first: daily use will show which of C5, C6, C7, C9 and C10 matter most.

## Priorities

### P0: before the native interface

1. **C1** Data shapes: schedule history, pauses, milestone days, project archiving
2. **C2** Contracts: versions, queries, all-or-nothing changes, undo
3. **C3** Task lifecycle: complete, Trash, restore, archive, bulk
4. **C4** Views, search and filters
5. **S1** Production database, once you decide
6. **C8** Export and import, at least a full export
7. **C11** Interface specification

### P1: valuable cloud work

1. **C7** Scheduling and workload
2. **C6** Routine statistics and reminder planning
3. **C5** Project dates, templates, expenses and timeline
4. **C9** Automation rules
5. **C10** Assistant safeguards and rule-based entry

### P2: needs Apple tools

| Phase | Needs a Mac | Needs a device |
|---|---|---|
| **N3** First usable app | Yes | To judge how it feels |
| **N4** Notifications | Yes | Yes, for delivery |
| **N5** Apple Calendar | Yes | Yes, with a throwaway calendar |
| **N6** Widgets, Siri, dashboard, timeline screen | Yes | Yes |
| **N7** On-device, Mac and optional cloud models | Yes | Supported hardware |
| **N8** Optional iCloud and Google sync | Yes | Two devices |

## Do not do yet

| Work | Why it would be redone |
|---|---|
| Building the database from the current schema proposal | It holds one rule per routine and milestone dates as instants. C1 changes both |
| SwiftUI screens against today's protocols | C2 replaces them, and nobody can look at the result |
| Real AI providers or model choice | Needs C10's safeguards first, and measurements on your Mac |
| Automation before undo and smart lists | It depends on both |
| Google sign-in, iCloud sync, App Groups | No need shown yet, and they limit the design |
| Focus sessions, charts, scores | Real use should decide |

## Cloud or Mac

| Group | Work |
|---|---|
| **A: finished in the cloud** | C1–C7, C9–C11, and all pure logic. This includes recurrence, scheduling, timelines and automation: none needs a Mac |
| **B: built in the cloud, final check on a Mac** | S1 (GRDB builds and runs on Linux), C8 file handling, Google Calendar's web requests, cloud model requests |
| **C: needs macOS and Xcode** | SwiftUI, Keychain, app builds and previews. GitHub's Macs can compile and run simulator tests |
| **D: needs a real device** | Notification delivery, background work, Siri, sync between devices, battery, TestFlight |

CI already runs the C-phase tests on macOS too. Your own Mac is needed for judging the interface, signing, and measuring speed and local models.

## Phases

**Rules for every phase.** Its own branch. No change to `main` until you approve the merge. No new dependencies unless listed. Tests run on Linux and macOS CI, in two time zones. Each new rule is also broken on purpose to check that a test notices. The report separates designed, implemented, tested and verified. Complexity is small, medium or large, and is not a time estimate.

### C1 Data shapes

Details in [NEXT_PHASE_PROPOSAL.md](NEXT_PHASE_PROPOSAL.md).

- **Objective:** the stored form of every existing type is right before anything stores it.
- **Scope:** E1–E7, "last Friday" rules, validation gaps.
- **Depends on:** four short decisions from you.
- **Affects:** `Domain`, `RecurrenceEngine`, `SchedulingEngine`, their tests, `domain-model.md`.
- **Accepted when:** each defect has a test that failed before its fix, old payloads still decode, and all 70 existing tests pass, except any whose rule you decide to change.
- **Mac:** CI only. **Manual check:** none. **Complexity:** medium. **Main risk:** breaking recurrence, which the comparison model guards against.

### C2 Contracts and in-memory store

- **Objective:** agree how the app reads and changes data, without choosing a database.
- **Scope:** versions, queries with paging, change sets, activity entries, reverse changes, change signals, clock and time zone supplied from outside. Also an in-memory store for tests, clearly not for production.
- **Depends on:** C1.
- **Affects:** `Application`, new `ApplicationTests` and a shared contract test suite.
- **Accepted when:** a failed change set leaves nothing behind; a stale edit is refused with both versions; two concurrent writers cannot create a cycle; no function returns all records.
- **Tests:** the shared suite, random operations compared with a simple model, and concurrent writers.
- **Mac:** CI only. **Manual check:** you review the contracts. **Complexity:** large. **Main risk:** too much abstraction. Add only what C3 and C4 use.

### C3 Task lifecycle

- **Objective:** every action on tasks works as one safe, undoable operation.
- **Scope:** create, edit, complete, cancel, reopen, archive after 7 days, Trash for 30 days, restore, move, duplicate, reorder, bulk edit, dependencies, blocked and ready, categories.
- **Depends on:** C2.
- **Affects:** `Application`, small additions to `Domain`.
- **Accepted when:** completing a parent with open subtasks returns a question, not a guess; restoring brings back exactly what was deleted together; undo returns the exact earlier state.
- **Tests:** one per rule and edge case in the audit, plus random sequences with undo.
- **Mac:** CI only. **Manual check:** none. **Complexity:** large. **Main risk:** unclear rules for trees and recurring tasks. Settle them in writing first.

### C4 Views, search and filters

- **Objective:** every list in the app has a defined, tested answer.
- **Scope:** all views in the audit, search, tags, saved filters, smart lists, Inbox, quick-capture rules.
- **Depends on:** C2 and C3.
- **Affects:** `Application`, `Domain` (tags, filters).
- **Accepted when:** Today is right across midnight, clock changes and travel; completed tasks come last; pages neither skip nor repeat a task; saved filters can be stored and read back.
- **Tests:** each view against a simple independent filter, on generated data of 10,000 tasks.
- **Mac:** CI only. **Manual check:** you confirm what each view shows. **Complexity:** large. **Main risk:** filters the database cannot run quickly. Check each against the experiment.

### C5 Projects

- **Scope:** dates, status rules, notes, expenses, templates for tasks and projects, archive and delete, timeline calculation.
- **Depends on:** C3. **Affects:** `Domain`, `Application`, a new `PlanningEngine` for the timeline.
- **Accepted when:** a template copy has new IDs and correct links and dates; the timeline agrees with a brute-force calculation on random projects; totals are exact decimals in one currency.
- **Mac:** CI only. **Manual check:** none. **Complexity:** medium. **Main risk:** building project-management depth you will not use. Leave out resource levelling.

### C6 Routines and reminders

- **Scope:** completion rate, best streak, history, routine templates, and choosing which reminders to schedule next. iOS allows 64 pending notifications.
- **Depends on:** C1 and C3. **Affects:** `RecurrenceEngine`, `Application`.
- **Accepted when:** statistics match a day-by-day count; pauses and schedule changes are respected; the nearest reminders are always chosen, with none repeated.
- **Mac:** CI only, with delivery tested in N4. **Manual check:** none. **Complexity:** medium. **Main risk:** wrong reminders. Keep planning separate from delivery.

### C7 Scheduling and workload

- **Scope:** breaks, several work periods a day, deadlines, priorities, dependencies, split work, buffers, rescheduling proposals, planned against available hours, neglected projects, planning and review steps.
- **Depends on:** C3 and C4. **Affects:** `SchedulingEngine`, `Application`.
- **Accepted when:** no suggestion overlaps, starts in the past, passes a hard deadline or precedes its dependency; the same input always gives the same plan; nothing is saved without approval; each suggestion explains itself.
- **Tests:** random weeks that check every one of those rules.
- **Mac:** CI only. **Manual check:** you judge some sample plans. **Complexity:** large. **Main risk:** plans that are valid but unhelpful. Prefer simple and explainable.

### C8 Import and export

- **Scope:** a documented JSON format, export, record-by-record import, preview, merging, duplicates, a report of rejected records, CSV export.
- **Depends on:** C2. **Affects:** a new `DataTransfer` target in `Packages/Core`.
- **Accepted when:** export, import, export gives identical bytes; one bad record never stops the rest; a failed import changes nothing; older formats still load; a newer one is refused.
- **Mac:** final check only, for file pickers and attachments. **Manual check:** open one export yourself. **Complexity:** medium. **Main risk:** exports contain sensitive tasks in readable form. The app must say so.

### C9 Automation

- **Scope:** as described in the [audit](CLOUD_COMPATIBLE_AUDIT.md#g-automation).
- **Depends on:** C3 and C4. **Affects:** a new `AutomationEngine` target.
- **Accepted when:** nothing runs without approval unless you enabled that rule; a trigger acts once, even after a restart in the middle; loops stop; forbidden actions cannot be expressed; every run is recorded.
- **Mac:** CI only. **Manual check:** none. **Complexity:** large. **Main risk:** surprising behavior. Offer a dry run that shows what a rule would have done.

### C10 Assistant safeguards

- **Scope:** rule-based task entry, provider protocol, context limits, privacy filter, output checks, routing, records of what was sent, and fake providers in the test target only.
- **Depends on:** C2, plus C5 and C7 for some suggestions. **Affects:** a new `Assistant` target.
- **Accepted when:** a sensitive item cannot reach a provider in any test; invalid, hostile or endless answers change nothing; no network code exists; with no provider the app says so and everything else works.
- **Mac:** CI only, with real models in N7. **Manual check:** you approve the privacy rules. **Complexity:** large. **Main risk:** mistaking tested safeguards for a good assistant.

### C11 Interface specification

- **Scope:** screens and navigation, view states, wording, permission texts, dashboard layout rules, keyboard shortcuts, accessibility and translation rules, and clickable HTML sketches marked as sketches.
- **Depends on:** C4. **Affects:** `docs/`, and view-state types in `Application` where useful.
- **Accepted when:** every screen lists its loading, empty, error and conflict states and the use cases it calls.
- **Mac:** no. **Manual check:** you approve the sketches. **Complexity:** medium. **Main risk:** sketches do not show how the native app will feel.

### S1 Production database

- **Scope:** the chosen database behind the C2 contracts, migrations, backup and restore.
- **Depends on:** your storage decision, C1 and C2. **Affects:** a new `Packages/Persistence`, which adds GRDB if you approve it.
- **Accepted when:** it passes the same suite as the in-memory store, plus the failure tests from the evaluation and its speed targets on your Mac.
- **Mac:** final check and speed. **Manual check:** restore a backup. **Complexity:** large. **Main risk:** starting before C1 and C2 are settled.
