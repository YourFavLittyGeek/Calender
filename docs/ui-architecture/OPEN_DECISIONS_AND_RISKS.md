# Open decisions and risks

Phase UI-0, for review. Until you decide, the specification follows the recommendation, and nothing is implemented.

## Decisions

### Needed before the next logic phase

| # | Question | Recommendation | If not |
|---|---|---|---|
| **D1** | **Can a task be planned for a day without a time?** | **Yes.** A new optional day on a task. It is not a deadline and never makes a task overdue | Morning planning can only create timed blocks, and people misuse deadlines as plans |
| **D4** | How long do deleted things stay in Trash? | 30 days, then removed automatically. Adjustable, including "never" | Trash grows, or nobody dares to delete |
| **D5** | Two open questions from C1, and one from this phase, see below | | Wording of S11 and S12 |
| **D9** | How long is the activity history kept? | One year, adjustable. Independent of Trash | It grows without limit |

**D5 in detail**

1. Do missed, skipped and paused days use up a limit of "10 times"? C1 currently says yes, so the app would show "10 in total · 6 completed · 1 missed · 3 left".
2. Does a day completed during a pause count toward the streak? C1 currently says no.
3. Should completing, skipping or undoing a **single** past day also show its effect on the streak and be recorded, like a past pause? I recommend yes. C1 does not do this yet.

### Needed before building the screens

| # | Question | Recommendation |
|---|---|---|
| **D2** | Choose up to three most important tasks for today? | Yes, but only as an order for the day. Leave it out if D1 is "no" |
| **D3** | When should planning and review be offered? | From 07:00 and 18:00, adjustable. A card, not a notification |
| **D6** | The built-in category "Routines" has the same name as the section | Remove it before anything is stored. Routines can use every other category |
| **D7** | Can a task belong to a milestone? | Yes. The data has no such link yet, and progress by milestones means little without it |
| **D8** | Fixed palette of nine colors, or any color? | Fixed. Free colors cannot guarantee readable text |
| **D10** | A "Cancelled" status for tasks? | Not in the first version. Trash and Archive cover it. Phase 0 planned it, so this would change that plan |
| **D11** | Five tabs as proposed, with the Inbox inside Tasks? | Yes. The alternative is Inbox as a tab, with Routines or Projects moved into Tasks |
| **D12** | Which language does the app start in? | English, with texts prepared for translation. Entry rules such as "tomorrow" need work for each language |

### Can wait

Actions without asking (after N7), swipe settings, widget selection, app name and icon.

## Possible conflicts with C1

C1 is under review. If it changes, these parts change too.

| C1 topic | Used in | Effect of a change |
|---|---|---|
| Schedule versions and their start day | S12 "Change the schedule" | The three explanations |
| Past pauses with confirmation | S12 "Pause", S19 | The comparison step |
| Limit for the whole series | S12, D5 | The numbers and "Start counting again" |
| Undo of an occurrence | S1, S11, S12 | Corrections in the history |
| Stop separate from completing | S6, S12 | Menu for repeating tasks |
| Archive separate from status | S7, S14 | Words in Archive |
| Milestones by day | S8 | Dates while travelling |

**Without C1, `main` cannot support S12, repeating tasks in S6, or archiving projects in S7.** The specification asks C1 for nothing new, except D5.3 and the streak values in a history entry.

What this phase proposes to change in the domain **later**: G1 to G11 in the [audit](PRODUCT_INFORMATION_ARCHITECTURE.md#missing-concepts-that-affect-the-interface), D6 and D7. No model was changed here.

## Possible conflicts with storage

- **No screen requires an undecided storage choice.** GRDB, SwiftData and an in-memory store could all serve them.
- **New data to plan for** in the schema proposal, if approved: planned day, order of the day, milestone of a task, tags, smart lists, calendars, links to events, proposals, history with old and new values, expenses, project notes, layout of Today.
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
| **Planned day** (D1) | Without it, planning a day does not work well | C2 or C3 |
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
| Task, deadline, reminder, event and work block can be told apart | By shape, icon and words on paper. Not yet tested by looking at it |
| Completing, archiving, deleting and pausing are separate | Yes, in the [actions table](PRODUCT_INFORMATION_ARCHITECTURE.md#actions), with different icons and places |
| The platforms are coherent and suitably different | Yes on paper |
| Links, diagrams, shortcuts and contrast values | Links open, seven diagrams render, no shortcut is used twice, contrast values recalculated |

## Known limits of this phase

- No Mac, simulator or device was used. **No layout, gesture or component was tried.**
- Contrast was calculated, not seen. It does not cover text on tinted fills or translucent material.
- Column widths, row heights and times are starting values.
- Facts about Apple's components come from its documentation as of December 2026.
- No one has tried the wording and flows yet.
