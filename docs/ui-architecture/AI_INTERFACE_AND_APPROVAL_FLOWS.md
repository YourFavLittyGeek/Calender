# AI interface and approval flows

Phase UI-0, for review. **No assistant, automation or proposal exists yet,** in the code or elsewhere. The app is complete without any of this.

## Promises

1. Nothing is changed by the assistant or a rule without your approval. Rules that you approve in advance are a later, separate step.
2. You see every change before approving it: old value, new value and reason.
3. What you see is exactly what is applied. If your data has changed in the meantime, the suggestion is checked again and never applied blindly.
4. Everything applied is recorded and can be undone.
5. Nothing is sent to a cloud service unless you turned that on. Sensitive items are never sent.

## Five states, five looks

| State | Look | Words | Counts as your data |
|---|---|---|---|
| **Your data** | Normal | | Yes |
| **AI-generated draft**, still being written or edited in the assistant | `suggestion` color, dashed outline, ✦, inside the assistant only | "Draft" | No |
| **Pending suggestion** | Dashed outline, ✦ from the assistant or ⚡ from a rule | "Suggested" | **No.** Not in totals, searches, streaks or reminders |
| **Approved change** | Normal at once. For one day a small ✦ or ⚡ in the details | "Changed by suggestion, approved 14 May" | Yes |
| **Completed automated action**, under a rule approved in advance | Normal, with ⚡ in the details and an entry on Today until seen | "Done by rule [name]" · Undo | Yes |

- The difference is always outline, icon **and** word. Color only helps.
- A pending suggestion can be seen in place, such as a dashed block in the calendar. It can never be completed, dragged or edited there. Tapping it opens the approval.
- ✦ stands for a model. Suggestions calculated by ordinary rules, such as free slots, carry no ✦ and say "Calculated". The app does not call something AI that is not.

## Life of a suggestion

```mermaid
stateDiagram-v2
    [*] --> Draft: assistant is writing
    Draft --> Pending: complete and valid
    Draft --> [*]: invalid, explained to you
    [*] --> Pending: rule or scheduler
    Pending --> Applied: you approve
    Pending --> Dismissed: you dismiss
    Pending --> Expired: too late to be useful
    Pending --> Outdated: your data changed
    Outdated --> Pending: checked again, you review
    Outdated --> Dismissed
    Applied --> Undone: undo
    Applied --> [*]
    Undone --> [*]
    Dismissed --> [*]
    Expired --> [*]
```

A failure while applying changes nothing. The suggestion stays pending and says what went wrong.

## S17 Suggestions

Everything that waits for you, from the assistant, from rules and from scheduling.

```
Suggestions                                        3
⚡ Move 2 unfinished tasks to tomorrow
   Rule "Evening leftovers" · today 18:00      Review
✦ Plan for "[goal]": 1 project, 12 tasks
   Assistant · on this device · 5 min ago      Review
   Outdated: 1 task has changed since          Review
```

- Newest first, or by project. Old ones expire by themselves: a time suggestion when its time has passed, others after 14 days.
- **There is no "Approve all".** Several similar ones can be reviewed together in one sheet.
- Dismiss asks for no reason. "Don't suggest this again" is offered as a second step.
- When empty: "Nothing is waiting for you."

## Approving

```
Plan for "[goal]"                                   ✕
✦ Assistant, on this device. Because you asked:
  "Help me prepare the move in June"

12 changes · 0 deletions · nothing leaves the app

ADD
☑ ＋ Project   [title]
☑ ＋ Task      [title]          Due 3 June · 1 h
☐ ＋ Task      [title]          left out
CHANGE
☑ ～ [task]    Priority         Medium → High
               Deadline         none → 5 June
CONFLICTS
⚠ [task] at 14:00 overlaps [event]

             Dismiss      Edit      Apply 11 changes
```

**Rules**

- **One line for each change,** grouped by Add, Change, Complete, Archive, Trash. Unchanged fields are not listed. Old and new value stand side by side, or below each other when space is short.
- Each change can be left out. If others depend on it, they are left out too, and that is said.
- **Edit** opens the normal fields. Your edits are marked, and the history records that you changed them.
- The button carries the number of changes. It is never the default for Return, and is enabled only after the list has loaded completely. With more than one screen of changes, the summary at the top stays visible.
- **Anything beyond the app** has its own line and its own consent: "Creates 2 events in [calendar]".
- **Trash** is allowed in a suggestion but never preselected. **Permanent deletion can never be suggested.**
- **Planned day, scheduled time and deadline are separate lines.** A suggestion to plan a task never changes its deadline by the way.
- **A past occurrence or pause** in a suggestion shows the effect on the streak and the limit, and is never preselected.
- The reason is short and states facts: "Due in 2 days, 3 h left to do". No invented certainty, no percentages.

```mermaid
sequenceDiagram
    actor You
    participant App
    participant Source as Assistant, rule or scheduler
    Source->>App: Proposed changes
    App->>App: Check with the same rules as your own edits
    App->>You: Show each change and the reason
    You->>App: Leave out, edit, approve
    App->>App: Has anything changed since?
    alt Unchanged
        App->>App: Apply all together
        App->>You: Done, with Undo
    else Changed
        App->>You: Show what is different, ask again
    end
    App->>App: Record in Activity
```

"Apply all together" means everything or nothing. It depends on C2, not on a particular database.

## S18 Assistant

**Opens** beside Search. It knows the screen you are on, and says so: "About: project [name]". You can remove that context.

| You can ask for | You get | Works without a model |
|---|---|---|
| Create tasks from text | Suggestion with tasks | Simple entry in Capture |
| Break a goal into a project | Editable outline, then a suggestion | No. Templates help |
| Suggest priorities | Suggestion with reasons | Partly, from deadlines |
| Plan my day or week | Dashed blocks in the calendar, then a suggestion | **Yes**, calculated |
| Workload | Hours planned against hours available, by day | **Yes**, calculated |
| Overdue and neglected projects | A list | **Yes**, calculated |
| Daily or weekly summary | Text, with numbers from your data that link to the items | Numbers yes, wording no |
| Search in your own words | The filter it understood, and results | No |

- **A project outline** is shown as an indented list. You can rename, delete, reorder and add before anything becomes a suggestion. Estimates and dates are marked as guesses until you accept them.
- **Summaries** never contain a number that the app did not count itself.
- **While working:** what it is doing, and Stop. Partial answers are never applied.
- **If it does not know,** it says so. If an answer cannot be used, the app says "The answer was not usable. Nothing was changed", with Try again.
- Conversations are kept on the device and can be deleted. Deleting them does not affect the history of changes.

**When no model is available,** the button is not shown, unless something calculated can help. Settings explains what is missing: an older system, an unsupported device, or no key. The app never suggests that it has an assistant when it does not.

### Where it runs

Every answer names its source: **On this device · On your Mac · Cloud: [provider]**.

```
Send to [provider]?
3 tasks, titles and deadlines only.          Show exactly
Left out: 1 sensitive task, all notes.
        Not now        Send once        Always for summaries
```

- "Show exactly" opens the full text to be sent.
- "Always" applies to one kind of request, and can be withdrawn in Settings. It is never offered for notes or files.
- If the device's model fails, the app does **not** switch to the cloud by itself.
- Settings keeps a list of what was sent, when and where. It is stored only on the device.

### Text from others

Notes and invitations can contain instructions meant to trick a model. The interface helps in two ways: such text can lead only to a suggestion, and a suggestion based on it says so: "Based on the invitation [title]".

## S20 Automation

A rule is one sentence with three parts:

```
WHEN   a task becomes overdue
IF     priority is High or Urgent
THEN   suggest a new time
       ● Ask me every time
       ○ Do it without asking        not available yet

Try it: in the last 30 days this would have
suggested 4 changes.                            Show
```

- Triggers, conditions and actions come from fixed lists. Conditions are the filters of smart lists.
- **Try it** shows what would have happened and changes nothing. A new rule is off until you turn it on.
- Each rule shows its last run, its next check, and problems. After repeated failures it turns itself off and tells you.
- The page states a limit of iOS: "Rules are checked when the app is open or when the system allows it."
- **Never available as an action:** permanent deletion, changes to external calendars, sending anything.

**Doing it without asking** comes in a later phase. It is limited to low-risk actions: set priority, category or tag, add a reminder. It is turned on for each rule, with a summary of what the rule may do, a limit for each day, and one switch that stops all rules.

## S19 Activity

Two places with the same rows: everything (Settings), and one item (its detail).

```
TODAY
18:04  You      Completed [task]                    Undo
12:30  ⚡ Rule   Set priority of [task]              Undo
               Medium → High · rule "[name]"
09:12  ✦ You    Approved 11 of 12 changes            ›
               Assistant, on this device · 1 edited
MONDAY
20:15  You      Recorded a past pause of [routine]
               4–8 May · streak 2 → 9
08:00  Calendar Event moved: [event]     14:00 → 15:00
```

- **Each entry** holds (D9):

  | Field | Example |
  |---|---|
  | Entity | Task "[title]", and its ID |
  | Action | Priority changed |
  | Previous value | Medium |
  | New value | High |
  | Timestamp | When it was changed. For a past correction, also the day it concerns |
  | Actor | You, Assistant (with your approval) or Rule. Changes from a connected calendar are named "Calendar" |
  | Undo | Available, or why not: "Changed again since", "No longer in Trash", "Sent outside the app" |

- **A past correction** also shows the streak and what is left of the limit, before and after.
- **Kept for one year by default** (D9), adjustable in Settings. Older entries are removed; this never removes completed, skipped or missed days, which belong to the routine or task itself. The setting is independent of Trash.
- **An approved suggestion is one row** that opens to its changes: what was applied, left out and edited, with the reason given at the time.
- **Filter** by who, kind, project and period. Searchable.
- **Undo** is offered only when it is still possible. Undoing adds a row. It never removes one.
- **Sensitive items** show their title only while they exist.
- After its time in Trash, the row stays as "1 task removed from Trash", without the title and without values.

**Needs:** C2 for before and after values (G2) and undo, C9 and C10 for the rest. **None of this screen exists.** C1.1 returns an entry for each correction of the past, with the state before and after, the streak and the limit as one line of text. Separate fields, undo from an entry, other actions and storage are still missing.
