# Phase 0: audit, architecture and implementation plan

**Status: architecture approved 2026-12-24, with the decisions in section 11.** Audited 2026-12-24 at `main` = `0c107aa`. Section 1 describes the code before the Phase 1.2 repair.

> **Platforms and roadmap were changed on 2026-12-25:** the first release is for iPhone only. The [platform strategy](PRODUCT_PLATFORM_STRATEGY.md), the [roadmap](DEVELOPMENT_ROADMAP.md) and the [testing policy](IOS_TESTING_AND_CI_POLICY.md) replace what this plan says about iPad, Mac, testing and order. The text below is kept as the record of what was decided then.

Where this document and the older docs disagree, this one is the proposal. `architecture.md` and `domain-model.md` still describe the code as it exists, and get updated in the same commit as each change.

Contents: [1 Audit](#1-repository-and-environment-audit) · [2 Architecture](#2-architecture) · [3 Structure](#3-directory-structure) · [4 Domain model](#4-domain-model) · [5 Persistence](#5-persistence) · [6 Calendars](#6-calendar-integration) · [7 AI](#7-ai-and-automation) · [8 Security](#8-security-and-privacy) · [9 Testing](#9-testing) · [10 Roadmap](#10-roadmap) · [11 Open decisions](#11-open-decisions)

## 1. Repository and environment audit

### Repository

- It is not empty. `main` holds a working Swift package, `Packages/Core` (Domain, RecurrenceEngine, SchedulingEngine, Application), with docs and macOS CI.
- There is no Xcode project, app target, UI, persistence, calendar, notification or AI code. There are no third-party dependencies.
- `hardening/phase1-core` is one unmerged commit ahead of `main`, and its CI is red.
- **The GitHub repository is public.** Nothing secret is in the tree today.

| Branch | Linux, Swift 6.2 (this audit) | macOS CI |
|---|---|---|
| `main` | 16 of 16 pass | pass |
| `hardening/phase1-core` | 20 of 22 pass | fail (same 2 tests) |
| `hardening/phase1-core` + one-line fix, scratch copy | 22 of 22 pass | not run |

The two failures share one cause: the branch adds `startOfWeek(for:)` but never calls it. `selectedWeekdays` still counts from `calendar.startOfDay(for: startDate)`.

### Environment

| Capability | Here (Linux cloud container) |
|---|---|
| Pure Swift core: build and unit test | Yes. Swift is not preinstalled, but the swift.org toolchain works |
| SwiftUI, SwiftData, EventKit, WidgetKit, App Intents, Keychain | No, the Apple SDKs are absent |
| iOS, iPadOS or macOS builds, simulator, previews | No. Needs a Mac, or macOS runners on GitHub Actions |
| Device install, signing, real calendar permissions | No. Needs your Mac and Apple account |

The core builds on Linux only while it imports nothing beyond Foundation. That is worth protecting.

### Defects in the existing core

Each was reproduced by running code against `main`. The current tests miss all of them.

| # | Behavior | Consequence |
|---|---|---|
| D1 | All-day deadline due today is already overdue at 10:00 | False overdue alerts |
| D2 | Routine streak drops to 0 once today's time passes, before the day ends | A 3-day streak shows 0 at 10:00 |
| D3 | An occurrence moved earlier, into the queried window, is not returned | Rescheduled items vanish from Today |
| D4 | Monthly rule starting Jan 31 with anchor 15 yields Jan 15, before its start | Phantom occurrence that also uses up the limit |
| D5 | Expansion silently stops after 5,000 steps (about 13.7 years of daily) | Old routines disappear with no error |
| D6 | `.custom` ignores `customRuleKey` and behaves as "every N days" | Presents an unimplemented feature as working |
| D7 | `defaultCategories` generates new IDs on every access | Duplicate categories after relaunch or sync |
| D8 | Duration-weighted progress shows 100% with an unestimated task still open | Misleading progress |
| D9 | Decoding bypasses validation (an empty title is accepted) | Invalid data through import or sync |
| D10 | An archived task that was never completed counts as progress | Misleading progress |

Also questionable: an existing test asserts that an occurrence rescheduled onto a day with a natural occurrence *replaces* one of them. The user moved a task and lost one (see Q6).

### Model gaps found by reading

- `TaskItem` has a recurrence rule but no start date, exceptions or per-occurrence completion, so recurring tasks cannot work yet.
- Parent-task cycles are not validated.
- There are no models for expenses, project dates, calendar links, automation rules or proposals.
- There are no repositories for work blocks, reminders, categories, dependencies or calendars.
- Routine completions are bare timestamps, which break across time zones and merge badly.

## 2. Architecture

Keep the existing core and extend it. A rewrite is not justified.

```
App targets (iOS/iPadOS, macOS, widgets, intents)
   └── Features (SwiftUI) + DesignSystem
          └── Application: use cases, ports (protocols), proposals
                 ├── RecurrenceEngine, SchedulingEngine, AutomationEngine
                 └── Domain (Foundation only)

Adapters implementing Application ports, wired only in the app target:
   Persistence · CalendarEventKit · CalendarGoogle · Notifications · Security · AI
```

Rules:

1. Dependencies point inward. Domain, the engines and Application import only Foundation; CI enforces this by building them on Linux.
2. **Every write goes through an Application use case.** UI, widgets, Siri, automation and AI use the same path. It validates, saves, logs activity and refreshes reminders.
3. **Suggestions are data.** Schedulers, automation and AI return a `ChangeProposal`. Only the user's approval turns it into a use-case call.
4. Views use `@Observable` view models that receive domain values, never SwiftData objects.
5. Time, calendar and ID generation are injected, so tests are deterministic.

No Redux-style framework, event sourcing or dependency-injection library. None earns its cost in a single-user app.

## 3. Directory structure

`[exists]` marks what is present today. Other folders are created only when their phase starts.

```
App/                      Xcode project: iOS/iPadOS + macOS app
  Widgets/  Intents/
Packages/
  Core/                   [exists]
    Sources/ Domain/ RecurrenceEngine/ SchedulingEngine/ Application/   [exists]
             AutomationEngine/
  Platform/               Persistence/ CalendarEventKit/ CalendarGoogle/
                          Notifications/ Security/ AI/
  UI/                     DesignSystem/ Features/{Today,Tasks,Projects,
                          Calendar,Routines,Settings}/
docs/                     [exists]
.github/workflows/        [exists]
```

Three packages keep the Linux-testable core separate from Apple-only code. The two large core model files should be split one type per file when next edited.

## 4. Domain model

### Five concepts, never merged

| Concept | Type | Owner | Notes |
|---|---|---|---|
| Task | `TaskItem` | App | What needs doing |
| Deadline | `Deadline`, value on a task | App | When it is due; reserves no time |
| Work block | `ScheduledWorkBlock` | App | When you plan to do it; a task can have several |
| Calendar event | `CalendarEventSnapshot` | External provider | A cache, rebuilt from the provider |
| Reminder | `Reminder` | App | An alert pointing at one of the above |

### Changes to existing types

| Type | Change |
|---|---|
| `Deadline` | Store all-day deadlines as year/month/day; overdue from the end of that day (D1) |
| `TaskItem` | Add recurrence start and `cancelled` status. Archiving becomes `archivedAt` only, so it no longer erases whether the task was done (D10) |
| `Routine` | Move completions and exceptions out of arrays into their own records |
| `RecurrenceRule` | Remove `.custom` until it is real; then model it as structured parts, e.g. "last Friday" (D6) |
| `Category` | Fixed IDs for the built-in set (D7) |
| `Project` | Add start and target dates; template instantiation creates new IDs |
| Validation | One `validate()` per entity, used by initializers, decoding and use cases (D9) |

### New types

| Type | Purpose |
|---|---|
| `OccurrenceRecord` | One completed, skipped or moved occurrence of a task or routine, keyed by owner + original local day |
| `Expense` | Project spending: decimal amount, currency, date |
| `ProjectNote` | Project notes separate from the summary |
| `CalendarSource` | A provider calendar: visibility, writable, read or two-way |
| `CalendarLink` | Connects a work block to an external event, with sync state (section 6) |
| `ChangeProposal` | A pending suggestion with origin, reason, expiry and before/after values |
| `AutomationRule` | Trigger, conditions, actions |
| `UserSettings` | Working hours, week start, theme, density, dashboard layout, privacy rules |

### Invariants

- No cycles in dependencies **or** parent links; a task cannot depend on its own ancestor or descendant.
- Deletion is soft and recoverable; permanent removal is a separate, explicit step.
- Every synced record has a UUID, `createdAt`, `updatedAt` and `deletedAt`.
- Editing an old task never silently moves its work blocks or deadline.

## 5. Persistence

**Candidate: SwiftData**, not final. Phase 2 starts with a practical SwiftData and GRDB comparison covering query speed, atomic writes, migration reliability and export/import. App Group and CloudKit constraints below apply only once shown to be needed.

- SwiftData classes stay inside `Persistence`. Mappers convert to domain structs, and a `ModelActor` does the work off the main thread.
- The database lives in an App Group container from day one, because widgets need it and moving it later is a migration.
- Use `VersionedSchema` from version 1, with a stored fixture of every shipped schema to test migrations.
- **Design for CloudKit now, enable it later.** CloudKit does not support unique constraints, requires optional relationships, and requires every attribute to be optional or have a default ([Apple](https://developer.apple.com/documentation/swiftdata/syncing-model-data-across-a-persons-devices)). Uniqueness is therefore enforced in repositories. After release, treat the schema as add-only.
- Attachments are files in the container; the database holds references.
- JSON export and import ships with the first usable version. It is the user's backup and our exit route from any storage choice.

**Switch to GRDB/SQLite if** a spike at the start of Phase 2 shows any of these: a filtered query over 10,000 tasks takes more than 100 ms on a device, a migration loses data, or multi-record writes cannot be made atomic. GRDB would give SQL, full-text search and stronger migrations, but no built-in CloudKit sync and one dependency.

**Sync conflicts:** SwiftData's CloudKit mirroring resolves conflicts itself and gives little control. "No silent overwriting" therefore can't be fully guaranteed across devices with it. This needs a prototype in Phase 8, with `CKSyncEngine` as the alternative.

## 6. Calendar integration

### Providers

One `CalendarProvider` port with capability flags, and two adapters:

1. **EventKit first.** Covers iCloud, and also Google calendars already added in system settings. No server or credentials needed.
2. **Google API second, optional.** Only worthwhile for what EventKit lacks. Confirm it is still wanted after using phase 5.

The same Google calendar can arrive through both. Only one provider may own an account at a time; the app detects overlap by calendar identity and event `iCalUID`, and asks.

### Non-destructive rules

- Read-only by default. Two-way sync is enabled per calendar.
- The app edits or deletes only events it created and has a `CalendarLink` for. All others are read-only until the user edits one explicitly.
- Before writing, compare the external event with the last version we saw. If both sides changed, mark a conflict and ask.
- An event deleted externally never deletes the task or work block. The app asks whether to unlink, recreate or remove the block.
- An event missing from one fetch is not treated as deleted. Permission loss or an offline account looks the same.
- Overlaps warn and never block.

### Avoiding duplicate events

`CalendarLink` holds work block ID, provider, calendar ID, external IDs, last-seen fingerprint, state and last sync time. It is saved as "pending" *before* the external write, so a crash can be reconciled.

- **EventKit:** stamp the event URL with the work block ID. Identifiers can change, for example when an event moves calendar ([Apple](https://developer.apple.com/documentation/eventkit/ekevent/eventidentifier)), so match by identifier, then external identifier, then stamp.
- **Google:** derive the event ID from the work block ID, so a retried insert is rejected instead of duplicated. Use ETags for conditional updates.
- **Multiple devices:** when app sync is on, only one chosen device writes calendar events.

### Change detection

- EventKit says only that *something* changed; refetch the visible window and compare.
- Google uses sync tokens, and a `410` response means discard the cache and fully resync ([Google](https://developers.google.com/workspace/calendar/api/guides/sync)). The full resync must not discard links. Google's push notifications need a server, so the app polls on launch, on refresh and in background windows.

## 7. AI and automation

Nothing is implemented until Phase 7, and the app stays complete without it.

- `AssistantService` port with one method per capability (parse task, break down project, summarize, suggest priority), each returning typed results or a `ChangeProposal`. Unsupported capabilities are reported, not faked.
- **Do without AI first.** Overdue detection, workload totals, slot suggestions and basic summaries are ordinary code: free, offline and testable. Natural-language entry starts with a rule-based date parser.
- **On-device next:** Apple's Foundation Models framework, which needs OS 26 or later and works offline without cost ([Apple](https://www.apple.com/newsroom/2025/09/apples-foundation-models-framework-unlocks-new-intelligent-app-experiences/)). It also needs supported hardware, so availability is checked at runtime.
- **Cloud last:** off by default, user's own API key, one adapter per provider.

**Privacy gate:** all cloud requests pass one component that no provider can bypass. It drops sensitive items (sensitivity is inherited from project and category), sends only needed fields, shows a preview until the user trusts that action, and logs what was sent locally.

**Untrusted text:** calendar invitations and notes can contain instructions aimed at a model. Model output is only ever a proposal, checked by the same validation as user input.

**Automation:** rules are trigger, conditions and actions, all from fixed lists with no scripting. They also yield proposals. Your brief requires approval; whether a rule may be pre-approved for safe actions is Q5.

## 8. Security and privacy

- No analytics, no third-party SDKs, no app-operated server.
- API keys and OAuth tokens live in the Keychain, never in the database, logs, exports or repository.
- Google sign-in uses the system browser with PKCE and the narrowest scopes that work.
- Ask for calendar, notification and other permissions when the feature is first used, and stay usable if refused.
- iOS file protection on the database; App Sandbox and Hardened Runtime on macOS. Optional Face ID lock.
- Sensitive items hide their titles in widgets and lock-screen notifications.
- Because the repository is public: ignore signing files, `.env` and local configuration before the first Xcode commit, and never commit real data as fixtures.

## 9. Testing

| Layer | Method | Runs on |
|---|---|---|
| Domain, engines, use cases | Unit tests, in-memory repositories, fixed clock | Linux + macOS |
| Recurrence, scheduling | Added property tests: no duplicates, nothing before start, window queries agree with full expansion | Linux + macOS |
| Time zones and DST | New York, London, Kolkata, Lord Howe (30-minute DST), plus travel mid-routine | Linux + macOS |
| Persistence | Temporary stores; migration from every fixture | macOS |
| Calendar adapters | One contract suite run against a fake and each adapter; recorded Google responses | macOS |
| Real EventKit, Google | Manual checklist on a throwaway calendar | Your device |
| UI | View-model tests, a few UI tests on key flows, accessibility audit | Simulator |

Every defect in section 1 gets a failing test before its fix. CI should add a Linux job, run on all branches and later build the app targets. Reports always separate passed, failed and not tested.

## 10. Roadmap

Each phase ends with passing tests, updated docs and your review. "Phase 1" keeps its existing meaning.

| Phase | Delivers | Needs |
|---|---|---|
| **1.2 Core repair** | Land the hardening branch with its fix; fix D1–D10; model changes from section 4; Linux CI | Approval only; can be done here |
| **2 Storage + use cases** | GRDB/SwiftData spike, repositories, migrations, export/import | macOS CI |
| **3 First usable app** | Adaptive navigation, task list, subtasks, categories, projects, basic Today, themes | Mac with Xcode |
| **4 Routines + reminders** | Routines section, recurring tasks, notifications, planning and evening review | Device for notifications |
| **5 Apple Calendar** | Calendar view, visibility, slot suggestions, work-block events, conflicts | Device, calendar permission |
| **6 Rich projects + views** | Board, timeline/Gantt, budget, templates, dashboard widgets, WidgetKit, App Intents | Mac |
| **7 Automation + AI** | Rules, on-device assistant, then optional cloud | Supported hardware; API key for cloud |
| **8 Optional sync** | CloudKit, then Google API if still wanted | Paid Apple account; Google Cloud project |

Phase 3 is the first point where you can use the app daily. Real use should then reorder phases 4–8.

iOS limits an app to 64 pending local notifications, so Phase 4 schedules only the nearest ones and refills them.

## 11. Open decisions

Decided by the user on 2026-12-24 unless marked open.

| # | Question | Decision |
|---|---|---|
| Q1 | Minimum OS | iOS/iPadOS 18, macOS 15. *Changed 2026-12-25: iOS 18, iPhone only* |
| Q2 | Mac with Xcode, paid Apple Developer membership? | **Open.** Needed for Phase 3 |
| Q3 | Repository visibility | Private is recommended; the user will change it or authorize the change |
| Q4 | App name and bundle ID | Deferred to Phase 3 |
| Q5 | Pre-approved automation rules | Approve every change by default; allow pre-approved low-risk rules in a later phase, with logging and safeguards |
| Q6 | Occurrence moved onto an occupied day | Keep both |
| Q7 | Recurrence basis | Schedule |
| Q8 | Streaks | Missed days break; explicit skips do not; today is pending until the local day ends |
| Q9 | Completing a parent with open subtasks | Ask |
| Q10 | Archiving completed tasks | Seven days after completion, configurable |
| Q11 | Budget currency | One per project |

### Main risks

1. **UI cannot be verified from the cloud environment.** CI can prove it compiles and passes simulator tests, not that it feels right.
2. **Calendar sync** is the likeliest source of user harm, hence read-only defaults and ownership rules.
3. **SwiftData** limits at scale and in conflict handling. Contained by the repository boundary, export and spike.
4. **Google OAuth** apps left in "Testing" status reportedly get refresh tokens that expire after 7 days. Google's current policy and verification rules must be checked before Phase 8.
5. **Scope.** The brief is several apps' worth of features. The roadmap puts a usable app before breadth.

### Not verified in this audit

Anything needing Apple SDKs, real calendars or Google credentials; which capabilities a free Apple account allows (CloudKit in particular); and the performance figures in section 5, which are targets, not measurements.
