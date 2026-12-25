# UI implementation roadmap

Phase UI-0, for review. **Nothing starts without your approval.** Phase names match the existing [cloud roadmap](https://github.com/YourFavLittyGeek/Calender/blob/audit/cloud-compatible-development-roadmap/docs/CLOUD_COMPATIBLE_ROADMAP.md).

This phase covers the written part of its phase C11. What remains of C11 is the clickable sketches.

## What the screens wait for

```mermaid
flowchart LR
    UI0[UI-0 this specification] --> D[Your decisions]
    C1[C1 approval] --> C2[C2 contracts]
    D --> C2
    C2 --> C3[C3 task lifecycle] --> C4[C4 lists and search]
    C2 --> S1[S1 storage, your decision]
    D --> SK[C11 clickable sketches]
    C4 --> N3a
    S1 --> N3a
    SK --> N3a[N3a app frame and tasks]
    N3a --> N3b[N3b projects, routines, Today]
    N3b --> N4[N4 notifications]
    N3b --> N5[N5 calendars]
    N3b --> N6[N6 board, timeline, widgets]
    N5 --> N7[N7 assistant and rules]
```

| Needed first | Screens that wait for it |
|---|---|
| **C2** contracts, undo, history with old and new values | All |
| **C3** Trash with its 30 days, archive, bulk, templates | S3, S5, S6, S14, S15 |
| **C4** queries, filters, search, entry rules | S1, S3, S4, S5, S13 |
| **C5** project dates, expenses, timeline | S7, S8 |
| **C6** statistics, reminder planning | S11, S12 |
| **C7** workload and suggestions | S1, S2, S10 |
| **C8** export, import, files | S16, attachments |
| **C9, C10** rules and assistant | S17, S18, S20 |
| **S1** storage | Anything you use for real |

No screen depends on **which** database is chosen. Two needs do depend on storage quality: changes that apply completely or not at all, and lists that load in pieces.

## Phases

Size is small, medium or large, and is not a time estimate.

### C11, second part: clickable sketches (cloud)

- **Contains:** HTML sketches of Today, Capture, Inbox, task detail, schedule change, past pause, correcting a past day and approval, for iPhone and Mac widths. Invented data, labeled as such. Not part of the product.
- **Done when:** you have tried the seven flows and corrected what is wrong.
- **Limit:** they test structure and wording, not the native feel. **Size:** small.

### N3a App frame and tasks (Mac)

- **Contains:** Xcode project, adaptive navigation, design tokens, S3, S4 without voice, S5 as a list, S6, S13, S14, S15, basic S16, S21, undo, all states.
- **First step:** a small trial of adaptive navigation, see the risk below.
- **Done when:** you can manage tasks for a week with it, on all three platforms, and the [checklist](ACCESSIBILITY_AND_ERROR_STATES.md#checklist-for-each-screen-before-it-counts-as-done) passes. Export works from the first version. **Size:** large.

### N3b Today, projects and routines (Mac)

- **Contains:** S1, S2, S7, S8 without timeline and budget, S10, S11, S12, and S9 with work blocks and deadlines only.
- **Done when:** a day can be planned and reviewed in the app. **Size:** large.

### N4 Notifications (device)

Reminders, their actions, quiet hours, hidden titles. **Size:** medium.

### N5 Calendars (device)

S9 with real calendars, read only. Two-way for each calendar afterwards, with conflicts. Always on a throwaway calendar first. **Size:** large.

### N6 Breadth (Mac and device)

Board, timeline, budget, widgets, Siri, menu bar capture, voice. **Size:** large, best split by what you miss most.

### N7 Assistant and rules (Mac, supported device)

S17 to S20. Rules that ask first, then the assistant on the device, then your Mac, then optional cloud. Actions without asking are a separate approval. **Size:** large.

### N8 Sync and Google

Not specified here. It adds sync states and conflicts between devices.

## First usable version

| In | Later |
|---|---|
| Capture by typing, Inbox, lists, task detail with subtasks and deadlines | Board, timeline, dashboard sizes |
| Projects with milestones and progress | Budget, expenses, templates |
| Routines with streaks, pauses and schedule changes | Statistics, routine templates |
| Today, planned days, work blocks | External calendars |
| Search, Archive, Trash, undo, export | Saved filters beyond simple ones, import merging |
| Light, dark, Dynamic Type, VoiceOver, keyboard | Widgets, Siri, voice |

## What needs a Mac or a device

| Needs | To verify |
|---|---|
| **Mac with Xcode** | That it builds, previews, SF Symbols, system look on OS 18 and on 26 and later, keyboard shortcuts, menus, window sizes, Settings window |
| **Simulator** | Size classes, iPad windows, iPhone Duo poses, text sizes, automated accessibility checks |
| **iPhone or iPad** | Gestures, one-hand use, haptics, VoiceOver, notifications, voice, speed, calendar permission |
| **Supported hardware** | Apple's on-device model |

GitHub's Macs can compile and run simulator tests. They cannot judge how it feels, and are sometimes unavailable.

## Technical notes for the first Mac session

- **Adaptive navigation:** `TabView` with [`sidebarAdaptable`](https://developer.apple.com/documentation/swiftui/tabviewstyle/sidebaradaptable) is available from iOS 18 and macOS 15. Developers [report problems](https://developer.apple.com/forums/thread/762803) when a split view sits inside it on iPad. Try it against switching between `TabView` in compact and `NavigationSplitView` in regular width, and check that the selection survives.
- **System look:** apps built with a current SDK adopt it automatically in standard components. Test the same screen on iOS 18 and on a current version.
- **View models** receive domain values and simple list rows, as approved in Phase 0. They do not know the storage.
- **Texts** go into a string catalog from the first screen.
- **Screens use use cases only.** A rule such as "ask about open subtasks" is answered by the core, and the screen shows the question.

## Recommended next phase

**C2, contracts and in-memory store,** once C1 with C1.1 is approved. D1 is decided. Every screen here needs it, and it can be finished in the cloud. Three findings of this phase should go into its scope:

1. History entries with the fields of [S19](AI_INTERFACE_AND_APPROVAL_FLOWS.md#s19-activity) (G2, D9).
2. The shape of a proposal, so that approval, undo and history share one form (G3).
3. The planned day (G1), approved with D1.

The clickable sketches can run beside it, since they do not touch the code.
