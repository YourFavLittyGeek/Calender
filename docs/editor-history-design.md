# Task editor + history ledger

Compact, swipe-first, one screen. Mockup: `calender-next-compact.html`
(workspace root, not in this repo). Code:
`App/Calender/EditorHistory.swift`, row gesture
`AutomaticSwipeRow` in `App/Calender/SwipeActions.swift`, model
methods in `App/Calender/AppModel.swift`.

## The swipe contract (same as Today)

Rows follow the finger 1:1. Behind the row a soft tint wash
deepens (5% → 16%) with ONE light thin-outline icon — no text, no
circle, no button shape. The icon parallaxes in and pops
0.8 → 1 at `Tuning.swipeShort` (72pt) with a haptic tick;
releasing past the threshold runs the action **automatically**.
There is nothing revealed to press. Below the threshold, or a
flick back, springs back. Thresholds, rubber-band, velocity
projection and settle spring are the shared `Tuning` /
`SwipeThresholds` / `SwipeMotion` values, so device tuning moves
every swipe together.

Shortcuts tiles are the exception by design: they are buttons
already, so they tap to run with press-scale feedback — no swipe.

## Task editor

Entry: tap a task card, or long-press / VoiceOver → Edit…
(Today, Areas grouped tasks, project detail — everywhere
`TaskCardView` is used).

One screen, no scrolling: title, seven ledger rows (Area,
Project, Planned, Deadline, Estimate, Priority, Repeat), notes,
subtasks. Fixed grid per row: 20pt icon, 82pt caps label, value
right-aligned tabular, 44pt row height.

- Swipe right/left on a row cycles or steps its value (area and
  project wrap through None + real records; planned/deadline step
  a day, stepping back past today clears; estimate cycles
  None/15m/30m/45m/1h/1h30m/2h/3h; priority cycles). A timed
  deadline keeps its time and hard/soft flag when stepped, also
  across a clock change. An estimate that is not in the list steps
  to the nearest length in that direction.
- Tap a row for its picker (list, graphical day, deadline
  all-day toggle + date/time, clear actions). Long-press and
  VoiceOver carry Next/Previous/Choose, so nothing is swipe-only.
- Repeat taps into the repetition editor (A presets + B ribbon);
  a completed task shows the state but cannot change it.
- Subtasks are real core subtasks: swipe right complete/reopen,
  swipe left delete to Trash (Undo toast), tap toggles, add field
  at the bottom. New subtasks inherit the parent's area; the core
  files them in the parent's project. A subtask's own project row
  cannot be changed, because that would take it from its parent.
- Closing with unsaved changes asks first, and the sheet cannot be
  swiped away meanwhile. Subtask changes are saved at once. Text
  left in the subtask field is added on Save.
- Save writes fields as one `taskEdited` history entry; a project
  change is then the core move (subtasks and work blocks follow),
  a second undoable entry. An empty title refuses before anything
  changes; other refusals show inline with the core's reason.

## History ledger

Entry: Menu → History. Filter stamps All / Tasks / Focus /
Deleted; day sections (Didot day, caps date, hairline); rows on
a fixed grid (30pt tinted icon tile, title/subtitle, UNDONE tag,
tabular time on a 64pt right column). Latest 120 entries.

- Swipe a row either way: it undoes itself automatically on
  release (soft indigo wash, light undo icon). Tap and
  long-press/VoiceOver do the same.
- An undone row is struck through with an UNDONE tag; swiping it
  again redoes (undoing the undo entry — the core keeps both
  rows, tagged UNDO and REDO). This can be repeated: the last undo
  or redo of a change is always the one that is reversed
  (`HistoryToggles` in the core).
- A row changed since, or permanently deleted, refuses inline
  with the reason; nothing is guessed or reversed by hand.
- Titles come from the records the entry touched (after-state,
  before-state for deletions); erased records stay unnamed.

## Risks (uncompiled locally, CI/device proof needed)

- Tap-vs-drag arbitration on task cards (tap opens editor, drag
  swipes, checkbox/focus buttons inside) and on ledger rows
  inside the subtask/history scroll views.
- Editor height on small phones / large Dynamic Type (capped at
  xxLarge; subtask list is the flexible part).
- History load does one undo-state query per entry (120 max) on
  open and after each toggle.
