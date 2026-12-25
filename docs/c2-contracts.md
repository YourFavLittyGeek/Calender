# C2: how the app reads and changes data

**Status:** built, waiting for your approval to merge. It decides nothing about the database.

## In short

Every change, whether from you, a rule or the assistant, is a **change set**: it happens completely or not at all, it is written to the history, and it can be undone.

| Part | What it is for |
|---|---|
| `PlanningRepository` | The only way to read and write. The database you choose will stand behind it |
| `Record`, `RecordID` | The kinds of things that are stored. [C3](c3-lifecycle.md) adds Trash entries and focus sessions |
| `ChangeSet`, `Edit` | Create, update or remove, one or many together |
| `Version` | Notices when something changed since a screen read it |
| `HistoryEntry` | What, who, when, and the values before and after (D9) |
| `Proposal` | A change that waits for your approval |
| `RecordQuery`, `Page` | Lists, 50 at a time and never more than 200 |
| `changes()` | Tells screens what to read again |
| `StoreRules` | The rules, the same for every database |
| `InMemoryStore` | For tests and previews. A module of its own, because it forgets everything |

## Rules

- **All or nothing.** If one part breaks a rule, nothing is saved.
- **Stale edits are refused,** with both versions. Version numbers are never used twice, even if something is removed and created again.
- **A double tap does nothing.** The same change set cannot be applied twice.
- **No circles** among subtasks or dependencies, even if two changes arrive at once. Things in Trash count, so that restoring one is always possible.
- **Nothing in use can be removed,** and nothing can refer to something that does not exist.
- **Undo** returns the exact earlier values, several steps in a row since C3. It is refused if anything in it changed since. Undoing adds a row to the history, and that row can be undone too.
- **Deleting permanently** works only for things in Trash. It also erases their values from the history and removes proposals about them.
- **A proposal** changes nothing by itself. You can approve parts of it. It cannot be approved when it has expired, is outdated or was already decided.
- **Time** always comes from the caller. Nothing reads the clock or the time zone by itself.

## Also new

- `TaskItem.plannedDay` (D1): takes no time, never makes a task overdue. Older data without it still loads.
- `PlanningCoordinator.accept(_:for:at:)`: turns a suggested time into a work block.
- `evaluateConflicts(…moving:)`: a block no longer conflicts with itself while it is moved.

The four old repository protocols are gone. Nothing used them.

## Tests

`RepositoryContractTests` describes what any store must do. The real database will run the same tests.

25 tests are new, 196 in all. They include random changes with undo compared with a simple model, two writers at once, and pages while things change. 20 rules were broken on purpose, one at a time, and a test noticed each.

## Not included

- Completing, archiving, Trash after 30 days, blocked and ready: C3.
- Today, Inbox, search, sorting, entry rules: C4.
- How history and proposals are written to disk: S1.
- Defer date ("hidden until a day"): planned as an update after the first release.
