# Focus Live Activity — stage 2 of 3

**Status:** built locally (not compiled — no Swift toolchain on the
writing machine; first build is macOS CI, same as the rest of the
app). Stage 2 also created both extension targets in
`project.pbxproj` (see [notifications-design.md](notifications-design.md)
for the stage-2 checklist, now done). Stage 3 is Apple Calendar.
Nothing here has run on a device yet.

## The design

The desk lamp outside the app: dark room, warm glowing dot ringed
in the area colour, Didot timer, thin progress of lamp light.
Same language as the in-app Focus overlay and pill; the room stays
dark in both themes.

- **Dynamic Island compact:** lamp dot leading, Didot countdown
  trailing (pause glyph while paused).
- **Minimal:** lamp dot ringed by circular progress.
- **Expanded:** lamp dot, task + area, Didot timer, progress bar,
  and the icon-only glass-circle trio — pause/play · plus.circle extend · checkmark finish, fixed positions, names in accessibility labels only.
- **Lock Screen:** the lamp card — task/area left, Didot timer
  right, progress and the same three buttons under, warm glow over
  near-black.
- **StandBy:** the same card at the larger `activityFamily`
  (`.medium`), bigger type. StandBy draws the Lock Screen
  presentation; there is no separate StandBy layout to build.

The countdown is `Text(timerInterval:)` and progress is
`ProgressView(timerInterval:)` (`end − planned … end`) while
running, so iOS animates both with no updates from the app. Paused
shows the frozen remaining time. Working past the planned end
rests at 0:00; the activity's stale date is 30 minutes after the
planned end, after which iOS dims it (Finish still works). Paused
never goes stale.

## Targets and files

| Piece | Where |
|---|---|
| Widget extension `CalenderWidgets` (`com.yourfavlittygeek.calender.widgets`) | `App/CalenderWidgets/` synchronized group: `CalenderWidgetsBundle.swift` (`@main`), `FocusLiveActivity.swift` (all surfaces), `Info.plist` (`com.apple.widgetkit-extension`) |
| Notification content extension `CalenderNotificationContent` (`com.yourfavlittygeek.calender.notificationcontent`) | `App/CalenderNotificationContent/` synchronized group (stage 1 files, now in a target) |
| Shared attributes, mirror, command queue, button intents | `App/Shared/FocusActivityShared.swift`, explicit file reference compiled into **both** app and widget targets |
| App-side lifecycle | `App/Calender/FocusLiveActivity.swift` (`FocusActivityController`) |
| Entitlements | `App/Entitlements/*.entitlements`, explicit references; `CODE_SIGN_ENTITLEMENTS` per target |
| Settings | Focus → Live Activity toggle (default on), `settings.focusLiveActivity`, in Reset All Settings |

Both extensions: product type `com.apple.product-type.app-extension`,
deployment target iOS 18.0 (inherited from project settings, as is
Swift 6), `APPLICATION_EXTENSION_API_ONLY`, `SKIP_INSTALL`, embedded
in the app via an **Embed Foundation Extensions** copy phase
(PlugIns), with target dependencies so the existing scheme builds
them implicitly. `Info.plist` is excluded from each synchronized
group via a build-file exception set, since `INFOPLIST_FILE` points
at it. The app target gained `INFOPLIST_KEY_NSSupportsLiveActivities`
and its entitlements file; the held app-icon wiring
(`ASSETCATALOG_COMPILER_APPICON_NAME`, both configurations) is
untouched.

No home-screen widgets: the extension exists for the Live Activity
and does not pretend otherwise.

## How it works

Attributes (immutable per activity): session ID, task title, area
name (project title when the task has no area), area colour hex.
Content state: end date (nil while paused), paused flag, frozen
remaining, planned duration, extend step. Renaming the task or
changing its area mid-focus replaces the activity, since attributes
cannot change in place.

`FocusActivityController.sync(from:)` runs on every model read —
the same hook that rebuilds the notification schedule — and
reconciles: no session / toggle off / Live Activities disabled for
Calender in iOS Settings → end our activities, clear the mirror;
session present → mirror it to the App Group and start/update/
replace the activity. `Activity.request` failure (unauthorized,
limit) is swallowed: Focus in the app never depends on the
activity. Toggling the Settings switch or changing the extend step
re-syncs immediately.

Buttons are `LiveActivityIntent`s (pause/resume toggle, extend by
the mirrored Settings step, finish). A tap:

1. mutates the mirrored state in the App Group defaults and
   updates (or, for Finish, ends) the activity at once, so the
   Lock Screen responds immediately;
2. appends a timestamped command to the shared queue;
3. posts a Darwin notification so a live app process drains at
   once. Otherwise the app drains on launch and on foreground.

Draining applies each command through `AppModel.focus(_:at:)` —
the same path as the in-app buttons, including "complete task when
focus finishes" — **at the tap time**, so focused time is recorded
honestly even if the app opens hours later. Commands for a session
that is no longer active are dropped, never applied to a new one.
While commands are queued, sync does not overwrite the intent's
optimistic state; the read after draining re-mirrors the
authoritative session.

## App Group and entitlements

`group.com.yourfavlittygeek.calender` on app + both extensions,
carrying the focus mirror, the focus command queue, and now the
notification pending-action queue too (stage 1's queue migrates
from standard defaults once, on first read). The database itself
is **not** in the App Group — moving it is a data-migration
decision, not a checkbox, and was not done.

The Apple developer account must have the App Group capability
enabled for all three App IDs (automatic signing registers it when
the team can). If it is not provisioned, the shared-defaults probe
fails and both queues fall back to standard defaults: the activity
still starts and buttons still update it optimistically, but
commands queued outside the app process may not reach the app.
The app entitlements also carry
`com.apple.developer.usernotifications.time-sensitive` so deadline
reminders can break through Focus modes; unprovisioned, iOS
delivers them as `.active` (safe). With a free personal team,
App Groups and time-sensitive may not be provisionable at all —
verify on device. No team IDs are committed (public repo).

## Known limits

- A button tap cannot write the session record itself (database
  not in the App Group). If the app is never opened again, the
  command is never applied — but the activity already showed the
  result, and times are corrected to the tap moment whenever the
  app next runs.
- No push updates (`pushType: nil`): nothing needs them — the
  timer animates itself, and state changes come from the app or
  the buttons.
- One activity, for the one active session (the core already
  forbids a second active session).
- Not compiled or run yet: extension signing/embedding, App Group
  provisioning, Dynamic Island layout, StandBy sizing and the
  button round-trip all need the CI build and a device pass.
