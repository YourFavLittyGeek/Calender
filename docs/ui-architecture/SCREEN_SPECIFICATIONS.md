# Screen specifications

Phase UI-0, for review. Nothing here is implemented. Sketches show structure, and text in [brackets] stands for your data.

Each screen lists what it **needs** that does not exist yet. C2 to C10 are the logic phases in the [roadmap](UI_IMPLEMENTATION_ROADMAP.md); G and D numbers are [gaps](PRODUCT_INFORMATION_ARCHITECTURE.md#missing-concepts-that-affect-the-interface) and [decisions](OPEN_DECISIONS_AND_RISKS.md). Every screen also needs C2 and storage.

| | Screen | | Screen | | Screen |
|---|---|---|---|---|---|
| S1 | Today | S8 | Project | S15 | Trash |
| S2 | Planning and review | S9 | Calendar | S16 | Settings |
| S3 | Inbox | S10 | Schedule a task | S17 | Suggestions |
| S4 | Capture | S11 | Routines | S18 | Assistant |
| S5 | Task lists | S12 | Routine | S19 | Activity |
| S6 | Task detail | S13 | Search | S20 | Automation |
| S7 | Projects | S14 | Archive | S21 | First run |

## S1 Today

**Purpose:** what matters now, and whether the day still fits.

```
Thursday, 14 May                         🔍  ✦  ⚙
4 h 30 min planned · 2 h free          ▓▓▓▓▓▓▓░░░

⚠ OVERDUE · 2                              Review
○ [task]                     ⚑ Tuesday
○ !! [task]                  ⚑ Yesterday

┌ ✦ 2 suggestions are waiting ───────────  › ┐

SCHEDULE
09:00  ▏[event]                       Work calendar
10:30  ■ [work block]                      1 h 30 min
12:00  ─ ─ now ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
18:00  ◎ [routine]

TO DO · NO TIME YET
○ !  [task]          30 min   Schedule
○ [task]                     ⚑ Today

COMING UP
○ [task]                     ⚑ Saturday
TOMORROW UNTIL 12:00
08:00  ◎ [routine]
```

| Section | Shows | Order |
|---|---|---|
| Workload | Planned time against the working time left today. "1 h over" when it does not fit | |
| Overdue | Open tasks and occurrences past their deadline. Always visible until resolved, cannot be hidden | Hard deadlines, then oldest |
| Suggestions | A card, only when something waits | |
| Schedule | Events, work blocks and routines with a time | Time |
| To do | Due today or planned for today, without a work block | Priority, then manual |
| Coming up | Deadlines in the next seven days | Day |
| Tomorrow | The rest of the next 24 hours | Time |
| Done today | Collapsed count, struck through when opened | Latest first |

**Rules**

- Today covers **now until the same time tomorrow**, plus everything overdue and due today. The part after midnight has its own heading, so "today" is never unclear.
- A task appears once. If it is overdue and has a work block, the row is in Overdue and the block in Schedule, and each points to the other.
- A repeating task or routine shows one row for each occurrence. Its checkbox completes only that occurrence.
- Workload counts work blocks, plus estimates of tasks for today without a block. Tasks without an estimate are counted separately: "3 without an estimate". They are never assumed to take a certain time.
- Events marked busy reduce the free time.

**Priorities:** the three most important tasks can be starred during planning. They stand at the top of To do. This is an order for today, not a change of priority (D2).

**Actions:** complete, schedule, open, reorder To do, start planning or review, customize sections.

**Customize:** show, hide and reorder sections, except Overdue. On iPad and Mac each section is half or full width. Saved for each kind of device.

**Needs:** C3, C4, C7. Planned for a day: G1/D1. Without it, To do contains only tasks due today.

## S2 Planning and review

One step-by-step screen. Each step can be skipped and left at any time. **Every choice is applied when you make it,** and can be undone. Nothing is preselected.

| Set | Steps |
|---|---|
| **Morning planning** | 1 Calendar for today · 2 Overdue and unfinished · 3 Choose tasks for today · 4 Does it fit? Give tasks a time, or leave them without |
| **Evening review** | 1 What you completed · 2 Unfinished, each with a decision · 3 Routines still open · 4 A look at tomorrow |
| **Weekly review** | 1 Inbox · 2 Projects without a next task, or with no activity for 14 days · 3 Next week's deadlines · 4 Summary |
| **Inbox** | One task at a time, see S3 |

**An unfinished task** offers: Tomorrow · Another day · Schedule · Keep without a day · Move to Trash. Its deadline is not touched. If you pick a day after the deadline, the screen says so and offers to change it separately.

**Start:** a card on Today from the time you set. It never opens by itself. A notification is optional and off by default.

**Needs:** C7, D1, D3 for the times.

## S3 Inbox

**Purpose:** new things that have not been organized.

- **Contains** open tasks without project, category, deadline, planned day or work block. As soon as one is set, the task leaves the Inbox. A short message names where it went, with Undo.
- **Quick row:** Project · Category · Date · Trash, below the selected task.
- **Process:** shows one task at a time, large, with the same choices plus Skip. A counter shows how many are left.
- **Order:** newest first. Subtasks stay with their parent.
- **Empty:** "Inbox is empty." No illustration and no praise.

**Needs:** C3, C4.

## S4 Capture

**Purpose:** save a thought in a few seconds, from anywhere.

```
┌──────────────────────────────────────────────┐
│ Call the dentist tomorrow 3pm for 20 min !!  │
│                                              │
│ Understood:                                  │
│ [⚑ Due 15 May, 15:00 ×] [⏱ 20 min ×] [!! ×] │
│                                              │
│ 📁 Inbox   ⚑   ⏱   !   ≡              🎤  Add │
└──────────────────────────────────────────────┘
```

- **Typing:** only a title is required. Return saves and stays open for the next one. Escape or swiping down closes. Unsaved text is kept as a draft.
- **Natural language:** done by fixed rules on the device, not by AI. Recognized parts are highlighted and appear as chips. Removing a chip puts the words back into the title. **What the chips say is what gets saved.**
- **Ambiguity:** a time alone could mean a deadline or a work block. Capture always makes a deadline, and the chip can be switched to a work block. An unclear date such as "3/4" follows the region of the device and is shown written out.
- **Marks:** `#project`, `@category`, `!` to `!!!` for medium, high and urgent. Lists of matches appear while typing. An unknown name is never created silently: "Create project [name]?"
- **Several lines** pasted: "Add 5 tasks?" with a list, or keep as one task with notes.
- **Defaults:** opened from a project or a day, that project or day is already a chip.
- **Assistant:** "✦ Improve with assistant" appears only if one is set up, and gives a suggestion to approve.

**Voice**

```mermaid
stateDiagram-v2
    [*] --> Ready
    Ready --> AskPermission: first use
    AskPermission --> Listening: allowed
    AskPermission --> Typing: refused
    Ready --> Listening: tap microphone
    Listening --> Review: stop, or silence
    Listening --> Typing: cannot hear or not supported
    Review --> Saved: Add
    Review --> Listening: record again
    Review --> Typing: edit
    Typing --> Saved: Add
    Saved --> [*]
```

- The spoken text appears live and goes through the same rules as typed text. It is **never saved without a look and a tap** on Add.
- Speech stays on the device. If the language is not available offline, the app says so instead of using a server. The recording is not kept.

**From outside later:** share sheet, menu bar on Mac, widget, Siri. All use this logic.

**Needs:** C3, C4 for the rules, a real microphone for voice.

## S5 Task lists

Used for Upcoming, All tasks, every category, smart list and project. One screen with options, not seven screens.

| Option | Choices |
|---|---|
| **Layout** | List · Board · Calendar · Timeline |
| **Group by** | Nothing · Priority · Deadline · Status · Project · Category · Day |
| **Sort by** | Manual · Priority · Deadline · Created · Title |
| **Filter** | Priority, category, project, tag, deadline, blocked, estimate, sensitive |
| **Show** | Completed, subtasks |

**Priority** and **Deadline** are ready-made choices at the top of All tasks. Each list remembers its options. "Save as smart list" keeps a filter under a name.

**Row**

```
○  !!  [title]                                   ⚑ Fri
       ■ Thu 10:30 · ⏱ 1 h · ⛓ Waiting for 1 · 2 of 5
```

- First line: checkbox, priority if high or urgent, title, deadline. Second line, if there is anything: work block, estimate, blocked, subtasks, project or category if the list is not already about it.
- **Completed** tasks move to the bottom of their group, struck through and dimmed, after a short pause so that the row does not jump away under your finger. They stay for seven days, then go to Archive.
- **Blocked** tasks show what they wait for. They can still be completed. A note says what they were waiting for, with undo.
- Subtasks are collapsed, with a count. Opening them shows up to three levels. Deeper ones open in the task.

**Layouts**

| Layout | Details |
|---|---|
| **List** | Rows as above. Add a task at the end of any group |
| **Board** | Columns come from the grouping: status, priority, category or project. Status has exactly To do, In progress and Completed. Dragging to another column changes that value and nothing else. "Blocked" is a mark, not a column |
| **Calendar** | A month with the deadlines and work blocks of this list only. For everything, use S9 |
| **Timeline** | Bars from the first work block or start to the deadline. Tasks without either are listed below as "No dates", not placed by guess |

**Needs:** C3, C4. Tags: G8. Timeline: C5.

## S6 Task detail

**Purpose:** everything about one task. Changes are saved as you make them. There is no Save button, and undo covers each change.

```
‹ [project]                                    ⋯
○  [Title of the task]
[Notes]

WHEN
⚑ Deadline       Fri 15 May · hard           ×
■ Work blocks    Thu 10:30–12:00             ›
                 + Schedule
⏱ Estimate       2 h · 1 h 30 min scheduled
🔁 Repeat         Never
🔔 Reminders      1 day before the deadline   +

ORGANIZE
Priority  Low · Medium · High · Urgent
Project   [name]          Category  [name]

SUBTASKS  2 of 5                               +
○ [subtask]                                 1 ›

DEPENDENCIES
Waits for    ○ [task]                          ×
Blocks       ○ [task]

ATTACHMENTS · ACTIVITY · Created 3 May
```

**Rules**

- **Deadline, work block and reminder are three separate rows** with their own icons. Changing one never changes another. If a work block ends after the deadline, the row says so.
- **Hard deadline** is a switch below the date: "Cannot move. Suggestions will never plan past it."
- **Completing with open subtasks** asks: Complete all · Complete only this one · Cancel. The number is in the question.
- **Dependencies** are added by search. A choice that would create a circle is disabled, and says why.
- **Repeat:** the menu changes to Complete this time · Skip this time · Move this time · Stop repeating. The header names the occurrence: "Thu 14 May". Completing the whole task is not offered while it repeats.
- **Sensitive** is a switch in the menu. Such a task shows a lock, is hidden in widgets and notifications, and is never sent to a cloud model.
- **Moving a parent to another project** moves its subtasks with it, and says so.

**Menu:** Duplicate · Move · Convert to project · Save as template · Mark as sensitive · Archive (if completed) · Move to Trash.

**Needs:** C3. Repeating tasks: C1. Attachments: C8.

## S7 Projects

- **Groups:** Active · On hold · Completed. Templates have their own button.
- **Row:** color, icon, title, progress ring with a number, next milestone or deadline, and a note when it needs attention: "2 overdue", "No next task", "Target date passed".
- **New project:** a title, then optionally a category, a color or a template. Assistant help is offered only if set up.
- **Actions:** open, reorder, put on hold, complete, archive, move to Trash.
- **Completing a project with open tasks** asks: Complete the project and leave the tasks open · Review the tasks · Cancel. Tasks are never completed in bulk without being named.
- **Archiving** keeps the project's status. An active project can be archived without being called completed.

**Needs:** C3, C5. Status separate from archive: C1.

## S8 Project

One page with a header and tabs: **Overview · Tasks · Timeline · Notes · Budget · Activity**. Budget appears only once a budget or expense is added.

| Tab | Contents |
|---|---|
| **Overview** | Goal, progress and how it is calculated, next three tasks, milestones, target date, attention notes |
| **Tasks** | S5 limited to this project, grouped by milestone or as you like (milestone grouping: D7) |
| **Timeline** | Milestones as diamonds, tasks as bars, dependencies as lines, today as a vertical line |
| **Notes** | Written notes, files and links. Newest first, or pinned |
| **Budget** | Budget, spent and left, then expenses with date, amount, note and receipt |
| **Activity** | S19 limited to this project |

**Progress** always names its method: "62% · by estimated time". When the method cannot give an honest answer, it says why: "3 tasks have no estimate". Methods: task count, priority, estimated time, milestones, or set by hand.

**Timeline**

- Drag a bar to move its dates, or an end to change one. **A task that others wait for shows the effect first:** "Moves 3 later tasks". You choose Move all · Only this one · Cancel.
- Zoom: weeks, months, quarters. Tasks without dates are listed beneath.
- A list with the same information is always available, because a chart alone is not accessible.
- On iPhone, the timeline is a list by date. The chart opens in landscape.

**Budget:** one currency for a project. Amounts are exact, and "over budget" is written in words as well as color.

**Needs:** C5, G6. Milestone days: C1. Files: C8.

## S9 Calendar

**Layouts:** Day · Week · Month · Agenda. The choice is remembered. "Today" returns to now.

| Layout | Shows |
|---|---|
| **Day, Week** | Hours, with work hours lighter. All-day events and deadlines in a strip on top. A line for now |
| **Month** | Up to three items a day, then "+4". Selecting a day lists it |
| **Agenda** | A list by day. The default with very large text |

**What is what** is never left to color. The [design system](DESIGN_SYSTEM.md#five-things-that-must-never-look-alike) defines the shapes: events are outlined, work blocks are filled with a checkbox, deadlines are flags without height, and suggestions are dashed.

**Calendars:** a panel lists accounts and calendars with a color, a visibility switch and "Read only" or "Two-way". Hiding a calendar hides it here. A second choice decides whether it still counts as busy.

**Scheduling:** drag a task from the "To schedule" tray, or tap an empty time and choose a task. This creates a **work block** and does not change the deadline.

**Overlaps** warn and never block:

```
⚠ Overlaps [event], 14:00–15:00
   Schedule anyway      Find another time      Cancel
```

**Event details** are read-only, with three actions: Create task from event · Link to task · Open in Calendar. A linked event shows its task, and the task shows the event. Deleting one never deletes the other.

**Editing your own blocks in an external calendar** needs two-way sync, enabled for each calendar. If the event was also changed elsewhere, see [conflicts](ACCESSIBILITY_AND_ERROR_STATES.md#conflicts).

**Needs:** N5 for real calendars, G4, G5. Before that, the calendar works with work blocks, deadlines and occurrences only, and says that no calendar is connected.

## S10 Schedule a task

Opened from any task. It shows free slots and never books one by itself.

```
Schedule "[task]"                      ⏱ 1 h 30 min
Suggested times
◌ Today 15:00–16:30       Before the deadline
◌ Tomorrow 09:00–10:30    Longest free time
◌ Friday 13:00–14:30      ⚠ After the deadline
Choose another time…
☐ Also add to calendar: [calendar]
                                  Schedule
```

- Each time has its reason in a few words. If none fits: "No free 1 h 30 min before Friday. Split the task, shorten it, or choose a time yourself."
- "Also add to calendar" is off, and shown only if a calendar allows writing.
- If there is no estimate, it asks for a length first and offers to save it as the estimate.

**Needs:** C7. Slot search exists, but does not consider deadlines, reasons or splitting.

## S11 Routines

```
TODAY
◎ [routine]        18:00          12 days   Done
◎ [routine]        any time     paused until 20 May

THIS WEEK      M  T  W  T  F  S  S
[routine]      ●  ●  ◐  ○  ·  ·  ·
[routine]      ●  –  ●  ○
```

- **Groups:** Today · This week · All · Paused · Stopped.
- **Marks:** ● completed · – skipped · ✕ missed · ‖ paused · ○ open today · · not planned. The marks differ in shape. A legend and spoken labels explain them.
- Today's open occurrence is "open", never "missed", until the day is over.
- The streak shows only at three or more, so that a new or restarted routine is not greeted with a zero.
- **Actions:** complete, skip, open, new routine, from template.

## S12 Routine

| Part | Contents |
|---|---|
| **Header** | Title, category, schedule in words ("Every Monday and Thursday at 18:00"), current streak |
| **Now** | Complete · Skip · Move for the current occurrence, or the pause and when it ends |
| **History** | A month with the marks of S11. Tapping a day shows what happened and allows a correction |
| **Statistics** | Completion rate and best streak for 30 days, 90 days and a year. Skipped and paused days are left out, and the text says so |
| **Schedule** | The current schedule, any planned change, pauses, earlier schedules |
| **Reminders** | Several, at a time or before the occurrence |

### Change the schedule

```
New schedule      Every Tuesday, 18:00
Begins            ● Tomorrow, Tue 19 May
                  ○ Another day…

You already completed today, so today keeps the
old schedule. The new one begins tomorrow.

Next: 19 May, 26 May, 2 June
Streak: 12, unchanged
                    Cancel      Change schedule
```

- The reason for the start day is always written out. There are three texts: today was completed, today is still open and will be replaced, a later day was chosen.
- Earlier days are not selectable, with the note "Past days keep their schedule".
- If another change is already planned, it is named, and replacing it is a separate choice.
- **With a limit,** the sheet shows the whole series: "10 in total · 6 completed · 4 left". Missed, skipped and paused ones are listed if there are any. "Start counting again" is a separate button with its own explanation: the history and streak stay, and what is left of the old limit is given up.

### Pause

```
Pause from   [Today]       until   [I resume it]
The streak of 12 stays as it is.
                          Cancel       Pause
```

**For past days,** the button is "Review change", and a second step compares:

```
Pause 4–8 May, recorded afterwards
                         Now        After
Streak                    2           9
Missed                    3           0
Completed days           17          17   unchanged
This is recorded in the activity history.
                    Cancel    Record past pause
```

If completed days fall inside the pause, the text says that they remain completed but no longer count toward the streak.

**Resume** is one tap. Correcting a past pause uses the same comparison.

**Stop** is in the menu, below a separator: "No more occurrences from today. The history stays." To remove a routine with its history, use Move to Trash.

**Needs:** C1 for schedules, pauses, limits and comparison. C6 for statistics. The two C1 questions still open change some of this wording (D5).

## S13 Search

- One field for tasks, subtasks, projects, routines, notes and events. Results are grouped by type, best first, with the match highlighted.
- Before typing: recent searches and recently opened items.
- **Filters** as chips: type, project, category, priority, date. Archive and Trash are left out, and a line at the end says how many matches they hold.
- On Mac and with a keyboard, the same field also runs commands ("New routine", "Go to Archive"). Destructive commands are not offered there.
- **No results:** offers to search the Archive, remove filters, or create a task with that title.
- Asking in your own words needs the assistant, and shows the filter it understood, so that you can correct it.

**Needs:** C4.

## S14 Archive

- **Two parts:** Tasks and Projects. Tasks has a switch for "Completed, not archived yet".
- Grouped by month of completion, newest first. Searchable.
- Each item says why it is here: "Completed 3 May" or "Archived without being completed".
- **Actions:** unarchive, reopen, move to Trash. Unarchive does not reopen. Reopen asks which project to use if the old one is gone.
- Header: "Completed tasks are archived after 7 days", with a link to the setting.

**Needs:** C3.

## S15 Trash

- Grouped by deletion. Things deleted together are shown and restored together: "[task] and 4 subtasks".
- Each says how many days are left. The proposal is **30 days** (D4).
- **Restore** returns an item to its old place. If its project is also in Trash, it offers both or "Restore to Inbox".
- **Delete permanently** exists only here, for selected items or all. It names the number and says that it cannot be undone. It has no swipe gesture, no shortcut, and is never the highlighted button.
- What is removed automatically is recorded in Activity by count and date, without the content.
- External events are never here. This app does not delete them.

**Needs:** C3, D4.

## S16 Settings

| Group | Contents |
|---|---|
| **General** | Week start, working hours for each weekday, default estimate, archive after, planning and review times |
| **Appearance** | System, light or dark. Density. Tab or sidebar order where possible |
| **Organization** | Categories: name, color, icon, order. Templates. Smart lists |
| **Calendars** | Accounts, visible calendars, counts as busy, two-way for each, where work blocks go |
| **Notifications** | What may notify, quiet hours, hide sensitive titles |
| **Assistant and privacy** | S18, what may be sent, what was sent |
| **Automation** | S20 |
| **Data** | Export, import, backups, storage used, activity |
| **About** | Version, licenses, help |

- **Deleting a category in use** asks where its tasks should go. Built-in ones can be hidden, not deleted.
- **Export** warns that the file is readable by anyone who has it, sensitive tasks included.
- **Import** shows a summary first: new, changed, conflicting and rejected. Nothing changes before you confirm.

## S17 Suggestions, S18 Assistant, S19 Activity, S20 Automation

Specified in [AI and approval](AI_INTERFACE_AND_APPROVAL_FLOWS.md).

## S21 First run

1. One sentence about the app, and Start. No account and no tour.
2. The app opens on an empty Today, with the capture field ready.
3. Working hours, calendars and notifications are asked **when first needed**, never all at once. Before the system question, one screen says what it is for and offers "Not now".

No sample tasks are added to your data. "Restore from a backup or export" is available at the start.
