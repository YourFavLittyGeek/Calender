import Foundation
import AppIntents

// MARK: - Shortcuts, Control Center and Share, shared commands
//
// Compiled into the app, the widget extension (Control Center
// controls live there) and the share extension. The database is
// not in the App Group, so — exactly like widget and notification
// actions — nothing here writes a record. It queues:
//
// - PendingCapture: a task to create (Add Task shortcut, share
//   sheet). The app drains it through the same quick-capture
//   parser as typed entry, so "@Area", "#Project", dates and
//   durations in the text mean the same thing everywhere, and
//   creation lands in history with Undo like any capture.
// - PendingNotificationAction (WidgetSnapshotShared.swift): the
//   one existing queue, reused for Complete Next / Schedule Next
//   Tomorrow / Start Focus, with the optimistic snapshot update
//   the widget check/sunrise already do.
//
// "Next" is the snapshot's first today row — the same next task
// the small widget and the shelf strip show. If the snapshot is
// absent or yesterday's, the honest answer is that Calender needs
// opening first; nothing invents a task to complete.
//
// Hide-task-titles privacy: the snapshot already omits titles when
// it is on, so spoken/returned text here can only ever say counts
// and "a task" — never a title the banner would hide.
//
// UI requests (open capture, open Today) are timestamps in the
// shared defaults: a Control Center tap opens the app, and
// RootView consumes a fresh request when the rooms appear or the
// app returns to the front.

/// One task waiting to be created by the app.
struct PendingCapture: Codable, Equatable, Sendable, Identifiable {
    enum Source: String, Codable, Sendable {
        case shortcut, share, watch
    }

    var id: String
    /// The capture text, parsed by the app exactly as typed entry.
    var text: String
    /// Second line of the entry: a shared link, or the rest of a
    /// shared text. Becomes the task's notes.
    var notes: String
    /// YYYY-MM-DD planned day (Add Task's optional date). A day
    /// typed in the text itself still wins, as in quick capture.
    var plannedDay: String?
    var source: Source
    var queuedAt: Date

    static let queueKey = "captures.pending.v1"

    static func loadQueue() -> [PendingCapture] {
        guard let data = FocusSharedStore.defaults.data(forKey: queueKey),
              let queue = try? JSONDecoder().decode(
                  [PendingCapture].self, from: data
              )
        else { return [] }
        return queue
    }

    static func saveQueue(_ queue: [PendingCapture]) {
        if queue.isEmpty {
            FocusSharedStore.defaults.removeObject(forKey: queueKey)
        } else if let data = try? JSONEncoder().encode(queue) {
            FocusSharedStore.defaults.set(data, forKey: queueKey)
        }
    }

    static func remove(_ id: String) {
        saveQueue(loadQueue().filter { $0.id != id })
    }

    static func enqueue(_ capture: PendingCapture) {
        saveQueue(loadQueue() + [capture])
        WidgetSharedStore.postCommandNudge()
    }
}

/// "Open this when you next show the rooms" requests from Control
/// Center taps. A request older than a minute is stale (the app
/// was opened some other way since) and is dropped, not obeyed.
enum PendingUIRequest {
    enum Kind: String {
        case capture, today
    }

    private static func key(_ kind: Kind) -> String {
        "uiRequest.\(kind.rawValue).v1"
    }

    /// Posted inside the app too: it may already be in front when
    /// the request is made.
    static let posted = Notification.Name("calender.uiRequest")

    @MainActor static func post(_ kind: Kind) {
        FocusSharedStore.defaults.set(
            Date().timeIntervalSince1970, forKey: key(kind)
        )
        NotificationCenter.default.post(name: posted, object: nil)
    }

    /// True once, for a fresh request; consuming clears it.
    static func consume(_ kind: Kind) -> Bool {
        let stamp = FocusSharedStore.defaults.double(forKey: key(kind))
        guard stamp > 0 else { return false }
        FocusSharedStore.defaults.removeObject(forKey: key(kind))
        return Date().timeIntervalSince1970 - stamp < 60
    }
}

/// The snapshot-driven half of the shortcut/control commands:
/// read the next task, queue the same pending action a widget
/// tap queues, update the snapshot optimistically, nudge a live
/// app process. Returns the words to speak/return, or nil when
/// there is no current snapshot to act on.
enum ShortcutCommands {
    /// Today's snapshot, or nil when absent/stale (app not opened
    /// today). Acting on yesterday's next task would be a lie.
    static var currentSnapshot: WidgetSnapshot? {
        guard let snapshot = WidgetSharedStore.snapshot,
              Calendar.current.isDate(
                  snapshot.dayStart, inSameDayAs: Date()
              )
        else { return nil }
        return snapshot
    }

    static let needsOpening =
        "Open Calender once so it can see today, then ask again."

    /// "5 left today. Next: Prepare review deck, 09:00." — or,
    /// with titles hidden, "5 left today." Counts only.
    static func whatsLeft() -> String {
        guard let snapshot = currentSnapshot else { return needsOpening }
        if snapshot.openCount == 0 {
            return snapshot.totalCount == 0
                ? "Nothing planned for today."
                : "All done for today."
        }
        var text = "\(snapshot.openCount) left today."
        if snapshot.overdueCount > 0 {
            text += " \(snapshot.overdueCount) overdue."
        }
        if let next = snapshot.nextItem, let title = next.title {
            text += " Next: \(title)"
            if let time = next.timeText { text += ", \(time)" }
            text += "."
        }
        return text
    }

    /// Complete the next task/occurrence: the widget check's
    /// command, aimed at the first row.
    static func completeNext() -> String {
        guard var snapshot = currentSnapshot else { return needsOpening }
        guard let next = snapshot.nextItem else {
            return "Nothing left to complete today."
        }
        snapshot.applyOptimisticCompletion(of: next.id)
        WidgetSharedStore.snapshot = snapshot
        enqueue(next, action: .complete)
        return doneText(next, verb: "complete")
    }

    /// Schedule the next task/occurrence to tomorrow: the widget
    /// sunrise's command, aimed at the first row.
    static func scheduleNextTomorrow() -> String {
        guard var snapshot = currentSnapshot else { return needsOpening }
        guard let next = snapshot.nextItem else {
            return "Nothing left to schedule today."
        }
        snapshot.applyOptimisticSchedule(of: next.id)
        WidgetSharedStore.snapshot = snapshot
        enqueue(next, action: .tomorrow)
        return doneText(next, verb: "move to tomorrow")
    }

    /// Start Focus on the next open task. A session is only real
    /// with the app running (record, Live Activity, chime), so the
    /// intent that calls this opens the app and the drain starts
    /// it — the lamp widget's play button, as a shortcut. When a
    /// session already runs, say so instead of queueing a second.
    static func startFocus() -> String {
        guard let snapshot = currentSnapshot else { return needsOpening }
        if snapshot.focus.isActive {
            return snapshot.focus.isPaused
                ? "Focus is paused in Calender."
                : "Focus is already running."
        }
        guard let taskID = snapshot.focus.nextTaskID else {
            return "No open task to focus on."
        }
        PendingNotificationAction.enqueue(PendingNotificationAction(
            kind: .task, action: .focus, recordID: taskID,
            ownerKind: nil, originalDay: nil, queuedAt: Date()
        ))
        WidgetSharedStore.postCommandNudge()
        if let title = snapshot.focus.nextTaskTitle {
            return "Starting Focus on \(title)."
        }
        return "Starting Focus."
    }

    private static func enqueue(
        _ item: WidgetItem, action: PendingNotificationAction.Action
    ) {
        PendingNotificationAction.enqueue(PendingNotificationAction(
            kind: item.kind == .occurrence ? .occurrence : .task,
            action: action,
            recordID: item.recordID,
            ownerKind: item.ownerKind,
            originalDay: item.originalDay,
            queuedAt: Date()
        ))
        WidgetSharedStore.postCommandNudge()
    }

    /// The app does it, now or when it next runs, and may refuse
    /// (open subtasks), so this does not say that it is done.
    private static func doneText(_ item: WidgetItem, verb: String) -> String {
        "Asked Calender to \(verb): \(item.title ?? "the next task")."
    }
}

// MARK: - Control Center intents that open the app
//
// Here and not beside the controls: iOS opens the app for an intent
// only if the app has the intent too.

/// Capture tile tap: open the app onto quick capture.
struct OpenCaptureControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Task"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingUIRequest.post(.capture)
        return .result()
    }
}

/// Today tile tap: open the app onto the Today room.
struct OpenTodayControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingUIRequest.post(.today)
        return .result()
    }
}
