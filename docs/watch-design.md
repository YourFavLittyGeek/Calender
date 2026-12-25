# Watch

Three pages, vertical swipe between them, compact, no scrolling.
Swipe does the work on the task; buttons tap (complications,
Focus, capture are buttons already). Everything runs the same
commands as swipe, widgets and notifications: one pending-action
queue, one drain, undo in History. The database never leaves the
phone.

## Pages (`App/CalenderWatch/`)

- **Next** — the next task as a card. Swipe right completes,
  swipe left schedules tomorrow: automatic on release past 44pt,
  soft tint wash, one light outline icon (checkmark / sunrise)
  parallaxing and popping at the threshold, nothing revealed to
  press — the phone's four-swipe look at wrist scale. Tap opens
  the same actions as a menu; VoiceOver carries them too. The
  meta line is dot, time, area name (area icon instead when
  titles are hidden). Below, design B's one quiet row: scope +
  minutes (start on the next task, or pause/resume with the
  real timer) beside the mic capture button. The status/count
  line sits above that row and says what happened ("Completed",
  "Queued for iPhone", "Starting on iPhone…") and how many are
  left. Based on main 49da9e7 (taller shelf spines, watch text
  scaling, truth fixes); icon PNGs landed after that at d2a1899.
- **Desk** — FRI / 25 / DEC like the desk page and notification
  B (red tracked weekday, bold Didot day, mono month, tracking
  compensated so caps sit on their axis), progress ring below
  with % centred inside it, "N left" under. Date is always
  today's; counts only when the snapshot is fresh.
- **Shelf** — mini spines, height by open count, count pill,
  full vertical name (HEALTH fits), light icon at the foot,
  shelf line. Top five areas by open count; the rest are counted
  ("+4 areas"), not hidden. Hide-task-titles: icon + count only.

Capture is a sheet: dictate (or scribble/type) in the text
field, tap Add. The text is understood by the phone's
quick-capture parser (`@Area`, `#Project`, dates) when it drains.

## Complications (`App/CalenderWatchWidgets/`)

Ring (circular % / rectangular ring + left + next / inline),
Focus (circular scope, rectangular timer or start length) and
Capture (mic). Tap opens the watch app on the matching page
(`calender-watch://desk|focus|capture`). Stale or absent
snapshot: "—" / "Open iPhone app", never yesterday's count.
Entries roll at midnight; the watch app reloads timelines when a
fresh snapshot lands or an optimistic swipe changes it.

## Plumbing

- `App/Shared/WatchShared.swift` (phone + watch + complications,
  pure Foundation — the other shared files import
  ActivityKit/AppIntents): `WatchSnapshot` (subset of
  `WidgetSnapshot`: today rows, areas, ring counts, focus),
  `WatchCommand`, payload coding, `WatchLocalStore` (last
  snapshot in the App Group for complications), colour/contrast
  helpers.
- Phone → watch: `WatchSyncManager` (`App/Calender/WatchSync.swift`)
  sends the snapshot as the WatchConnectivity application
  context whenever `WidgetSnapshotWriter` stores a changed one,
  and again on pairing/install/activation. Latest state wins.
- Watch → phone: each command goes by immediate message when
  reachable plus `transferUserInfo` (system-queued). Command IDs
  deduplicate; the phone applies each once, queueing a
  `PendingNotificationAction` (complete / tomorrow / focus) or
  `PendingCapture` (source `.watch`) and draining through the
  same paths as widget/notification taps. Focus pause/resume
  goes through the Live Activity command path so island/lock
  card move too. If the model is not open, queues persist for
  `open()` / `returned()`.
- Optimistic on the wrist, same arithmetic as the widgets:
  completion moves the ring and drops the spine; tomorrow drops
  today's total, done/spine unchanged. The phone's next snapshot
  is authoritative. It is sent after every watch command, also when
  nothing changed, so a refused action brings the row back.
  Starting Focus never fakes a timer — it says "Starting on
  iPhone…" until the session snapshot returns.
- Privacy: the snapshot derives from `WidgetSnapshot`, so with
  Hide task titles on, titles and area names are nil before
  anything crosses to the watch.

Targets (hand-added to `project.pbxproj`, like the extensions):
`CalenderWatch` (`com.yourfavlittygeek.calender.watchkitapp`,
watchOS 11, embedded in the iPhone app under Watch/) and
`CalenderWatchWidgets`
(`…watchkitapp.widgets`, embedded in the watch app), both with
the App Group entitlement. Settings → Shortcuts lists the Watch
row. No watch app icon yet — the held icon batch has no watch
sizes; Xcode warns, the build does not need it.

## Honest limits

- No paired watch, watch app not installed, or phone app never
  opened today: stale state (correct date, no counts), no swipe
  on a task that may already be done.
- A command queued while the phone is away applies when the
  phone next takes delivery; creation/completion waits for the
  phone app to drain, undo is in History on the phone.
- Complications read the last snapshot the watch *app* received;
  if the watch app is never opened after pairing, they stay in
  stale state until it is.
- Horizontal task swipe vs vertical page swipe arbitration, and
  the hand-added targets' signing/App Group provisioning for the
  two new App IDs, need CI/device proof. Uncompiled locally.
