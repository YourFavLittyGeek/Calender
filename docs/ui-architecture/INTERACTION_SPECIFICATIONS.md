# Interaction specifications

Phase UI-0, for review. Nothing here is implemented. Words are defined in the [information architecture](PRODUCT_INFORMATION_ARCHITECTURE.md#3-words).

## Principles

1. **Every action has a visible way.** Swipes, dragging, menus and shortcuts are faster ways to do something that a button also does.
2. **Undo before asking.** What can be undone happens at once. Only what cannot, or affects more than you see, asks first.
3. **One meaning for each gesture.** Swiping right on an open task completes it, everywhere.

## Creating and editing

- **Create:** the Add button, ⌘N, or the last line of any list. All use [Capture](SCREEN_SPECIFICATIONS.md#s4-capture). A new task takes the project or day of the place where you add it.
- **Edit:** in the detail. Titles can be changed in place on Mac and with a keyboard.
- **Saving** is automatic, when you leave a field or pause typing. An invalid value stays in the field with an explanation, and the last valid value remains saved.
- **Leaving Capture** keeps the draft. It is offered again next time.

## Swipes on iPhone and iPad

| On | Swipe right | Swipe left |
|---|---|---|
| Task | **Complete** (full swipe). For a past occurrence it opens the [comparison](SCREEN_SPECIFICATIONS.md#correcting-a-past-day) | Schedule · More · Trash |
| Completed task | **Reopen** (full swipe) | Archive · Trash |
| Routine occurrence | **Complete** (full swipe) | Skip · Move |
| Task in Inbox | **Complete** (full swipe) | Day · Project · Trash |
| Item in Archive | Unarchive | Trash |
| Item in Trash | Restore | None |
| Suggestion | None | None |

- **A full swipe never deletes.** Moving to Trash takes a swipe and a tap.
- **Suggestions have no swipe,** so that nothing is approved by accident.
- Swipes can be changed in Settings later, but not to a full-swipe deletion.

## Menus

Long press or right click. The order is always: open and schedule, organize, repeat, copy and duplicate, then a separator and Archive or Trash. No menu contains permanent deletion (D4).

## Dragging

| Drag | Onto | Result |
|---|---|---|
| Task | A place in a list | New manual order. In a sorted list this is refused: "Sorted by deadline. Switch to manual order?" |
| Task | Another task, held for a moment | Becomes its subtask |
| Task | Project or category | Moves there, with its subtasks |
| Task | Board column | Changes that one value |
| Task | A time in the calendar | **Creates a work block.** Planned day and deadline are unchanged |
| Task | A day in the calendar, instead of a time | Sets the **planned day**. It reserves no time and does **not** set a deadline |
| Deadline flag | Another day | Changes the deadline and nothing else |
| Work block | Another time | Moves the block and nothing else. Snaps to 15 minutes, or 5 with ⌥ |
| Work block's end | Later or earlier | Changes the length. The estimate is unchanged |
| Event | Anywhere | Refused, "Read only", unless two-way sync applies |
| File or link | Task or project | Attaches it |

- The target shows in words what will happen, before you let go: "Schedule Thu 14:00–15:30".
- Escape, or letting go outside, cancels.
- Dropping onto something that would create a circle is refused, with the reason.
- **Everything that can be dragged can also be done by menu:** Move up, Move to…, Schedule….

## Selecting several

- **iPhone:** Select in the menu, or drag down with two fingers. **iPad and Mac:** also ⌘ click, ⇧ click and ⌘A.
- A bar shows the number and the actions: Complete · Plan for a day · Schedule · Move · Priority · Category · Trash.
- Values that differ show "Mixed" and change only if you set them.
- **⌘A selects what the list shows,** not hidden, filtered or completed items. The number makes that clear.
- **All or nothing.** If one of the changes is not possible, none is made, and the reasons are listed: "2 of 12 cannot be moved." You can leave those out and continue.
- One undo reverses the whole operation.

## Undo

- A message appears after each change that removes something from view: "Moved to Trash · Undo". It stays for 8 seconds, longer with VoiceOver, and does not disappear while it has focus.
- **⌘Z and ⇧⌘Z,** or a three-finger swipe, undo and redo step by step in the current session.
- **Later,** Activity offers Undo for a single change, if nothing has changed the same item since. Otherwise it shows both versions.
- **What cannot be undone:** what was removed from Trash after its time, and what left the app, such as a sent export. The app offers no way to change that, and says so beforehand.
- A change to an external calendar is undone by another change to that calendar, and only if the event is still as we left it.
- Undoing a completion brings back what the schedule has for that day. If that day is over, it is a correction of the past and shows the comparison first. The history keeps the completion time that was removed.

## When to ask first

| Action | Behavior |
|---|---|
| Complete, skip, archive, move to Trash (1 to 10 items) | At once, with undo. Not for past occurrences, see below |
| Move more than 10 items, or a project with its tasks, to Trash | Asks, with the numbers |
| Complete a task with open subtasks | Asks which |
| Complete a blocked task | At once, with the note "Was waiting for [task]" and undo |
| **Complete, skip, move or undo an occurrence of a past day** | Always the [comparison](SCREEN_SPECIFICATIONS.md#correcting-a-past-day) of streak and remaining limit, then confirm (D5) |
| Record, change or remove a pause on past days | [Comparison](SCREEN_SPECIFICATIONS.md#pause), then confirm |
| Change a schedule | [Preview](SCREEN_SPECIFICATIONS.md#change-the-schedule), then confirm |
| Start counting a series again | Explains what is given up, then confirm |
| Stop repeating | Asks, and says that the history stays |
| Overlap in the calendar | Warns, with "Schedule anyway" |
| Write to an external calendar for the first time | Asks once for each calendar |
| Import | Summary, then confirm |
| Approve a suggestion | [Approval sheet](AI_INTERFACE_AND_APPROVAL_FLOWS.md#approving) |
| Restore a backup | Shows what will change, makes a backup first, then confirm |
| Delete permanently | Not offered. Trash removes things after their time (D4) |

### How dialogs are written

- **Title:** the question with its object, "Move 12 items to Trash?"
- **Text:** the consequence, in one sentence.
- **Buttons:** the action as a verb. The destructive one is red and never the default. Return does not trigger it.
- There is no "Don't ask again" for destructive actions.

## Keyboard

| Shortcut | Action |
|---|---|
| ⌘N | New task |
| ⇧⌘N | New project |
| ⌥⌘N | New routine |
| ⌘K | Search and commands |
| ⌘F | Find in this list |
| ⌘1 to ⌘5 | Today, Tasks, Calendar, Projects, Routines |
| ⌘6 | Inbox |
| Return | Open or edit the selected item |
| ⌘Return | Complete or reopen |
| ⇧⌘P | Plan for a day |
| ⇧⌘D | Set the deadline |
| ⇧⌘S | Schedule |
| ⇧⌘M | Move to a project |
| ⌃1 to ⌃4 | Priority low to urgent |
| ⌘] and ⌘[ | Make a subtask, move out |
| ⌥↑ and ⌥↓ | Move in the list |
| ⌘D | Duplicate |
| ⌘⌫ | Move to Trash |
| ⌘Z and ⇧⌘Z | Undo, redo |
| ⌥⌘I | Show or hide the inspector |
| ⌘T | Go to today in the calendar |
| ⌘, | Settings |

- Shortcuts are in the Mac menu bar and in the list iPad shows when holding ⌘.
- Permanent deletion and approving all suggestions have no shortcut.
- Quick capture from any Mac app has **no shortcut until you choose one,** because common ones belong to the system or other apps.
- ⌃1 to ⌃4 can clash with switching Mac spaces, if you use those. This has to be tried on a Mac.

## Search, filter and sort

- **Find (⌘F)** narrows the current list. **Search (⌘K)** looks everywhere.
- Active filters are always visible as chips above the list, with Clear. A list never looks empty just because of a hidden filter: "No matches. 14 hidden by filters."
- Filters combine with "and". Several values of one filter combine with "or". Nothing more in the first version.
- Sorting is stable. Equal items keep their manual order. Tasks without a deadline come last when sorting by deadline.
- New tasks that do not match the current filter stay visible until you leave, with the note "Not in this filter".

## Notifications

- Actions: Complete · In 1 hour · Tomorrow. "Later" moves the **reminder**, never the deadline.
- Completing from a notification behaves as in the app. If a question is needed, such as open subtasks, the app opens.
- Sensitive items say "A task is due", without the title.

## Handling conflicts

See [Conflicts](ACCESSIBILITY_AND_ERROR_STATES.md#conflicts). The rule: show both versions, let you choose, never overwrite silently.
