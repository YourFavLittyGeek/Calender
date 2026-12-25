# Open decisions and risks

Phase UI-0, updated in UI-0.1 with your decisions of 25 December 2026. For what is still open, the specification follows the recommendation. Nothing is implemented.

## Decided

| # | Question in UI-0 | Proposed in UI-0 | Your decision, 25 December 2026 | Where |
|---|---|---|---|---|
| **D1** | Can a task be planned for a day without a time? | Yes. An optional day that is not a deadline and never makes a task overdue. Otherwise morning planning could only create timed blocks | **Approved.** Planned day, scheduled time and deadline are three independent concepts | [Meaning](PRODUCT_INFORMATION_ARCHITECTURE.md#planned-day-scheduled-time-and-deadline), S1 to S6, S9, S10 |
| **D4** | How long do deleted things stay in Trash? | 30 days, adjustable, including "never". Also deleting permanently by hand | **30 days by default, adjustable.** Recoverable until then, and **permanent deletion only after that time** | [S15](SCREEN_SPECIFICATIONS.md#s15-trash) |
| **D5** | Limits, streaks and past days, see below | | **Decided,** see below | [S11](SCREEN_SPECIFICATIONS.md#s11-routines), [S12](SCREEN_SPECIFICATIONS.md#s12-routine) |
| **D9** | How long is the activity history kept? | One year, adjustable, independent of Trash | **One year by default, adjustable.** The fields of an entry are named | [S19](AI_INTERFACE_AND_APPROVAL_FLOWS.md#s19-activity) |
| **D11** | Five tabs, with the Inbox inside Tasks? | Yes. The alternative was Inbox as a tab, with Routines or Projects moved into Tasks | **Approved:** Today, Tasks, Calendar, Projects, Routines. The Inbox needs prominent, quick access | [Inbox](PRODUCT_INFORMATION_ARCHITECTURE.md#reaching-the-inbox) |

**D5 in detail**

| Question in UI-0 | C1 before | Your decision |
|---|---|---|
| 1. Do missed, skipped and paused days use up a limit? | All three did | Missed and skipped do. **Paused ones do not,** unless they were completed |
| 2. Does a day completed during a pause count toward the streak? | No | **Yes,** and toward the limit |
| 3. Should changing a **single** past day show its effect and be recorded? | It did neither. UI-0 recommended yes | **Yes.** Streak and remaining limit are shown, and you confirm |

C1.1 implements these three rules in the core. The interface does not exist.

### What changed because of the decisions

These follow from your decisions, but you did not state them. Tell me if one is wrong.

1. **Capture:** a day alone now becomes a planned day, and a day with a time a work block. In UI-0 both became a deadline. Only words such as "by" and "due" make one now.
2. **No "Delete permanently" and no "Empty Trash".** UI-0 had both. The consequence: something private cannot be removed at once, only after its time in Trash.
3. **A shorter Trash time applies only to later deletions.** Otherwise changing a setting would delete things early.
4. **Restoring a backup** restarts the time of expired things in Trash instead of deleting them at once.
5. **A passed planned day** stays in To do with neutral text, so that the task is not forgotten.

## Still open

### Needed before building the screens

| # | Question | Recommendation |
|---|---|---|
| **D2** | Choose up to three most important tasks for today? | Yes, but only as an order for the day. Possible now that D1 is approved |
| **D3** | When should planning and review be offered? | From 07:00 and 18:00, adjustable. A card, not a notification |
| **D6** | The built-in category "Routines" has the same name as the section | Remove it before anything is stored. Routines can use every other category |
| **D7** | Can a task belong to a milestone? | Yes. The data has no such link yet, and progress by milestones means little without it |
| **D8** | Fixed palette of nine colors, or any color? | Fixed. Free colors cannot guarantee readable text |
| **D10** | A "Cancelled" status for tasks? | Not in the first version. Trash and Archive cover it. Phase 0 planned it, so this would change that plan |
| **D12** | Which language does the app start in? | English, with texts prepared for translation. Entry rules such as "tomorrow" need work for each language |

### Can wait

Actions without asking (after N7), swipe settings, widget selection, app name and icon.

## Possible conflicts with C1

C1 and its corrections in C1.1 are under review. If they change, these parts change too.

| C1 topic | Used in | Effect of a change |
|---|---|---|
| Schedule versions and their start day | S12 "Change the schedule" | The three explanations |
| Past pauses with confirmation | S12 "Pause", S19 | The comparison step |
| Limit for the whole series, without paused days | S11, S12 | The numbers and "Start counting again" |
| Completed during a pause counts | S11, S12 | Marks and wording |
| Past occurrences only with confirmation | S1, S6, S12 | "Correcting a past day" |
| Undo of an occurrence | S1, S11, S12 | Corrections in the history |
| Stop separate from completing | S6, S12 | Menu for repeating tasks |
| Archive separate from status | S7, S14 | Words in Archive |
| Milestones by day | S8 | Dates while travelling |

**Without C1, `main` cannot support S12, repeating tasks in S6, or archiving projects in S7.** What UI-0 still asked of C1, D5.3 and the streak values in a history entry, is in C1.1.

What this phase proposes to change in the domain **later**: G1 to G11 in the [audit](PRODUCT_INFORMATION_ARCHITECTURE.md#missing-concepts-that-affect-the-interface), D6 and D7. No model was changed here.

## Possible conflicts with storage

- **No screen requires an undecided storage choice.** GRDB, SwiftData and an in-memory store could all serve them.
- **New data to plan for** in the schema proposal, if approved: planned day, order of the day, milestone of a task, tags, smart lists, calendars, links to events, proposals, history with old and new values and one-year removal, day of deletion and time to keep in Trash, expenses, project notes, layout of Today.
- **Demanding queries:** Today (several kinds of data at once), search across all types, and lists of 10,000 tasks that load in pieces.
- **Restoring together** what was deleted together requires a record of each deletion.
- **Sync** is not assumed anywhere. If iCloud sync is chosen later, conflicts between devices need another look.

## Risks

| Risk | Severity | Likelihood | Mitigation |
|---|---|---|---|
| **The design is only text.** Rhythm, gestures and looks cannot be judged | High | Certain | Clickable sketches, then an early Mac session with S1, S4 and S5 |
| **Too much for a first version** | High | High | The list in the [roadmap](UI_IMPLEMENTATION_ROADMAP.md#first-usable-version). Use it before adding |
| **Today becomes crowded** | High | Medium | Empty sections disappear, sections can be hidden, one card for all suggestions |
| **Routines and repeating tasks are confused** | Medium | High | One sentence when creating: "Habit with a streak" or "Task that comes back". Converting between them is left out at first |
| **Work block and event are confused** | Medium | Medium | Filled with a checkbox against outlined without. Test it with grayscale screenshots |
| **Approval becomes a habit** and is tapped without reading | High | Medium | Few, grouped suggestions, numbers on the button, no "Approve all", undo |
| **Adaptive navigation behaves badly on iPad** | Medium | Medium | Trial at the start of N3a, with a second approach ready |
| **System look differs between OS versions** | Medium | High | Standard components, and testing both |
| **Five tabs leave no room** | Low | Medium | New sections go inside existing ones |
| **Three kinds of dates are confused** | Medium | High | One short question for each, own icons, and chips that say which one was understood. Test it with the clickable sketches |
| **The Inbox is overlooked inside Tasks** | Medium | Medium | The row in Today, and the count |
| **Accessibility is postponed** | High | Medium | Part of "done" for each screen |

## Recommended simplifications

1. One task list with layouts and groupings, not seven views.
2. No dashboard beside Today.
3. No separate Completed list. It is a switch in Archive.
4. One screen for planning, review and Inbox processing.
5. One approval sheet for assistant, rules and scheduling.
6. No free color picker, no "Approve all", no custom swipe actions at first.
7. Filters with "and" only.
8. Budget hidden until used.
9. No resource planning in the timeline, no scores or badges.

## Missing features worth adding

| Feature | Why | When |
|---|---|---|
| **Planned day** (D1, approved) | Without it, planning a day does not work well | C2 or C3 |
| **Undo everywhere** | Replaces most confirmation dialogs | C2, C3 |
| **Weekly review** | Finds projects that stand still | C7, S2 |
| **Tags and smart lists** | "Errands", "phone calls" | C4 |
| **Task for a milestone** (D7) | Makes milestones useful | C5 |
| **Hidden until a day** | "Don't show me this before June" | After first use |
| **Waiting for someone** | A name and a date to ask again | After first use |
| **Capture from the menu bar and share sheet** | Most ideas come while in other apps | N6, possibly earlier |

Not recommended: comments, assigning people, time tracking and productivity scores.

## Quality review

| Check | Result |
|---|---|
| Each major requirement has a screen or interaction | Yes, 42 rows in the [requirements table](PRODUCT_INFORMATION_ARCHITECTURE.md#6-requirements-and-where-they-are-met). Widgets and Siri have a phase, but no design yet |
| Each of the 21 screens has a specification and a layout for all platforms | Yes, checked by script |
| No major workflow depends on an open storage decision | Yes. All need *some* storage, and none a particular one |
| Task, planned day, deadline, reminder, event and work block can be told apart | By shape, icon and words on paper. Not yet tested by looking at it |
| Completing, archiving, deleting and pausing are separate | Yes, in the [actions table](PRODUCT_INFORMATION_ARCHITECTURE.md#actions), with different icons and places |
| The platforms are coherent and suitably different | Yes on paper |
| Links, diagrams, shortcuts and contrast values | Links open, seven diagrams render, no shortcut is used twice, contrast values recalculated |

## Known limits of this phase

- No Mac, simulator or device was used. **No layout, gesture or component was tried.**
- Contrast was calculated, not seen. It does not cover text on tinted fills or translucent material.
- Column widths, row heights and times are starting values.
- Facts about Apple's components come from its documentation as of December 2026.
- No one has tried the wording and flows yet.
