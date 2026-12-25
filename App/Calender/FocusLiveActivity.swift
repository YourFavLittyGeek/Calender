import Foundation
import ActivityKit
import Domain
import Application

// MARK: - Focus Live Activity, app side
//
// Starts, updates and ends the desk-lamp Live Activity from the
// real focus session, mirrors the session into the App Group for
// the button intents, and applies the commands those buttons queue.
// The shared types and the full tap-to-record story are in
// App/Shared/FocusActivityShared.swift; the drawing is in
// App/CalenderWidgets/FocusLiveActivity.swift.
//
// Every entry point is a graceful no-op when the Settings toggle is
// off or iOS has Live Activities disabled for Calender
// (Settings → Calender → Live Activities): Focus in the app never
// depends on the activity existing.
//
// Reconciliation, on every model read (the same hook that rebuilds
// the notification schedule):
// - No session, toggle off, or activities unauthorized → end any
//   activity of ours and clear the mirror.
// - Session running/paused → mirror it; start the activity if none
//   matches, update it if the state changed, replace it if the
//   attributes (title/area) changed.
// - While button commands for this session are still queued, the
//   activity and mirror keep the intent's optimistic state; the
//   queue is drained first (launch/foreground/Darwin nudge), and
//   the read that follows re-syncs from the authoritative session.

@MainActor
final class FocusActivityController {
    static let shared = FocusActivityController()

    private weak var model: AppModel?
    private var draining = false
    private var observingCommands = false

    private init() {}

    /// Called once the model exists (AppModel.open), so queued
    /// button commands can be applied through it. Also arms the
    /// Darwin observer that lets a tap apply at once while the app
    /// process is alive, instead of waiting for the next foreground.
    func attach(_ model: AppModel) {
        self.model = model
        guard !observingCommands else { return }
        observingCommands = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let controller = Unmanaged<FocusActivityController>
                    .fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in
                    await controller.drainCommands()
                }
            },
            FocusActivityGroup.commandNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    // MARK: Sync from the session

    /// Reconcile activity + mirror with what the model now shows.
    /// Fire-and-forget from the read path; ActivityKit calls are
    /// async but nothing on screen waits for them.
    func sync(from model: AppModel) {
        let session = model.focusSession
        let enabled = AppSettings.focusLiveActivity
            && ActivityAuthorizationInfo().areActivitiesEnabled

        guard enabled, let session else {
            FocusSharedStore.mirror = nil
            Task { await Self.endAllActivities() }
            return
        }

        // A button tap is waiting to be applied: its optimistic
        // state is what the Lock Screen shows, and overwriting it
        // with the pre-tap session would flicker it back. The drain
        // (already scheduled on launch/foreground/nudge) applies the
        // queue, and the resulting read syncs authoritatively.
        guard !FocusSharedStore.hasPendingCommands(
            for: session.id.uuidString
        ) else { return }

        let mirror = Self.mirror(for: session, in: model)
        FocusSharedStore.mirror = mirror
        Task { await Self.reconcile(with: mirror) }
    }

    /// Settings toggled: re-sync now (starting or ending the
    /// activity for a session already running), rather than waiting
    /// for the next data change.
    func refresh() {
        guard let model else { return }
        sync(from: model)
    }

    private static func mirror(
        for session: FocusSession, in model: AppModel
    ) -> FocusMirror {
        let row = model.taskRow(session.taskID)
        let area = model.category(row?.task.categoryID)
        let project = model.project(row?.task.projectID)
        // It is on the Lock Screen, like a banner.
        let hideTitles = AppSettings.notificationPreferences.hideTitles
        return FocusMirror(
            sessionID: session.id.uuidString,
            taskTitle: hideTitles ? "Focus" : row?.task.title ?? "Focus",
            // Area first, project as the context when there is no
            // area — the same precedence as the lamp glow in-app.
            areaName: hideTitles ? nil : area?.name ?? project?.title,
            areaColorHex: area?.colorHex ?? project?.colorHex,
            state: FocusActivityAttributes.ContentState(
                endDate: session.endsAt,
                isPaused: session.isPaused,
                pausedRemaining: session.remaining(at: Date()),
                plannedDuration: session.plannedDuration,
                extendMinutes: AppSettings.focusExtendMinutes
            ),
            updatedAt: Date()
        )
    }

    private nonisolated static func content(
        for mirror: FocusMirror
    ) -> ActivityContent<FocusActivityAttributes.ContentState> {
        ActivityContent(
            state: mirror.state,
            // Half an hour past the planned end (working longer is
            // allowed) iOS dims the activity as stale; it can still
            // be finished from there. Paused never goes stale.
            staleDate: mirror.state.endDate?.addingTimeInterval(30 * 60),
            relevanceScore: 100
        )
    }

    private nonisolated static func reconcile(with mirror: FocusMirror) async {
        let ours = Activity<FocusActivityAttributes>.activities
        var matching: Activity<FocusActivityAttributes>?
        for activity in ours {
            if activity.attributes == mirror.attributes {
                matching = activity
            } else {
                // A previous session, or this session under an old
                // title/area (attributes cannot change in place).
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        if let matching {
            if matching.content.state != mirror.state {
                await matching.update(content(for: mirror))
            }
        } else {
            // Throws when unauthorized or over the activity limit;
            // either way Focus in the app carries on without it.
            _ = try? Activity.request(
                attributes: mirror.attributes,
                content: content(for: mirror),
                pushType: nil
            )
        }
    }

    private nonisolated static func endAllActivities() async {
        for activity in Activity<FocusActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    // MARK: Applying button commands

    /// Apply every queued button tap, in order, at the moment it was
    /// tapped, through the same model commands as the in-app
    /// buttons. Commands for a session that is no longer the active
    /// one are dropped — they were already shown optimistically, and
    /// applying them to a different session would corrupt its
    /// record. A command the session refuses (pause after finish,
    /// say) is likewise dropped rather than retried forever.
    func drainCommands() async {
        guard !draining, let model, model.state == .ready else { return }
        let queued = FocusSharedStore.loadCommands()
        guard !queued.isEmpty else { return }
        draining = true
        defer { draining = false }
        // Clear first: applying a command triggers a model read,
        // whose sync must see an empty queue to re-mirror the
        // authoritative state over the optimistic one.
        FocusSharedStore.saveCommands([])

        for command in queued {
            guard model.focusSession?.id.uuidString == command.sessionID
            else { continue }
            let action: PlanningActions.FocusAction = switch command.kind {
            case .pause: .pause
            case .resume: .resume
            case .extend: .extend(command.extendSeconds ?? 5 * 60)
            case .finish: .finish
            }
            await model.focus(action, at: command.queuedAt)
        }
        // The last command's read may already have synced; sync once
        // more so a queue of only-dropped commands still settles the
        // activity and mirror on the authoritative session.
        sync(from: model)
    }
}

extension AppModel {
    /// Settings → Live Activity toggled (or the extend step changed,
    /// which the button label mirrors): reconcile now.
    func refreshLiveActivity() {
        FocusActivityController.shared.refresh()
    }
}
