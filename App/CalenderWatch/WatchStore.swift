import Foundation
import Observation
import WatchConnectivity
import WidgetKit

// MARK: - Watch store
//
// Receives the phone's snapshot as the WatchConnectivity
// application context, keeps the last copy in the App Group for
// the complications, and sends commands back: an immediate
// message when the phone is reachable plus transferUserInfo,
// which the system queues until delivery is possible. The phone
// applies each command ID once, through the same pending-action
// queue as widget and notification taps.
//
// Optimistic updates mirror the widgets': the row leaves at once,
// the phone's next snapshot is authoritative, and a refused
// action brings the row back then. Undo stays on the phone
// (History), exactly like a notification action.

@MainActor @Observable
final class WatchStore: NSObject {
    private(set) var snapshot: WatchSnapshot?
    /// One honest line about the last command ("Sent to iPhone",
    /// "Queued for iPhone", "Starting on iPhone…"). Cleared when a
    /// fresh snapshot arrives.
    private(set) var status: String?

    private var activated = false

    var isFresh: Bool {
        guard let snapshot else { return false }
        return !snapshot.isStale()
    }

    func start() {
        if snapshot == nil {
            snapshot = WatchLocalStore.snapshot
        }
        guard WCSession.isSupported(), !activated else { return }
        activated = true
        let session = WCSession.default
        session.delegate = self
        session.activate()
        // The last context the phone sent, if this launch missed it.
        if let received = WatchSnapshot(
            context: session.receivedApplicationContext
        ) {
            receive(received)
        }
    }

    private func receive(_ new: WatchSnapshot) {
        // Application context is latest-wins; an older copy (the
        // stored context after an optimistic edit) must not undo
        // what the wrist just did.
        if let current = snapshot, current.generatedAt > new.generatedAt {
            return
        }
        snapshot = new
        WatchLocalStore.snapshot = new
        status = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func persistOptimistic() {
        WatchLocalStore.snapshot = snapshot
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Queue + (when reachable) immediately send one command.
    /// Returns whether the phone was reachable just now.
    @discardableResult
    private func send(_ command: WatchCommand) -> Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        session.transferUserInfo(command.payload)
        if session.isReachable {
            session.sendMessage(command.payload, replyHandler: nil)
            return true
        }
        return false
    }

    private func report(reachable: Bool, sent: String) {
        status = reachable ? sent : "Queued for iPhone"
    }

    // MARK: Commands

    func complete(_ item: WatchItem) {
        guard isFresh else { return }
        snapshot?.applyOptimisticCompletion(of: item.id)
        persistOptimistic()
        report(
            reachable: send(WatchCommand(kind: .complete, item: item)),
            sent: "Completed"
        )
    }

    func scheduleTomorrow(_ item: WatchItem) {
        guard isFresh else { return }
        snapshot?.applyOptimisticSchedule(of: item.id)
        persistOptimistic()
        report(
            reachable: send(WatchCommand(kind: .tomorrow, item: item)),
            sent: "Tomorrow"
        )
    }

    /// Start Focus on the next task. The session is only real
    /// once the phone starts it, so this says so instead of
    /// showing a timer that does not exist.
    func startFocus() {
        guard isFresh, let snapshot, !snapshot.focus.isActive,
              let taskID = snapshot.focus.nextTaskID
        else { return }
        let reachable = send(WatchCommand(
            kind: .focus, recordID: taskID
        ))
        status = reachable
            ? "Starting on iPhone…" : "Queued for iPhone"
    }

    func toggleFocus() {
        guard isFresh, var snapshot, snapshot.focus.isActive
        else { return }
        // Optimistic pause/resume arithmetic, as the lamp widget.
        let now = Date()
        if snapshot.focus.isPaused {
            snapshot.focus.endDate =
                now.addingTimeInterval(snapshot.focus.pausedRemaining)
            snapshot.focus.isPaused = false
        } else {
            if let end = snapshot.focus.endDate {
                snapshot.focus.pausedRemaining =
                    max(0, end.timeIntervalSince(now))
            }
            snapshot.focus.endDate = nil
            snapshot.focus.isPaused = true
        }
        snapshot.generatedAt = now
        self.snapshot = snapshot
        persistOptimistic()
        report(
            reachable: send(WatchCommand(kind: .focusToggle)),
            sent: snapshot.focus.isPaused ? "Paused" : "Resumed"
        )
    }

    /// Longer by the Settings step, shown at once.
    func extendFocus() {
        guard isFresh, var snapshot, snapshot.focus.isActive
        else { return }
        let seconds = TimeInterval((snapshot.focus.extendMinutes ?? 5) * 60)
        if let planned = snapshot.focus.plannedDuration {
            snapshot.focus.plannedDuration = planned + seconds
        }
        if snapshot.focus.isPaused {
            snapshot.focus.pausedRemaining += seconds
        } else if let end = snapshot.focus.endDate {
            snapshot.focus.endDate = end.addingTimeInterval(seconds)
        }
        snapshot.generatedAt = Date()
        self.snapshot = snapshot
        persistOptimistic()
        report(
            reachable: send(WatchCommand(kind: .focusExtend)),
            sent: "Extended"
        )
    }

    /// The phone finishes the session, and the task too if Settings
    /// says so; its next snapshot brings what follows.
    func finishFocus() {
        guard isFresh, var snapshot, snapshot.focus.isActive
        else { return }
        snapshot.focus.isActive = false
        snapshot.focus.isPaused = false
        snapshot.focus.endDate = nil
        snapshot.focus.pausedRemaining = 0
        snapshot.generatedAt = Date()
        self.snapshot = snapshot
        persistOptimistic()
        report(
            reachable: send(WatchCommand(kind: .focusFinish)),
            sent: "Focus finished"
        )
    }

    /// Dictated capture: understood by the phone's quick-capture
    /// parser (@Area, #Project, dates) when it drains.
    func capture(_ text: String) {
        let trimmed = text.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !trimmed.isEmpty else { return }
        report(
            reachable: send(WatchCommand(kind: .capture, text: trimmed)),
            sent: "Sent to iPhone"
        )
    }
}

extension WatchStore: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard let received = WatchSnapshot(
            context: session.receivedApplicationContext
        ) else { return }
        Task { @MainActor in receive(received) }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveApplicationContext applicationContext: [String: Any]
    ) {
        guard let received = WatchSnapshot(context: applicationContext)
        else { return }
        Task { @MainActor in receive(received) }
    }
}
