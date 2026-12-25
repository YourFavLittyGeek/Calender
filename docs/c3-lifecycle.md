# C3: what you can do with tasks, projects and focus

**Status:** built, waiting for your approval to merge. Builds on the [C2 contracts](c2-contracts.md).

`PlanningActions` holds every action. Screens, automation and approved suggestions all use it, so a rule exists only once. Each action happens completely or not at all, and one undo reverses all of it. Several steps can be undone one after another.

## Rules

| Action | What happens |
|---|---|
| **Complete** with open subtasks | Nothing yet. The app gets the list and asks: all, or only this one |
| **Complete** a blocked task | Allowed. The app learns what it was waiting for and can say so |
| **Complete** a repeating task | Only one day at a time. A past day needs the comparison first |
| **Change several** | If one cannot be changed, none is. Each reason is named |
| **Blocked or ready** | Blocked by open tasks only. Completed ones and those in Trash do not block |
| **Move** | Subtasks and work blocks go along. A subtask moved alone leaves its parent |
| **Reorder** | Within its list |
| **Archive** by itself | Seven days after completing, as a whole: a task waits until all its subtasks are old enough. An open one is never hidden |
| **Archive** by hand | Refused if something in it is open |

## Trash

- A deletion is one entry. What was deleted together comes back together.
- A task takes its subtasks and work blocks along. A project also takes its tasks, archived ones too, and its milestones. A category leaves its tasks where they are.
- If the project of a restored task is in Trash too, the app asks: restore both, or put the task in the Inbox. A milestone cannot be restored without its project.
- After 30 days, things are removed for good, with their values in the history. Never earlier.
- **Changing the time:** a longer one applies to everything in Trash, a shorter one only to later deletions.

## Focus

A session has a length, pauses and more time on request. It can belong to a task. Only one is active at a time. Everything is calculated from the moments it started and paused, so it stays right while the app is closed. The Live Activity and the notification come with the app.

## For the app to call at start

`archiveFinished` and `removeExpiredTrash`. Both return nothing if there was nothing to do.

## Tests

22 tests are new, 218 in all. Random sequences of actions are undone step by step and must end exactly where they began. 21 rules were broken on purpose, and a test noticed each. For two of them, a test had to be added first.

**These tests found a flaw in C2:** only the latest step could be undone, not several in a row. It is fixed here. Nothing could be lost: the undo was refused.

## Not included

- Duplicating a task: planned as an update after the first release.
- Project dates and asking about open tasks when a project is completed: C5.
- Today, Inbox, search, entry rules: C4.
