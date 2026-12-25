# iOS testing and CI policy

This policy says which test proves what. It applies **from 25 December 2026**, because the first release is for iPhone only. Before that, macOS and Linux tests were the rule. Older results stay as they were reported.

The workflow for it was built in step I1: see the [report](I1_IMPLEMENTATION_REPORT.md), and the [proposal](I1_IOS_CI_PROPOSAL.md) that you approved. It is on its own branch until you approve merging it.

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
| **Failed** | It ran and something was wrong: a build failure or a test failure, a crash included | Blocks |
| **Infrastructure unavailable** | The runner never started any step, for example "The job was not acquired by Runner" | **Neither passed nor failed** |
| **Simulator unavailable** | The simulator or its iOS version is missing, or did not start | Neither passed nor failed |
| **Configuration error** | Wrong commit, wrong Xcode, or a job that broke before testing | Nothing was tested. Repair the workflow |
| **Stopped** | It started, but was cancelled or ran out of time | Unknown. Look for the cause, since a test may hang. Not infrastructure |
| **Not run** | Nobody started it | Open |

GitHub shows a missing Mac as "cancelled", and the whole run then as "failure". Always look at the job. If no step has started, it is infrastructure. The **Verification** job does this for you. Its first line says VERIFIED, FAILED or INCOMPLETE, and only VERIFIED is green.

**When a runner is unavailable:** choose "Re-run failed jobs" after a pause, within the [limits](#limits-for-retries). Jobs that passed are then not repeated. If it stays unavailable, a Mac with Xcode can run the same commands, and the report names the machine. Otherwise the check stays open. Work on category A may continue. A release may not.

### Limits for retries

1. **Within one workflow run: three attempts, ensured by the workflow.** In a fourth, the iOS jobs do not start and the verdict cannot be VERIFIED.
2. **Separate workflow runs start counting again.** The workflow does not know about earlier runs for the same commit, and does not prevent new ones.
3. **Therefore a rule:** nobody starts further runs or attempts for the same commit beyond three in all without your authorization. Whoever starts runs counts them over all runs, and reports every one with its link.

Runs that GitHub starts by itself after a push or for a pull request test their own commit. If one of them lacks a Mac, the same rule applies to repeating it. The workflow never restarts itself, and a test or build failure is not retried.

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
- The macOS job for the core runs only when started by hand. It is optional, blocks nothing, and is no step towards a Mac app. A real failure in it is still investigated.

## CI jobs

| Job | Machine | Does | Required |
|---|---|---|---|
| **Linux** | Ubuntu, Swift 6.2 | Builds, tests in UTC and Tokyo, proves that the core imports only Foundation and has no conditional compilation | Yes |
| **iOS 18** | GitHub Mac, Xcode 16.4, SDK 18.5 | Builds for iPhone, tests on iPhone 16 with iOS 18.5 in UTC and New York | Yes |
| **iOS 26** | GitHub Mac, Xcode 26.3, SDK 26.2 | The same on iPhone 17 with iOS 26.2 | Yes |
| **Verification** | Ubuntu | Compares the evidence of the three. **The only result that counts** | Yes |
| **macOS** | GitHub Mac | As before, only by hand | No |
| **App, iOS** (with N3a) | GitHub Mac | Builds the app, view-model and interface tests, accessibility checks | Later |
| **Release** (before release) | GitHub Mac or yours | Archive with the required SDK, all simulator tests | Later |

**To verify a commit:** on GitHub choose Actions, Swift Core CI, Run workflow, and enter the full commit ID. Or:

```bash
gh api -X POST repos/YourFavLittyGeek/Calender/actions/workflows/swift-core.yml/dispatches \
  -f ref=BRANCH_WITH_THE_WORKFLOW -f 'inputs[commit]=FULL_COMMIT_ID'
```

- **The versions are fixed on purpose.** If GitHub removes one, the job reports a configuration error or a missing simulator. It never uses another version silently. A change needs your approval.
- Apps for the App Store must be [built with Xcode 26 or later and the iOS 26 SDK](https://developer.apple.com/news/upcoming-requirements/). This does not change the minimum of iOS 18.
- GitHub ends support for the `macos-15` image on 29 November 2027. The [newer image](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) lists no iOS 18 simulator.

## What a report must contain

1. The exact commit.
2. One line for each category, with one of the results above.
3. Machine, system version, time zones and number of tests.
4. Links to the runs.
5. For C: iPhone model, iOS version, date, and who did it.
6. What was not tested.

## C1.1 status

Commit `358f23643949b181107fce70215472a858eaa9f4`, tested on 25 December 2026. Details are in the [I1 report](I1_IMPLEMENTATION_REPORT.md).

| # | Requirement | State |
|---|---|---|
| 1 | 171 Linux tests on the final commit | **Passed,** in UTC and Tokyo |
| 2 | Build against the iOS 18 SDK on an Apple machine | **Passed,** SDK 18.5, minimum 18.0 |
| 3 | iPhone simulator tests | **Passed,** 171 of 171 on iOS 18.5 and on iOS 26.2 |
| 4 | Results that name the exact commit | **Yes,** and the jobs are compared |
| 5 | Your approval to merge | **Open** |

If any commit is added to C1.1, rows 1 to 4 start again.

Not covered: iOS 18.0 to 18.4, and a physical iPhone. The second is not needed for a correction of the logic, but before the first release.

## Results so far

| Commit | A: Linux | macOS, core | B: iOS simulator | C: iPhone |
|---|---|---|---|---|
| `main`, tested at `ec7adff` | Passed | Passed | Not run at that commit | Not run |
| I1 `e6c0f45`, which has the core of `main` | Passed, 70 tests | Not run | **Passed,** 70 tests on 18.5 and 26.2 | Not run |
| C1 `4a08aea` | Passed, 138 tests | Passed, 138 tests | Not run | Not run |
| C1.1 `358f236` | Passed, 171 tests | Passed, 171 tests, on the second attempt | **Passed,** 171 tests on 18.5 and 26.2 | Not run |
