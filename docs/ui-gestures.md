# Gestures, swipe actions and interaction recommendations

Status key: **Implemented** is in the app now (uncompiled — first build is
macOS CI, and gesture feel needs a device). **Recommended** is advice for
later work, not built.

## Swipe actions in Today

**Implemented.** Task and occurrence cards in Today have exactly four
swipe actions: a short and a long swipe in each direction, each running
automatically on release. There are no revealed button rows — a short
swipe does one thing, a longer swipe does another, and letting go early
does nothing. All four slots are configurable in Settings → Swipe
Actions (one picker per slot, plus reset to defaults):

| Direction | Short swipe | Long swipe |
|---|---|---|
| Swipe left (right to left) | **Complete / Reopen** | **Focus** |
| Swipe right (left to right) | **Tomorrow** | **Delete (Trash)** |

The catalog for any slot is Complete/Reopen, Reschedule to Tomorrow,
Reschedule… (date picker), Focus, Skip Occurrence, Archive, Delete
(Trash) and None. Settings warns when Delete sits on a *short* slot:
short is too easy to trigger by accident, including while paging
between rooms. On the default layout Delete is long-only, with Trash +
Undo behind it.

Everything else a card can do lives in its long-press menu and
VoiceOver custom actions, which always carry every applicable action —
that is where Archive and Reschedule… live by default. Nothing is
swipe-only, and the common actions keep visible buttons (checkbox,
focus timer, repetition options).

An action that does not apply to a card is inert on that card: its tier
shows muted behind the card and releasing does nothing, but dragging
further still reaches the other tier. Archive only applies to completed
tasks (the core refuses open ones), reschedule/focus only while open,
Skip only on occurrences, and a repeating task reschedules by
occurrence rather than planned day. Deleting an occurrence is labelled
**Skip Occurrence** — a swipe never deletes a series. Events and work
blocks do not swipe at all; their cards do not move. Rescheduling a
task sets its planned day and leaves its deadline alone; rescheduling
an occurrence moves only that occurrence, keeping its time.

### Short vs long swipe semantics

- **Short swipe = the frequent thing, done at once.** Complete and
  Tomorrow are safe, reversible and unambiguous, so they commit on
  release with no second tap.
- **Long swipe = the deliberate thing.** Focus (a mode change) and
  Delete (destructive) need the extra travel. The card shows which
  action will run the whole way — colour and icon behind it, swapping
  at the long threshold — so a long swipe is never a surprise.
- Thresholds are custom constants in one place (`SwipeThresholds` /
  `SwipeMotion` in `SwipeActions.swift`), tuned together on a device:
  engage after 12pt of clearly horizontal travel, short at 72pt, long
  at 128pt, with 10pt of hysteresis so the tier does not flicker on a
  boundary. Release is velocity-aware: the projected end
  (release point blended toward the gesture's predicted end) decides
  the tier, so a quick flick past the short threshold commits short
  even if released early, a flick back toward the centre cancels even
  past a threshold, and a hard flick from the short tier can reach
  long.

### Smoothness

**Implemented**, all constants in `SwipeThresholds` / `SwipeMotion`:

- The card tracks the finger 1:1 with no animation on the drag offset,
  so there is no lag; past the long threshold it rubber-bands
  (excess × 0.35) instead of capping hard.
- Settle is an interruptible spring (response 0.32, damping 0.82)
  starting at the finger's speed, for both spring-back and slide-out,
  so release has no speed discontinuity. Reduce Motion / Reduce
  Animation get a short ease instead.
- The action behind the card is icon-only (see below): its colour
  crossfades between tiers (~0.18s), the icon pops 0.8 → 1.0 with a
  spring on each tier change, and it parallaxes slightly with the drag.
- A haptic tick marks each threshold crossing, a softer tick falling
  back below one.
- The card lifts while dragging (scale 1.01, deeper shadow) and
  settles on release. Neighbours never move during the drag (offset is
  a transform, not layout); when a swipe removes a card, the height
  collapse overlaps the slide-out instead of following it.
- The one-time peek (below) uses the same spring.

### Icon only, SF Symbols

**Implemented.** Behind the card there is a light outline icon
(24pt, light weight, no filled variants) on the action colour and no
text label: `checkmark` (Complete), `arrow.uturn.backward` (Reopen),
`scope` (Focus), `sunrise` (Tomorrow), `trash` (Delete),
`archivebox` (Archive), `calendar` (Reschedule…), `forward.end`
(Skip). The same light outline style is used in the Settings pickers
and the long-press menu. The mapping lives in one
place (`SwipeActionKind.symbol` / `swipeSymbol`) so icons can be
swapped later. VoiceOver still hears the action names, and Settings
pickers, the long-press menu and the undo toast keep icon + text.

The library is SF Symbols, deliberately: it is the native iOS set,
weights and scales align with the system font and Dynamic Type, and
there are no assets or licences to carry. Web-first sets (Lucide,
Phosphor, Tabler) would look off next to system UI. If a branded set
is ever wanted, Phosphor's duotone style is the candidate to revisit —
it would mean shipping icon assets and accepting the mismatch with
system controls.

### Undo over confirmation

**Implemented.** Swipe (and long-press menu) actions — complete/reopen,
reschedule, archive, delete-to-Trash, occurrence complete/skip/move —
show an undo toast above the room bar for six seconds, with a
countdown bar showing how long Undo lasts. Undo is the store's real
history undo of that exact change; if the record changed since, it
refuses and says so. Delete goes to Trash (30 days), never straight to
permanent, so even a missed toast is recoverable. No confirmation
dialogs: they tax every use to protect against the rare mistake, and
undo protects better because it also covers "right action, wrong
card". **Recommended:** keep this policy for future destructive
actions; reserve confirmation for permanent deletion and bulk actions,
and label those with the count ("Delete 12 tasks permanently?").

### Why a custom drag, not native list swipe actions

Native list swipe actions cannot express this model: a short swipe
there only reveals buttons to tap, and the single automatic action is
the full swipe. The four-action model (short *and* long both automatic,
in both directions) needs a custom drag, so Today is a ScrollView and
each card carries its own gesture.

The trade is arbitration, and it is the part that most needs a device
check. The drag engages only once the finger has moved 12pt and is
clearly horizontal (|dx| > |dy| × 1.4); a vertical-dominant start is
ignored for the rest of that drag so Today scrolls. A horizontal drag
starting **on a card** acts on the card; paging between rooms starts
from the header, the gaps between cards, or the labelled bar. That is
why Delete must not sit on a short slot: a paging gesture that starts
on a card becomes a card swipe. If device testing shows paging or
scrolling fighting the card drag, the constants to tune first are the
engage distance and the axis ratio, in `SwipeThresholds` and
`TodaySwipeCard`.

## Gesture map for the whole app

| Gesture | Where | Does | Status |
|---|---|---|
| Horizontal swipe | Rooms (not starting on a Today card) | Page Areas ↔ Today ↔ Calendar | Implemented |
| Tap tab bar | Bottom | Jump to a room (the discoverable path); swipe and tap drive the same selection, so the filled capsule, dots and whisper stay in sync | Implemented |
| Short swipe left | Today card | Complete / Reopen | Implemented |
| Long swipe left | Today card | Focus | Implemented |
| Short swipe right | Today card | Reschedule to tomorrow | Implemented |
| Long swipe right | Today card | Delete to Trash (occurrence: Skip) | Implemented |
| Vertical scroll | Each room | Scroll content | Implemented |
| Long press | Today card | Menu with every applicable action | Implemented |
| Vertical drag on pad top edge | Calendar | Flip month/week (chevrons do the same) | Implemented |
| Drag down | Sheets | Dismiss (detents + drag indicator) | Implemented |
| Tap + | Floating button | Quick capture from any room | Implemented |
| Edge swipe right | Pushed screens (project, settings) | Back | System |
| Pull to refresh | — | Not needed: the store pushes changes live | Recommended against |
| Pinch / two-finger | Calendar | Zoom month ↔ week could be delightful, but discoverability is poor and it fights scrolling | Recommended against for now |
| Shake to undo | Anywhere | Conflicts with the toast's clear affordance; accidental triggers | Recommended against |

Rules that keep this map coherent:

1. **One horizontal meaning per surface.** On a Today card it is
   actions; elsewhere in a room it is paging. Never add a second
   horizontal gesture to the same element (e.g. swipe-to-snooze *and*
   swipe-to-page on one card).
2. **Every gesture has a visible equivalent** — a button, a menu item
   or a bar — for accessibility, discoverability and one-handed use.
3. **Destructive actions are never the easiest gesture.** Delete needs
   the long travel, and Settings warns if it is moved to a short slot.
4. **Axis lock early.** Vertical intent must never engage a card
   swipe; the engage check above is what guarantees it, so do not
   loosen it for responsiveness.

## Reachability and ergonomics

- The floating + and the room bar sit in the thumb zone; Settings in
  the top corner is the one deliberate exception (infrequent, and the
  gear is a learned location). **Recommended:** when
  Inbox/Archive/Trash/Search arrive, put them in a top menu as decided,
  but keep capture and room switching at the bottom.
- Swipe-left (thumb pushing away-left on a right-hand grip) is the
  comfortable direction, so it carries the frequent actions
  (Complete, Focus); swipe-right carries Tomorrow and the rare,
  destructive Delete. Left-handed users can swap the four slots in
  Settings — that is a real reason the settings exist, not just
  preference theatre.
- Touch targets are at least 44pt, including the toast's Undo. Swipe
  thresholds are travel distances, not targets, but the short
  threshold (72pt) is deliberately well past a tap's drift.
- **Recommended:** test Today one-handed on the largest phone size; if
  the focus timer button at the card's trailing edge is a stretch, it
  is already duplicated in the swipe actions and menu, so it can be
  removed without losing the action.

## Discoverability

**Implemented:** a one-time peek — the first swipeable card in Today
nudges 34pt left on the settle spring and springs back, once, when
Today is the visible room and no sheet covers it. It teaches the
direction where it is used, better than a hint banner (which it
replaces). Reduce Motion / Reduce Animation get no peek; Settings →
Show Swipe Hint Again re-arms it, and it plays after Settings closes,
not behind the sheet.

## Haptics vocabulary

Keep it small and consistent; haptics confirm, they do not decorate.

| Moment | Haptic | Status |
|---|---|---|
| Room change, pill/segment selection | Selection tick | Implemented |
| Swipe crosses into short/long tier | Selection tick | Implemented |
| Swipe falls back below a tier | Light impact | Implemented |
| Task/occurrence completed (checkbox) | Success | Implemented |
| Undo toast: completed | Success | Implemented |
| Undo toast: deleted | Warning, not success | Implemented |
| Undo toast: rescheduled/archived/skipped | Selection tick | Implemented |
| Errors / refusals | Error haptic with the inline message | Recommended |

Never haptic on scroll or repeatedly during a drag — that trains users
to ignore it. Threshold ticks are the exception: they mark the exact
moment the action changes.

## Animation guidance

- Springs, interruptible, velocity-aware where a finger drives them;
  roughly response 0.32–0.52, damping 0.78–0.9 (the `Motion` tokens in
  `Design.swift`, plus `SwipeMotion` for the card drag). Nothing
  animates longer than about half a second, and no animation delays
  data or blocks a touch.
- Completion: tick springs in, title strikes through, the card slides
  out and the gap closes overlapping it. Do not stage a timed collapse
  before committing — commit as the slide starts and let undo cover
  mistakes.
- The undo toast springs up from behind the room bar and leaves the
  same way; it must not shift content (it overlays) or steal the +
  button's position. Its countdown bar runs the same six seconds the
  model allows Undo.
- Reduce Motion: crossfades instead of movement, no stagger, no page
  peel, no peek. Every animation in the app is already gated this way;
  keep it that way for new work.
- **Recommended:** when the calendar pad flip is revisited, a true
  page-curl needs Metal/UIKit work and must stay optional and off with
  Reduce Motion (see the binding matrix). The current spring peel reads
  clearly and is honest about being a card flip.

## UI design recommendations

- **Density:** Today cards are information-dense by design (meta line +
  tags). Keep one meta line and at most three tags; anything more
  belongs in a detail view. **Recommended:** a task detail/inspector
  sheet is the biggest missing surface — editing, notes, subtasks,
  dependencies and history need a home that is not a card.
- **Dynamic Type:** cards must grow, not truncate titles, at
  accessibility sizes; the room bar already caps its type size with a
  long-press enlargement. Check the toast at the largest size — it
  wraps to two lines by design.
- **Contrast:** stored area/project colors get a computed
  darker/lighter partner for text (4.5:1); swipe action fills are
  saturated with a white icon in both themes, and Tomorrow's indigo is
  distinct from Reschedule…'s blue so the two reschedules are told
  apart mid-swipe. Do not put body text on a stored color directly.
- **Empty states** say what to do next ("Tap + to add a task", "Show
  all areas" when a filter hides everything), never just "No items".
  **Recommended:** the same pattern for Areas with no projects and the
  calendar tray with no working hours (the latter already does this).
- **Settings organization:** group by the user's mental model, most
  touched first, destructive last (the current eight sections).
- **Naming:** settings name gestures by finger direction ("Swipe left
  (right to left)"), not by edge ("trailing"), because that is how
  users describe them. Keep internal code free to use edges.
- **Consistency:** if swipe actions later come to Areas or Calendar
  lists, reuse the same four slots and defaults; per-room swipe
  meanings would break the muscle memory this builds. The one
  exception to consider is the calendar's unscheduled tray, where
  "schedule" is the obvious primary — but only if it can share the
  same settings screen with a clearly labelled extra section.
