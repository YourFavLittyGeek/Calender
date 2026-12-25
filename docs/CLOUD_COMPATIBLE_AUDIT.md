# Cloud-compatible audit

**Checked on 2026-12-25 against `main` at `2bed3ae`.** Read-only: no production code was changed.

Related: [roadmap](CLOUD_COMPATIBLE_ROADMAP.md) · [feature matrix](PRODUCT_FEATURE_MATRIX.md) · [risk register](ARCHITECTURE_RISK_REGISTER.md) · [next phase](NEXT_PHASE_PROPOSAL.md)

## Summary

- **What exists is a tested logic library, not an app.** All 70 tests pass. There is no database, no interface, and nothing yet that carries out a user's action.
- **I found seven defects the tests miss** (E1–E7). The worst: changing a routine's weekday erases its streak and its completed history.
- **Five of them come from the shape of the data** (E1, E2, E4, E5 and E6). Fixing those before the database exists is cheap. Afterwards each one is a migration.
- **Of 90 unfinished features, 66 can be finished in the cloud** and 8 more can be built there with a final check on a Mac.

### How this was checked

I read every production source file and ran the tests with coverage. I also wrote a small throwaway program against the real library to test each suspected problem. "Reproduced" below means that program showed it.

**Environment.** The work runs in Claude Code's Linux cloud container, with Swift 6.2. "Cloud" in these documents means that container, plus Macs hosted by GitHub. Those Macs can compile and test Apple code, but jobs have recently waited hours or been cancelled for lack of a machine.

## 1. Repository state

### Branches

| Branch | Compared with `main` | Purpose | Recommendation |
|---|---|---|---|
| `main` | `2bed3ae` | Core library. CI passed on Linux and macOS | Keep |
| `phase-1.2/core-repair` | Fully merged | Core repair | Can be deleted when you wish |
| `hardening/phase1-core` | Fully merged | Older hardening work | Can be deleted when you wish |
| `claude/friendly-rubin-jtdkff` | 1 commit ahead | Storage proposal. Also contained in the next branch | Keep until storage is decided |
| `phase-2/storage-evaluation` | 12 commits ahead | Storage experiment, report and proposed schema | Never merge. Parts are worth rewriting for production, see below |

There are no pull requests and no issues. The repository is **public**, has no license, and `main` is not protected.

### Components

| Component | Actual status | Evidence | Remaining work | Cloud-compatible? |
|---|---|---|---|---|
| Domain types and validation | Implemented but insufficiently tested | 92–97% of lines covered in the main files. Reminders, attachments and activity entries have no tests | E3–E7, consistent field checks | Yes |
| Hierarchy and dependency rules | Complete and verified | Tests for cycles and links between a task and its subtasks | Speed on large imports (section 4) | Yes |
| Project progress | Complete and verified | All five methods tested | Decide how parent tasks count | Yes |
| Recurrence rules and exceptions | Complete and verified, for a rule that never changes | 100% of engine lines; 600 random rules compared with a separate model | "Last Friday" rules | Yes |
| Routine schedule changes and pauses | **Defective** | E1 and E2, reproduced | Schedule history | Yes |
| Free time and conflicts | Complete and verified | 99% of lines; 300 random schedules | E5, E7 | Yes |
| Slot suggestions | Partially implemented | Offers slots after the deadline, and for deleted tasks | Deadlines, priority, dependencies, splitting | Yes |
| Application layer | Partially implemented | Four protocols and one thin helper. **No tests at all** | Use cases, queries, versions, whole operations | Yes |
| Trash, archiving, activity, undo | Designed but not implemented | Fields and one protocol only | Everything | Yes |
| Views, search, filters | Missing | Search exists only in the experiment | Everything | Yes |
| Import and export | Designed but not implemented | Works in the experiment only | Production version | Yes |
| Database | Blocked by an unresolved decision | Your approval of GRDB is pending | Everything | Yes, with a final Mac check |
| Automation | Designed but not implemented | One paragraph in the Phase 0 plan | Everything | Yes |
| AI | Designed but not implemented | One section in the Phase 0 plan | Interfaces, privacy, checks | Yes, except real models |
| Interface, calendars, notifications, widgets, Siri | Blocked by macOS or devices | No Apple code exists | Everything | Specifications and logic only |

### Useful work in the storage experiment

None of this is in the product. It is reference material for proper implementations:

- An importer that reads record by record and reports what it rejects.
- Search rules that ignore case, accents and character width.
- A generator for realistic data at several sizes, and checks that kill the process mid-write.
- A proposed schema, with reference rules for Trash, restore and backup rotation, and 20 tests.

### Documentation that no longer matches

- `README.md` says Phase 1.2 is awaiting review. It is merged.
- A comment in `Application.swift` promises SwiftData in Phase 2. The evaluation favors GRDB.
- `phase1-implementation.md` lists custom recurrence as implemented. It is refused with an error.
- There are no TODOs, FIXMEs, stubs or duplicate implementations in the code.

## 2. Defects

E1 to E5 and E7 were reproduced. E6 is plain from the type itself. None has corrupted anything, since no data is stored yet.

| # | What happens | Cause | Severity |
|---|---|---|---|
| **E1** | A weekly routine done for 10 weeks has a streak of 10. Change Monday to Tuesday: the streak is 0, and none of the 9 past Tuesdays counts as done | A routine holds one rule, which is applied to the past as well | High |
| **E2** | Done for 10 days, paused for 7, then done for 3: the streak is 3, because paused days count as missed. While paused, the streak is 0 and the history is empty | Pausing is a yes/no value with no dates | High |
| **E3** | "Complete" on a daily task marks the task done, yet all its future days remain open | Nothing distinguishes finishing one day from ending the series | High |
| **E4** | A milestone set for 10 March in Tokyo shows as 9 March in New York | The date is stored as an instant. Phase 1.2 fixed this for deadlines but not here | High |
| **E5** | An all-day event on 6 January, saved in Tokyo, blocks most of 5 January in New York and leaves most of 6 January free | Same cause, in calendar events | Medium |
| **E6** | Archiving a completed project loses the fact that it was completed | `archived` is a project status. Phase 1.2 fixed this for tasks but not for projects | High |
| **E7** | The process stops when a work block's start is edited to after its end and the block is then checked for conflicts | The type can be edited into an invalid state, and the engine trusts it | Medium |

### Gaps in validation

All accepted today, and all would surface later as something else going wrong:

- A repeating task with no start, which then fails whenever it is expanded.
- A reminder with neither a time nor an offset, which can never fire.
- A `.weekly` rule with chosen weekdays, which are ignored.
- Occurrence records that belong to another task, or two records for one day.
- An open task that has a completion time.
- A budget without a currency, and a color such as `zzz`.

## 3. Product gaps

The [feature matrix](PRODUCT_FEATURE_MATRIX.md) lists every feature. This section explains what matters most.

### A. Tasks

The rules for a single task are good. What is missing is everything that touches **several records at once**: completing a parent with open subtasks, moving a tree to Trash, duplicating it, editing in bulk, or undoing. Edge cases to settle:

- Moving a parent to another project: do its subtasks follow? I suggest yes.
- Completing a task whose dependencies are open: warn, do not block.
- Trashing a task that others depend on: they become unblocked, and restoring it blocks them again.
- A completed parent with three open subtasks counts as 25% progress today. That is defensible but needs a decision.

### B. Projects

Validation and progress work. Start and target dates, expenses and real templates do not exist. The timeline's calculation (earliest dates, what delays what, the critical path) is ordinary Swift and needs no interface.

### C. Calendar and scheduling

Free time and conflict detection are solid, including clock changes. Suggestions are only a first-fit search: a 10-hour task finds no slot in an entirely free week, because work is never split. Working hours allow one period a day, so no lunch break. All of it can be built with invented events; EventKit is needed only to read real ones.

### D. Routines

| Rule | Status |
|---|---|
| Daily, weekly, monthly, quarterly, yearly, every N days | Works |
| Weekday combinations, every N weeks | Works |
| Day 31 in short months | Works, uses the last day |
| First Monday, last Friday, last working day | Missing. Refused with an error, not guessed |
| N days after completion | Missing, by your decision that recurrence follows the schedule |

Beyond E1 and E2, a completed or skipped day cannot be undone, and there are no statistics.

### E. Views

None exists. All of them are questions put to the data, so the questions and their answers can be finished before any screen:

| View | Shows | Order |
|---|---|---|
| Today | Next 24 hours: overdue, due, planned work, occurrences, events | Time, then priority |
| Upcoming | Due or planned in the next days, grouped by day | Day |
| Inbox | No project, category or date | Newest first |
| All, Priority, Deadline | Open tasks | Manual, priority, or due date |
| Projects | Active projects with progress, next milestone and risk | Manual |
| Board | One project or filter, grouped by status or priority | Manual within a column |
| Timeline | Project tasks and milestones with calculated dates | Start |
| Calendar | Events, work blocks and occurrences in a range | Time |
| Routines | Due now, streaks, completion rate | Time |
| Completed, Archived, Trash | By date of that action | Newest first |

"Rolling 24 hours" needs a definition: I suggest from now until the same time tomorrow, plus everything overdue and everything due today.

Dashboard layouts can also be specified now: which widgets, their order, size and visibility, saved separately for each platform. Unknown widgets from a newer version must be kept, not dropped.

### F. Assistant

No code exists. The Phase 0 direction still holds, and most of the work does not need a model:

| Part | Design | Now, in the cloud? |
|---|---|---|
| **Plain logic first** | Overdue and neglected projects, workload, summaries, basic date entry | Yes, no AI needed |
| **Provider interface** | One small protocol: request in, checked result out. Reports what it supports | Yes |
| **Context** | Only the fields a request needs, within a size limit | Yes |
| **Privacy filter** | The only route to any provider. Leaves out sensitive items, shows a preview, records what was sent. Sensitivity must be inherited from project and category; today it exists only on tasks | Yes |
| **Structured output** | Decode, validate with the same rules as user input, allow one retry, then fail visibly | Yes, with deliberately bad answers |
| **Tools** | Read-only tools may run. Anything that changes data becomes a proposal | Yes |
| **Approval** | The same proposal type as automation and scheduling, checked again before it is applied | Yes |
| **Routing** | On-device, then a model on your Mac, then your own cloud key. The cloud is never chosen without permission | Yes, with fake providers |
| **Local models** | An adapter for a model server on your Mac, or a library inside the app | Interface yes. Which model suits 32 GB must be measured on your Mac |
| **Voice** | Apple's speech recognition, feeding the same text entry | No |

Apple's on-device model needs OS 26, while the app supports iOS 18 and macOS 15. It can therefore only be an extra. Notes and calendar invitations can contain instructions aimed at a model, which is another reason for proposals only. Tests with fake providers prove that the safeguards work. They say nothing about how good a real model's answers are.

### G. Automation

No code exists. It should use fixed lists, not a scripting language:

| Part | First version |
|---|---|
| **Triggers** | Task overdue, project deadline near, dependency completed, task created in a category, routine missed, free time changed, fixed schedule |
| **Conditions** | The same filters as smart lists, so there is one implementation |
| **Actions** | Set priority, category or tag; add a reminder; create a task from a template; propose a time |
| **Never automatic** | Permanent deletion, external calendars, sending anything out |
| **Approval** | Always asks by default. You may pre-approve a rule limited to low-risk actions |
| **Safety** | Each trigger acts once, even after a restart. Limits on chain length and actions per run. Stops itself after repeated failures |
| **History and undo** | Every run is recorded, and undo uses the same mechanism as manual edits |

Everything can be tested with a fixed clock and invented data. One limit to state in the app: iOS does not let an app run at an exact time in the background, so triggers are checked when the app opens or the system allows it.

## 4. Architecture

### What is sound

- Module dependencies point one way, with no circles and no third-party code. The Linux build proves that nothing Apple-specific has crept in.
- Errors are specific and never swallowed. Decoding uses the same checks as creation.
- The only force unwraps are on values that cannot fail in practice. The code is small, with little abstraction to remove.

### What needs to change

| Finding | Why it matters | Proposed change | Risk of the change |
|---|---|---|---|
| Repositories fetch and save whole lists, one record at a time | The interface would load 10,000 tasks to show 20. No safe multi-record change, no conflict check | New contracts, below | Low: nothing uses them yet |
| No repositories for categories, reminders, dependencies, work blocks or milestones, and no deletion | These cannot be stored | Included below | Low |
| No use cases | Rules would end up inside screens | One entry point per user action | Low |
| Application layer untested | Nothing checks it | Add a test target | None |
| 26 places default to the current time or time zone | Forgetting an argument gives results that vary by machine | Use cases receive a clock and time zone. Leave the domain types alone | Low |
| Occurrence history is stored inside each routine | Every edit rewrites all of it, and two edits to different days collide | Store the records separately. Keep the in-memory type | Medium: many tests use it |
| Checking all dependencies after an import | 0.9 s for 3,000 and 3.9 s for 6,000, on Linux. It grows with the square of the count | One pass over all of them | Low: compare with the old version on random data |
| Weekday type exists twice (`WeekStartDay` is unused) | They could disagree | Remove `WeekStartDay` | Very low |

The two large model files should be split only when next edited. I found no reason to rewrite either engine.

### Storage-neutral contracts

This is a proposal, not a change. Nothing in it names a database, and it applies to GRDB, SwiftData and an in-memory store alike.

| Need | Contract |
|---|---|
| Conflict control | Reading returns the record with an opaque version. Saving states which version it is based on. A mismatch returns both versions |
| Lists | A query describes filter, order and page, and returns rows made for lists. No function returns everything |
| Several changes at once | One change set, applied completely or not at all, including its activity entries |
| Rules across records | Checked inside that same operation, so two writers cannot both pass |
| Recoverable deletion | Trash and restore are operations on a whole tree, not a date on each record |
| Undo | Applying a change set returns its reverse |
| Import and export | A stream of records in a documented format, independent of the database |
| Backup and migration | Belong to the storage module. The application only asks for them and shows progress |
| Live updates | A signal that says what changed, so a screen refreshes only its own query |

An in-memory store implementing these contracts, plus one shared test suite, lets all use cases be finished now. The database must later pass the same suite.

## 5. Features not yet considered

Ranked by practical value, how often you would use them, effect on the architecture, effort, and what they depend on.

### Essential

| # | Feature | Why | Effort | Phase |
|---|---|---|---|---|
| 1 | **Quick capture and Inbox processing** | Used many times a day. Everything else depends on tasks getting in easily | Small | C4 |
| 2 | **Undo** | Makes bulk edits, automation and AI safe. Expensive to add later | Medium | C3 |
| 3 | **Saved filters and smart lists** | Also provide the conditions for automation | Medium | C4 |
| 4 | **Tags** | Cover contexts such as "phone" or "errands" without another system | Small | C4 |
| 5 | **Full export from the first version** | Your protection against any storage mistake | Medium | C8 |
| 6 | **Capacity: planned against available hours** | Shows an impossible week before it starts | Medium | C7 |
| 7 | **Weekly review** | Catches what daily planning misses | Small | C7 |
| 8 | **Accessibility and translatable text from the start** | Painful to add afterwards | Small, if early | C11 |

### Optional

| Feature | Note |
|---|---|
| Waiting-for tasks | A status with a person's name and a follow-up date. Enough to prepare for delegation |
| Actual time against estimates, focus sessions | One record type serves both. Useful after a few months of data |
| Recurring projects | Templates plus a schedule. Build after both |
| Checklists | Subtasks and templates already cover most uses |
| Keyboard shortcuts, menu bar, widgets, Siri | High value, but they need the app first |
| Monthly review, productivity charts | After real use shows which numbers matter |

**Not recommended:** a separate context system (use tags), delegation or multi-user features (this is a personal app), scores or gamification, and custom encryption of the database (use the device's protection first).

## 6. Limits of this audit

- Tests ran on Linux. The macOS result is the CI run for the same commit.
- Coverage shows which lines ran, not whether a rule is right. E1 and E2 sit in code with 100% line coverage.
- No Apple framework, real calendar, real model or device was tested.
- The storage evaluation is still finishing on its own branch. Its remaining Mac results do not affect these findings.
