import Foundation
import ActivityKit
import AppIntents

// MARK: - Focus Live Activity, shared between app and widget extension
//
// This file is compiled into BOTH the Calender app target and the
// CalenderWidgets extension target (explicit file reference in
// project.pbxproj; it lives outside both synchronized groups on
// purpose). ActivityKit requires the attributes type to be the same
// type in the process that starts the activity and the extension
// that draws it, and the Live Activity button intents likewise.
//
// How a button tap reaches the real session:
//
// 1. The intent (below) reads the mirrored focus state from the App
//    Group defaults, updates the Live Activity immediately so the
//    Lock Screen / Dynamic Island respond at once, and appends a
//    timestamped command to the shared command queue.
// 2. The app applies queued commands through the same
//    `AppModel.focus(_:at:)` path as the in-app buttons, at the
//    moment the button was tapped (`queuedAt`), so focused time is
//    recorded correctly even if the app only opens hours later.
//    Draining happens on launch, on foreground, and — when the app
//    process is already alive — via a Darwin notification the intent
//    posts after queueing. See FocusLiveActivity.swift in the app.
// 3. After applying, the app re-mirrors the authoritative session
//    state and updates the activity from it, replacing the intent's
//    optimistic state. While commands are still queued the app does
//    not overwrite the optimistic state (see the sync guard there).
//
// Honest limits:
// - The database is NOT in the App Group (that is a data-migration
//   decision, not a checkbox), so an intent can never write the
//   session itself; it can only queue a command. If the app is never
//   opened again, the command is never applied — but the activity
//   already showed the result, and the recorded times are corrected
//   to the tap moment whenever the app next runs.
// - If the App Group entitlement is not provisioned for the signing
//   team, the shared defaults silently fall back to each process's
//   own standard defaults: buttons still update the activity
//   optimistically, but commands may not reach the app. The activity
//   itself does not need the App Group.
// - Finish ends the activity at once. The session record (and the
//   optional "complete task when focus finishes") is applied when
//   the app drains the queue, timestamped at the tap.

/// The App Group shared by the app and both extensions. Must match
/// the entitlements files in App/Entitlements and be enabled for the
/// App IDs in the developer account / automatic signing.
enum FocusActivityGroup {
    static let identifier = "group.com.yourfavlittygeek.calender"

    /// Darwin notification posted by an intent after queueing a
    /// command, so a live app process can drain without waiting for
    /// the next foreground.
    static let commandNotificationName =
        "com.yourfavlittygeek.calender.focusCommand"
}

/// What never changes during one activity: the task and its area.
/// Changing any of these (renaming the task mid-focus) ends the
/// activity and starts a fresh one; the app reconciles that.
struct FocusActivityAttributes: ActivityAttributes, Equatable {
    struct ContentState: Codable, Hashable {
        /// When the planned time runs out. Nil while paused.
        var endDate: Date?
        var isPaused: Bool
        /// Time left when paused (the frozen timer). Meaningless
        /// while running; kept so resume/extend arithmetic and the
        /// paused display need no other source.
        var pausedRemaining: TimeInterval
        /// Total planned seconds, extensions included. With
        /// `endDate` this gives progress as a timer interval
        /// (`endDate - plannedDuration ... endDate`) that
        /// `ProgressView(timerInterval:)` animates by itself.
        var plannedDuration: TimeInterval
        /// The Settings extend step, mirrored by the app so the
        /// button can say "+5" (or +10/+15) without reading the
        /// app's private defaults.
        var extendMinutes: Int
    }

    /// The FocusSession's UUID, as a string. Commands carry it too,
    /// so a tap queued for a session that has since finished is
    /// recognised as stale and dropped, never applied to a new one.
    var sessionID: String
    var taskTitle: String
    /// Area name, or the project title when the task has no area.
    var areaName: String?
    /// Area (or project) colour as stored, e.g. "#C96F2E".
    var areaColorHex: String?
}

/// The focus state mirrored into the App Group defaults by the app
/// (authoritative) and by intents (optimistic, until the app drains
/// the queue and re-mirrors). This is all an intent may read: the
/// extension has no access to the database.
struct FocusMirror: Codable, Equatable, Sendable {
    var sessionID: String
    var taskTitle: String
    var areaName: String?
    var areaColorHex: String?
    var state: FocusActivityAttributes.ContentState
    var updatedAt: Date

    var attributes: FocusActivityAttributes {
        FocusActivityAttributes(
            sessionID: sessionID, taskTitle: taskTitle,
            areaName: areaName, areaColorHex: areaColorHex
        )
    }
}

/// One button tap, waiting for the app to apply it to the real
/// session. Timestamped at the tap; applied in order.
struct FocusCommand: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case pause, resume, extend, finish
    }

    var kind: Kind
    var sessionID: String
    /// For `.extend`: the seconds the button promised (the mirrored
    /// Settings step at tap time), so changing Settings afterwards
    /// does not rewrite what was tapped.
    var extendSeconds: TimeInterval?
    var queuedAt: Date
}

/// The shared defaults: mirrored state + command queue. Falls back
/// to standard defaults if the App Group suite does not round-trip
/// (entitlement not provisioned), so nothing crashes and the
/// activity buttons still update the activity itself.
enum FocusSharedStore {
    private static let mirrorKey = "focus.mirror.v1"
    private static let commandsKey = "focus.commands.v1"

    /// UserDefaults is documented as safe to use from any thread.
    nonisolated(unsafe) static let defaults: UserDefaults = {
        guard let suite = UserDefaults(suiteName: FocusActivityGroup.identifier)
        else { return .standard }
        // Probe: without the entitlement the suite object exists but
        // may not persist or be shared. Only trust it if a value
        // written comes back.
        let probe = "focus.groupProbe"
        suite.set(true, forKey: probe)
        let roundTrips = suite.bool(forKey: probe)
        suite.removeObject(forKey: probe)
        return roundTrips ? suite : .standard
    }()

    static var mirror: FocusMirror? {
        get {
            guard let data = defaults.data(forKey: mirrorKey) else { return nil }
            return try? JSONDecoder().decode(FocusMirror.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: mirrorKey)
            } else {
                defaults.removeObject(forKey: mirrorKey)
            }
        }
    }

    static func loadCommands() -> [FocusCommand] {
        guard let data = defaults.data(forKey: commandsKey),
              let commands = try? JSONDecoder().decode([FocusCommand].self, from: data)
        else { return [] }
        return commands
    }

    static func saveCommands(_ commands: [FocusCommand]) {
        if commands.isEmpty {
            defaults.removeObject(forKey: commandsKey)
        } else if let data = try? JSONEncoder().encode(commands) {
            defaults.set(data, forKey: commandsKey)
        }
    }

    static func enqueue(_ command: FocusCommand) {
        saveCommands(loadCommands() + [command])
    }

    /// Commands still waiting for a given session. The app's sync
    /// uses this to avoid overwriting an intent's optimistic state
    /// before the queue has been applied.
    static func hasPendingCommands(for sessionID: String) -> Bool {
        loadCommands().contains { $0.sessionID == sessionID }
    }
}

// MARK: - Button intents
//
// `LiveActivityIntent` is the intent type for Live Activity buttons.
// Each one: mutate the mirror, update/end the activity at once,
// queue the command for the app, and nudge a live app process via
// Darwin notification. None of them opens the app.

/// Shared body of the three intents (and the lamp widget's
/// pause/play, which is an AppIntent rather than a
/// LiveActivityIntent — see WidgetSnapshotShared.swift). Returns
/// after the activity and the queue both reflect the tap.
func performFocusCommand(
    _ kind: FocusCommand.Kind, now: Date = Date()
) async {
    guard var mirror = FocusSharedStore.mirror else { return }
    var state = mirror.state
    var extendSeconds: TimeInterval?

    switch kind {
    case .pause:
        guard !state.isPaused, let end = state.endDate else { return }
        state.pausedRemaining = max(0, end.timeIntervalSince(now))
        state.endDate = nil
        state.isPaused = true
    case .resume:
        guard state.isPaused else { return }
        state.endDate = now.addingTimeInterval(state.pausedRemaining)
        state.isPaused = false
    case .extend:
        let seconds = TimeInterval(max(1, state.extendMinutes) * 60)
        extendSeconds = seconds
        state.plannedDuration += seconds
        if state.isPaused {
            state.pausedRemaining += seconds
        } else if let end = state.endDate {
            state.endDate = end.addingTimeInterval(seconds)
        }
    case .finish:
        break // The mirror is cleared below; no state to mutate.
    }

    FocusSharedStore.enqueue(FocusCommand(
        kind: kind, sessionID: mirror.sessionID,
        extendSeconds: extendSeconds, queuedAt: now
    ))

    if kind == .finish {
        FocusSharedStore.mirror = nil
        syncWidgetSnapshotFocus(sessionID: mirror.sessionID, state: nil)
        for activity in Activity<FocusActivityAttributes>.activities
        where activity.attributes.sessionID == mirror.sessionID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    } else {
        mirror.state = state
        mirror.updatedAt = now
        FocusSharedStore.mirror = mirror
        syncWidgetSnapshotFocus(sessionID: mirror.sessionID, state: state)
        let content = ActivityContent(
            state: state,
            staleDate: state.endDate?.addingTimeInterval(30 * 60)
        )
        for activity in Activity<FocusActivityAttributes>.activities
        where activity.attributes.sessionID == mirror.sessionID {
            await activity.update(content)
        }
    }

    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFNotificationName(FocusActivityGroup.commandNotificationName as CFString),
        nil, nil, true
    )
}

/// Pause while running, resume while paused — one button, labelled
/// by the state it is drawn in.
struct ToggleFocusPauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or Resume Focus"
    static var isDiscoverable: Bool { false }

    func perform() async throws -> some IntentResult {
        let paused = FocusSharedStore.mirror?.state.isPaused ?? false
        await performFocusCommand(paused ? .resume : .pause)
        return .result()
    }
}

/// Add the Settings extend step (mirrored; 5 minutes by default).
struct ExtendFocusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Extend Focus"
    static var isDiscoverable: Bool { false }

    func perform() async throws -> some IntentResult {
        await performFocusCommand(.extend)
        return .result()
    }
}

/// Finish the session. The activity ends immediately; the record is
/// finished by the app when it drains the queue, at the tap time.
struct FinishFocusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Finish Focus"
    static var isDiscoverable: Bool { false }

    func perform() async throws -> some IntentResult {
        await performFocusCommand(.finish)
        return .result()
    }
}

/// Keep the lamp widget's snapshot focus in step with an optimistic
/// Live Activity button tap, so the widget and the activity never
/// disagree while the command waits for the app. Only touches the
/// snapshot when it describes this same session; the app's next
/// authoritative snapshot rewrite settles everything regardless.
private func syncWidgetSnapshotFocus(
    sessionID: String,
    state: FocusActivityAttributes.ContentState?
) {
    guard var snapshot = WidgetSharedStore.snapshot,
          snapshot.focus.sessionID == sessionID else { return }
    if let state {
        snapshot.focus.endDate = state.endDate
        snapshot.focus.isPaused = state.isPaused
        snapshot.focus.pausedRemaining = state.pausedRemaining
        snapshot.focus.plannedDuration = state.plannedDuration
    } else {
        snapshot.focus.sessionID = nil
        snapshot.focus.endDate = nil
        snapshot.focus.isPaused = false
    }
    snapshot.generatedAt = Date()
    WidgetSharedStore.snapshot = snapshot
}
