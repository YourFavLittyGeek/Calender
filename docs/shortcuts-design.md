# Shortcuts, Control Center & Share

Tap tiles, no swipe — they are buttons already (user, 2026-12-25).
Everything runs the same commands as swipe, widgets and
notifications: one pending-action queue, one drain, undo in
History. The database stays out of the App Group; nothing outside
the app writes a record directly.

## Shortcuts & Siri (`App/Calender/Shortcuts.swift`)

Five App Intents with App Shortcuts phrases (Settings → Shortcuts
lists them):

- **Add Task** — "Add a task in Calender". Text is understood
  like quick capture (`@Area`, `#Project`, dates, durations);
  optional Date plans it for that day, a day typed in the text
  still wins. Queues a `PendingCapture`; the app creates it on
  drain (launch, foreground, or at once via Darwin nudge while
  alive) through the capture parser, in history with Undo.
- **Complete Next Task** — today's next row, the widget check's
  command aimed at the first row, optimistic snapshot update.
- **Schedule Next Task Tomorrow** — the widget sunrise's command;
  planned day moves, deadline untouched, one occurrence moves.
- **Start Focus** — opens Calender and queues the Focus command
  on the next open task (the lamp widget's play). A session is
  only real with the app running; already running/paused says so.
- **What's Left Today** — count, overdue, next task, returned as
  a value and spoken. Reads the widget snapshot, so
  hide-task-titles privacy holds: counts only, never a title.

"Next" is the snapshot's first today row. Absent or yesterday's
snapshot answers honestly — "Open Calender once so it can see
today, then ask again" — instead of acting on stale data.

## Control Center (`App/CalenderWidgets/ControlWidgets.swift`)

iOS 18 controls in the widget extension, reading the same
snapshot (the app reloads controls with timelines on change):

- **Capture** (`plus.circle`) — tap opens Calender onto quick
  capture over Today (`PendingUIRequest`, consumed by RootView;
  stale requests dropped).
- **Today** (sun + ring gauge + "N left") — tap opens the Today
  room. All-done and stale states say so; no stale number.
- **Focus** (`scope`) — idle tap opens the app and queues the
  start on the next task; running/paused tap opens the app and
  pauses/resumes (a control has one intent, which always or never
  opens the app).

## Share extension (`App/CalenderShare/`)

Share text or one web link/page to Calender: compact paper slip,
perforated top, editable title, link (or the rest of the text)
as mono notes, black Add pill, Cancel. Page title wins, else the
text's first line, else the link's host. Add queues a
`PendingCapture` (source `.share`) — the slip says the task is
added when Calender next opens, undo in History — and the drain
creates it through the capture parser, link in the notes.
`@Area`/`#Project` typed in the title files it.

New target `CalenderShare`
(`com.yourfavlittygeek.calender.share`), App Group entitlement
like the other extensions; activation: text, one web URL, one
web page.

## Shared plumbing

`App/Shared/ShortcutCommandsShared.swift` (app + widgets + share
targets): `PendingCapture` queue, `PendingUIRequest`, and
`ShortcutCommands` (snapshot next-task commands + spoken text).
Drain points for captures mirror the pending-action drain:
`AppModel.open`, `returned()`, and the widget-command Darwin
observer.

## Honest limits

- Without the App Group provisioned, queues fall back to each
  process's defaults and captures/commands may not reach the app
  (same limit as widgets/Live Activity; nothing crashes).
- Add Task / share creation waits for the app to run; the dialog
  and slip say "added when Calender next opens" where the user
  can see it (share slip; Siri says "Sent to Calender", and "Asked
  Calender to complete…", because the app may still refuse).
- Control Center tiles must be added by the user in Control
  Center's edit mode; iOS does not let the app place them.
- Uncompiled locally — App Intents parameter/dialog shapes,
  ControlWidget value providers, share activation and the
  hand-added target need CI/device proof.
