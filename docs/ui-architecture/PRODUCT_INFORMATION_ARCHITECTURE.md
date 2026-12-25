# Product information architecture

Phase UI-0, for review. **This is a specification. No interface exists yet.**

It is based on `main` at `2bed3ae`. Where it relies on Phase C1, it uses `phase-c1/data-shapes` at `e1393cc` with the corrections in `phase-c1.1/policy-corrections`. Both are **provisional until you approve them**.

**Updated in Phase UI-0.1** for your decisions D1, D4, D5, D9 and D11. What was asked, proposed and decided is in the [decision register](OPEN_DECISIONS_AND_RISKS.md#decided).

| Document | Answers |
|---|---|
| This one | What exists, what each word means, where everything lives |
| [Screens](SCREEN_SPECIFICATIONS.md) | What each screen contains and does |
| [Interactions](INTERACTION_SPECIFICATIONS.md) | How editing, dragging, undo and confirming work |
| [Responsive layouts](RESPONSIVE_LAYOUTS.md) | How each screen changes between iPhone, iPad and Mac |
| [Design system](DESIGN_SYSTEM.md) | Type, color, spacing and components |
| [AI and approval](AI_INTERFACE_AND_APPROVAL_FLOWS.md) | How suggestions are shown, approved and recorded |
| [Accessibility and states](ACCESSIBILITY_AND_ERROR_STATES.md) | Accessibility, empty, loading, error and offline states |
| [Roadmap](UI_IMPLEMENTATION_ROADMAP.md) | The order of building it |
| [Decisions and risks](OPEN_DECISIONS_AND_RISKS.md) | What you need to decide |

## 1. Principles

1. **Capture first, organize later.** Adding a task takes a title and nothing else.
2. **One place for each thing.** A task is edited in one screen, wherever you opened it from.
3. **Calm by default.** Show what needs attention. Everything else is one step away.
4. **Nothing changes without you.** Suggestions look different from your data until you approve them.
5. **Everything can be undone,** except permanent deletion, which always asks.
6. **Native.** Standard Apple navigation, controls and gestures, with our own rows, blocks and cards.

## 2. Audit

### What the domain layer already has

"Core" means tested logic on `main`. "C1" means it exists only on the C1 branch. Neither means that you can use it: there are no screens, no storage and no use cases.

| Area | Core | C1 | Only a requirement |
|---|---|---|---|
| Tasks | Title, notes, four priorities, deadline (hard or soft, with or without a time), estimate, any depth of subtasks, dependencies without cycles, completing, archiving | Completing one occurrence, stopping a series | Trash, duplicate, templates, bulk edit, tags, "waiting for", cancelled |
| Projects | Status, five progress methods, a budget amount, a `isTemplate` flag, milestones | Milestone days, archiving that keeps completion | Start and target dates, expenses, notes and documents, templates that work, timeline |
| Routines | Recurrence, skipped and moved days, streaks | Schedule history, pauses, undo, monthly positions, limits per series, previews | Completion rate, best streak, templates |
| Calendar | Working hours, free slots, conflicts | All-day events by day | Reading real calendars, calendar list, linking, sync |
| Reminders | Data type only | | Delivery, planning, a screen |
| History | Entry type only | Entries for past pauses, and with C1.1 for every past correction | Everything else |
| Search, views, dashboard | | | All of it |
| Assistant, automation | | | All of it |

### Missing concepts that affect the interface

Ordered by how much they block. Numbers starting with D refer to [open decisions](OPEN_DECISIONS_AND_RISKS.md).

| # | Missing | Why the interface needs it |
|---|---|---|
| G1 | **A planned day without a time** | "I'll do this on Thursday" can today only be a deadline, which is untrue, or a timed work block, which is too precise. Morning planning depends on this. **Approved (D1), not in the data yet** |
| G2 | **Before and after values in the history** | `ActivityLogEntry` holds one line of text. The interface cannot show exactly what changed, or offer undo later. What an entry should hold is decided (D9), not in the data yet |
| G3 | **A proposal type** | Approval screens need the change, its reason, origin, expiry and state |
| G4 | **Linking an event to a task** | Only a work block can point at an event. A task cannot |
| G5 | **Calendars themselves** | An event has a `calendarSourceID`, but nothing holds that calendar's name, color, account or visibility |
| G6 | **Project dates** | No project timeline without a start and target date |
| G7 | **Reminders for work blocks** | A reminder can point at a task, deadline, routine or event, but not at a work block |
| G8 | **Tags and saved filters** | Needed for smart lists and automation conditions |
| G9 | **Sensitivity of projects and categories** | Exists only on tasks, so a sensitive project cannot be kept from an assistant as a whole |
| G10 | **More than one work period a day** | No lunch break in the working hours |
| G11 | **Two colors for each color** | One stored value cannot be readable in both light and dark. See [design system](DESIGN_SYSTEM.md#colors) |

### Conflicting terminology

| Conflict | Resolution in the interface |
|---|---|
| "Routines" is both a section and a built-in **category** | Keep the section. Propose removing the category, or renaming it "Habits" (D6) |
| A repeating task and a routine look the same in the data | Two purposes, see the table below |
| `exceptions` in the code also holds completions | Never shown. The interface says Completed, Skipped or Moved |
| `onHold` projects and paused routines | "On hold" only for projects, "Paused" only for routines and repeating tasks |
| "Archived" once meant "completed" in the older project type | C1 separates them, and so do the screens |
| "Suggestion", "proposal", "suggested slot" | Always **Suggestion** in the interface. `ChangeProposal` is its name in the code |
| The Research category uses the magnifying glass, and Administrative the folder | Both already mean something else. New icons are proposed in the design system |

### Workflows that would be too complicated

| Problem | Simplification |
|---|---|
| Seven separate task "views" | One task list with a **layout** (list, board, calendar, timeline) and a **grouping**. Priority and Deadline are ready-made groupings |
| Completed, Archived and Trash as three places for "gone" | Completed tasks stay at the bottom of their list for seven days. After that they are in Archive. Trash is only for deleted things |
| Morning planning, evening review, weekly review and Inbox processing as four tools | One step-by-step screen with four sets of steps |
| Separate dialogs for automation, assistant and scheduling proposals | One Suggestions screen and one approval sheet |
| A free dashboard grid beside Today | Today **is** the dashboard. Its sections can be shown, hidden and reordered, with two sizes on wide screens |

### States with no planned interface before this document

Blocked and ready tasks, a hard deadline, a sensitive task, a paused day that was completed anyway (it counts, D5), a schedule that changes tomorrow, a series that used up its limit, an event that failed to sync, a refused permission, and a record from a newer version of the app. Each now has a place in [Screens](SCREEN_SPECIFICATIONS.md) or [States](ACCESSIBILITY_AND_ERROR_STATES.md).

## 3. Words

The interface uses exactly these words.

### Things

| Word | Meaning | It is not |
|---|---|---|
| **Task** | Something to do | An event |
| **Subtask** | A task inside another one | A checklist line without its own details |
| **Planned day** | The day you intend to work on a task | A deadline, or reserved time |
| **Deadline** | By when a task must be done | Time reserved for it |
| **Work block** | Time you reserved to work: the task's **scheduled time** | A deadline, or an event someone else sees |
| **Event** | An entry in an Apple or Google calendar | A task |
| **Reminder** | An alert about one of the above | A thing with its own checkbox |
| **Routine** | A habit you keep, with a streak | A repeating task |
| **Repeating task** | A chore that comes back, such as rent. No streak is shown | A routine |
| **Suggestion** | A change that waits for your approval | Your data |

### Planned day, scheduled time and deadline

Three independent facts about a task (D1). It can have any combination of them, and **changing one never changes another**.

| | Planned day | Scheduled time | Deadline |
|---|---|---|---|
| Question | On which day do I want to do it? | When exactly will I work on it? | By when must it be done? |
| Holds | A day, never a time | A start and an end, as a work block. A task can have several. An estimate suggests the length | A day, with or without a time. Hard or soft |
| In the calendar | **Takes no time.** Listed beside the day as "Planned, no time" | A block in the hours | A flag, without height |
| Makes times busy | No | Yes | No |
| When it has passed | Nothing is wrong. The row says "Planned Tue" in neutral text, and the evening review asks about it | The block stays where it was. The task is still open | **Overdue.** The only one that can be |
| In Today | To do | Schedule | Overdue, To do or Coming up |

Example: a report is due on Friday, planned for Wednesday, and has a work block on Wednesday from 10:00 to 11:30. Moving the block to Thursday changes neither the planned day nor the deadline. The app points out that the block is no longer on the planned day.

### Actions

These are never mixed, in words, icons or colors.

| Action | Applies to | Effect | Where it goes | Way back |
|---|---|---|---|---|
| **Complete** | Task, occurrence, milestone, project | It is done | Stays, struck through | Reopen or Undo |
| **Skip** | One occurrence | Not this time. Keeps the streak, uses one of a limit | Stays in the history | Undo |
| **Pause** | Routine, repeating task | No occurrences for a while. Neutral for streaks and limits. What is completed anyway counts for both | Stays, marked Paused | Resume |
| **Put on hold** | Project | Not working on it now. Tasks remain | "On hold" group | Make active |
| **Stop repeating** | Routine, repeating task | No more occurrences. History stays | Routine: "Stopped" group. Task: an ordinary open task | Choose a new schedule |
| **Archive** | Finished task, any project | Out of the way, whether or not it was completed | Archive | Unarchive |
| **Move to Trash** | Anything you made | Deleted, for now | Trash, for 30 days by default | Restore |
| **Permanent deletion** | What has been in Trash for that long | Gone. Done by the app, never by a button (D4) | Nowhere | **None**, except from a [backup](SCREEN_SPECIFICATIONS.md#trash-and-backups) |

## 4. Where everything lives

### Primary and secondary

The five primary sections are decided (D11).

| Section | Level | Reason |
|---|---|---|
| **Today** | Primary | Opened many times a day |
| **Tasks** | Primary | Holds the Inbox, all lists and smart lists |
| **Calendar** | Primary | Planning time |
| **Projects** | Primary | A main part of the product |
| **Routines** | Primary | You asked for a dedicated section |
| **Inbox** | Part of Tasks, with [quick access](#reaching-the-inbox) from elsewhere | Used in short bursts. The capture button is always there without opening it |
| **Search** | Button on every main screen, and a shortcut | Needed everywhere, so not a place of its own |
| **Suggestions** | Card on Today. Sidebar row on iPad and Mac, with a count | Empty most of the time |
| **Assistant** | Button beside Search, opens a panel | Works on what you are looking at |
| **Archive, Trash** | Bottom of Tasks and of the sidebar | Rarely used |
| **Settings** | Button on Today. The standard Settings window on Mac | Rarely used |

Apple advises [five or fewer default tabs](https://developer.apple.com/design/human-interface-guidelines/tab-bars) and no "More" tab. Five are used, which leaves no room for growth. New sections must go inside an existing one.

### Reaching the Inbox

The Inbox is not a primary section, so it must be reachable without looking for it.

| Where | Access |
|---|---|
| **Tasks, compact width** | First and largest row, above all lists, with the number of items. Always there, also when empty |
| **Today** | "Inbox · 3" below the header, only when something is in it. One tap opens it |
| **After capturing** | "Added to Inbox · Show" |
| **iPad and Mac** | A sidebar row of its own, directly below Today, with the number. It stays there when Tasks is collapsed |
| **Keyboard** | ⌘6 from anywhere |
| **Planning and weekly review** | A step of its own |

From any main screen it is at most two taps away.

### Site map

```mermaid
flowchart TD
    App[App]
    App --> Today
    App --> Tasks
    App --> Calendar
    App --> Projects
    App --> Routines
    Today --> Plan[Planning and review]
    Today -.->|when not empty| Inbox
    Today --> Sugg[Suggestions]
    Today --> Settings
    Tasks --> Inbox
    Tasks --> Lists[Upcoming, All tasks, smart lists, categories]
    Tasks --> Archive
    Tasks --> Trash
    Lists --> Detail[Task detail]
    Inbox --> Detail
    Calendar --> Slot[Schedule a task]
    Calendar --> Detail
    Projects --> Project[Project page]
    Project --> Detail
    Routines --> Routine[Routine page]
    Settings --> Auto[Automation]
    Settings --> Activity
    Anywhere([From any screen]) -.-> Capture
    Anywhere -.-> Search
    Anywhere -.-> Assistant
```

### iPhone

- A tab bar at the bottom: **Today, Tasks, Calendar, Projects, Routines**.
- A round **Add** button above the tab bar, on every main screen. It opens Capture.
- Each tab remembers where you were. Tapping the active tab returns to its start.
- On wide iPhone displays the system may move these controls to the side. Standard components do this without our help.

### iPad

A sidebar with a list and a detail column. When the window is narrow, it becomes the iPhone layout. In a wide window, the user can switch the sidebar to a tab bar at the top, as in Apple's own apps.

### Mac

A permanent sidebar, the content, and an inspector that can be hidden. Everything is also in the menu bar. Several windows can be open.

### Sidebar on iPad and Mac

```
Today
Inbox                    3
Calendar
Routines
Suggestions              2     only when there are any
─ Tasks
    Upcoming
    All tasks
    [smart lists]
─ Projects
    [active projects, each with a progress ring]
─ Categories                   collapsed at first
─ Library
    Archive
    Trash
```

- No more than two levels, as Apple [advises for iPad](https://developer.apple.com/design/human-interface-guidelines/sidebars).
- Sections can be collapsed. Projects and smart lists can be reordered.
- Only Inbox and Suggestions show a number. An overdue count appears inside Today, not as a permanent red badge.

### Links from outside

Widgets, notifications, Siri and links open a specific item in its normal place, with a way back. If it was deleted, the app says so and offers Trash.

## 5. How work flows

```mermaid
flowchart LR
    Idea --> Capture --> Inbox
    Inbox -->|project, category or date| Organized[Organized task]
    Organized -->|choose a day| Planned
    Organized -->|reserve time| Block[Work block]
    Planned --> Block
    Block --> Work[Do it]
    Planned --> Work
    Work --> Done[Completed]
    Done -->|seven days| Archive
    Work -->|not finished| Review[Evening review]
    Review -->|you decide| Planned
```

"Planned" means that the task has a planned day (D1). It reserves no time. A task can also go straight from organized to a work block. The deadline is separate from all of this.

## 6. Requirements and where they are met

Screens are numbered S1 to S21 in [Screens](SCREEN_SPECIFICATIONS.md). "Exists" is about logic only.

| Requirement | Screen | Logic |
|---|---|---|
| Independent and project tasks | S5, S6, S8 | Core |
| Four priorities | S5, S6 | Core |
| Categories and custom categories | S5, S16 | Partly |
| Nested subtasks | S6 | Core |
| Deadline separate from work time | S6, S9, S10 | Core |
| Duration estimates | S4, S6 | Core |
| Dependencies | S6, S8 | Core |
| Several reminders | S6, S12 | Type only |
| Archiving after seven days | S5, S14, S16 | Designed |
| Completed tasks at the bottom, struck through | S5 | Not yet |
| Overdue stays visible | S1, S5 | Core detects it |
| Ask before rescheduling unfinished tasks | S2, S17 | Designed |
| Ask about open subtasks | S6 | Designed |
| Milestones and progress | S8 | Core, C1 |
| Project timeline | S5, S8 | Not yet |
| Project notes and documents | S8 | Partly |
| Templates | S7, S8 | Flag only |
| Budget and expenses | S8 | Budget only |
| Activity history | S8, S19 | Type only |
| List, board, calendar, timeline, priority, project, deadline views | S5, S8, S9 | Not yet |
| Routines section, all recurrence rules | S11, S12 | Core, C1 |
| Pauses, schedule changes, streaks, limits | S12 | Core, C1 |
| Routine statistics | S12 | Not yet |
| Today with tasks, timeline, priorities, deadlines | S1 | Not yet |
| Customizable dashboard | S1 | Not yet |
| Morning planning, evening review | S2 | Not yet |
| Workload | S1, S2, S9 | Not yet |
| Suggested slots with approval | S10, S17 | Partly |
| Apple and Google calendars, hidden calendars | S9, S16 | Not yet |
| Events from tasks, conflict warnings | S9, S10 | Conflicts in Core |
| Selective two-way sync | S9, S16 | Designed |
| Working hours, week start | S16 | Core |
| Quick capture, natural language, voice | S3, S4 | Not yet |
| Search and filters | S13, S5 | Not yet |
| Trash and permanent deletion | S15 | Designed |
| Light, dark, manual theme, density | S16 | Not yet |
| Swipe actions, bulk edit, undo | S5 | Not yet |
| Assistant, project breakdown, summaries | S17, S18 | Not yet |
| Automation rules | S20 | Not yet |
| Privacy rules for AI | S16, S18 | Partly |
| Import, export, backup | S16 | Not yet |
| Widgets, Siri | [Roadmap](UI_IMPLEMENTATION_ROADMAP.md), after the main app | Not yet |

Your brief for this phase did not mention templates, automation, import and export, or first run. They come from earlier requirements or are needed to use the app, so they have a place here.
