# The app

**Status:** the mockup UI has been applied to the real app and wired to the
core. It has not compiled or run yet — there is no Swift compiler on the
machine where it was written, so the first build is CI on macOS, and how the
animation feels still needs a Mac or an iPhone. It has not run on a real
iPhone yet.

`App/Calender.xcodeproj` is the iPhone app. It uses `Packages/Core` for the rules and `Packages/Persistence` for the database. Files placed in `App/Calender` belong to the app automatically. The app target links Domain, Application and Persistence only, so screens use `PlanningCoordinator` rather than naming RecurrenceEngine or SchedulingEngine types.

## What it does

- Three rooms: Areas, Today and Calendar. Swipe between rooms, or tap the floating glass tab bar (light icon over label, selected tab a filled capsule that slides with matched geometry and lifts slightly; the spatial dots and whisper label only supplement it). Swipe and tap drive the same selection; the capsule/dots follow once the page settles after a swipe (immediately on tap) so the bar animation never fights the paging. It opens in Today by default (Settings → Start room). The floating + adds a task from any room.
- Two themes from the mockup: AMOLED black and warm paper, following the system appearance by default (Settings → Appearance can pin either). Stored area/project colors get a darker (light) or lighter (dark) partner for text and icons so they reach 4.5:1; dots and rings keep the stored color.
- **Areas** are the real categories — the nine built-in ones are created once, as real records, on first launch — shown as flat color book spines on one thin shelf line — design B, minimal floating (spine height = open tasks, vertical name, count badge, light icon; the selected spine lifts with a soft shadow in its own color, an empty area dims, a dashed ALL spine clears, more than six areas scroll the shelf) that filter the room, sharing the selection with Today's pills; long-pressing a spine opens Manage Areas or New Area. Selecting an area filters the project grid, routines and open tasks to that area (the section headers name it, "Show all", tapping the spine again, or the ALL spine returns to All, and the dashed New Project card creates in the selected area). Projects are a grid of cards led by their next open task (an unfinished project with none says "No next task" in amber), with progress rings (the core's progress calculator), task counts and the next milestone as a chip; a dashed card at the end of the grid creates a project. A project opens to its tasks, milestones (add, complete, target day) and a dependency panel that validates a link before adding it and shows the exact refusal (itself, duplicate, cycle, own subtask/parent). Routines show seven dots for the last seven days (filled when completed that day, from the same occurrences the streak counts) with the streak as small text, and every open task is below, grouped by project (collapsible, unfiled last) with the same four swipe actions as Today. New projects and areas are created here.
- **Today** has the ambient glow tinted by the selected area, a centered desk-calendar page showing only today's date (metallic rings, red weekday, huge Didot day number, month/year), a small 34pt circular progress ring in the page's bottom-right corner that fills as tasks complete (% in the center, checkmark when all done; no ratio or done/planned text, overdue line only), area filter pills, and the core's lists (Overdue, Schedule, To do, Tomorrow, Coming up) as cards in a scroll view, each with a custom swipe drag. Completed tasks are in a collapsible drawer. Occurrences show their streak and open the repetition sheet.
- **Swipe actions** on Today cards (and on the grouped open-task cards in Areas): exactly four, each automatic on release, no revealed buttons — swipe left short completes/reopens, long starts Focus; swipe right short reschedules to tomorrow, long deletes to Trash (an occurrence is skipped instead, and says so). All four slots are configurable in Settings → Swipe Actions (Settings warns if Delete is put on a short swipe). The card tracks the finger, shows the action's icon and colour behind it, and release is velocity-aware: a flick commits, a flick back cancels. Rescheduling sets a task's planned day (deadline untouched) or moves only one occurrence. An action that does not apply to a card does nothing on that card; everything a card can do, including Archive and Reschedule…, is in its long-press menu and VoiceOver actions. Events and work blocks do not swipe. Swipe actions offer Undo for six seconds, with a countdown bar — the store's real history undo. A one-time peek of the first card teaches the gesture. See [ui-gestures.md](ui-gestures.md) for the gesture map, thresholds and recommendations.
- **Calendar** follows the reference video: a quiet centered hero (huge open-task count for the visible month, rolling odometer-style, gray "Remaining this month" / "Due in <Month>" subtitle), a spiral-bound pad (metallic gradient rings over punched holes, gradient paper with warm border and top highlight, two stacked page edges) that flips by peeling the page up over the rings — next month underneath, blank page-back curl on the fold, drag follows the finger, chevrons do the same, Reduce Motion crossfades — and an Upcoming list below (area icon tile, title, gray relative date, estimate/time at right, By date / By area sort). Days with something on them show one area icon tile instead of the number, with a tiny date badge; milestones get a diamond tile; today is a filled black circle (white in dark) with a tiny TODAY caption under it — the caption line is reserved on every cell so the grid never shifts — and the selected day a subtle gray circle; no dots. Text is tabular and baseline-aligned: month/year with the chevrons, weekday labels centered over fixed 44pt day rows, Upcoming durations right-aligned. The month grid starts on the Settings first weekday (Monday by default). Tapping the month name (with its ⌄) opens a year jump inside the pad: twelve mini months with open-task counts (counted as the hero counts), the displayed month filled, the current month dotted and ringed, year chevrons to move years; tapping a month peels there if adjacent and crossfades if far. A dashed "Add task on <selected day>" button under the pad, and long-pressing any day (Add task on … / Go to today menu), open quick capture pre-dated to that day — shown as a Planned pill, overridable by typing a day. A small Month/Week switch sits by the hero; week mode keeps the hourly timeline: working hours unhatched, off-hours hatched, blocks/events/occurrences placed by time, overlaps dashed and marked, a now line, and dashed suggested slots for the first unscheduled task. The unscheduled tray lists open tasks without a block and offers real free slots from the scheduling engine (inside working hours, clear of events and blocks, never in the past, not past the deadline); tapping one books it, after re-checking it is still free. If no working hours exist yet, the tray offers one tap to create Monday–Friday 9–5 as real records — nothing is seeded silently.
- **Quick capture** understands typed text live: each part pops in as a pill (tap × to put its words back in the title), warnings appear before saving (unknown `#project`/`@area`, outside working hours, overlapping something), and what will be saved is shown first. `#Project` and `@Area` resolve against real records; an unknown name stays in the title and is never created silently.
- **Repetition sheet** for one occurrence: complete, skip, undo, move only this occurrence to tomorrow, or shift this and all future occurrences one day later (daily/weekly/selected-weekday series; monthly/yearly shifting needs the repetition editor and says so). Results and refusals are shown inline.
- **Focus** starts from a task's timer button: a full-screen overlay with a live ring and timer from the real session, pause/resume, extend by the Settings step (5 minutes by default), finish, and minimize to a persistent pill above the rooms. The timer follows the session's timestamps, so it stays right while the app is closed.
- Completes and reopens tasks. A task with open subtasks is not completed.
- Makes a backup once a day. Backups are on the iPhone, so deleting the app deletes them.
- **Menu** (one round button, top-trailing on every room; no loose top icons, no fourth room) opens a sheet with Settings, a quick Appearance row (System/Warm Paper/AMOLED, same setting), and Search/Inbox/Archive/Trash with real counts; rows dismiss the menu then present their sheet. **Settings** presents every component of [settings-design.md](settings-design.md) in eight sections (General · Today & Capture · Calendar & Scheduling · Focus · Areas & Projects · Data & Backup · Coming Later · About & Advanced): appearance, start room, card density, haptics and reduce-animation toggles; swipe actions, completed-section default, coming-up window, auto-archive, default area and default duration for quick capture (shown as "default" pills, overridden by typing) and conflict warnings; a working-hours editor saving real records, first weekday, default calendar mode, timeline hours, suggestion count, buffer between blocks (suggestions that would sit closer are hidden); focus length/extend step/complete-on-finish; manage areas (rename, color, icon, reorder, delete to Trash) and projects (rename, area, color, progress method, archive, delete to Trash) and the new-project progress default; backups with back-up-now and real restore (the present state is kept first), JSON export, Trash retention, storage used; version, speed test, acknowledgements, diagnostics export (counts only), swipe-hint reset, reset hints/settings. Components whose subsystem does not exist yet — notifications, Apple Calendar integration, Live Activity, end-of-focus sound, import, delete-all-data — are presented marked "Not built yet" and disabled; they store nothing.
- If the database cannot be opened, it says so and leaves the file alone. It never starts with an empty one instead.
- Speed test, in Settings: 10,000 invented tasks in a separate place, removed afterwards. No demo or seeded task data exists in the app itself.
- Motion is interruptible springs throughout (selection pills, segmented control, checkbox and strikethrough, staggered card entrances, odometer digits, page flip), all gated by Reduce Motion, with haptics on completion and room changes. Every drag or swipe action also has a visible button, and touch targets are at least 44pt.

**Not built:** the Live Activity / Dynamic Island (needs a widget extension target; the in-app focus pill is not a substitute and does not pretend to be one), creating or editing routines and repetition rules (the editor), editing tasks after creation (areas and projects are editable in Settings), search, Inbox/Archive/Trash screens, a general undo/history screen (swipe actions already offer undo), reminders and notifications, real calendar (EventKit) sync, importing an export, deleting all data from inside the app. The calendar reads work blocks, events and occurrences about a year either side of today; flipping further than that shows tasks by their planned/deadline day but no blocks or occurrences.

"Calender" and `com.yourfavlittygeek.calender` are temporary. For the iPhone, an app with another bundle ID is another app, with its own empty database.

## Put it on your iPhone

You need a Mac with Xcode that supports the iOS version of your iPhone, a cable and a free Apple account.

1. Open `App/Calender.xcodeproj` in Xcode.
2. In Xcode's settings, under Accounts, sign in with your Apple account.
3. Select the project, the target Calender, then Signing & Capabilities. Choose your personal team. If Xcode says the bundle ID is taken, add something to its end, and keep it from then on.
4. Connect the iPhone and choose it at the top of the window. If iOS asks, switch on Developer Mode in Settings, Privacy & Security.
5. Press Run. The first time, trust your account on the iPhone in Settings, General, VPN & Device Management.
6. In the app, open Settings, Speed Test and tap Start. Then share the results.

Do not commit the change that step 3 makes to the project: it contains the ID of your team, and this repository is public.

With a free account the app stops opening after 7 days. Press Run again to renew it. Your tasks stay, as long as you do not delete the app.

## Checks

`.github/workflows/app.yml` builds the app for iPhone without a signature, then uses it in the simulator (iOS 18.5) and keeps pictures: the rooms by swipe and by bar (including the built calendar), flipping months and weeks, quick capture showing what was understood, Settings showing Swipe Actions and every settings section, a task that survives ending the app, the speed test, dark mode with large text. The speed there does not count.


## Design refinements (local, after 563734e)

- Quick capture is a paper slip/receipt: perforated top edge, stamped parsed labels, receipt lines with dotted leaders, black Save pill. Behavior/identifiers unchanged.
- Focus is a desk-lamp glow: dark ambient, breathing warm glow (static under Reduce Motion/Reduce Animation), Didot timer, thin arc, glass pills; minimized pill matches.
- Project detail opens as a book chapter: spine-color band, Didot title, "Page x of y" progress, milestones as roman-numeral chapter marks.
- App icon (designed: spiral rings, red weekday, large serif day number; light/dark/tinted 1024) — assets and ASSETCATALOG wiring are held locally pending binary upload, not yet in this repo.
- Week timeline hierarchy polish; Settings paper cards with light-icon badges (all labels/order preserved).
- Designed empty states; one-time welcome sheet (welcome.seen.v1, skipped under -uiTesting).
- Routines wear bookmark ribbons; task-card context line (area dot + project) with tabular meta.
- Search / Inbox / Archive / Trash surfaces from the menu sheet, real data: archive unarchive and trash restore (with missing-container choice) via AppModel; search covers current + archived, not deleted.

## Design audit plan executed (2026-12-25)

Branch `claude/friendly-rubin-jtdkff` @ fe8f775 functional fixes incorporated
(tab `Color.ink` readability, swipe spring velocity units, card identity by
item, feedback hosts, past-day confirmation, tomorrow semantics, capture text
retention, export on request, Inbox `@MainActor`, peel mask, test reliability).
Phase 1 tokens in Design.swift: TypeScale (Didot display + SF 22/17/16/15/14/
12/11, caption = meta only, tabular numbers), warm ink/secondaryText,
Spacing, Radius (card 20/sheet 28/control 14/tile 10/pill 99), light-only
tokenShadow, light icon weight. Phase 2 per-screen values applied (tab
unselected ink 55%, Didot 34 room titles, desk page 232/ring 36, spine lift
shadow 35%, calendar hero Didot 64/day 16/tile 28, slip radius 12/mono 16/
stamps, Focus glow ≤0.35, Settings icon tile 30). Phase 3: 72/128/10 swipe
constants and 220ms capsule delay marked DEVICE-TUNE; Reduce Motion audit.
Phase 4 (CI screenshots light+dark vs mockup, contrast, Dynamic Type) still
requires a build/device. App icon assets/wiring remain held locally pending
binary upload.
