# Widgets design

Home and Lock Screen widgets in the desk/paper world, built into the
existing CalenderWidgets extension (same bundle as the Focus Live
Activity). Mockups: `calender-widgets.html`, `calender-widget-small.html`,
`calender-widgets-refine.html` (workspace root, not in this repo). Drawing: `App/CalenderWidgets/CalenderWidgets.swift`;
shared snapshot/intents: `App/Shared/WidgetSnapshotShared.swift`;
app-side writer: `App/Calender/WidgetSnapshot.swift`.

## The family

- **Today, small** — layout C (chosen 2026-12-25): next task left
  (NEXT label, title, mono time/left, check + sunrise circles with
  the task — complete, or schedule to tomorrow),
  date column right behind the hairline with simplified metallic
  clips over the date (red weekday, bold Didot day, mono month),
  and the progress circle below the right-side date at the
  bottom-right corner.
- **Today, medium** — layout B (chosen 2026-12-25, same family as
  small C): next three open rows left (overdue, then timed
  schedule, then to-do), date column right behind the hairline,
  ring below the date at bottom-right. Each row carries check +
  sunrise circles: complete, or schedule that row to tomorrow.
  No scope/Focus circle — a third would crush the title at medium
  width, and Focus has its own lamp widget.
- **Areas Shelf, medium** — layout B: taller book spines on the
  shelf line (full medium height), height by open count, count
  pill, bigger vertical name, light icon, and a next-task strip
  under the shelf line (title left, mono time right). Tap a spine
  to open Areas filtered to that area.
- **Calendar Pad, large** — layout A: clips, month/year, weekday
  initials, 42-cell grid with dominant-area icon tiles and tiny
  date badges (milestone diamond first, as on the pad), today
  filled or ringed, then — below a hairline — up to three
  upcoming rows with check circles only (already future days —
  no sunrise there).
- **Focus, small** — desk lamp: dark room, warm glow, Didot timer.
  Idle (A) shows the length a start would run and the next task;
  one play circle starts it (below). Running/paused (B) grows the
  glow and timer, names the task, and shows the Live Activity
  icon trio in fixed positions: pause/play · plus-circle extend
  (Settings step, mirrored in the snapshot) · check finish.
- **Lock Screen** — circular progress ring with %, rectangular B
  (check + sunrise circles for the next task, title/time-left on
  one left edge, mini ring on the right edge), inline
  `○ N left · FRI 25`.

Alignment (audited 2026-12-25 after text sat off-grid): one left
inset per widget; row icons/titles/times on fixed columns with
titles truncating instead of pushing times off the right edge;
tabular digits for every changing number (times, counts, ring %,
day, year, timer); tracked caps (FRI/DEC/FOCUS/weekday initials)
offset by half their tracking so the optical centre is the real
centre; date column lines share one centre; spine names centred
in a fixed box; pad badges inside the cell corner, never offset
past the grid; bottom-anchored pieces (duo, ring, trio) share one
bottom edge. Mockups carry the same rules (`text-indent` =
letter-spacing for centred tracked text).

Shelf + pad budgets (2026-12-25, user: still off, others ok):
both widgets disable system content margins and pad themselves
so heights are exact. Shelf medium 338x158, padding 12x10 ->
inner 314x138 = spine max 109 (84 + 5/open, cap 5) + shelf
line 4 (spine bottoms rest on it, no gap) + gap 6 + strip 16,
top spacer absorbs slack; spines equal width (Link expands),
pill 14 top / name centred in height-44 box / icon 14 bottom,
strip inset = spine-row inset, title truncates, time right.
Pad large 338x354, padding 12 -> inner 314x330, distributed
evenly with no spacer dumping slack above the divider (user
screenshot 2026-12-25: huge empty gap, icon-less tiles, today
bigger than tiles): clips 16 + header 18 + weekday 10 + grid
166 (6 rows x 26 + 5 row gaps x 2; column spacing 3 = weekday
row spacing) + upcoming 96 (divider 1 + 7 + 3 rows x 26 +
2 gaps x 5, height reserved even with fewer rows) + four even
6pt section gaps = 330. Header, weekday row, grid and divider
span the full inner width (December / "N open" on the grid
insets); clip centres sit over the grid columns (padding
17.6); tile = today circle = 26, area icon centred light
outline in the tile, badge inside the tile's bottom-right.

Warm paper / AMOLED follows the system colour scheme (widgets
cannot read the app's Appearance setting; a pinned in-app theme
does not pin widgets — iOS decides). Tokens are restated in the
extension, as with the Live Activity. Area fills use the
white-or-ink on-fill contrast rule.

## Data: snapshot, not database

The database is not in the App Group (a data-migration decision,
not a checkbox). On every model read — the same hook that rebuilds
notifications, syncs the Live Activity and reconciles write-back —
the app writes a `WidgetSnapshot` value (today's rows, ring counts,
areas, month grid, focus state) to the App Group defaults and
reloads timelines only if it changed.

Timeline policy is the floor while the app stays closed: an entry
now, an entry at midnight so the date rolls, refresh at the next
task's start / focus end / midnight, whichever is first. If the
snapshot is yesterday's (app not opened since midnight) or absent
(never opened, or App Group not provisioned), the date is still
correct and counts/rows show "Open Calender" / "—" instead of
presenting stale numbers as today's.

## Actions: one queue

Completing or sunrise-scheduling from a widget queues the same
`PendingNotificationAction` a notification Complete/Tomorrow button
queues (`.complete` / `.tomorrow` — planned day moves, deadline
untouched; one occurrence moves) — the type moved to the
shared file so there is one queue and one drain
(`NotificationManager.drainPendingActions`, same AppModel commands
as swipe). The intent updates the snapshot optimistically (row
leaves, ring/counts/spine move) and posts a Darwin nudge so a live
app process applies it at once; otherwise it applies on next
launch/foreground, and that read rewrites the snapshot
authoritatively. A completion the core refuses (open subtasks,
already done) quietly restores the row on that rewrite. **Undo
stays in the app** — reopen there — exactly like notification
actions; no undo is offered in the widget.

Focus pause/play, extend and finish (the lamp trio) go through
the Live Activity command path when its mirror exists (activity
updates too); with Live Activity off, the command queues directly
and the snapshot updates optimistically (extend adds the mirrored
Settings step; finish clears the session optimistically and the
app's drain finishes the record, completing the task if Settings
says so).
Starting Focus is only safe with the app running (session record,
Live Activity, end-of-focus chime all live there), so the idle play
button is an `openAppWhenRun` intent that queues the same Focus
command a notification Focus action queues and opens the app; the
drain starts the session immediately. It never fakes a running
timer while no session exists. With nothing open, play just opens
the app.

## Deep links

`calender://` scheme (registered in `App/Calender/Info.plist`,
merged with the generated plist; handled in `RootView.onOpenURL`):

- Today small/medium, Lock trio → `calender://today`
- Shelf body → `calender://areas`; a spine →
  `calender://areas?area=<uuid>` (stale ID opens Areas unfiltered)
- Pad → `calender://calendar`
- Lamp body → `calender://focus` (shows the running session; with
  none, lands on Today, where Focus starts from a task)

## Privacy

Settings → Notifications → Hide task titles applies: titles and
area names never enter the snapshot (fields are nil; rows draw a
neutral "Task", spines draw icon + count). Counts, times and
colours still show. The snapshot lives only in the App Group
defaults — not in exports or backups.

## Limits / risks (uncompiled; CI + device must prove)

- Interactive widget buttons need iOS 17+ (deployment target is
  already iOS 18). AppIntent parameter shapes, `containerBackground`
  per family, accessory families and the large pad's fit at real
  widget sizes are first proven by CI/device.
- Without the App Group entitlement provisioned (free team may not
  provision it — see entitlements-setup.md), widgets show the
  empty state and queued actions may not reach the app.
  Nothing crashes; the app is unaffected.
- Widget refresh budget: reloads happen only on snapshot change,
  but heavy in-app editing can still exhaust the daily budget, in
  which case iOS defers redraws and the midnight/next-task policy
  is what remains.
- The medium/large check completes a work block's whole task (as a
  notification Complete does), not just the block.
- Month tiles count blocks, events and shown Apple calendars
  toward the dominant tile, as the pad does; the snapshot is only
  as fresh as the last app read for Apple-side changes.
