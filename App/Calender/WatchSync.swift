import Foundation
import WatchConnectivity

// MARK: - Watch, phone side
//
// Sends the watch its snapshot and applies its commands. The
// snapshot is a subset of the WidgetSnapshot the widgets draw
// (WatchShared.swift), sent as the WatchConnectivity application
// context whenever WidgetSnapshotWriter stores a changed one, and
// again when a watch pairs or installs the app — latest state
// wins, and the system delivers it when the watch is reachable.
//
// Commands come back two ways for the same tap: an immediate
// message when the phone is reachable, and transferUserInfo,
// which the system queues until delivery is possible. Each
// command carries an ID and is applied once (recent IDs are kept
// in defaults). Applying means queueing exactly what a widget or
// notification tap queues — PendingNotificationAction for
// complete / tomorrow / focus, PendingCapture for a dictated
// task — then draining through the same paths, so undo is in
// History and a refused completion behaves as it does everywhere.
// If the model is not open yet (background launch), the queues
// persist and AppModel.open / returned() drains them.
//
// No paired watch or watch app not installed: sending is a quiet
// no-op. Nothing here asks for permission or invents state.

@MainActor
final class WatchSyncManager: NSObject {
    static let shared = WatchSyncManager()

    private weak var model: AppModel?
    private var activated = false

    private override init() { super.init() }

    /// Called from CalenderApp.init so a background launch for a
    /// queued watch command still gets its delegate callbacks.
    func install() {
        guard WCSession.isSupported(), !activated else { return }
        activated = true
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func attach(_ model: AppModel) {
        self.model = model
        install()
    }

    /// Send the current state to the watch. Called by
    /// WidgetSnapshotWriter on every changed snapshot, and when
    /// the watch becomes reachable/installs (then the stored
    /// widget snapshot is re-sent, so a newly paired watch is not
    /// blank until the next data change).
    func send(_ snapshot: WidgetSnapshot) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated,
              session.isPaired, session.isWatchAppInstalled
        else { return }
        try? session.updateApplicationContext(
            WatchSnapshot(widget: snapshot).contextPayload
        )
    }

    /// Sent as new, although it may equal the last one: the watch
    /// ignores anything older than its own optimistic change.
    func resendCurrent() {
        if var snapshot = WidgetSharedStore.snapshot {
            snapshot.generatedAt = Date()
            send(snapshot)
        }
    }

    // MARK: Applying commands

    private static let appliedIDsKey = "watch.appliedCommandIDs.v1"

    /// True the first time an ID is seen; remembers the last 100.
    private func claim(_ id: String) -> Bool {
        var ids = UserDefaults.standard.stringArray(
            forKey: Self.appliedIDsKey
        ) ?? []
        guard !ids.contains(id) else { return false }
        ids.append(id)
        UserDefaults.standard.set(
            Array(ids.suffix(100)), forKey: Self.appliedIDsKey
        )
        return true
    }

    private func apply(_ command: WatchCommand) {
        guard claim(command.id) else { return }
        switch command.kind {
        case .focusToggle, .focusExtend, .focusFinish:
            // The lamp widget's command: through the Live Activity
            // if there is one, else straight to the session.
            Task { @MainActor in
                switch command.kind {
                case .focusExtend: await performWidgetFocusCommand(.extend)
                case .focusFinish: await performWidgetFocusCommand(.finish)
                default:
                    let paused = FocusSharedStore.mirror?.state.isPaused
                        ?? WidgetSharedStore.snapshot?.focus.isPaused
                        ?? false
                    await performWidgetFocusCommand(paused ? .resume : .pause)
                }
                await FocusActivityController.shared.drainCommands()
                // The send below may have left before this was applied.
                if model?.state == .ready { resendCurrent() }
            }
        case .complete, .tomorrow, .focus:
            guard let recordID = command.recordID else { return }
            PendingNotificationAction.enqueue(PendingNotificationAction(
                kind: command.itemKind == .occurrence
                    ? .occurrence : .task,
                action: command.kind == .complete
                    ? .complete
                    : command.kind == .tomorrow ? .tomorrow : .focus,
                recordID: recordID,
                ownerKind: command.ownerKind,
                originalDay: command.originalDay,
                queuedAt: command.queuedAt
            ))
        case .capture:
            let text = (command.text ?? "").trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard !text.isEmpty else { return }
            PendingCapture.enqueue(PendingCapture(
                id: command.id, text: text, notes: "",
                plannedDay: nil, source: .watch,
                queuedAt: command.queuedAt
            ))
        }
        // Drain now if the model is open; otherwise the queues
        // wait for open()/returned(), like notification actions.
        Task { @MainActor in
            await NotificationManager.shared.drainPendingActions()
            await model?.drainPendingCaptures()
            // The watch has already shown the change. If the app
            // refused it, nothing here changed, so nothing else
            // would tell the watch.
            if model?.state == .ready { resendCurrent() }
        }
    }
}

extension WatchSyncManager: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor in resendCurrent() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // A different watch was paired: reactivate for it and let
        // activation resend the current snapshot.
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in resendCurrent() }
    }

    nonisolated func session(
        _ session: WCSession, didReceiveMessage message: [String: Any]
    ) {
        guard let command = WatchCommand(payload: message) else { return }
        Task { @MainActor in apply(command) }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveUserInfo userInfo: [String: Any] = [:]
    ) {
        guard let command = WatchCommand(payload: userInfo) else { return }
        Task { @MainActor in apply(command) }
    }
}

// MARK: - WidgetSnapshot to WatchSnapshot

extension WatchSnapshot {
    /// The watch subset: today's rows, shelf areas, ring counts,
    /// focus. Month grid and upcoming stay on the phone. Titles
    /// are already nil when Hide task titles is on.
    init(widget snapshot: WidgetSnapshot) {
        self.init(
            generatedAt: snapshot.generatedAt,
            dayStart: snapshot.dayStart,
            hideTitles: snapshot.hideTitles,
            doneCount: snapshot.doneCount,
            totalCount: snapshot.totalCount,
            overdueCount: snapshot.overdueCount,
            items: snapshot.items.map { item in
                WatchItem(
                    id: item.id,
                    kind: item.kind == .occurrence
                        ? .occurrence : .task,
                    recordID: item.recordID,
                    ownerKind: item.ownerKind,
                    originalDay: item.originalDay,
                    title: item.title,
                    timeText: item.timeText,
                    colorHex: item.colorHex,
                    iconName: item.iconName,
                    isOverdue: item.isOverdue,
                    areaID: item.areaID
                )
            },
            areas: snapshot.areas.map { area in
                WatchArea(
                    id: area.id, name: area.name,
                    colorHex: area.colorHex,
                    iconName: area.iconName,
                    openCount: area.openCount
                )
            },
            focus: WatchFocus(
                isActive: snapshot.focus.isActive,
                isPaused: snapshot.focus.isPaused,
                endDate: snapshot.focus.endDate,
                pausedRemaining: snapshot.focus.pausedRemaining,
                taskTitle: snapshot.focus.taskTitle
                    ?? snapshot.focus.nextTaskTitle,
                nextTaskID: snapshot.focus.nextTaskID,
                nextTaskTitle: snapshot.focus.nextTaskTitle,
                startMinutes: snapshot.focus.startMinutes,
                plannedDuration: snapshot.focus.plannedDuration,
                extendMinutes: snapshot.focus.extendMinutes
            ),
            isGlow: snapshot.isGlow
        )
    }
}
