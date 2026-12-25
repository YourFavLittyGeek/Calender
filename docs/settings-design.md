# Settings design — features and options

Feature design only (no visual design). Status: **Built** = presented in
Settings and working; **Presented — not built yet** = visible in Settings,
clearly marked "Not built yet" and disabled, because its subsystem does
not exist yet. Every component below is presented (the user's call, so
the whole design can be refined together), but a not-built row stores
nothing and pretends nothing. As of the write-back build, no component
is in that state: everything below is built. Defaults are chosen so most people never
open this screen.

## 1. General

| Setting | Options | Default | Status |
|---|---|---|---|
| Appearance | System / AMOLED Black / Warm Paper | System | Built |
| Start room | Today / Areas / Calendar / Last used | Today | Built |
| First day of week | Monday / Sunday / System | Monday | Built |
| Card density | Comfortable / Compact | Comfortable | Built |

Not settings: time and date format follow iOS. Language follows iOS.

## 2. Today and tasks

| Setting | Options | Default | Status |
|---|---|---|---|
| Swipe actions (four slots: short/long in each direction, each automatic on release; reset) | Complete, Tomorrow, Reschedule…, Focus, Skip, Archive, Delete, None | Left short = Complete, long = Focus; right short = Tomorrow, long = Delete | Built |
| Completed section | Collapsed / Expanded | Collapsed | Built |
| Coming up window | 3 / 7 / 14 days | 7 | Built |
| Auto-archive completed | Never / After 1 day / 7 days / 30 days | Never | Built |
| Default task duration (estimate) | None / 15 / 30 / 45 / 60 min | None | Built |
| Default area for new tasks | None / each area | None | Built |

Delete has no confirmation setting: delete goes to Trash with Undo.
Undo-over-confirmation is the policy, not an option.

## 3. Calendar and scheduling

| Setting | Options | Default | Status |
|---|---|---|---|
| Working hours (per weekday, on/off + start/end) | time pickers | none until set (one-tap Mon–Fri 9–5 offered in the tray) | Built |
| Default calendar mode | Month / Week / Last used | Month | Built |
| Timeline hours | Working hours / All day | Working hours | Built |
| Slot suggestions shown | 1 / 3 / 5 | 3 | Built |
| Buffer between scheduled blocks | None / 5 / 10 / 15 min | None | Built |
| Conflict warnings in quick capture | On / Off | On | Built |

## 4. Focus

| Setting | Options | Default | Status |
|---|---|---|---|
| Default focus length | 15 / 25 / 45 / 60 min / task estimate | Task estimate, else 25 | Built |
| Extend step (+ button) | 5 / 10 / 15 min | 5 | Built |
| Complete task when focus finishes | On / Off | Off | Built |
| Live Activity / Dynamic Island | On / Off | On | Built (stage 2; see live-activity-design.md) |
| End-of-focus sound | System sound / None | None | Built (quiet chime at the planned end, app in front; respects the silent switch; finishing early does not play it) |

## 5. Notifications

Built (stage 1; see notifications-design.md). Off until enabled in Settings, where a preview slip precedes the iOS prompt.

| Setting | Options | Default |
|---|---|---|
| Morning planning reminder | time / Off | Off |
| Evening review reminder | time / Off | Off |
| Deadline reminder | At deadline / 1h / 1 day before / Off | 1h before |
| Routine reminders | On / Off | On |
| Badge | Overdue count / Today count / Off | Off |

## 6. Areas and projects

| Setting | Options | Default | Status |
|---|---|---|---|
| Manage areas (rename, color, icon, reorder, archive) | list editor | — | Built |
| Manage projects (rename, area, color, archive) | list editor | — | Built |
| New project progress | By tasks / By milestones / Manual | By tasks | Built |

## 7. Data and backup

| Setting | Options | Default | Status |
|---|---|---|---|
| Newest backup (shown, with date) | — | daily, automatic | Built |
| Back up now | button | — | Built |
| Restore from backup | list of backups | — | Built |
| Export data | file (JSON) | — | Built |
| Import data | file | — | Built (file picker, per-record validation, preview counts, merge only — a conflicting record refuses the whole import; no replace, by design) |
| Keep deleted items in Trash | 7 / 30 / 90 days / Never delete | 30 days | Built |
| Storage used (shown) | — | — | Built |
| Delete all data | destructive, typed confirmation | — | Built (typed DELETE, backup warning, file-level wipe of database/history/backups, fresh-start seeding; settings kept) |

## 8. Integrations

Apple Calendar access is built (stage 3 read, stage 4 write-back):
permission asked only from Settings, per-calendar shown toggles, events
shown in the Calendar room (month pad, Upcoming, week timeline, day
list) and never stored or edited. Write-back is a one-way mirror into a
dedicated EventKit-created "Calender" calendar — existing calendars are
never written, the mirror is excluded from the read display, only title
+ time leave Calender, and Apple-side edits/deletions become a conflict
sheet (keep Calender / keep Apple / keep both) rather than a silent
overwrite. Identity is an app-layer link table, not core schema.
Removing write-back deletes only the Calender calendar; Reset All
Settings leaves write-back keys alone so it cannot orphan the mirror.

| Setting | Options | Default | Status |
|---|---|---|---|
| Apple Calendar (EventKit): which calendars show | per-calendar on/off | none | Built |
| Write back to Apple Calendar | On / Off (off deletes the Calender calendar, after confirmation) | Off | Built |
| What syncs | Timed / + Planned / Everything | Timed | Built |
| Destination | shown (the Calender calendar) | — | Built |
| Complete removes event | On / Off | On | Built |
| Ask on conflict | On / Off (off = Calender wins) | On | Built |
| Last synced | shown (time · events · conflicts) | — | Built |
| Remove write-back | button, confirmed | — | Built |

No account, no sign-in, no cloud sync setting until sync exists.
The app is local-first; Settings must not imply otherwise.

## 9. Interaction and accessibility

| Setting | Options | Default | Status |
|---|---|---|---|
| Haptics | On / Off | On | Built |
| Reduce animation (beyond system Reduce Motion) | On / Off | Off | Built |
| Show swipe hint again | button | — | Built |

Dynamic Type, VoiceOver, Reduce Motion, Increase Contrast follow iOS;
they are not duplicated here.

## 10. About and advanced

| Item | Status |
|---|---|
| Version and build (shown) | Built |
| Speed Test | Built |
| Acknowledgements (GRDB license) | Built |
| Export diagnostics (for bug reports) | Built |
| Reset all settings | Built |
| Reset hints | Built |

## Order on the screen

General · Today & Capture · Calendar & Scheduling · Notifications ·
Focus · Areas & Projects · Data & Backup · Apple Calendar ·
About & Advanced.
Most-used first, destructive last, one screen with sub-screens for
Swipe Actions, Working Hours, Manage Areas/Projects, and Backup.
(Refined 2026-12-25: first day of week sits in Calendar & Scheduling;
haptics and reduce animation in General; conflict warnings in
Today & Capture; Notifications and Apple Calendar moved up into their
own sections when built (the Coming Later section is gone, and with
write-back built nothing remains presented as not built yet);
swipe-hint reset and
the resets sit in About & Advanced. The numbered groups above remain
the feature design; this is the screen order.)
