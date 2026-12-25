# iOS testing and CI policy

This policy says which test proves what. It applies **from 25 December 2026**, because the first release is for iPhone only. Before that, macOS and Linux tests were the rule. Older results stay as they were reported.

**The CI workflow has not been changed yet.** That is step I1, described in its [proposal](I1_IOS_CI_PROPOSAL.md), and needs your approval.

## Three categories

| | A. Cloud | B. Apple environment | C. Physical iPhone |
|---|---|---|---|
| **Runs on** | Linux, also a Mac | A Mac with Xcode: GitHub's or yours | Your iPhone |
| **Proves** | The logic is right | It compiles for iOS and works in the simulator | It works in reality |
| **Does not prove** | That it compiles for iOS | Gestures, delivery of notifications, speed, battery | Behavior on other iPhones and systems |

| Topic | A | B | C |
|---|---|---|---|
| Domain rules, dependencies, validation | Yes | Again on iOS | |
| Recurrence and scheduling | Yes, in several time zones | Again on iOS | |
| Persistence logic | Where the chosen storage runs on Linux | Yes, with migrations | Survives restarts |
| Import and export | Yes | File picker | Sharing a real file |
| SwiftUI, navigation | | Yes | Gestures, one-hand use |
| App start, background, permissions | | Yes | Yes |
| Calendar (EventKit) | Conflict and ownership rules | Integration in the simulator | Real accounts, on a throwaway calendar |
| Notifications | Choosing which come next | Requests and permission | Delivery, locked screen, Focus |
| Offline | No network code in the core | Without a network | Airplane mode |
| Accessibility, text size | | Automatic checks | VoiceOver and very large text |
| Speed, battery | Comparisons only | Comparisons only | **Only here** |

**Nothing from B is reported as C.** A simulator result is always called a simulator result.

## Words for results

| Result | Meaning | Counts as |
|---|---|---|
| **Passed** | It ran completely, without a failure | Proof, for that category, commit, system version and time zone only |
| **Failed** | It ran and something was wrong, including a build error or a crash | Blocks |
| **Infrastructure unavailable** | The runner never started any step, for example "The job was not acquired by Runner" | **Neither passed nor failed** |
| **Stopped** | It started, but was cancelled or ran out of time | Unknown. Look for the cause, since a test may hang. Not infrastructure |
| **Not run** | Nobody started it | Open |

GitHub shows a missing Mac as "cancelled", and the whole run then as "failure". Always look at the job. If no step has started, it is infrastructure.

**When a runner is unavailable:** run the job again, up to five times with a pause. If it stays unavailable, a Mac with Xcode can run the same commands, and the report names the machine. Otherwise the check stays open. Work on category A may continue. A release may not.

## Which checks are required

| Change | A: Linux | B: iOS build | B: simulator tests | C: iPhone |
|---|---|---|---|---|
| Documents only | | | | |
| Core logic | **Required** | **Required** before merging, iOS 18 SDK | **Required** before merging | Not needed for approval. Before the first release |
| Storage | **Required** where it runs there | **Required** | **Required** | Before release |
| Interface | If logic changes | **Required** | **Required** | At the end of each N phase |
| Calendar, notifications, background | For their logic | **Required** | **Required** | **Required** |
| **Release** | **Required** | **Required** | **Required** | **Required** |

- **All results must be for exactly the commit** that is merged or released.
- **A green Linux run is never reported as iOS compatibility.** Reports name the category: "Linux: logic passed. iOS: not run".
- **No test is removed** because the first release is for iPhone only.
- **No tests for a Mac app** are required, because there is none.
- The macOS job for the core stays as long as it is free and useful. It is optional and blocks nothing. A real failure in it is still investigated.

## Proposed CI jobs (I1)

An overview. The [proposal](I1_IOS_CI_PROPOSAL.md) has the details, and applies where the two differ.

| Job | Machine | Does | Blocks |
|---|---|---|---|
| **Core, Linux** (exists) | `ubuntu`, Swift 6.2 | Builds, tests in UTC and Tokyo, proves that the core imports only Foundation | Yes |
| **Core, iOS** (new) | GitHub Mac | Builds for iOS, runs the same tests in an iPhone simulator, on the oldest available iOS 18 and on a current iOS | Yes. If no Mac is available, merging waits |
| **Core, macOS** (exists) | GitHub Mac | As today | No |
| **App, iOS** (with N3a) | GitHub Mac | Builds the app, view-model and interface tests, accessibility checks | Yes |
| **Release** (before release) | GitHub Mac or yours | Archive with the required SDK, all simulator tests | Yes |

What I found on 25 December 2026 for setting this up:

- Apps for the App Store must be [built with Xcode 26 or later and the iOS 26 SDK](https://developer.apple.com/news/upcoming-requirements/). This does not change the minimum of iOS 18.
- GitHub's [`macos-15` image](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-arm64-Readme.md) has simulators for iOS 18.5, 18.6 and 26, and Xcode up to 26.3. Its default is Xcode 16.4, so the job must choose a newer one.
- The [`macos-26` image](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) lists no iOS 18 simulator. One image is therefore not a free choice.
- The core has never been compiled for iOS. I expect no problem, since it imports only Foundation, but that is an expectation and not a result.
- Images change. Each job prints its Xcode and system versions.

## What a report must contain

1. The exact commit.
2. One line for each category, with one of the five results.
3. Machine, system version, time zones and number of tests.
4. Links to the runs.
5. For C: iPhone model, iOS version, date, and who did it.
6. What was not tested.

## C1.1 status

Checked on 25 December 2026, for the final commit `358f23643949b181107fce70215472a858eaa9f4`.

| Question | Answer |
|---|---|
| Do the 171 tests pass on Linux, on exactly this commit? | **Yes,** 171 of 171 in UTC and in Tokyo ([run](https://github.com/YourFavLittyGeek/Calender/actions/runs/51707485414)) |
| Was anything ever built with an iOS SDK? | **No.** No workflow on any branch contains such a build. All of them use `swift build`, which builds for the machine it runs on |
| Did a test ever run in an iPhone simulator? | **No** |
| Did the macOS job run? | **No.** On the first attempt GitHub found no Mac within 15 minutes, and no step ran: infrastructure unavailable. A second attempt was waiting when this was written |
| Do older macOS runs help? | **A little.** C1 at `4a08aea` passed all 138 of its tests on macOS with Swift 6.1.2. That shows that the code C1.1 is built on works with Apple's Foundation and the older compiler. It does not cover the C1.1 changes, and is not an iOS result |

**What is missing before C1.1 can merge:**

| # | Requirement | State |
|---|---|---|
| 1 | 171 Linux tests on the final commit | **Passed** |
| 2 | Build against the iOS 18 SDK on an Apple machine | **Not run.** Needs [I1](I1_IOS_CI_PROPOSAL.md) |
| 3 | iPhone simulator tests | **Not run.** Needs I1 |
| 4 | Results that name the exact commit | Linux yes, iOS not yet |
| 5 | Your approval to merge | Open |

If any commit is added to C1.1, rows 1 to 4 start again. A macOS pass would be welcome extra evidence, but fulfills none of these rows.

## Results so far

| Commit | A: Linux | macOS, core | B: iOS | C: iPhone |
|---|---|---|---|---|
| `main`, tested at `ec7adff` | Passed | Passed | **Not run** | Not run |
| C1 `4a08aea` | Passed, 138 tests | Passed, 138 tests | **Not run** | Not run |
| C1.1 `358f236` | Passed, 171 tests | Infrastructure unavailable on the first attempt, second one open | **Not run** | Not run |
