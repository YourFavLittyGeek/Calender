# Development roadmap

**iPhone first, as decided on 25 December 2026.** This is now the current roadmap. It replaces the order and platform goals in section 10 of the [phase 0 plan](phase-0-plan.md#10-roadmap), and on their own branches the [cloud roadmap](https://github.com/YourFavLittyGeek/Calender/blob/audit/cloud-compatible-development-roadmap/docs/CLOUD_COMPATIBLE_ROADMAP.md) and the [UI roadmap](https://github.com/YourFavLittyGeek/Calender/blob/phase-ui-0.1/decision-alignment/docs/ui-architecture/UI_IMPLEMENTATION_ROADMAP.md). The detailed scope of each phase there stays valid.

**Nothing starts without your approval, one phase at a time.**

## Where we are

| Work | State |
|---|---|
| Phase 0, 1, 1.2 | Merged |
| C1, C1.1 data shapes and rules | Passed on Linux and in the iPhone simulator ([status](IOS_TESTING_AND_CI_POLICY.md#c11-status)). **Merged** |
| UI-0, UI-0.1 interface specification | Awaiting your approval |
| Phase 2 storage evaluation | Complete. **GRDB chosen** on 25 December 2026 ([reasons](S1_STORAGE_DECISION.md)) |
| iPhone first | Decided, with the [five decisions](PRODUCT_PLATFORM_STRATEGY.md#decisions-of-25-december-2026) of 25 December 2026 |
| I1 iOS job | Built ([report](I1_IMPLEMENTATION_REPORT.md)). **Merged** |
| C2 contracts | **Merged** ([contracts](c2-contracts.md)) |
| C3 task lifecycle, focus | **Merged** ([rules](c3-lifecycle.md)) |
| C4 lists, search, typed entries | **Merged** ([rules](c4-lists-and-entry.md)) |
| S1 database, with backups and export (C8) | Merged ([rules](s1-storage.md)). Speed on an iPhone is open |
| C6 first half: which reminder comes next | **Merged** ([rules](c6-reminders.md)). Nothing delivers them yet |
| C7 suggested times | Built ([rules](c7-suggested-times.md)). Merging awaits your approval |
| App project | First version built ([app](app.md)). Merging awaits your approval |
| Interface | **Three rooms,** decided on 25 December 2026: Areas, Today, Calendar. See [decisions](CORE_UI_BINDING_MATRIX.md#decisions-of-25-december-2026) |

## The order

```mermaid
flowchart LR
    I1[I1 iOS job in CI] --> C1[C1.1 verified and merged]
    C1 --> C2[C2 contracts]
    C2 --> C3[C3 task lifecycle] --> C4[C4 lists, search]
    C2 --> S1[S1 storage, your decision]
    C2 --> C8[C8 export, backup]
    C4 --> SK[C11 iPhone sketches]
    C4 --> N3a[N3a app frame and tasks]
    S1 --> N3a
    C8 --> N3a
    SK --> N3a
    N3a --> U{{First usable build}}
    U --> N3b[N3b Today, projects, routines]
    N3b --> N4[N4 reminders]
    N3b --> N5[N5 Apple Calendar]
    N4 --> R{{First release}}
    N5 --> R
    R --> N6[N6 widgets, Siri, board, timeline]
    R --> N7[N7 automation, assistant]
```

C5, C6 and C7 supply the logic for N3b and N4 and can be done in the cloud while the app frame is built.

## Phases

| Phase | Delivers, for iPhone | Changed by this decision | Verified by |
|---|---|---|---|
| **I1** iOS job | The core builds and passes in an iPhone simulator, in CI | **New,** and first, because C1.1 needs it. Small | B |
| **C2** Contracts | Queries, all-or-nothing changes, undo, history entries, proposals, planned day | Nothing | A, B |
| **C3** Task lifecycle | Complete, archive, Trash with 30 days, bulk changes, dependencies | Nothing | A, B |
| **C4** Lists and search | Inbox, Today, filters, entry rules | Nothing | A, B |
| **C5** Projects | Dates, status, milestones. Then timeline, expenses, templates | Second half can wait | A, B |
| **C6** Routines, reminders | Which reminders come next. Then statistics | Statistics can wait | A, B |
| **C7** Scheduling | Workload, suggested times | Nothing | A, B |
| **C8** Export, backup | Full export, import, restore | **More important:** without sync, it is the only protection if the iPhone is lost | A, B, C |
| **S1** Storage | The database you choose, with migrations | Speed is measured on an iPhone | A where possible, B, C |
| **C11** Sketches | Seven flows to try | iPhone width only | You |
| **N3a** App frame, tasks | Three rooms with a labelled bar, tasks, Inbox, capture, search, Archive, Trash, settings | No iPad, no Mac. **Smaller** | B, C |
| **N3b** Today, projects, routines | Daily planning and review | Same | B, C |
| **N4** Reminders | Notifications | Part of the first release | B, C |
| **N5** Apple Calendar | Reading calendars, then own work blocks | Part of the first release | B, C |
| **N6** Breadth | Widgets, Siri, board, timeline, budget | No menu bar | B, C |
| **N7** Automation, assistant | C9 and C10, then the screens | After the first release, as decided (P2) | A, B, C |
| **X** iPad and Mac | Their interfaces, sync | **Deferred,** no date | Its own policy |

## Every objective, classified

| Class | Meaning |
|---|---|
| **1** | Required for the first iPhone release |
| **2** | Useful, can wait for an update. **Still a requirement of the product** |
| **3** | Deferred to a possible iPad and Mac phase |
| **4** | Not justified at the moment |

Source: the [feature matrix](https://github.com/YourFavLittyGeek/Calender/blob/audit/cloud-compatible-development-roadmap/docs/PRODUCT_FEATURE_MATRIX.md) of the audit, the phase 0 plan and UI-0.1.

### Tasks

| Objective | Class | Note |
|---|---|---|
| Independent and project tasks, subtasks, priorities, notes, estimates | **1** | |
| Planned day, scheduled time and deadline as separate things | **1** | D1 |
| Categories, also your own | **1** | |
| Dependencies without circles, blocked and ready | **1** | |
| Repeating tasks | **1** | C1 |
| Complete, reopen, archive after 7 days, Trash for 30 days, undo | **1** | |
| Asking about open subtasks and before rescheduling | **1** | |
| Activity history, one year | **1** | D9 |
| Several reminders for a task | **1** | |
| Bulk editing | **1** | |
| Duplicate a task, attachments | **2** | |
| Task templates | **2** | |
| Tags, "waiting for someone", hidden until a day | **2** | |
| Cancelled status | **4** | D10 is open. Trash and Archive cover it |

### Lists, search and Today

| Objective | Class | Note |
|---|---|---|
| Inbox, quick capture with fixed entry rules | **1** | |
| Today for the next 24 hours, overdue always visible | **1** | |
| Lists by priority, deadline, project; sorting and filters; search | **1** | |
| Morning planning and evening review | **1** | |
| Workload | **1** | |
| Weekly review | **2** | |
| Saved filters and smart lists | **2** | |
| Board | **2** | |
| Customizable dashboard: hide and reorder sections | **2** | Half-width sections: **3** |
| Voice capture | **2** | Dictation on the iPhone keyboard needs no work |

### Projects

| Objective | Class | Note |
|---|---|---|
| Projects with status, milestones and progress; archiving | **1** | |
| Start and target dates, project notes | **1** | |
| Tasks that belong to a milestone | **1** | D7 is open |
| Pointing out neglected projects | **2** | Needs no assistant |
| Timeline with dependencies | **2** | On iPhone a list by date first |
| Documents, templates, budget and expenses | **2** | |

### Routines

| Objective | Class | Note |
|---|---|---|
| Routines section, all recurrence rules | **1** | |
| Streaks, pauses, limits, schedule changes, corrections of the past | **1** | C1 and C1.1 |
| Statistics | **2** | |
| Routine templates | **2** | |

### Calendar and scheduling

| Objective | Class | Note |
|---|---|---|
| Work blocks, working hours, week start, conflict warnings | **1** | |
| Suggested times that you approve | **1** | |
| Apple Calendar: read, choose and hide calendars | **1** | Also shows Google calendars that are set up on the iPhone |
| Writing your own work blocks to a calendar | **1** | Only events the app created |
| Editing external events, two-way for selected calendars | **2** | The riskiest part. It needs experience with reading first |
| Direct Google access | **2** | Only if Apple Calendar is not enough. Needs a Google project and review |
| Breaks, several work periods, split work | **2** | |

### Assistant and automation

| Objective | Class | Note |
|---|---|---|
| Approval first: suggestions with reason, preview and undo | **1** | Used by suggested times |
| Sensitive tasks, hidden titles in notifications | **1** | |
| Automation rules that ask first | **2** | Decided, P2 |
| Assistant on the iPhone, with the privacy filter | **2** | Decided, P2. Apple's model needs iOS 26 or later and supported iPhones, so it can only be an extra |
| Breaking a goal into a project, advice on priorities, summaries, search in your own words | **2** | Parts of the assistant |
| Cloud model with your own key | **2** | Off by default |
| Model on your Mac | **2** | Needs a Mac at home, not a Mac app |
| Rules that act without asking | **2** | A separate approval later |

### Data and platform

| Objective | Class | Note |
|---|---|---|
| Local storage, offline use | **1** | Which database is open |
| Full export, import, backup and restore | **1** | |
| CSV export, merging of imports | **2** | |
| Reminders as notifications, with actions | **1** | |
| Light, dark, large text, VoiceOver | **1** | |
| Density | **2** | |
| Texts prepared for translation | **1** | More languages: **2** |
| Adaptive layout that uses the space of every iPhone | **1** | P3 |
| An interface made for folding phones | **4** | P3 |
| iPhone widgets, Siri and shortcuts | **2** | |
| First run, privacy statement, permission texts | **1** | |
| Error reports without tracking | **1** | You send them yourself |
| Face ID lock | **2** | |
| Keychain | **2** | Needed only with the first key or token |
| iCloud sync | **3** | Little use with one device |
| iPad layouts, sidebar, columns, several windows, dragging between windows | **3** | |
| Mac app, menu bar, inspector, installer, distribution, its sandbox settings | **3** | |
| Full table of keyboard shortcuts | **3** | Standard ones work with a keyboard on iPhone. Control by keyboard for accessibility stays **1** |
| iPad and Mac release tests, Mac sketches | **3** | |
| App Groups | **4** | Until widgets need one |
| Shared interface layer for several platforms | **4** | |
| Focus sessions with Live Activity | **1** | Moved from class 4 on 25 December 2026 |
| Free color picker, scores, resource planning | **4** | |

Phase 0 and UI-0.1 already advised against most of class 4, so nothing you asked for is lost there. **Automation and the assistant in class 2 are your decision** (P2). They remain requirements of the product. Until then only what they will connect to is kept: suggestions as data, approval, history and the sensitivity of tasks. None of their features is built.

## Risks

| Risk | Answer |
|---|---|
| **The first iOS build comes late** and shows a surprise | I1 soon, before any interface |
| **GitHub has no free Mac** | Your Mac can run the same commands. The check stays open until one of them has run it |
| **One device means one copy of your data** | Export and backup from the first usable build |
| **The first release is still large** | Use the first usable build daily, then reconsider classes 1 and 2 |
| **Free developer account** | The app must be installed again every 7 days, with an export before if in doubt |
| **iPhone-only slips into the core** | Linux tests fail if the core imports an Apple framework |

## Next steps

1. Your approval to merge the app project.
2. The speed test on your iPhone, which completes S1.
3. Whether you have a [paid developer membership](PRODUCT_PLATFORM_STRATEGY.md#still-open-your-equipment), before N3a at the latest.
