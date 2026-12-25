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

Inbox · 3                                       ›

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
○ [task]                     ☼ Planned Tue

COMING UP
○ [task]                     ⚑ Saturday
TOMORROW UNTIL 12:00
08:00  ◎ [routine]
```

| Section | Shows | Order |
|---|---|---|
| Workload | Planned time against the working time left today. "1 h over" when it does not fit | |
| Inbox | Number of items. Only when there are any | |
| Overdue | Open tasks and occurrences past their **deadline**. A passed planned day or work block never puts anything here. Always visible until resolved, cannot be hidden | Hard deadlines, then oldest |
| Suggestions | A card, only when something waits | |
| Schedule | Events, work blocks and routines with a time | Time |
| To do | Due today, or planned for today or an earlier day, without a work block today. An earlier planned day is named in neutral text | Priority, then manual |
| Coming up | Deadlines in the next seven days | Day |
| Tomorrow | The rest of the next 24 hours | Time |
| Done today | Collapsed count, struck through when opened | Latest first |

**Rules**

- Today covers **now until the same time tomorrow**, plus everything overdue and due today. The part after midnight has its own heading, so "today" is never unclear.
- A task appears once. If it is overdue and has a work block, the row is in Overdue and the block in Schedule, and each points to the other.
- A repeating task or routine shows one row for each occurrence. Its checkbox completes only that occurrence.
- Workload counts work blocks, plus estimates of tasks for today without a block. This does not reserve time: free slots depend only on work blocks and events. Tasks without an estimate are counted separately: "3 without an estimate". They are never assumed to take a certain time.
- Events marked busy reduce the free time.

**Priorities:** the three most important tasks can be starred during planning. They stand at the top of To do. This is an order for today, not a change of priority (D2).

**Occurrences of a past day** in Overdue need the [comparison](#correcting-a-past-day) before they are completed or skipped.

**Actions:** complete, plan for a day, schedule, open, reorder To do, start planning or review, customize sections.

**Customize:** show, hide and reorder sections, except Overdue. On iPad and Mac each section is half or full width. Saved for each kind of device.

**Needs:** C3, C4, C7. The planned day is approved (D1) but not in the data yet (G1). Until then, To do contains only tasks due today.

## S2 Planning and review

One step-by-step screen. Each step can be skipped and left at any time. **Every choice is applied when you make it,** and can be undone. Nothing is preselected.

| Set | Steps |
|---|---|
| **Morning planning** | 1 Calendar for today · 2 Overdue and unfinished · 3 Choose tasks for today · 4 Does it fit? Give tasks a time, or leave them without |
| **Evening review** | 1 What you completed · 2 Unfinished, each with a decision · 3 Routines still open · 4 A look at tomorrow |
| **Weekly review** | 1 Inbox · 2 Projects without a next task, or with no activity for 14 days · 3 Next week's deadlines · 4 Summary |
| **Inbox** | One task at a time, see S3 |

**An unfinished task** offers: Tomorrow · Another day · Schedule · Keep without a day · Move to Trash. The first two change the **planned day**, and Schedule creates a work block. Its deadline is not touched. If you pick a day after the deadline, the screen says so and offers to change it separately.

**Start:** a card on Today from the time you set. It never opens by itself. A notification is optional and off by default.

**Needs:** C7, the planned day (G1), D3 for the times.

## S3 Inbox

**Purpose:** new things that have not been organized.

- **Contains** open tasks without project, category, deadline, planned day or work block. As soon as one is set, the task leaves the Inbox. A short message names where it went, with Undo.
- **Reached** from Tasks, Today, the sidebar and ⌘6, see [quick access](PRODUCT_INFORMATION_ARCHITECTURE.md#reaching-the-inbox) (D11).
- **Quick row:** Project · Category · Day · Trash, below the selected task. "Day" sets the planned day: Today, Tomorrow, another day. Its menu also has Schedule and Deadline.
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
│ [■ 15 May, 15:00 ×] [⏱ 20 min ×] [!! ×]     │
│                                              │
│ 📁 Inbox  ☼  ■  ⚑  ⏱  !  ≡            🎤  Add │
└──────────────────────────────────────────────┘
```

- **Typing:** only a title is required. Return saves and stays open for the next one. Escape or swiping down closes. Unsaved text is kept as a draft.
- **Natural language:** done by fixed rules on the device, not by AI. Recognized parts are highlighted and appear as chips. Removing a chip puts the words back into the title. **What the chips say is what gets saved.**
- **Which of the three dates:**

  | Typed | Chip |
  |---|---|
  | A day: "tomorrow", "on Friday" | ☼ Planned day |
  | A day or today with a time: "tomorrow 3pm" | ■ Scheduled time. Without a length it uses the default estimate from Settings, and the chip shows it |
  | "by", "due", "until", "deadline": "by Friday" | ⚑ Deadline |

  Tapping a chip switches between the three. One phrase never sets two of them. This replaces the first proposal, where a date always became a deadline.
- **Unclear dates:** a date such as "3/4" follows the region of the device and is shown written out.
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
| **Group by** | Nothing · Priority · Planned day · Deadline · Status · Project · Category |
| **Sort by** | Manual · Priority · Planned day · Deadline · Created · Title |
| **Filter** | Priority, category, project, tag, planned day, scheduled or not, deadline, blocked, estimate, sensitive |
| **Show** | Completed, subtasks |

**Priority** and **Deadline** are ready-made choices at the top of All tasks. Each list remembers its options. "Save as smart list" keeps a filter under a name.

**Row**

```
○  !!  [title]                                   ⚑ Fri
       ■ Thu 10:30 · ⏱ 1 h · ⛓ Waiting for 1 · 2 of 5
```

- First line: checkbox, priority if high or urgent, title, deadline. Second line, if there is anything: next work block or else the planned day (☼ Thu), estimate, blocked, subtasks, project or category if the list is not already about it.
- **Completed** tasks move to the bottom of their group, struck through and dimmed, after a short pause so that the row does not jump away under your finger. They stay for seven days, then go to Archive.
- **Blocked** tasks show what they wait for. They can still be completed. A note says what they were waiting for, with undo.
- Subtasks are collapsed, with a count. Opening them shows up to three levels. Deeper ones open in the task.

**Layouts**

| Layout | Details |
|---|---|
| **List** | Rows as above. Add a task at the end of any group |
| **Board** | Columns come from the grouping: status, priority, category or project. Status has exactly To do, In progress and Completed. Dragging to another column changes that value and nothing else. "Blocked" is a mark, not a column |
| **Calendar** | A month with the planned days, work blocks and deadlines of this list only, each with its own sign. For everything, use S9 |
| **Timeline** | Bars from the first work block or start to the deadline. Tasks without either are listed below as "No dates", not placed by guess |

**Needs:** C3, C4. Tags: G8. Timeline: C5.

## S6 Task detail

**Purpose:** everything about one task. Changes are saved as you make them. There is no Save button, and undo covers each change.

```
‹ [project]                                    ⋯
○  [Title of the task]
[Notes]

WHEN
☼ Planned day    Wed 13 May                  ×
■ Scheduled      Thu 10:30–12:00             ›
                 + Schedule
⚑ Deadline       Fri 15 May · hard           ×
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

- **Planned day, scheduled time, deadline and reminder are separate rows** with their own icons. Changing one never changes another ([what each means](PRODUCT_INFORMATION_ARCHITECTURE.md#planned-day-scheduled-time-and-deadline)).
- **Notes, not errors:** "Block ends after the deadline", "Planned after the deadline", "Scheduled on another day than planned". Nothing is corrected by itself.
- **Only a passed deadline** turns a task overdue.
- **Hard deadline** is a switch below the date: "Cannot move. Suggestions will never plan past it."
- **Completing with open subtasks** asks: Complete all · Complete only this one · Cancel. The number is in the question.
- **Dependencies** are added by search. A choice that would create a circle is disabled, and says why.
- **Repeat:** the menu changes to Complete this time · Skip this time · Move this time · Stop repeating. The header names the occurrence: "Thu 14 May". For a past occurrence, each of these shows the [comparison](#correcting-a-past-day) first. Completing the whole task is not offered while it repeats.
- **Sensitive** is a switch in the menu. Such a task shows a lock, is hidden in widgets and notifications, and is never sent to a cloud model.
- **Moving a parent to another project** moves its subtasks with it, and says so.

**Menu:** Duplicate · Move · Convert to project · Save as template · Mark as sensitive · Archive (if completed) · Move to Trash.

**Needs:** C3. Planned day: G1. Repeating tasks: C1. Attachments: C8.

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
| **Day, Week** | Hours, with work hours lighter. All-day events and deadlines in a strip on top. Tasks planned for the day without a time are a count in the strip, "3 planned", that opens the tray. A line for now |
| **Month** | Up to three items a day, then "+4". Selecting a day lists it |
| **Agenda** | A list by day. The default with very large text |

**What is what** is never left to color. The [design system](DESIGN_SYSTEM.md#six-things-that-must-never-look-alike) defines the shapes: events are outlined, work blocks are filled with a checkbox, deadlines are flags without height, and suggestions are dashed.

**Calendars:** a panel lists accounts and calendars with a color, a visibility switch and "Read only" or "Two-way". Hiding a calendar hides it here. A second choice decides whether it still counts as busy.

**Planned tasks** never appear in the hours and never make a time busy. The "To schedule" tray lists those of the selected day first, then others.

**Scheduling:** drag a task from the tray, or tap an empty time and choose a task. This creates a **work block** and changes neither the planned day nor the deadline. Dropping a task on a day instead of a time sets its **planned day**.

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
◌ Tomorrow 09:00–10:30    On its planned day
◌ Friday 13:00–14:30      ⚠ After the deadline
Choose another time…
☐ Also add to calendar: [calendar]
                                  Schedule
```

- The planned day comes first if it has room. It is a wish, so other days are offered too. A hard deadline is never passed.
- Each time has its reason in a few words. If none fits: "No free 1 h 30 min before Friday. Split the task, shorten it, or choose a time yourself."
- "Also add to calendar" is off, and shown only if a calendar allows writing.
- If there is no estimate, it asks for a length first and offers to save it as the estimate.

**Needs:** C7. Slot search exists, but does not consider planned days, deadlines, reasons or splitting.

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
- **Marks** differ in shape, not only in color. A legend and spoken labels explain them:

  | Mark | State | Streak | Uses one of a limit |
  |---|---|---|---|
  | ● | Completed | Adds one | Yes |
  | ◉ | Completed during a pause | Adds one | Yes |
  | ✕ | Missed | Ends it | Yes |
  | – | Skipped | No effect | Yes |
  | ‖ | Paused, not completed | No effect | **No** |
  | ○ | Open today | None yet | Not yet |
  | · | Not scheduled | No effect | No |

  These are the rules of C1.1 (D5). The interface never calculates them itself.
- Today's open occurrence is "open", never "missed", until the day is over.
- The streak shows only at three or more, so that a new or restarted routine is not greeted with a zero.
- **Actions:** complete, skip, open, new routine, from template.

## S12 Routine

| Part | Contents |
|---|---|
| **Header** | Title, category, schedule in words ("Every Monday and Thursday at 18:00"), current streak |
| **Now** | Complete · Skip · Move for the current occurrence, or the pause and when it ends |
| **History** | A month with the marks of S11. Tapping a day shows what happened and allows a [correction](#correcting-a-past-day) |
| **Statistics** | Completion rate and best streak for 30 days, 90 days and a year. Skipped days and paused days without a completion are left out, and the text says so |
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
- **With a limit,** the sheet shows the whole series: "10 in total · 4 completed · 2 missed · 1 skipped · 3 left". Paused days are listed apart, "2 paused, not counted", because they use nothing. Missed, skipped and paused appear only if there are any. "Start counting again" is a separate button with its own explanation: the history and streak stay, and what is left of the old limit is given up.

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
Left of 40               20          23
Completed days           17          17   unchanged
This is recorded in the activity history.
                    Cancel    Record past pause
```

The line about the limit appears only if there is one. If completed days fall inside the pause, the text says: "2 completed days are in this pause. They stay completed and still count."

**While paused,** Complete stays available: "Paused until 20 May · Complete anyway". Skip is not offered, because nothing is expected.

**Resume** is one tap. Changing the days of a past pause, ending it earlier or removing it uses the same comparison, and names the old and the new days.

### Correcting a past day

For completing, skipping, moving or undoing an occurrence before today. The same sheet opens from the history, from Overdue in Today and from a repeating task.

```
Tuesday 5 May · missed
● Completed     done at [5 May, 18:00]
– Skipped

                         Now        After
Streak                    2           9
Left of 40               20          20   unchanged
Recorded today in the activity history.
                    Cancel    Correct this day
```

- **Always a second step,** also when nothing changes in the numbers. A tap on a past day alone changes nothing.
- "Done at" begins with the scheduled time of that day. It can be changed, but not to the future. An existing completion time is never rewritten; undoing it first is a correction of its own.
- Only this occurrence changes. It keeps its day and its schedule.
- **Refused, with the reason and without any change:** a day without an occurrence, or a completion beyond the limit: "All 10 are used."
- Several past days at once show one sheet with the combined effect.

**Stop** is in the menu, below a separator: "No more occurrences from today. The history stays." To remove a routine with its history, use Move to Trash.

**Needs:** C1 and C1.1 for schedules, pauses, limits, corrections and comparison. C1.1 prepares one correction at a time, so correcting several days at once still needs work. C6 for statistics.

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
- **Kept for 30 days by default** (D4), adjustable in Settings. Each deletion says how many days are left, and can be restored until then.
- **Restore** returns an item to its old place. If its project is also in Trash, it offers both or "Restore to Inbox".
- **Permanent deletion happens only after that time,** by the app itself. There is no "Delete permanently" and no "Empty Trash". The first proposal had both; your decision replaces them.
- **Changing the setting:** a longer time applies to everything in Trash. A shorter one applies only to what is deleted from then on, so that no change of a setting deletes anything early. Settings says so.
- If the app was not opened for a while, expired things are removed at the next start. Never earlier.
- What is removed automatically is recorded in Activity by count and date, without the content.
- External events are never here. This app does not delete them.

### Trash and backups

| Situation | Behavior |
|---|---|
| **A backup is made** | It includes Trash, with the day of each deletion. Settings says so |
| **Something is deleted permanently** | It is gone from the app, but remains in older backups until those are deleted. The app never edits a backup |
| **A backup is restored** | Everything returns as it was then. Things deleted since come back as active, because the backup does not know of the deletion. The summary gives the number before you confirm |
| **It contains Trash that would have expired by now** | It comes back in Trash, and its time starts again on the day of restoring. Restoring a backup never deletes anything at once |
| **Before restoring** | The app first makes a backup of the current state, so that restoring can be reversed |

Backups are not built yet (C8). These are rules for that phase.

**Needs:** C3. Backups: C8.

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
| **Data** | Export, import, backups, storage used, activity. **Keep deleted things for:** 30 days by default. **Keep activity for:** one year by default |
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
