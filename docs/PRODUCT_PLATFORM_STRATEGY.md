# Product platform strategy

**Decided by you on 25 December 2026: the first release is for iPhone only.** This document records what that means. It changes no code.

| Document | Answers |
|---|---|
| This one | What is decided, what is deferred, what it conflicts with |
| [Roadmap](DEVELOPMENT_ROADMAP.md) | What is built, in which order, and the class of every objective |
| [Testing and CI policy](IOS_TESTING_AND_CI_POLICY.md) | Which test proves what |
| [Release acceptance](IPHONE_RELEASE_ACCEPTANCE.md) | What must be true before the first release |
| [I1 proposal](I1_IOS_CI_PROPOSAL.md) | How the first iOS job in CI would work |

## The decision

| | First release |
|---|---|
| Device | iPhone only |
| Minimum system | iOS 18 |
| Technology | Native Swift and SwiftUI |
| Data | On the iPhone. Everything except optional online features works offline |
| Interface | iPhone navigation, layouts, gestures and accessibility |

**Deferred to a possible later phase:** the iPad interface, the Mac app, its installer and distribution, and release testing on both. They are deferred, not rejected. Their existing designs stay on record.

**No product feature is removed.** Projects, routines, calendars, reminders, assistant, dependencies and automation all stay in the [roadmap](DEVELOPMENT_ROADMAP.md#every-objective-classified).

## What this does not mean

- **A Mac is still needed to build the app.** Only the Mac *app* is deferred. Xcode, the simulator, signing and installing on an iPhone all need macOS.
- **iPhone does not mean one screen size.** iPhone Duo has a [compact outer and a regular inner display](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo), and large iPhones are wide in landscape. The app must resize with standard components and size classes. It gets no iPad layout and nothing made for folding (P3).
- **The core keeps its macOS setting.** `Package.swift` lists iOS 18 and macOS 15. The second entry lets the core's tests run on a Mac. It is not a promise of a Mac app and costs nothing.

## Architecture

| Keep | Why it also serves the iPhone |
|---|---|
| Pure Swift logic that imports only Foundation | Tests run in seconds on Linux, without a simulator |
| Logic separate from the interface | Views, widgets, Siri and notifications use the same rules |
| Storage behind protocols | The storage decision stays open |
| Approval first: suggestions are data until you approve | Needed for rescheduling, automation and the assistant |
| Your data stays on the device | No account or server |
| Recurrence and scheduling engines with a supplied clock and time zone | Travel and clock changes can be tested |

| Avoid | Instead |
|---|---|
| Interface layers that hide which platform they run on | SwiftUI directly, for iPhone |
| Mac code: menu bar, Settings window, several windows, inspector | Nothing until that phase |
| iPad navigation: sidebar, columns beside each other | Tab bar and navigation stack |
| `#if os(macOS)` and empty targets "for later" | Add them when they are needed |
| A framework or permission without a feature that uses it | Add it with the feature |

What makes iPad and Mac possible later is already there: the core does not know its platform. Nothing more needs to be prepared.

## Conflicts with existing requirements

| # | Existing statement | Where | Resolution |
|---|---|---|---|
| K1 | iPhone, iPad and Mac together | `README`, `architecture.md`, [phase 0 plan](phase-0-plan.md) Q1 and sections 2, 3 and 9 | **Replaced** by this decision. Notes added |
| K2 | N3a is done "on all three platforms" | UI-0.1 roadmap | iPhone only |
| K3 | iPad and Mac columns, sidebar, inspector, keyboard shortcuts, menu bar capture, Mac sketches | UI-0.1: responsive layouts, interactions, screens, design system | **Kept as a record, not built.** The compact column applies |
| K4 | Inbox access through the sidebar and ⌘6 | UI-0.1, D11 | The iPhone ways remain: first row in Tasks, a row in Today, and "Show" after capturing. The five sections are unchanged |
| K5 | C1.1 counts as complete only after macOS CI passed on its final commit | Your C1.1 instructions | **Replaced** on 25 December 2026 by an iOS build and simulator tests, see [P1](#why-the-rule-for-c11-changed) |
| K6 | Every phase is tested on Linux and macOS CI | Cloud roadmap on the audit branch | Replaced by the [three categories](IOS_TESTING_AND_CI_POLICY.md) |
| K7 | Speed is measured on your M3 Mac | Storage evaluation, S1 | An iPhone decides about speed. The Mac measurements can still compare the two candidates. **The storage decision itself is unchanged and open** |
| K8 | A local model on your Mac answers the iPhone | Phase N7 | Kept, but deferrable. It needs a Mac at home, though no Mac app |
| K9 | Sync between devices | Phase N8 | Loses its main reason with one device. Deferred to the iPad and Mac phase. Backup and export become more important |
| K10 | The assistant and automation are requirements, and calendars came after the "first usable version" | Phase 0, UI-0.1 | One milestone is not enough. The roadmap now separates **first usable build** and **first release**. The assistant and automation follow after it (P2), and remain requirements |

UI-0.1 and the audit are on their own branches and were not changed. If their text disagrees with this document, **this document applies**. Their text can be aligned once you approve both.

## Effect on C1.1

C1.1 changes only portable logic: category A of the testing policy. Its status is kept in the [testing policy](IOS_TESTING_AND_CI_POLICY.md#c11-status). Nothing in C1.1 has to be rewritten for this decision.

## Effect on later phases

| Phase | Effect |
|---|---|
| **C2 to C10** | Unchanged in content. Linux verifies their logic, and an iOS build in the simulator confirms it |
| **I1, new** | A CI job that builds and tests for iOS. **It must come before C1.1 can be merged.** See the [proposal](I1_IOS_CI_PROPOSAL.md) |
| **S1 storage** | Same contracts and same open choice. Final tests in the simulator and on an iPhone |
| **C11, UI-1, N3** | Smaller: one platform, no adaptive navigation trial for iPad, sketches for iPhone width only |
| **N4, N5** | Part of the first release, and tested on a physical iPhone |
| **N6** | iPhone widgets and Siri remain. Menu bar and other Mac parts are deferred |
| **N7** | Unchanged, after the first release (P2) |
| **N8** | Sync is deferred. Direct Google access only if Apple Calendar turns out not to be enough |

## Decisions of 25 December 2026

Recorded after your review of the first version of this document, which asked them as P1 to P5.

| # | Question | Recommended then | **Decided** |
|---|---|---|---|
| **P1** | What must C1.1 pass? | Linux for approval, iOS before merging | **All four:** the 171 Linux tests on the exact final commit; a build against the iOS 18 SDK on an Apple machine; passing iPhone simulator tests; and results that name the exact commit |
| **P2** | May the assistant and automation come after the first release? | Yes | **Yes.** Advanced assistant and automation features are deferred. Places to add them later are kept, the features are not built |
| **P3** | Support the inner display of iPhone Duo? | Yes, by resizing | **Adaptive layout where possible.** The app uses the space it has. No interface made for folding phones |
| **P4** | Keep the iPhone app off Macs? | Yes, until tested | **iPhone only.** No Mac distribution, interface, installer or release workflow. Nothing should needlessly prevent it later |
| **P5** | Xcode, iPhone, membership? | | Mac and iPhone: **yes.** Membership: **open,** see [below](#still-open-your-equipment) |

### Why the rule for C1.1 changed

| | Before | Since 25 December 2026 |
|---|---|---|
| **Rule** | macOS CI had to pass on the exact final commit | iOS build and simulator tests take its place |
| **Reason** | iPhone, iPad and Mac were planned together | The first release is for iPhone only. A macOS test says nothing certain about iOS |
| **Applies to** | Phases 1.2 and C1, and C1.1 until now | C1.1 and everything after it |

- **This is not a lighter rule.** It asks for something that has never been done in this project.
- **A missing Mac still blocks C1.1.** The job is then open, neither passed nor failed.
- **A physical iPhone is not needed** to approve a correction of the logic. It is needed before the first release.
- **Older results stay as they were reported.** Reports from before this date are not changed, and their macOS passes are not renamed to iOS passes.

### What the decisions leave as detail

- **P2:** the approval step for suggestions stays in the first release, because suggested times need it. It is also the place where the assistant and rules connect later.
- **P4:** Apple offers iPhone apps on Macs with Apple silicon by default, unless you [opt out](https://developer.apple.com/documentation/apple-silicon/running-your-ios-apps-in-macos). I read "iPhone only" as opting out when the app is first uploaded. It is one setting and can be reversed. Tell me if you meant something else.

## Still open: your equipment

**Answered on 25 December 2026:** you have a Mac and an iPhone. Testing is on the iPhone first, and on the Mac when needed. The membership is still open.

| Question | What depends on it |
|---|---|
| Do you have access to a Mac with Xcode? | Designing and judging the interface, and installing the app on an iPhone. Without one, GitHub's Macs can only build and run simulator tests |
| Do you have an iPhone with iOS 18 or later? | Every test on a physical iPhone, and so the release |
| Do you have an Apple Developer Program membership? | Distribution, see below |

**A paid membership is not needed to begin.**

| | Free Apple account | Paid membership |
|---|---|---|
| Xcode and simulator | Yes | Yes |
| Installing on your own iPhone | Yes, [for 7 days at a time](https://developer.apple.com/support/compare-memberships/). Then it must be built and installed again. At most 3 apps and 3 devices | Yes, for much longer |
| TestFlight | No | **Required** |
| App Store | No | **Required** |

None of this blocks I1, C2 or the other cloud phases.
