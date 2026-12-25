# I1 proposal: an iOS job in CI

> **Approved and built on 25 December 2026.** The [report](I1_IMPLEMENTATION_REPORT.md) says what was built, what differs, and what the results are. The text below is the proposal as you approved it.

**A proposal of 25 December 2026. Nothing here is implemented, and no command below has been run.** What I measured or looked up is marked as such.

**Goal:** reliable evidence that `Packages/Core` compiles for iOS and passes its tests in an iPhone simulator, for an exactly known commit.

## Summary

| Question | Proposal |
|---|---|
| Where | Extend `.github/workflows/swift-core.yml` with one iOS job and one short summary job |
| Machine | GitHub `macos-15`, Apple silicon |
| Builds | Xcode 16.4 with the iOS 18.5 SDK, then Xcode 26.3 with the iOS 26.2 SDK |
| Tests | iPhone 16 with iOS 18.5, then iPhone 17 with iOS 26.2 |
| Linux | Unchanged |
| macOS job | Kept, but only when started by hand, so that it does not compete for Macs |
| No Mac available | The result stays **open** and is never green |
| Retries | At most three, started from outside the workflow |
| Production code, dependencies | None |

## Build environment

Looked up in the [image description](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-arm64-Readme.md) of version 20261215.

| | Leg 1: the minimum | Leg 2: the App Store |
|---|---|---|
| **Why** | Decision 1 asks for the iOS 18 SDK | Uploads must use the [iOS 26 SDK or later](https://developer.apple.com/news/upcoming-requirements/) |
| **Xcode** | 16.4 | 26.3 |
| **SDK** | iOS 18.5 | iOS 26.2 |
| **Compiler** | Swift 6.1.2, seen in our own macOS runs | Swift 6.2, exact version printed by the job |
| **Simulator** | iPhone 16, iOS 18.5 | iPhone 17, iOS 26.2 |
| **Minimum iOS in the package** | 18.0 | 18.0 |
| **Needed for C1.1** | **Yes** | Recommended. Needed before the first release |

- **Swift:** the package asks for tools version 6.0, which both compilers support. Linux uses 6.2.4. Swift 6.1 is therefore the oldest compiler in use, and code that needs 6.2 fails in leg 1.
- **iOS 18.0 itself is not on the image.** The oldest are 18.5 and 18.6. The compiler still checks that nothing newer than 18.0 is used. Behavior on 18.0 stays untested, and reports say so.
- **Why not `macos-26`:** its image has no iOS 18 simulator. It can be [downloaded](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components), which costs time in every run and is one more thing that can fail.
- **End date:** GitHub begins to retire `macos-15` in August and ends support on 29 November 2027. By then leg 1 must move or download its simulator.
- Versions are written out in the workflow. "Latest" is not used, so a new image cannot change what is tested unnoticed.

## What the job does

One job runs both legs, because waiting for a Mac takes longer than the tests.

| # | Step | Fails as |
|---|---|---|
| 1 | Check out the requested commit. Compare `git rev-parse HEAD` with the request | Configuration |
| 2 | Print image, Xcode, SDK and Swift versions | Configuration, if that Xcode is missing |
| 3 | Look for the simulator system and iPhone model | Simulator unavailable |
| 4 | Build for a **real iPhone**, unsigned. Not started anywhere, but proves that it compiles against the device SDK | Build |
| 5 | Build the tests for the simulator | Build |
| 6 | Start the simulator and wait until it is ready. One second try | Simulator unavailable |
| 7 | Run all tests, once in UTC and once in New York | Test |
| 8 | Read the result bundle: number run, failed, skipped, simulator model and system | Test, if none ran or fewer than on Linux |
| 9 | Write the summary and keep the result bundle for 30 days, **also after a failure** | |

The central commands, for leg 1:

```bash
export DEVELOPER_DIR=/Applications/Xcode_16.4.app
cd Packages/Core
xcodebuild build -scheme Core-Package -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO
xcodebuild build-for-testing -scheme Core-Package -destination "id=$SIMULATOR"
xcodebuild test-without-building -scheme Core-Package -destination "id=$SIMULATOR" \
  -parallel-testing-enabled NO -resultBundlePath result.xcresult
```

**To find out during implementation:** the name of the scheme Xcode generates, how the time zone reaches the tests in the simulator (`TEST_RUNNER_TZ` is the first candidate), and whether the older result format of Xcode 16.4 gives the same counts. If the time zone cannot be set, the report says that only one was tested.

### Requirements and how they are met

| Requirement | How |
|---|---|
| Build the package for iOS | Steps 4 and 5 |
| Run the existing portable tests | Step 7: **the same 171 tests of C1.1**, in all three test targets |
| Simulator tests where applicable | All of them, since none needs a Mac. Tests of the app follow with N3a |
| Conditional compilation | The core has **no `#if` at all** today (checked in `358f236`), so every line is compiled for iOS. The Linux job gets a check that lists any new `#if`. Each one then needs a reason, and a job that compiles each of its branches |
| Keep Linux CI | Its steps are not touched. The check above is an additional one |
| Record the exact commit | Step 1, in the title of the run, in the summary and in the result |

## Which commit is tested

This needs care, because **C1.1 does not contain the new job** and must not be changed.

- The workflow gets an optional input `commit`, a full ID of 40 characters. Without it, the commit that started the run is tested.
- For C1.1, I start the workflow on the I1 branch with `commit=358f23643949b181107fce70215472a858eaa9f4`. Workflow and tested code then come from two different commits. Both are recorded.
- **GitHub shows the workflow's commit beside such a run, not the tested one.** The title of the run therefore contains the tested commit. Only the summary counts as evidence.
- Linux and iOS check out the same input, so both results always belong together.
- `swift-core.yml` already exists on `main` with manual start, which is why it can be started on another branch **before anything is merged**. A new workflow file could not. That is the main reason to extend the existing file. I expect the new input to work the same way, and will confirm it first.
- The input is checked against the pattern of a commit ID and passed as a variable, never pasted into a command. The workflow keeps read-only rights and has no secrets.

## Failures

| Class | Recognized by | Try again? | Meaning |
|---|---|---|---|
| **Test failure** | Step 7 or 8, with the names of the tests | **Never automatically** | Blocks |
| **Build failure** | Step 4 or 5 | No | Blocks |
| **Simulator or system unavailable** | Step 3 or 6 | Step 6 once within the job, then like a missing runner | Open |
| **Runner unavailable** | The job has no steps, and GitHub notes "not acquired by Runner" | Yes, at most three times | Open |
| **Configuration error** | Step 1 or 2, an invalid workflow, or an unknown machine name | No, repair it | Open. Nothing was tested |
| **Stopped** | The time limit was reached, or someone cancelled a job that had begun | No, find the cause | Unknown. A test may hang |

A test that fails and passes on the next try is reported as unreliable, not as passed.

### Never falsely green

A job that never starts cannot report anything itself. Therefore:

1. **A summary job on Linux** always runs after the others, also when they were cancelled.
2. It succeeds **only if** the Linux job and the iOS job both succeeded **and** the iOS job handed over the tested commit, the number of tests and the versions, all as expected. A missing value is not a success.
3. Otherwise it ends red, and its first line says why, such as "OPEN: no Mac was available. Nothing was tested on iOS."
4. GitHub has no color for "open", so **red with that text means open**, not failed.
5. `continue-on-error` is not used, because it would turn a missing result green. The job is not skipped by conditions either, since GitHub treats skipped checks as passed.
6. Once `main` is protected, the summary job is the required check. **`main` is not protected today,** so for now the rule rests on discipline.

## Availability, time and cost

### Measured in this repository

All 14 attempts of the existing macOS job until 25 December 2026, 02:28 UTC, that were left to run. Two others were cancelled by hand before a Mac was found and are not counted.

| | |
|---|---|
| Got a Mac | 8 of 14 |
| Never got one | **6 of 14**, given up by GitHub after 15 to 18 minutes |
| Waiting time when one was found | From seconds to 11 minutes |
| Time of the job itself | 33 to 94 seconds |
| Second attempts that got a Mac | 4 of 4 completed so far |

This is a small sample from two days around a holiday. GitHub gives [no guarantee](https://docs.github.com/en/actions/reference/limits) for macOS machines at times of high demand.

### Expected

- **Duration:** longer than the macOS job, because there are two SDKs, three builds each and a simulator to start. I have no measurement, so I give no number. Proposed limit: 30 minutes, to be lowered after the first runs.
- **Cost:** free for public repositories. If you make the repository private, macOS minutes use up your allowance faster than Linux ones. Decide about visibility with that in mind.
- **At the same time:** up to 5 macOS jobs on a free plan, which is enough.

### Retries

- **First attempt and at most three retries,** 10 minutes apart, only for "runner unavailable" and "simulator unavailable".
- **The workflow never restarts itself.** That would need write permission and could loop. The person or assistant who watches it starts the retry, for that one run.
- **A hard stop as well:** if the attempt number is above 4, the summary job refuses, and says so. GitHub itself would allow 50.
- After the last attempt the result stays open. A new series needs a new decision, for example on another day. The other way is a Mac with Xcode and the same commands.
- This replaces the five retries in the current [policy](IOS_TESTING_AND_CI_POLICY.md) once I1 is approved.

### Duplicate runs

| Risk | Answer |
|---|---|
| Push and pull request both start a run | Pull requests only to `main`. They test the *merged result*, which is a different commit and worth testing |
| The same commit started twice | One group for each tested commit. The second waits, and a third replaces it |
| Several pushes in a row | They do not cancel each other, because that would lose evidence. Commit less often instead |
| A retry repeats Linux too | Only jobs without success are repeated. Linux keeps its result for the same commit |
| Documents only | Do not start a run, as today. The final commit of a branch is started by hand if needed, as for C1.1 |

### Can the existing workflow be extended safely?

**Yes,** with these limits: the Linux steps stay as they are; the macOS job keeps its steps and only its trigger changes; new parts are separate jobs; rights stay read-only. The change can be undone by reverting one file. The storage workflow lives on its own branch and is not affected.

Unrelated, but seen: GitHub warns that `actions/checkout@v4` uses an outdated Node version. Updating it belongs into the same change.

## When an iOS build counts as verified

**All** of these, in one run, for one commit:

| # | Evidence |
|---|---|
| 1 | The full ID of the tested commit, read from the checked out files, equals the requested one |
| 2 | No uncommitted change in the checkout |
| 3 | Xcode, SDK and Swift versions as printed by the tools |
| 4 | The build for a real iPhone succeeded, with minimum iOS 18.0 in the result |
| 5 | The tests ran in an iPhone simulator. Its model and system come from the result bundle, not from the settings |
| 6 | At least as many tests ran as on Linux for the same commit, none failed, none was skipped |
| 7 | The Linux job passed for the same commit |
| 8 | The result bundle is stored, and the link to the run is in the report |

**The words to use then:** "Compiles for iOS, and passes its tests in the simulator on iOS 18.5, commit …". Not "works on iPhone", which needs a [physical one](IPHONE_RELEASE_ACCEPTANCE.md#on-a-physical-iphone).

**Not sufficient:** a Linux or macOS result, a build without tests, a run for another commit even if only documents differ, or a retry that hides an earlier failure.

## Steps after your approval

| # | Step | Done when |
|---|---|---|
| 1 | Branch `phase-i1/ios-ci` from `main`, one workflow file | It runs for `main`'s own commit |
| 2 | Break it on purpose, on a branch that is deleted afterwards: a failing test, a build error, a function that needs iOS 26, an Apple framework in the core, a wrong Xcode, a wrong simulator, a wrong commit | Each ends red with the right class. None is green |
| 3 | Run it for C1.1, `358f236` | All eight rows of evidence, or an honest "open" |
| 4 | Report, then your decision about merging I1 and C1.1 | |

"No Mac available" cannot be produced on purpose. I will test its handling by cancelling a waiting job, and compare it with a real case when one occurs.

**Size:** small. **Main risks:** Macs that are not available, and unknown details of `xcodebuild` with a package that has no app.

## What I need from you

1. Approval to implement I1 as described.
2. Are both legs right, or only iOS 18? I recommend both.
3. May the macOS job run only when started by hand? I recommend yes, since the iOS job runs the same tests.
