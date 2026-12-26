# C4: Today, Inbox, lists, search and typed entries

**Status:** merged. Builds on [C3](c3-lifecycle.md).

Three parts, all in `Application`: `PlanningLists` reads, `EntryParser` understands typed text, and `PlanningActions.add` saves it.

## Today

| Section | Contains |
|---|---|
| Overdue | Tasks past their deadline: hard ones first, then the oldest. Also missed days of a repeating task |
| Schedule | The whole day by time: events, work blocks, routines, repeating tasks |
| To do | Due today, or planned for today or earlier, without a work block today |
| Coming up | Deadlines in the next seven days that are not listed above |
| Tomorrow | From midnight until the same time tomorrow |
| Done | Tasks completed today |

- A passed planned day is never overdue.
- **Workload** is the time planned against the working time left. Tasks without an estimate are counted, not guessed.
- If one item cannot be calculated, the rest still appears, and the item is named in `unreadable`.

## Inbox

Open tasks without project, category, deadline, planned day, work block or repetition. Newest first.

## Lists and search

- Sort by six fields, group by six, and filter by twelve. A list says how many tasks its filter hides.
- Search needs every word, ignores case and accents, and shows the best match first. It counts matches in Archive and Trash without mixing them in.

## Typed entries

Fixed rules on the device, no AI, **English only** (D12 is open).

| Typed | Becomes |
|---|---|
| `Call mum tomorrow` | Planned day |
| `Dentist friday 3pm for 20 min !!` | Work block, 20 minutes, high priority |
| `Tax by 20 May` | Deadline |
| `Paint #home @household` | Project and category |
| `Buy milk +errands +home` | Tags (several; `#`/`@` were taken — see [tags.md](tags.md)) |

- When in doubt, words stay in the title: "at 3" could be morning or afternoon.
- Removing a chip puts its words back. A chip can be changed between planned day, scheduled time and deadline.
- An unknown project or category is never created silently.
- Several entries are saved together, with one undo.

## My choices where nothing was decided

1. **A missed routine is not overdue.** It ends the streak. A missed day of a repeating task, such as rent, is overdue.
2. **Overdue tasks count in the workload,** or a day would look freer than it is.
3. **"Friday" typed on a Friday** means the next one. "Next Friday" is the Friday of next week.
4. **A time alone** means the next time the clock shows it.

## Tests

24 tests are new, 242 in all. 26 rules were broken on purpose, and a test noticed each. Two thousand random word mixtures show that no typed word is ever lost.

**Speed** is now measured with the real database, in [S1](s1-storage.md#speed-with-10000-open-tasks). When this phase was built it was not proven: with 10,000 tasks a list takes about seven seconds here. Nearly all of it is the store for tests, which sorts everything again for each page. 

## Not included

- Choosing the three most important tasks (D2), and planning and review: C7.
- Saved filters and voice: later, as planned.
