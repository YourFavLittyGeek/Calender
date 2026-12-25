# Architecture risk register

As of 2026-12-25, `main` at `2bed3ae`. Defects E1–E7 are described in the [audit](CLOUD_COMPATIBLE_AUDIT.md#2-defects), phases in the [roadmap](CLOUD_COMPATIBLE_ROADMAP.md).

Severity is the harm if it happens. Likelihood assumes no action is taken.

## Would cause expensive rework

| # | Risk | Severity | Likelihood | Impact | Mitigation | Phase |
|---|---|---|---|---|---|---|
| R1 | **The database is built on data shapes that must change** (E1, E2, E4, E6) | High | Certain | Migrations of real user data; history already lost cannot be recovered | Fix the shapes first. The proposed schema must then be updated too, since it holds one rule per routine | C1 |
| R2 | **Screens are built on "load everything" protocols** | High | High | Slow lists, and rewriting every screen | Agree on the contracts before any interface | C2 |
| R3 | **Rules spread into screens, widgets, Siri, automation and AI** | High | High | The same action behaves differently in each place | One use case per action, and no other way to write | C2, C3 |
| R4 | **Undo, history and approval added late** | High | Medium | Every write path must be changed again | Build all writes on change sets from the start | C2 |
| R5 | **Two devices edit the same record once sync exists** | High | Medium | Lost edits | Versions and permanent IDs now. Design sync before promising it | C2, N8 |
| R6 | **Another field stores a day as an instant** | Medium | Medium | Dates move when you travel. This has now happened four times | A rule for new types: days are `LocalDay`, instants are `Date`. Test each in several time zones | C1 |

## Could harm data or privacy

| # | Risk | Severity | Likelihood | Impact | Mitigation | Phase |
|---|---|---|---|---|---|---|
| R7 | **Calendar sync changes or deletes your real events** | High | Medium | Damage outside the app | Read-only first. Edit only events the app created. Test on a throwaway calendar | N5 |
| R8 | **Sensitive data reaches a cloud model** | High | Medium | Cannot be undone. Sensitivity exists only on tasks today, not on projects or categories | One privacy filter with no way around it, tested before any provider exists | C10 |
| R9 | **Text in a note or invitation manipulates the assistant** | High | Medium | Unwanted changes | Models can only propose. The same checks as for user input, then your approval | C10 |
| R10 | **An automation repeats itself or triggers another endlessly** | Medium | Medium | Many unwanted changes | Act once per trigger, limits, automatic stop, undo | C9 |
| R11 | **An edited value is used without being checked** (E7) | Medium | Medium | The app stops, or stores bad data | Check in every use case. Make the engine safe against bad intervals | C1, C2 |
| R12 | **A newer version writes a value an older one does not know** | Medium | Medium | That record cannot be read. Matters with sync and import | Format version in every export, and refusing to open a newer database | C8, S1 |

## Delivery

| # | Risk | Severity | Likelihood | Impact | Mitigation | Phase |
|---|---|---|---|---|---|---|
| R13 | **Months of logic before anyone uses the app** | High | High | Features that turn out to be wrong or unneeded | Do only what the first usable app needs, then build it. Automation and AI logic can wait | Order |
| R14 | **No Mac when it is needed** | High | Medium | The interface cannot be judged. GitHub's Macs prove that it compiles, not that it feels right, and are often unavailable | Finish specifications first, then schedule Mac time | C11, N3 |
| R15 | **Storage stays undecided** | Medium | Medium | Import, backup and the app wait | Decide after the final report. The contracts work with either choice | S1 |
| R16 | **The experiment is copied into production** | Medium | Medium | Shortcuts become permanent | Rewrite against the contracts and their tests | S1 |
| R17 | **Good test coverage hides wrong behavior** | Medium | High | E1 and E2 sit in fully covered code | Write acceptance tests as user stories, and break the code on purpose to check the tests | All |
| R18 | **The repository is public and `main` is unprotected** | Medium | Low | A mistake reaches `main`, or something private is published | Protect `main`. Decide on visibility; private repositories have limited free Mac time, so check your plan first | You |

## Accepted for now

- **Recurring days follow the Gregorian calendar only.** Fine for the current scope.
- **Old completions without a day** can shift when travelling. They exist only in old test data, and no released version ever wrote any.
- **Pure-Swift tests run mostly on Linux.** The same tests also run on macOS in CI.
