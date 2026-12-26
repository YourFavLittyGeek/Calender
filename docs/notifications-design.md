# Notifications — design B (compact), stages 1–2 of 3

**Status:** stages 1–2 are built locally (not compiled — no Swift
toolchain on the writing machine; first build is macOS CI, same as
the rest of the app). Stage 2 created the widget + notification-
content extension targets in `project.pbxproj` and the Focus Live
Activity (see [live-activity-design.md](live-activity-design.md));
stage 3 is Apple Calendar. Nothing here has run on a device yet.

## The design

B compact, as approved: task on the left, icon actions under it,
day/date block on the right — bold Didot day number, mono month
(`DEC`), red weekday — realistic metal clips over the top edge, warm
paper / AMOLED.

Honest iOS constraints, stated in the priming sheet too:

- The **banner** is drawn by iOS: title / subtitle / body, app icon.
  No custom layout, no clips, no Didot. B appears in the
  **expanded (long-press) view** via a notification content extension.
- **Action buttons are text** on the banner. iOS does not draw icon
  actions there. The icons in the preview and in the content
  extension (34pt circles) are design language, not tappable
  controls, in the same order as the text buttons.
- **Consistent Trio** (chosen 2026-12-25): exactly three actions,
  same order/positions on every notification, **no Delete/trash**:
  task/deadline Complete · Tomorrow · Focus; routine/occurrence
  Complete · Skip · Snooze; morning digest Plan · Tomorrow · Focus;
  evening digest Review · Tomorrow · Snooze. Position 1 = do it,
  2 = defer/skip, 3 = engage/snooze. Snooze (moon) cycles
  15m → 1h → tomorrow (same time next day). Digest Tomorrow
  re-delivers the digest a day later; Plan/Review/Focus-from-digest
  open the app (no fake session from a digest).
- No push, no server, no account: everything is local
  (`UNUserNotificationCenter`), scheduled from the real store.

## What stage 1 built

- `App/Calender/Notifications.swift` (app target via the synchronized
  group):
  - `NotificationManager`: delegate installed in `CalenderApp.init`
    (before any scene, so a launch from an action is not lost),
    categories registered, authorization status mirrored for Settings.
    Permission is requested **only** from the priming sheet's Continue.
  - Actions queue in UserDefaults (`notifications.pendingActions.v1`)
    and drain on launch/foreground (and immediately when the model is
    open), running the **same AppModel commands as swipe**: Complete →
    `setCompleted`, Tomorrow → `reschedule` to tomorrow (deadline
    untouched) / `moveOccurrenceToTomorrow`, Focus → `startFocus` at
    the Settings length, Skip → occurrence `.skip`. No undo toast for
    actions tapped in the background. Snooze (+1h) needs no model and
    is handled in the delegate at once, payload preserved.
  - Scheduling is a **full rebuild** on every model read (data change,
    foreground, housekeeping) and every Settings change: remove all
    `calender.notif.*` pending requests, add the current set nearest
    first, capped at 60 (iOS allows 64). Completed/skipped/deleted
    items lose their reminders by construction; snoozed copies
    (`calender.snooze.*`) survive rebuilds unless their task or
    that occurrence is done, skipped or paused,
    or, for a summary, that summary is turned off. Tomorrow means the
    day after the tap, also when the app applies it later; if that day
    is over by then, today.
  - Morning planning / evening review: next 7 days at the chosen
    times, counts only (never titles). Morning is `.active`, evening
    `.passive`.
  - Deadline lead (Off / at deadline / 15m / 1h / 3h / 1d, default
    1h): open non-repeating tasks, 30-day horizon. Timed deadlines
    fire lead-before-the-moment; all-day deadlines fire at the morning
    time on the day (day before for a 1-day lead). Past fire times are
    never scheduled late. Interruption level `.timeSensitive` (see
    entitlement note below).
  - Routine reminders: routine **and repeating-task** occurrences,
    next 7 days, at their time (midnight occurrences at the morning
    time), `.active`. Skipped/paused/completed occurrences are absent
    from the model, so they are never scheduled.
  - Badge: Off / Today count / Overdue count (default Off). Today
    count = overdue + due/planned today + today's open occurrences,
    each once. Set on every rebuild; 0 when notifications are off.
  - Quiet hours (default off), from Working Hours: a routine reminder
    before the working day waits until it starts; after it ends, or on
    a non-working day, it is dropped. Digests and deadlines keep their
    chosen times. No Working Hours set → quiet hours do nothing.
  - Hide task titles (privacy): banner text generic, and the payload
    carries no title/context either, so the content extension cannot
    leak what the banner hides.
  - Sound: Default / None, applied to content and foreground
    presentation.
  - Paper-slip priming sheet (`NotificationPrimingSheet`) with the
    B preview (`NotificationPreviewB`), shown only from Settings →
    Notifications → enable. Denied state links to iOS Settings.
- Settings: Notifications promoted out of Coming Later into its own
  section (now 9 sections: General · Today & Capture · Calendar &
  Scheduling · **Notifications** · Focus · Areas & Projects · Data &
  Backup · Coming Later · About & Advanced). Labels preserved
  (Morning planning, Evening review, Deadline reminder, Routine
  reminders, Badge) plus Sound, Quiet hours, Hide task titles.
  Sub-rows disabled while the master switch is off; values stored.
  Apple Calendar stays in Coming Later for stage 3. (Stage 2
  later promoted the Live Activity row to a real toggle.) Keys in `AppSettings`
  (`settings.notifications.*`), included in Reset All Settings (which
  also cancels the schedule and clears the badge; iOS permission
  itself can only be revoked in iOS Settings).
- Defaults (the planned ones): master **off** until the user enables
  it, morning/evening off (8:00 / 20:00 when turned on), deadline 1h,
  routines on, badge off, sound default, quiet hours off, titles shown.

## Payload contract (app ↔ content extension)

`userInfo` string keys, defined as `NotificationID` in
`Notifications.swift` and duplicated in the staged extension file:

| Key | Value |
|---|---|
| `calender.kind` | `task` \| `occurrence` \| `digest-morning` \| `digest-evening` |
| `calender.recordID` | task UUID, or occurrence-owner UUID |
| `calender.ownerKind` | `Record.Kind` raw value (occurrences) |
| `calender.originalDay` | `YYYY-MM-DD` (occurrences) |
| `calender.title` | task/routine title — **absent when titles hidden** |
| `calender.context` | `Area · Project` — absent when hidden/unknown |
| `calender.dayNumber` | e.g. `25` (Didot in B) |
| `calender.month` | e.g. `DEC` (mono in B) |
| `calender.weekday` | e.g. `THU` |
| `calender.snoozeCount` | NSNumber, incremented per snooze |

Categories (Consistent Trio, three each, no Delete):
`calender.category.task` (Complete/Tomorrow/Focus),
`calender.category.occurrence` (Complete/Skip/Snooze),
`calender.category.digest.morning` (Plan/Tomorrow/Focus),
`calender.category.digest.evening` (Review/Tomorrow/Snooze).

## Stage 2 checklist — done

Stage 1 deliberately did **not** edit `project.pbxproj`; stage 2 did,
hand-adding both extension targets (synchronized groups, embedded
via Embed Foundation Extensions, target dependencies, iOS 18
inherited from project settings). The held app-icon wiring
(`ASSETCATALOG_COMPILER_APPICON_NAME` in both app configurations)
was preserved untouched.

1. **Notification content extension target**
   `CalenderNotificationContent`, product type
   `com.apple.product-type.app-extension`, bundle ID
   `com.yourfavlittygeek.calender.notificationcontent`, over
   `App/CalenderNotificationContent/` (staged view controller +
   `Info.plist` as specified; `Info.plist` excluded from the
   synchronized group since `INFOPLIST_FILE` points at it). The
   design tokens are now shared via
   `App/Shared/DesignTokensShared.swift` (Step 3); app-only
   `Design.swift` still is not shared, as it reads `AppSettings`.
2. **Widget extension target** `CalenderWidgets`, bundle ID
   `com.yourfavlittygeek.calender.widgets` (note: `.widgets`, not
   the `.widget` floated in stage 1), embedded likewise, carrying
   the Focus Live Activity. The Settings Live Activity row is now
   a real toggle (default on). See
   [live-activity-design.md](live-activity-design.md).
3. **App Group** `group.com.yourfavlittygeek.calender` on app +
   both extensions (entitlements in `App/Entitlements/`).
   `PendingNotificationAction.defaults` now points at the group
   suite, migrating a stage 1 standard-defaults queue once; if the
   group is not provisioned the suite does not round-trip and it
   falls back to standard defaults rather than losing actions. The
   database itself is still **not** in an App Group.
4. **Time-sensitive entitlement**
   `com.apple.developer.usernotifications.time-sensitive` is not in
   the app entitlements: only a paid membership can sign it. iOS
   delivers deadline reminders as `.active`, so they do not break
   through Focus modes. App Groups are available to a free account.
5. Signing: extensions use automatic signing, same team as the
   app; no team IDs committed (public repo — see docs/app.md).
   The developer account must enable the App Group for all three
   App IDs.

## Known limits

- Horizons: digests/routines 7 days, deadlines 30 days, 60 pending
  max. Beyond that, reminders appear as the horizon rolls — which
  needs the app opened/foregrounded in between. No background refresh
  task yet.
- Digest counts are computed at schedule time; if data changes while
  the app stays closed for days, a later digest's count can be stale.
  Counts only, never titles, so the failure mode is a wrong number.
- A notification tap opens Today; no deep link to the task yet.
- Acting on a past occurrence from a notification goes through the
  same "Change a past day?" confirmation as in-app.
- Snoozed copies keep the text they were delivered with (e.g. turning
  on Hide task titles does not rewrite an already-snoozed banner).
- Not compiled or run yet: first build is macOS CI; permission flow,
  badge, actions and quiet hours need a device pass.
