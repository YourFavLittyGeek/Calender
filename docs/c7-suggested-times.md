# C7: suggested times

**Status:** built on the branch, not merged. Logic only, no screen uses it yet.

`PlanningLists.suggestTimes(for:)` offers up to three free times for a task, each with a reason. Nothing is saved until one is chosen. `PlanningActions.schedule` then saves a work block, and changes neither the planned day nor the deadline. One undo removes it.

## Rules

- **Free** means within the working hours and without a busy event, a work block, or a routine or repeating task that has an estimate. Work blocks of completed tasks no longer take time.
- **Order:** the planned day first, then other days by time. Different days are offered before a second time on the same day.
- **A hard deadline is never passed.** After another deadline, times come last and are marked `afterDeadline`.
- **Dependencies:** not before the last work block of a task that this one waits for.
- **How far:** two weeks, or up to the planned day if that is later.
- **Length:** what the work blocks leave of the estimate. If they already cover it, the whole estimate. The app can also pass a length.
- **Begins** on a quarter hour if it fits, otherwise as early as the gap allows.

## If there is nothing to offer

| `problem` | What the screen should do |
|---|---|
| `needsDuration` | Ask for a length and offer to save it as the estimate (`savesEstimate`) |
| `needsWorkingHours` | Offer to set them |
| `hardDeadlinePassed` | Say so |
| `noRoom(longest:until:)` | "No free 1 h 30 min before Friday." The longest free time helps to split or shorten the task |
| `notOpen` | The task is completed, archived or in Trash |

`isPlannedDayFull` says that the planned day has no room, so that a screen can explain why it is missing.

If something else has taken the time in the meantime, `schedule` saves nothing and names what overlaps. The app can then ask, and schedule anyway.

## Tests

15 tests, each on the simple store and on the database. One compares 60 random calendars, around both changes of the clocks, with trying every five minutes. Of twelve deliberate mistakes in the code, two went unnoticed at first; each has a test now.

## Not included

Splitting a task into several blocks, breaks, times outside the working hours, and moving existing blocks.
