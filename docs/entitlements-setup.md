# Entitlements setup (App Group + time-sensitive)

Real values in this repo (verified 2026-12-25):

| Target | Bundle ID | Entitlements file |
|---|---|---|
| Calender | `com.yourfavlittygeek.calender` | `App/Entitlements/Calender.entitlements` |
| CalenderWidgets | `com.yourfavlittygeek.calender.widgets` | `App/Entitlements/CalenderWidgets.entitlements` |
| CalenderNotificationContent | `com.yourfavlittygeek.calender.notificationcontent` | `App/Entitlements/CalenderNotificationContent.entitlements` |

All three declare App Group `group.com.yourfavlittygeek.calender`.
The app additionally declares
`com.apple.developer.usernotifications.time-sensitive`.
Signing is Automatic, no team ID committed (public repo), iOS 18.0.
The files are already wired (`CODE_SIGN_ENTITLEMENTS`); what remains
is provisioning them under your team.

## Steps (Xcode, easiest)

1. Open `App/Calender.xcodeproj`, select the Calender target →
   Signing & Capabilities → check "Automatically manage signing",
   pick your Team. Repeat for CalenderWidgets and
   CalenderNotificationContent (same team).
2. On each target, confirm the App Groups capability shows
   `group.com.yourfavlittygeek.calender` ticked. If Xcode shows a
   provisioning error, click the capability's refresh / "Try Again"
   — with a paid team Xcode registers the group and App IDs itself.
3. On the app target, confirm "Time Sensitive Notifications"
   capability is present (it is in the entitlements file; add via
   + Capability if Xcode doesn't surface it).
4. Build to your iPhone. Signing errors naming the group or
   time-sensitive mean the team can't provision them (see below).

## Steps (Apple Developer portal, if Xcode can't)

Paid membership required. developer.apple.com → Certificates,
Identifiers & Profiles:
1. Identifiers → App Groups → + → `group.com.yourfavlittygeek.calender`.
2. Identifiers → App IDs: create/edit each bundle ID above; enable
   App Groups and assign the group; on the app ID also enable
   Time Sensitive Notifications.
3. Back in Xcode, let automatic signing regenerate profiles
   (Signing & Capabilities → team re-select if stale).

## Free (personal) team vs paid

- Free: App Groups and time-sensitive generally cannot be
  provisioned; Xcode may refuse to sign with these entitlements, or
  sign but the group container is unavailable. Also 7-day expiry,
  3-app limit. If signing blocks you entirely, temporarily removing
  the entitlements files from the targets builds a runnable app
  with the degradations below — don't commit that removal.
- Paid ($99/yr): both provision; TestFlight/App Store path opens.

## What degrades without each (by design, no crash)

- No App Group: shared defaults fall back to standard defaults.
  Live Activity buttons update optimistically but Pause/+5/Finish
  may not reach the app session; notification action queue may not
  be read. Everything else (rooms, tasks, notifications themselves)
  works.
- No time-sensitive: deadline reminders deliver as active
  notifications — they no longer break through Focus modes. Morning/
  evening/routine reminders are unaffected (never time-sensitive).

## Verify on device

1. Start Focus → island/lock card appears; tap pause there → open
   app, session shows paused. (Proves group + intents round-trip.)
2. Notification action (Complete/Tomorrow) from lock screen → task
   state changed in app. (Proves queue.)
3. Enable a Focus mode, wait for / trigger a deadline reminder →
   it breaks through. (Proves time-sensitive.)
4. If 1-2 fail but app runs: group not provisioned — recheck step 2
   on all three targets, same team, group ticked everywhere.
