# Product platform strategy

**Decided by you on 25 December 2026: the first release is for iPhone only.** This document records what that means. It changes no code.

| Document | Answers |
|---|---|
| This one | What is decided, what is deferred, what it conflicts with |
| [Roadmap](DEVELOPMENT_ROADMAP.md) | What is built, in which order, and the class of every objective |
| [Testing and CI policy](IOS_TESTING_AND_CI_POLICY.md) | Which test proves what |
| [Release acceptance](IPHONE_RELEASE_ACCEPTANCE.md) | What must be true before the first release |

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
- **iPhone does not mean one screen size.** iPhone Duo has a [compact outer and a regular inner display](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo), and large iPhones are wide in landscape. The app must resize with standard components and size classes. It gets no iPad layout for this.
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
| K5 | C1.1 counts as complete only after macOS CI passed on its final commit | Your C1.1 instructions | Conflicts with "macOS-specific application tests are not required". See [C1.1](#effect-on-c11) and P1 |
| K6 | Every phase is tested on Linux and macOS CI | Cloud roadmap on the audit branch | Replaced by the [three categories](IOS_TESTING_AND_CI_POLICY.md) |
| K7 | Speed is measured on your M3 Mac | Storage evaluation, S1 | An iPhone decides about speed. The Mac measurements can still compare the two candidates. **The storage decision itself is unchanged and open** |
| K8 | A local model on your Mac answers the iPhone | Phase N7 | Kept, but deferrable. It needs a Mac at home, though no Mac app |
| K9 | Sync between devices | Phase N8 | Loses its main reason with one device. Deferred to the iPad and Mac phase. Backup and export become more important |
| K10 | The assistant and automation are requirements, and calendars came after the "first usable version" | Phase 0, UI-0.1 | One milestone is not enough. The roadmap now separates **first usable build** and **first release**, see P2 |

UI-0.1 and the audit are on their own branches and were not changed. If their text disagrees with this document, **this document applies**. Their text can be aligned once you approve both.

## Effect on C1.1

C1.1 changes only portable logic: category A of the testing policy. At its final commit `358f236`:

| Question | Answer |
|---|---|
| Is the logic verified? | On Linux yes: 171 of 171 tests in UTC and Tokyo in [CI](https://github.com/YourFavLittyGeek/Calender/actions/runs/51707485414), and in five time zones in the development container |
| Did macOS fail? | **No.** GitHub had no free Mac and cancelled the job after 15 minutes, before its first step. That is *infrastructure unavailable*. It is being started again |
| Is it verified for iOS? | **No.** No commit of this project has ever been compiled for iOS. CI built the package only for Linux and macOS. The passed macOS runs of `main` and C1 do not prove iOS either |
| Does it need a Mac app test? | No |
| Is it approved? | **No.** That is your decision, see P1 |

Nothing in C1.1 has to be rewritten for this decision.

## Effect on later phases

| Phase | Effect |
|---|---|
| **C2 to C10** | Unchanged in content. Linux verifies their logic, and an iOS build in the simulator confirms it |
| **I1, new** | A CI job that builds and tests for iOS. Best before the first Apple code, and possible right after C1.1 |
| **S1 storage** | Same contracts and same open choice. Final tests in the simulator and on an iPhone |
| **C11, UI-1, N3** | Smaller: one platform, no adaptive navigation trial for iPad, sketches for iPhone width only |
| **N4, N5** | Part of the first release, and tested on a physical iPhone |
| **N6** | iPhone widgets and Siri remain. Menu bar and other Mac parts are deferred |
| **N7** | Unchanged, after the first release (P2) |
| **N8** | Sync is deferred. Direct Google access only if Apple Calendar turns out not to be enough |

## Decisions I need

| # | Question | Recommendation |
|---|---|---|
| **P1** | What must C1.1 pass before you approve it? | Accept the Linux result for its **logic**, and make the first iOS job (I1) a condition for **merging**. The macOS job stays useful but optional |
| **P2** | May the assistant and automation come in an update after the first release? | Yes. They stay required for the product. The approval step they need is built for the first release, because suggested times use it |
| **P3** | Should the first release support the inner display of iPhone Duo? | Yes, by resizing. No special layout for it |
| **P4** | iPhone apps can also run on Macs with Apple silicon unless you [opt out](https://developer.apple.com/documentation/apple-silicon/running-your-ios-apps-in-macos). Opt out? | Yes, until it has been tested |
| **P5** | Do you have Xcode on your Mac, an iPhone with iOS 18 or later, and a paid developer membership? (Q2 in phase 0) | A free account can install on your own iPhone, but the app must be [installed again after 7 days](https://developer.apple.com/support/compare-memberships/). TestFlight and the App Store need the paid one |
