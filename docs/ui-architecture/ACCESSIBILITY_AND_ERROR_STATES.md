# Accessibility and error states

Phase UI-0, for review. Nothing here is implemented. Accessibility can only be verified with real devices and the assistive features themselves.

## Accessibility

### Every screen

| Topic | Rule |
|---|---|
| **Text size** | All text follows the system setting, up to the largest accessibility size. Rows grow, values move below their labels, and nothing is cut off |
| **Contrast** | At least 4.5:1 for text and 3:1 for icons and outlines, in light and dark. Increased Contrast makes outlines stronger and removes tinted fills |
| **Color** | Never the only sign. Each state has a shape, icon or word |
| **Touch** | At least 44 × 44 points on iPhone and iPad, 28 × 28 on Mac |
| **VoiceOver** | Every control has a name. Reading order follows the visual order. Headings can be jumped between |
| **Keyboard** | Everything works without a pointer, with a visible focus. After an action, the focus goes to the next sensible item, not to the top |
| **Voice Control** | The spoken name is the visible one |
| **Motion** | Reduce Motion replaces movement with a fade |
| **Transparency** | Reduce Transparency gives solid backgrounds |
| **Time** | Nothing important disappears on a timer. After the Undo message is gone, ⌘Z and Activity still work |
| **Language** | Texts can become 40% longer. Layouts mirror for right-to-left languages. Dates, numbers and money follow the region |

### How things are read out

| Element | Spoken |
|---|---|
| Task | "[title], high priority, due Friday, 2 of 5 subtasks done. Not completed" |
| Blocked task | "…, waiting for [task]" |
| Work block | "Work block, [task], Thursday, 10:30 to 12:00" |
| Event | "Event, [title], 9 to 10, calendar Work, read only" |
| Planned day | "[task], planned for Thursday, no time" |
| Deadline in the calendar | "Deadline, [task], Friday" |
| Suggested block | "**Suggested, not saved.** [task], Thursday, 14:00 to 15:00" |
| Routine day | "Tuesday 12 May, completed", "completed during a pause", "missed", "skipped", "paused" or "not scheduled" |
| Comparison | "Streak, from 2 to 9. Left of the limit, 20, unchanged" |
| Change in the approval | "Change, [task], priority, from medium to high. Included" |

A row is one element. Its actions (complete, schedule, move, Trash) are offered as VoiceOver actions, so swiping and dragging are never required.

### Difficult screens

| Screen | Alternative |
|---|---|
| Calendar grid | Agenda is a full replacement and becomes the default at accessibility text sizes. In the grid, VoiceOver moves by day, then by item |
| Board | Each column is a heading. "Move to…" replaces dragging |
| Timeline | A list with start, end and what each task waits for |
| Progress and statistics | The number and a sentence. Charts can be explored by VoiceOver |
| Routine marks | Different shapes, spoken words, and a legend |
| Capture chips | "Understood: scheduled for 15 May, 15:00. Remove. Change to planned day or deadline" |

## States of a screen

Every screen has these states. A screen without all of them is not finished.

| State | Rule |
|---|---|
| **Loading** | Local data should appear at once. After 0.3 s, a quiet indicator. After 5 s, what is happening and a way out. No fake rows that look like tasks |
| **Empty, new** | One sentence and one action |
| **Empty, finished** | A neutral sentence. "Nothing overdue" is simply not shown |
| **Empty through filters** | How many are hidden, and Clear filters |
| **Partly available** | Show what is there, and name what is missing: "Work calendar could not be loaded" |
| **Error** | What happened, what it means for your data, what you can do |
| **No permission** | What does not work without it, what still does, and Open Settings |
| **Read only** | Say so before you try to edit |

### Empty screens

| Screen | Text | Action |
|---|---|---|
| Today | Nothing planned for today. | Plan the day |
| Inbox | Inbox is empty. | |
| All tasks | No tasks yet. | Add a task |
| Projects | Projects group tasks that belong to one goal. | New project |
| Calendar, not connected | Showing your work blocks and deadlines. Connect a calendar to see events. | Connect |
| Routines | Routines are habits you keep, with a streak. | New routine |
| Search | No results for "[text]". | Search Archive · Create task |
| Archive | Completed tasks move here after 7 days. | |
| Trash | Trash is empty. Deleted things stay here for 30 days. | |
| Suggestions | Nothing is waiting for you. | |
| Activity | Changes will be listed here. | |

### Errors

Written without blame, codes or apologies. A code can be copied from "Details".

| Situation | Text | Actions |
|---|---|---|
| Saving failed | "This change could not be saved. It is still on screen." | Try again · Copy text |
| Storage full | "There is not enough space to save. Your existing data is safe." | Manage storage |
| Data cannot be opened | "Your data could not be opened. Nothing was changed." | Try again · Restore a backup · Export a copy |
| Data from a newer app version | "This data was made with a newer version. Update the app to open it." | Open App Store |
| One damaged item | "1 item could not be read." The rest works | Show details |
| Import with problems | "42 can be imported, 3 cannot." | Show the 3 · Import 42 · Cancel |
| Reminder will not arrive | "Notifications are off. This reminder will not appear." | Open Settings |
| Too many repeats to calculate | "This range is too long to show." | Show less |
| Schedule from old data that is not supported | "This schedule cannot be shown. Choose a new one." The history stays | Change schedule |

**"Your data is safe" is written only when the app has checked it.**

While data cannot be opened, the app does not show an empty list. That would look like loss, and new entries could end up in the wrong place.

## Offline

The app works offline, so there is no general offline banner. Only what needs the network says so, where it matters:

| Part | Offline |
|---|---|
| Tasks, projects, routines, planning, search | No difference |
| External events | Last known state: "Calendar updated 2 h ago" |
| Changes for an external calendar | Waiting, with a small mark on the block: "Not in calendar yet". Sent later, or withdrawn |
| Cloud assistant | "Needs an internet connection." Everything calculated still works |

An event missing from one update is not treated as deleted.

## Conflicts

One screen for all conflicts, reached from the affected item and from Suggestions. A conflict never blocks the rest of the app.

```
[Work block] was changed in two places
                 In this app          In [calendar]
Time             14:00–15:00          16:00–17:00
Title            [title]              [title]
Changed          today 09:12          today 10:40

Keep this one      Keep the calendar's      Decide later
```

| Conflict | Choices |
|---|---|
| **Event and work block both changed** | Keep either version. Until then, neither side is overwritten |
| **Event deleted elsewhere** | Remove the work block · Keep it without an event · Create the event again. **The task is not affected** |
| **The same item is edited in two windows** | The second to save sees both versions |
| **Suggestion based on old data** | Marked Outdated, reviewed again |
| **Import differs from existing data** | For each item, or for all: keep mine · use the imported one · keep both |
| **Two calendar connections for the same calendar** | Choose which one to use |
| **Restoring something whose project is gone** | Restore both · restore to Inbox |

"Decide later" keeps your version visible, with a mark.

## Permissions

| Permission | Asked when | Without it |
|---|---|---|
| Notifications | You add the first reminder | Reminders are kept and shown in the app, and marked as silent |
| Calendars | You tap Connect | Work blocks and deadlines still appear |
| Microphone and speech | You tap the microphone | Typing |
| Local network, for a model on your Mac | You set it up | Other assistants, or none |

Reading events requires [full calendar access](https://developer.apple.com/documentation/eventkit/ekeventstore/requestfullaccesstoevents(completion:)) in Apple's system, even if this app only reads. The explanation before the question says that the app does not change events unless you allow it for a calendar.

## Checklist for each screen, before it counts as done

1. Largest text size, in portrait and landscape
2. VoiceOver through the main task, with the screen off
3. Keyboard only, on Mac and iPad
4. Light, dark, Increased Contrast, Reduce Motion, Reduce Transparency
5. In grayscale, to find meaning carried by color alone
6. Empty, loading, error, partly available and no permission
7. One very long title, 40% longer texts, a right-to-left language
8. 10,000 invented tasks
