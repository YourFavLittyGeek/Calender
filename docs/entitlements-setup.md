# Entitlements setup (App Group)

Real values in this repo (verified 2026-12-25):

| Target | Bundle ID | Entitlements file |
|---|---|---|
| Calender | `com.yourfavlittygeek.calender` | `App/Entitlements/Calender.entitlements` |
| CalenderWidgets | `com.yourfavlittygeek.calender.widgets` | `App/Entitlements/CalenderWidgets.entitlements` |
| CalenderNotificationContent | `com.yourfavlittygeek.calender.notificationcontent` | `App/Entitlements/CalenderNotificationContent.entitlements` |

All three declare App Group `group.com.yourfavlittygeek.calender`.
Time Sensitive Notifications is not declared: Apple offers it to paid
memberships only, and with it a free account cannot sign the app
([Apple's table](https://developer.apple.com/help/account/reference/supported-capabilities-ios/)).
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
3. Build to your iPhone. A signing error naming the group means the
   team has not registered it (see below).

## Steps (Apple Developer portal, if Xcode can't)

Paid membership required. developer.apple.com → Certificates,
Identifiers & Profiles:
1. Identifiers → App Groups → + → `group.com.yourfavlittygeek.calender`.
2. Identifiers → App IDs: create/edit each bundle ID above; enable
   App Groups and assign the group.
3. Back in Xcode, let automatic signing regenerate profiles
   (Signing & Capabilities → team re-select if stale).

## Free (personal) team vs paid

- Free: Apple lists App Groups as available. Not yet tried on a
  device. Also 7-day expiry, 3-app limit.
- Paid ($99/yr): Time Sensitive Notifications can be added too; TestFlight/App Store path opens.

## What degrades without each (by design, no crash)

- No App Group: shared defaults fall back to standard defaults.
  Live Activity buttons update optimistically but Pause/+5/Finish
  may not reach the app session; notification action queue may not
  be read. Everything else (rooms, tasks, notifications themselves)
  works.
- No time-sensitive (as now): deadline reminders deliver as active
  notifications — they do not break through Focus modes. Morning/
  evening/routine reminders are unaffected (never time-sensitive).

## Verify on device

1. Start Focus → island/lock card appears; tap pause there → open
   app, session shows paused. (Proves group + intents round-trip.)
2. Notification action (Complete/Tomorrow) from lock screen → task
   state changed in app. (Proves queue.)
3. If 1-2 fail but app runs: group not provisioned — recheck step 2
   on all three targets, same team, group ticked everywhere.
