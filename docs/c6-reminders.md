# C6, first half: which reminder comes next

**Status:** built on the branch, not merged. Logic only: nothing appears on the iPhone until the app asks for permission and hands these to iOS (N4).

`ReminderPlanner.next` reads the stored data and returns the nearest notifications. iOS accepts at most 64 at a time, so the app asks for 60, replaces the ones it handed over before, and asks again **after every change, when the time zone changes, and before `coveredUntil`**.

## What a reminder counts from

| Reminder of | Counts from |
|---|---|
| A task | Each of its work blocks. If it repeats, also each occurrence |
| A deadline | The deadline |
| A routine | Each occurrence, at its new time if it was moved |
| An event | Its start |

A reminder can also have a date and time of its own.

- **Nothing** for what is completed, skipped, paused, archived or in Trash. After undo or restoring, reminders are back.
- **Days without a time,** such as a deadline "Friday", count from 9:00.
- **Whole days keep the time on the clock:** a day before 9:00 is 9:00, also when the clocks change. Hours are exact hours.
- **Sensitive tasks** come without a title. The app shows a neutral text.
- **Two reminders** of the same thing at the same moment are one notification.
- **Usual reminders:** the app can pass one offset for all deadlines, and whether routines remind. They apply to what has no reminder of its own. A reminder that is switched off silences a single item.
- A repetition that this version cannot calculate is named in `unreadable`, not hidden.

## Later

`remindLater` moves only the reminder, never the deadline or the occurrence. The usual reminder of the next day stays. For a routine or repeating task, it stays silent if the occurrence is completed or skipped before then.

## My choices where nothing was decided

- 9:00 for days without a time.
- A task with a reminder "10 minutes before" but without a work block or repetition has nothing to count from, so nothing appears. The screen should say so.
- A reminder at a fixed time does not replace the usual ones.

## Tests

14 tests, each on the simple store and on the database. One creates random tasks, routines and reminders in three time zones around a change of the clocks, and checks that every later plan is exactly what is left of the earlier one. Eight deliberate mistakes in the code were all noticed.

## Not included

Permission, delivery and buttons on notifications (N4), quiet hours, the daily planning and review reminder, routine statistics (second half of C6).
