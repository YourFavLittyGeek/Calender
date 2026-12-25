# iPhone release acceptance

The first release is accepted when **every row marked Required has passed on the release commit**. Today none of the rows about the app can pass, because no app exists. What exists is the core, and its [CI](IOS_TESTING_AND_CI_POLICY.md#ci-jobs) for iOS.

Categories A, B and C are explained in the [testing policy](IOS_TESTING_AND_CI_POLICY.md). Features follow the [roadmap](DEVELOPMENT_ROADMAP.md#every-objective-classified). Values marked * are my proposals, to be confirmed after the first measurements.

## Features

| # | You can… | A | B | C |
|---|---|---|---|---|
| F1 | capture a task in a few seconds, and find it in the Inbox | Rules | Required | Required |
| F2 | edit tasks with subtasks, priority, category, estimate, planned day, scheduled time and deadline | Rules | Required | Required |
| F3 | link tasks, see what is blocked, and cannot create a circle | Required | Required | |
| F4 | complete, reopen, archive, delete and restore, with undo | Required | Required | Required |
| F5 | manage projects with milestones and progress | Required | Required | |
| F6 | keep routines with streaks, pauses, limits and schedule changes, by the [C1.1 rules](https://github.com/YourFavLittyGeek/Calender/blob/phase-c1.1/policy-corrections/docs/domain-model.md#what-counts) | Required | Required | |
| F7 | correct the past only after seeing the effect on the streak and limit | Required | Required | |
| F8 | see today: overdue, scheduled, to do, routines, workload | Required | Required | Required |
| F9 | plan the morning and review the evening | Rules | Required | Required |
| F10 | get suggested times, which are saved only after you approve | Required | Required | |
| F11 | see your calendars, hide some, and add your own work blocks to one | Conflict rules | Required | Required |
| F12 | get reminders, and act on them | Choosing them | Required | Required |
| F13 | search and filter everything | Required | Required | |
| F14 | export everything, import it again, and restore a backup | Required | Required | Required |
| F15 | see what was changed, by whom and when | Required | Required | |

## On a physical iPhone

At least one iPhone with iOS 18 or later. Whether you have one is [open](PRODUCT_PLATFORM_STRATEGY.md#still-open-your-equipment). Better two: the smallest supported size and a current one, with iOS 18 on one of them.

| # | Area | Passed when |
|---|---|---|
| H1 | **Installing** | Installs, starts, and updates over an older version without losing data |
| H2 | **Navigation** | Every screen can be reached and left. The five sections and the Inbox work with one hand |
| H3 | **Gestures** | Swipes, long press and dragging work, and each has another way to do it |
| H4 | **Reminders** | Arrive on time with the app closed and the phone locked, after a restart, and after a change of time zone. Sensitive titles stay hidden |
| H5 | **Calendar permission** | Allowing, refusing and withdrawing later all leave the app usable |
| H6 | **Calendar data** | On a throwaway calendar: no duplicates, no change to foreign events, conflicts are asked about |
| H7 | **Restarts** | After force quitting, restarting the phone, and stopping the app during a save, nothing confirmed is lost |
| H8 | **Offline** | A full day in airplane mode. Only online features are missing, and they say so |
| H9 | **Accessibility** | The main tasks work with VoiceOver, at the largest text size, with Increase Contrast and with Reduce Motion |
| H10 | **Speed** | With 10,000 tasks: usable within 1.5 s* of starting, lists scroll without visible stutter*, a filter takes under 100 ms (target from phase 0) |
| H11 | **Battery** | After a normal day the app is not among the top users in the battery settings*. No activity in the background without a reason |
| H12 | **Real use** | You use it for 14 days* without losing data and without going back to another app |

## Safety and privacy

| # | Passed when | How |
|---|---|---|
| S1 | No data leaves the iPhone unless you start it | A, B, and a look at network traffic on C |
| S2 | No analytics, no accounts, no secrets in the app, its logs or exports | Review, A |
| S3 | Permissions are asked only when the feature is first used, with a clear text | B, C |
| S4 | A database from every earlier version still opens | A or B |
| S5 | A newer database is refused, not damaged | A or B |

## App Store or TestFlight

| # | Passed when |
|---|---|
| R1 | Built with the SDK that Apple requires at that time, minimum iOS 18 |
| R2 | Device family is iPhone only. It uses the available space on every current iPhone, with standard adaptive layout. Nothing made only for folding phones is expected (P3) |
| R3 | Name, icon, bundle ID, privacy answers and permission texts are final |
| R4 | Not offered for Mac (P4) |
| R5 | A paid Apple Developer Program membership exists. TestFlight and the App Store both need it, installing on your own iPhone does not |
| R6 | The Verification job says VERIFIED for exactly the release commit. INCOMPLETE is not enough, whatever the reason |

Whether you publish in the App Store or only use TestFlight is open. The other rows apply either way.

## Not part of this acceptance

iPad layouts, a Mac app, sync between devices, a cloud account, and tests on iPad or Mac. The assistant and automation come after the first release ([P2](PRODUCT_PLATFORM_STRATEGY.md#decisions-of-25-december-2026)), and so do widgets.

**Approving a correction of the logic,** such as C1.1, needs no physical iPhone. This whole document applies to the first release.

## Record of the release

| Field | Value |
|---|---|
| Commit | |
| A: Linux run | |
| B: Verification run, Xcode and iOS versions, every attempt | |
| C: iPhone models, iOS versions, dates | |
| Rows not passed, and why | |
| Approved by you on | |

An empty field means "not verified".
