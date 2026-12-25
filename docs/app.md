# The app

**Status:** first version, merged on 25 December 2026 after passing its check in the iPhone simulator. It has not run on a real iPhone yet.

`App/Calender.xcodeproj` is the iPhone app. It uses `Packages/Core` for the rules and `Packages/Persistence` for the database. Files placed in `App/Calender` belong to the app automatically.

## What it does

- Three rooms: Areas, Today and Calendar. Swipe, or use the labelled bar. It opens in Today.
- Adds a task from typed text and shows what was understood before saving. A `#project` or `@category` that does not exist stays in the title.
- Completes and reopens tasks. A task with open subtasks is not completed.
- Makes a backup once a day. Backups are on the iPhone, so deleting the app deletes them.
- If the database cannot be opened, it says so and leaves the file alone. It never starts with an empty one instead.
- Speed test, in Settings: 10,000 invented tasks in a separate place, removed afterwards.

**Not built:** the calendar, projects, routines, editing, search, Trash, undo, focus, restoring a backup in the app.

"Calender" and `com.yourfavlittygeek.calender` are temporary. For the iPhone, an app with another bundle ID is another app, with its own empty database.

## Put it on your iPhone

You need a Mac with Xcode that supports the iOS version of your iPhone, a cable and a free Apple account.

1. Open `App/Calender.xcodeproj` in Xcode.
2. In Xcode's settings, under Accounts, sign in with your Apple account.
3. Select the project, the target Calender, then Signing & Capabilities. Choose your personal team. If Xcode says the bundle ID is taken, add something to its end, and keep it from then on.
4. Connect the iPhone and choose it at the top of the window. If iOS asks, switch on Developer Mode in Settings, Privacy & Security.
5. Press Run. The first time, trust your account on the iPhone in Settings, General, VPN & Device Management.
6. In the app, open Settings, Speed Test and tap Start. Then share the results.

Do not commit the change that step 3 makes to the project: it contains the ID of your team, and this repository is public.

With a free account the app stops opening after 7 days. Press Run again to renew it. Your tasks stay, as long as you do not delete the app.

## Checks

`.github/workflows/app.yml` builds the app for iPhone without a signature, then uses it in the simulator (iOS 18.5) and keeps pictures: the rooms by swipe and by bar, a task that survives ending the app, the speed test, dark mode with large text. The speed there does not count.
