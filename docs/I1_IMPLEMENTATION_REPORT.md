# I1 report: iOS in CI, and C1.1 verified

**Status: finished, waiting for your review. Nothing is merged.** All times are UTC on 25 December 2026.

**Result:** C1.1 at `358f23643949b181107fce70215472a858eaa9f4` compiles for iOS with minimum 18.0, and passes all 171 tests in the iPhone simulator on iOS 18.5 and iOS 26.2.

**This is not a result on a physical iPhone,** and not for iOS 18.0 to 18.4.

## Branch and commits

| | |
|---|---|
| Branch | `phase-i1/ios-ci-implementation`, from `docs/iphone-first-decisions` at `9ea3f15` |
| Final workflow | `2d203bc4c998f53527f144be75cb8de03dc44639` |
| Tested commit | `358f23643949b181107fce70215472a858eaa9f4` |

Commits after `2d203bc` change documents only. The final commit of the branch is in the message that came with this report, since a file cannot contain its own commit.

## Files

| File | Purpose |
|---|---|
| `.github/workflows/swift-core.yml` | Changed: two iOS jobs, the Verification job, a field for the commit, macOS only by hand |
| `.github/scripts/ios_verify.py` | New: builds, tests, and collects the evidence for one iOS version |
| `.github/scripts/linux_evidence.sh` | New: reads the evidence from the Linux log |
| `.github/scripts/summary.py` | New: gives the verdict |
| `.github/scripts/test_ci.py` | New: 12 tests of these rules. They run before every verdict |
| `docs/` | This report, testing policy, release acceptance, and the status lines in the proposal and roadmap |

No production code, package setting or dependency was changed. The scripts use only what is on GitHub's machines.

## How it works

```mermaid
flowchart LR
    I[Commit to test] --> L[Linux]
    I --> A[iOS 18.5, Xcode 16.4]
    I --> B[iOS 26.2, Xcode 26.3]
    L --> V{Verification}
    A --> V
    B --> V
    V --> G[VERIFIED: green]
    V --> F[FAILED: red]
    V --> N[INCOMPLETE: red]
```

The three jobs run beside each other. Verification always runs, also when a job never started. It is green only if all of this is true:

- All three jobs ended well **and** handed over evidence.
- Each read the same full commit from its own files, and it is the requested one.
- Every run executed the same tests, compared **by name** and not only by number. None failed or was skipped.
- Xcode, SDK, simulator model and system are the agreed ones, as reported by the tools.
- The compiled code itself says "iOS, minimum 18.0".

**Failures** have their own names: build failure, test failure, infrastructure unavailable, simulator unavailable, configuration error, and stopped.

**Retries:** the workflow never restarts itself. What limits the attempts:

| | Limit | Who ensures it |
|---|---|---|
| Attempts **within one workflow run** | Three. In a fourth, the iOS jobs do not start and the verdict cannot be VERIFIED | The workflow, with `github.run_attempt` |
| **Separate workflow runs** for the same commit | **None in the workflow.** Every new run starts counting at 1 again | Nobody technically |
| All attempts to verify one commit, over all runs | Three, unless you authorize more | The people and assistants who start runs. It is a [rule](IOS_TESTING_AND_CI_POLICY.md#limits-for-retries), not a lock |

"Re-run failed jobs" on GitHub repeats only jobs without success. "Re-run all jobs" and a new run repeat all of them.

*Corrected after your review: an earlier version of this report read as if the workflow itself ensured three attempts in total.*

### What I checked in the existing workflow

| Topic | Found | Now |
|---|---|---|
| Triggers | Push to four kinds of branches, pull requests to any branch, by hand | Pull requests only to `main`, to avoid double runs. Changes to the scripts also start it |
| Rights | Read-only | Read-only. Verification may also read the list of jobs |
| Secrets | None used | None. No Apple account is needed |
| Same commit twice | Could run at the same time | The second waits. Runs never cancel each other |
| Linux commands | Build, then tests in UTC and Tokyo | The same commands. Their output is also saved for counting |
| Artifacts | None | Xcode's result files, for 30 days |
| Time zone in the simulator | Unknown | Works. Each log shows the local time of the tests: 0 and -5 hours |

### Differences from the proposal

| Proposal | Built | Why |
|---|---|---|
| One iOS job for both versions | Two jobs | Your instructions ask for it, and one can be repeated without the other |
| First attempt and three retries | Three attempts in total | Your instructions |
| Compare the number of tests | Compare their names too | Stricter |
| Time limit 30 minutes | 45 minutes | No measurement existed. The longest job so far took 8 min 58 s |

## Results for C1.1

### Complete run: [51711350280](https://github.com/YourFavLittyGeek/Calender/actions/runs/51711350280)

**VERIFIED,** with workflow commit `e6c0f45`.

| Job | Tools | Ran on | UTC | Second zone | Failed, skipped | Job time |
|---|---|---|---|---|---|---|
| Linux | Swift 6.2.4 | Linux | 171 of 171 | Tokyo: 171 of 171 | 0, 0 | 2 min 9 s |
| iOS 18 | Xcode 16.4 (16F6), Swift 6.1.2, SDK 18.5 | iPhone 16, iOS 18.5 | 171 of 171 | New York: 171 of 171 | 0, 0 | 6 min 52 s |
| iOS 26 | Xcode 26.3 (17C529), Swift 6.2.4, SDK 26.2 | iPhone 17, iOS 26.2 | 171 of 171 | New York: 171 of 171 | 0, 0 | 8 min 58 s |

I also counted in the raw logs of this run, without my scripts: 342 passed lines (171 twice) for each iOS version, no failed line, no compiler warning or error in our code, and the target `arm64-apple-ios18.0`.

### Repeat with the final workflow: [51716004536](https://github.com/YourFavLittyGeek/Calender/actions/runs/51716004536)

After the complete run I changed only how failures are named and one action's version, in `13a88d8`, `d82af73` and `2d203bc`. How the core is built and tested did not change. I repeated the run anyway, so that the evidence also exists for the final workflow.

**INCOMPLETE after the third and last attempt,** because GitHub had no Mac for iOS 26.

| Job | UTC | Second zone | Failed, skipped | Job time |
|---|---|---|---|---|
| Linux | 171 of 171 | Tokyo: 171 of 171 | 0, 0 | 2 min 12 s |
| iOS 18, on 18.5 | 171 of 171 | New York: 171 of 171 | 0, 0 | 7 min 43 s |
| iOS 26 | **Not run** | **Not run** | | |

**What this means:** the complete run is the verification of C1.1. `ios_verify.py`, which builds and tests, is the same file in both. In this repeat, the iOS 26 job did not run, and that has not changed.

**Added later on 25 December 2026:** all three jobs have since run together with the final verdict script, in the [check of pull request 1](https://github.com/YourFavLittyGeek/Calender/actions/runs/51724453403). It was VERIFIED, with 70 of 70 tests on Linux, iOS 18.5 and iOS 26.2. It tested the core of `main`, not C1.1.

### Optional macOS job: [51707485414](https://github.com/YourFavLittyGeek/Calender/actions/runs/51707485414)

Started before I1, for the same commit. On the first attempt no Mac was free. On the second it passed 171 of 171 in UTC and New York with Swift 6.1.2. C1.1 therefore meets the older macOS rule too.

## Does it notice failures?

I broke things on purpose, on the temporary branch `i1-trial/faults`. **None became green.**

| Trial | Expected | Result | Run |
|---|---|---|---|
| A test that fails | Test failure | **FAILED.** Linux and iOS 18 both ran 172 tests and found exactly this one, by name. iOS 26 never got a Mac | [51714800799](https://github.com/YourFavLittyGeek/Calender/actions/runs/51714800799) |
| Code that needs iOS 26 | Build failure on both | **FAILED.** iOS 18: "cannot find 'UIGlassEffect'". iOS 26: "only available in iOS 26.0 or newer". Linux also reported the conditional compilation | [51712590039](https://github.com/YourFavLittyGeek/Calender/actions/runs/51712590039) |
| A simulator and an Xcode that do not exist | Simulator unavailable, configuration error | **INCOMPLETE.** iOS 18: "no iPhone 16 with iOS 18.0", with a list of what exists. iOS 26: "Xcode 26.9 wanted, found: Xcode 26.3" | [51714803872](https://github.com/YourFavLittyGeek/Calender/actions/runs/51714803872) |
| Cancelled while both iOS jobs waited | Incomplete | **INCOMPLETE.** Both iOS jobs: infrastructure unavailable. Linux: stopped | [51712942946](https://github.com/YourFavLittyGeek/Calender/actions/runs/51712942946) |

**One defect found this way.** When GitHub has no Mac, it hands the workflow the word "abandoned", not "cancelled". My first version was red, but called it "stopped". It is corrected in `2d203bc`, has a test, and was then seen to work with a real shortage.

Tested only with simulated tools, not on a real Mac: a wrong commit, a changed checkout, a simulator that does not start, a crash without a result, missing or altered evidence, and a fourth attempt.

## Infrastructure failures and retries

No test or build failure was ever retried. Every retry below followed a missing Mac.

| What | Attempt | Run | Outcome |
|---|---|---|---|
| **C1.1, complete run** | 1 | [1](https://github.com/YourFavLittyGeek/Calender/actions/runs/51711350280/attempts/1) | Verified. iOS 18 waited 5 minutes |
| **C1.1, repeat** | 1 | [1](https://github.com/YourFavLittyGeek/Calender/actions/runs/51713057296/attempts/1) | No Mac for either iOS job, given up after 15 minutes |
| | 2 | [1](https://github.com/YourFavLittyGeek/Calender/actions/runs/51716004536/attempts/1) | The same |
| | 3, the last | [2](https://github.com/YourFavLittyGeek/Calender/actions/runs/51716004536/attempts/2) | iOS 18 passed. No Mac for iOS 26. **Limit reached, stopped** |
| Failing test | 1 | [1](https://github.com/YourFavLittyGeek/Calender/actions/runs/51712587579/attempts/1) | Linux caught it. No Mac for iOS |
| | 2 | [1](https://github.com/YourFavLittyGeek/Calender/actions/runs/51714800799/attempts/1) | The same |
| | 3, iOS 18 only | [2](https://github.com/YourFavLittyGeek/Calender/actions/runs/51714800799/attempts/2) | iOS 18 caught it |
| Missing simulator and Xcode | 1 | [1](https://github.com/YourFavLittyGeek/Calender/actions/runs/51712592313/attempts/1) | Xcode caught. No Mac for iOS 18 |
| | 2 | [1](https://github.com/YourFavLittyGeek/Calender/actions/runs/51714803872/attempts/1) | The same |
| | 3, iOS 18 only | [2](https://github.com/YourFavLittyGeek/Calender/actions/runs/51714803872/attempts/2) | Simulator caught |
| macOS, optional | 1, 2 | [1](https://github.com/YourFavLittyGeek/Calender/actions/runs/51707485414/attempts/1), [2](https://github.com/YourFavLittyGeek/Calender/actions/runs/51707485414/attempts/2) | No Mac, then passed |

I started new runs for some second attempts, because a retry on GitHub always uses the old workflow. I counted them towards the three myself. The workflow did not: for it, each new run began at attempt 1.

For C1.1 at `358f236` there were four separate runs of the new workflow in all, with five attempts: the complete run, the cancelled one below, and three attempts of the repeat. One more run, [51712929388](https://github.com/YourFavLittyGeek/Calender/actions/runs/51712929388), I cancelled after about a minute because a newer workflow replaced it.

## Limitations

- **iOS 18.0 to 18.4 were not tested.** 18.5 is the oldest simulator on the machine. The compiler does check that nothing newer than 18.0 is used.
- **No physical iPhone,** and no app: only the core exists.
- **GitHub's Macs are often missing.** In I1, 11 of 22 requests for one were served. The others ended after 15 minutes. Then the result is INCOMPLETE and merging waits. This was a holiday, so it may be better on other days.
- **The repeat for C1.1 with the final workflow lacks iOS 26,** see above. A later run has it, for the core of `main`.
- **`main` is not protected.** GitHub does not enforce the Verification result. After merging I1, it can be made a required check. That is a setting for you to decide.
- **GitHub shows the workflow's commit beside a run started by hand.** The tested one is in its title and in the summary.
- **The limit of three attempts holds only within one run.** Over several runs it is a rule, see [above](#how-it-works).
- **The branch `i1-trial/faults` still exists,** because GitHub refused its deletion. It contains only the deliberate failures and must never be merged.
- The Xcode result files are deleted after 30 days. The numbers stay in this report.
- After any conditional compilation in the core, Linux stops until a job covers each branch of it.

## Untouched branches

| Branch | Commit, the same before and after |
|---|---|
| `main` | `2bed3ae` |
| `phase-c1/data-shapes` | `e1393cc` |
| `phase-c1.1/policy-corrections` | `358f236` |
| `phase-2/storage-evaluation` | `229ab1a` |
| `phase-ui-0/interface-architecture` | `c018c4e` |
| `phase-ui-0.1/decision-alignment` | `8db7b77` |
| `docs/iphone-first-strategy`, `docs/iphone-first-decisions` | `0709d89`, `9ea3f15` |

## Decisions I need

1. Do you approve merging I1?
2. Do you approve merging C1.1? Its four technical requirements are met by the complete run.
3. In which order? I recommend I1 first. `main` then has the workflow, and C1.1's merge is tested on iOS by itself.

You decided that the complete run is accepted, and that iOS 26 is not repeated only to get a second complete result.
