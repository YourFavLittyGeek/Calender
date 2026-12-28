import Foundation
import AppIntents

// MARK: - Widget snapshot, shared between app and widget extension
//
// Compiled into BOTH the Calender app target and the CalenderWidgets
// extension target (explicit file reference in project.pbxproj, like
// FocusActivityShared.swift). The database is not in the App Group,
// so the app writes a value snapshot of exactly what the widgets
// draw into the App Group defaults on every model read, and the
// timeline provider only ever reads that snapshot.
//
// Completing or scheduling-to-tomorrow from a widget queues the
// same PendingNotificationAction a notification Complete/Tomorrow
// button queues (the queue type lives here
// now, shared, so there is one queue and one drain path —
// NotificationManager.drainPendingActions, applying the same
// AppModel commands as swipe). The intent first updates the snapshot
// optimistically, so the widget redraws at once; the app applies
// the command when it next runs (immediately, via the Darwin nudge
// below, while its process is alive) and its next read rewrites the
// snapshot authoritatively. Undo stays in the app: a widget
// completion offers no undo, exactly like a notification action.
//
// Privacy: when Settings → Notifications → Hide task titles is on,
// titles and area names never enter the snapshot at all (the writer
// substitutes nothing — fields are nil), so the App Group copy
// cannot leak what the banner hides. Counts, times and colours
// still show.
//
// Honest limits, same as the Live Activity: without the App Group
// entitlement provisioned, the suite falls back to each process's
// own defaults, widgets keep showing the placeholder/empty state,
// and queued completions may not reach the app. Nothing crashes.

/// Deep links widgets open. Registered as the `calender` URL scheme
/// in App/Calender/Info.plist; RootView handles them.
enum WidgetLink {
    static let today = URL(string: "calender://today")!
    static let calendar = URL(string: "calender://calendar")!
    static let areas = URL(string: "calender://areas")!
    static let focus = URL(string: "calender://focus")!

    static func area(_ id: String) -> URL {
        URL(string: "calender://areas?area=\(id)")!
    }
}

/// One actionable row a widget can draw: a task, or one occurrence
/// of a routine/repeating task. Identity fields are exactly what
/// PendingNotificationAction needs to apply the completion later.
struct WidgetItem: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case task, occurrence }

    /// Stable across snapshot rewrites: "task-<uuid>" or
    /// "occ-<ownerUUID>-<originalDay>".
    var id: String
    var kind: Kind
    var recordID: String
    /// Record.Kind raw value, occurrences only.
    var ownerKind: String?
    /// YYYY-MM-DD, occurrences only.
    var originalDay: String?
    /// Nil when titles are hidden; the widget draws a neutral label.
    var title: String?
    /// "09:00", "Sat 09:00", "Overdue" — preformatted by the app so
    /// the extension needs no date logic. Nil when untimed.
    var timeText: String?
    /// When it starts, for the timeline's next refresh. Nil untimed.
    var startDate: Date?
    var colorHex: String?
    var iconName: String
    var isOverdue: Bool
    /// Area the row belongs to, for the shelf count decrement on an
    /// optimistic completion. Nil when unfiled.
    var areaID: String?
}

extension [WidgetItem] {
    var nextToFocus: WidgetItem? {
        first { $0.kind == .task } ?? first { $0.ownerKind == "task" }
    }
}

/// One shelf spine.
struct WidgetArea: Codable, Equatable, Sendable, Identifiable {
    var id: String
    /// Nil when titles are hidden (icon + count only).
    var name: String?
    var colorHex: String
    var iconName: String
    var openCount: Int
}

/// One cell of the large pad's month grid, dominant tile included —
/// the same rule as CalendarRoom: the area with the most on
/// that day.
struct WidgetMonthDay: Codable, Equatable, Sendable, Identifiable {
    var id: Int { index }
    var index: Int
    var dayNumber: Int
    var inMonth: Bool
    var isToday: Bool
    var tileIconName: String?
    var tileColorHex: String?
    /// Legacy field, always false: kept so snapshots written by
    /// older builds still decode. Nothing displays it.
    var isMilestone: Bool
    var count: Int
}

/// Focus state for the small lamp widget. Mirrors the session when
/// one runs; otherwise carries the next task a start tap would focus
/// and the length it would run, so the idle widget is honest.
struct WidgetFocus: Codable, Equatable, Sendable {
    var sessionID: String?
    var taskTitle: String?
    var areaColorHex: String?
    var endDate: Date?
    var isPaused: Bool
    var pausedRemaining: TimeInterval
    var plannedDuration: TimeInterval
    /// Idle only: the task the play button starts, if any is open.
    var nextTaskID: String?
    var nextTaskTitle: String?
    /// Idle only: minutes that start would run (Settings length or
    /// the next task's estimate, as in-app Focus chooses).
    var startMinutes: Int
    /// Settings extend step, mirrored so the lamp widget's
    /// plus-circle promises the same minutes as the island's.
    /// Optional so snapshots written before it existed still decode.
    var extendMinutes: Int?

    var isActive: Bool { sessionID != nil }
}

/// Everything the widgets draw, as values. Written by the app on
/// every model read; read by the timeline provider and mutated
/// optimistically by the completion intent.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    var generatedAt: Date
    /// Start of the day this snapshot describes, in the writer's
    /// time zone. A widget entry for a later day knows the counts
    /// are yesterday's and says so instead of lying (see provider).
    var dayStart: Date
    var hideTitles: Bool
    /// The desk-page ring's numbers, counted as Today counts them
    /// (done today over done + to-do + overdue, unfiltered).
    var doneCount: Int
    var totalCount: Int
    var overdueCount: Int
    /// Open rows for today, in Today order (overdue, timed, to-do),
    /// capped by the writer. Medium draws the first three.
    var items: [WidgetItem]
    /// Open rows after today, soonest first, for the large pad.
    var upcoming: [WidgetItem]
    var areas: [WidgetArea]
    /// Current month grid, 42 cells from the Settings first weekday.
    var monthDays: [WidgetMonthDay]
    /// Weekday initials in grid order, e.g. ["M","T","W","T","F","S","S"].
    var weekdayInitials: [String]
    var monthName: String
    var year: Int
    var focus: WidgetFocus
    /// Settings → Design is Glow. Optional, like the next one, so
    /// snapshots written before it existed still decode.
    var isGlow: Bool?
    /// The last things finished today, newest first. Empty when
    /// titles are hidden.
    var doneTitles: [String]?

    var openCount: Int { max(0, totalCount - doneCount) }
    var doneFraction: Double {
        totalCount == 0 ? 0 : Double(doneCount) / Double(totalCount)
    }
    var nextItem: WidgetItem? { items.first }

    /// What Focus would start: a task, or a repeating task's turn.
    /// A routine has no task to focus on.
    var nextToFocus: WidgetItem? { items.nextToFocus }

    private mutating func advanceFocus(past removed: WidgetItem) {
        guard focus.nextTaskID == removed.recordID else { return }
        focus.nextTaskID = nextToFocus?.recordID
        focus.nextTaskTitle = nextToFocus?.title
    }

    /// The optimistic half of a widget completion: the row leaves,
    /// the ring and counts move, its shelf spine drops by one. The
    /// app's next authoritative snapshot replaces all of this; if
    /// the completion is refused there (open subtasks, already
    /// done), the row simply comes back on that rewrite.
    mutating func applyOptimisticCompletion(of itemID: String) {
        let removed = items.first { $0.id == itemID }
            ?? upcoming.first { $0.id == itemID }
        guard let removed else { return }
        let wasToday = items.contains { $0.id == itemID }
        items.removeAll { $0.id == itemID }
        upcoming.removeAll { $0.id == itemID }
        if wasToday {
            if let title = removed.title {
                doneTitles = Array(([title] + (doneTitles ?? [])).prefix(3))
            }
            doneCount += 1
            if removed.isOverdue { overdueCount = max(0, overdueCount - 1) }
        }
        if let areaID = removed.areaID,
           let index = areas.firstIndex(where: { $0.id == areaID }) {
            areas[index].openCount = max(0, areas[index].openCount - 1)
        }
        advanceFocus(past: removed)
        generatedAt = Date()
    }

    /// The optimistic half of a widget Schedule (sunrise): the row
    /// leaves today and the next task advances. Unlike completion
    /// the ring's done count does not move — the task is still open,
    /// just tomorrow's — so today's total drops by one instead, and
    /// its shelf spine keeps its count. The app's next authoritative
    /// snapshot replaces all of this; if the move is refused there,
    /// the row simply comes back on that rewrite.
    mutating func applyOptimisticSchedule(of itemID: String) {
        let removed = items.first { $0.id == itemID }
            ?? upcoming.first { $0.id == itemID }
        guard let removed else { return }
        let wasToday = items.contains { $0.id == itemID }
        items.removeAll { $0.id == itemID }
        upcoming.removeAll { $0.id == itemID }
        if wasToday {
            totalCount = max(doneCount, totalCount - 1)
            if removed.isOverdue { overdueCount = max(0, overdueCount - 1) }
        }
        advanceFocus(past: removed)
        generatedAt = Date()
    }
}

/// Snapshot + queues in the App Group defaults. Falls back to
/// standard defaults if the suite does not round-trip (entitlement
/// not provisioned), mirroring FocusSharedStore.
enum WidgetSharedStore {
    private static let snapshotKey = "widgets.snapshot.v1"

    /// Darwin notification a widget intent posts after queueing, so
    /// a live app process drains without waiting for foreground.
    static let commandNotificationName =
        "com.yourfavlittygeek.calender.widgetCommand"

    static var snapshot: WidgetSnapshot? {
        get {
            guard let data = FocusSharedStore.defaults.data(forKey: snapshotKey)
            else { return nil }
            return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                FocusSharedStore.defaults.set(data, forKey: snapshotKey)
            } else {
                FocusSharedStore.defaults.removeObject(forKey: snapshotKey)
            }
        }
    }

    static func postCommandNudge() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(commandNotificationName as CFString),
            nil, nil, true
        )
    }
}

// MARK: - The shared command queue
//
// Moved here from Notifications.swift so the widget extension queues
// into the very queue the app drains for notification actions. One
// queue, one drain, same AppModel commands as swipe.

/// One queued action, waiting for the model to be open. Stored as
/// JSON in the App Group defaults, so actions queued by an extension
/// (notification content, widget) land in the same queue the app
/// drains. A queue left in standard defaults by stage 1 is migrated
/// once, on first read. If the group is not provisioned for the
/// signing team, the suite does not round-trip and this falls back
/// to standard defaults — the stage 1 behaviour — rather than
/// losing actions.
struct PendingNotificationAction: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case task, occurrence }
    enum Action: String, Codable, Sendable { case complete, tomorrow, focus, skip }

    var kind: Kind
    var action: Action
    var recordID: String
    var ownerKind: String?
    var originalDay: String?
    var queuedAt: Date

    static let queueKey = "notifications.pendingActions.v1"

    /// The App Group suite when it actually persists (entitlement
    /// provisioned), else standard defaults. Probed once.
    /// UserDefaults is documented as safe to use from any thread.
    nonisolated(unsafe) static let defaults: UserDefaults = {
        guard let suite = UserDefaults(
            suiteName: FocusActivityGroup.identifier
        ) else { return .standard }
        let probe = "notifications.groupProbe"
        suite.set(true, forKey: probe)
        let roundTrips = suite.bool(forKey: probe)
        suite.removeObject(forKey: probe)
        return roundTrips ? suite : .standard
    }()

    private static func decode(_ data: Data?) -> [PendingNotificationAction] {
        guard let data,
              let queue = try? JSONDecoder().decode(
                  [PendingNotificationAction].self, from: data
              )
        else { return [] }
        return queue
    }

    static func loadQueue() -> [PendingNotificationAction] {
        var queue = decode(defaults.data(forKey: queueKey))
        // One-time migration of a stage 1 queue from standard
        // defaults into the group suite (only when they differ).
        if defaults !== UserDefaults.standard {
            let legacy = decode(UserDefaults.standard.data(forKey: queueKey))
            if !legacy.isEmpty {
                queue = legacy + queue
                saveQueue(queue)
                UserDefaults.standard.removeObject(forKey: queueKey)
            }
        }
        return queue
    }

    static func saveQueue(_ queue: [PendingNotificationAction]) {
        if queue.isEmpty {
            defaults.removeObject(forKey: queueKey)
        } else if let data = try? JSONEncoder().encode(queue) {
            defaults.set(data, forKey: queueKey)
        }
    }

    static func enqueue(_ action: PendingNotificationAction) {
        saveQueue(loadQueue() + [action])
    }
}

// MARK: - Widget intents
//
// Interactive-widget App Intents (iOS 17+). None of them writes the
// database — it is not in the App Group. Each updates the snapshot
// optimistically, queues the real command, and nudges a live app
// process. The app applies commands at their tap times through the
// same paths as swipe/notification/Live Activity buttons.

/// The check circle on medium/large rows: complete this task or
/// occurrence. Same command as the notification Complete action;
/// undo, if wanted, is in the app (reopen there).
struct CompleteWidgetItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Item") var itemID: String
    @Parameter(title: "Kind") var kind: String
    @Parameter(title: "Record") var recordID: String
    @Parameter(title: "Owner Kind") var ownerKind: String?
    @Parameter(title: "Original Day") var originalDay: String?

    init() {
        itemID = ""
        kind = WidgetItem.Kind.task.rawValue
        recordID = ""
    }

    init(item: WidgetItem) {
        itemID = item.id
        kind = item.kind.rawValue
        recordID = item.recordID
        ownerKind = item.ownerKind
        originalDay = item.originalDay
    }

    func perform() async throws -> some IntentResult {
        guard !recordID.isEmpty else { return .result() }
        if var snapshot = WidgetSharedStore.snapshot {
            snapshot.applyOptimisticCompletion(of: itemID)
            WidgetSharedStore.snapshot = snapshot
        }
        PendingNotificationAction.enqueue(PendingNotificationAction(
            kind: kind == WidgetItem.Kind.occurrence.rawValue
                ? .occurrence : .task,
            action: .complete,
            recordID: recordID,
            ownerKind: ownerKind,
            originalDay: originalDay,
            queuedAt: Date()
        ))
        WidgetSharedStore.postCommandNudge()
        return .result()
    }
}

/// The sunrise circle beside the check (small C, medium rows):
/// schedule this task or occurrence to tomorrow. Same command as
/// the swipe Tomorrow action and the notification Tomorrow button
/// (planned day moves, deadline untouched; one occurrence moves).
/// Undo, if wanted, is in the app — exactly like a notification
/// action, the widget offers none.
struct ScheduleWidgetItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Schedule Tomorrow"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Item") var itemID: String
    @Parameter(title: "Kind") var kind: String
    @Parameter(title: "Record") var recordID: String
    @Parameter(title: "Owner Kind") var ownerKind: String?
    @Parameter(title: "Original Day") var originalDay: String?

    init() {
        itemID = ""
        kind = WidgetItem.Kind.task.rawValue
        recordID = ""
    }

    init(item: WidgetItem) {
        itemID = item.id
        kind = item.kind.rawValue
        recordID = item.recordID
        ownerKind = item.ownerKind
        originalDay = item.originalDay
    }

    func perform() async throws -> some IntentResult {
        guard !recordID.isEmpty else { return .result() }
        if var snapshot = WidgetSharedStore.snapshot {
            snapshot.applyOptimisticSchedule(of: itemID)
            WidgetSharedStore.snapshot = snapshot
        }
        PendingNotificationAction.enqueue(PendingNotificationAction(
            kind: kind == WidgetItem.Kind.occurrence.rawValue
                ? .occurrence : .task,
            action: .tomorrow,
            recordID: recordID,
            ownerKind: ownerKind,
            originalDay: originalDay,
            queuedAt: Date()
        ))
        WidgetSharedStore.postCommandNudge()
        return .result()
    }
}

/// One lamp-widget focus tap (pause/play, extend, finish — the
/// running trio, same fixed positions as island/lock card).
/// Goes through the Live Activity command path when its mirror
/// exists (activity updates at once too); when Live Activity is
/// off there is no mirror, so the command queues directly and
/// the snapshot focus updates optimistically — the app still
/// applies it at tap time through the same drain.
func performWidgetFocusCommand(_ kind: FocusCommand.Kind) async {
    if FocusSharedStore.mirror != nil {
        await performFocusCommand(kind)
        return
    }
    guard var snapshot = WidgetSharedStore.snapshot,
          let sessionID = snapshot.focus.sessionID else {
        return
    }
    let now = Date()
    var extendSeconds: TimeInterval?
    switch kind {
    case .pause:
        guard !snapshot.focus.isPaused else { return }
        if let end = snapshot.focus.endDate {
            snapshot.focus.pausedRemaining =
                max(0, end.timeIntervalSince(now))
        }
        snapshot.focus.endDate = nil
        snapshot.focus.isPaused = true
    case .resume:
        guard snapshot.focus.isPaused else { return }
        snapshot.focus.endDate =
            now.addingTimeInterval(snapshot.focus.pausedRemaining)
        snapshot.focus.isPaused = false
    case .extend:
        let seconds = TimeInterval(
            max(1, snapshot.focus.extendMinutes ?? 5) * 60
        )
        extendSeconds = seconds
        snapshot.focus.plannedDuration += seconds
        if snapshot.focus.isPaused {
            snapshot.focus.pausedRemaining += seconds
        } else if let end = snapshot.focus.endDate {
            snapshot.focus.endDate = end.addingTimeInterval(seconds)
        }
    case .finish:
        // Optimistically idle; the app's drain finishes the real
        // session (and completes the task if Settings says so),
        // then its snapshot rewrite settles the next task.
        snapshot.focus.nextTaskTitle = snapshot.focus.taskTitle
        snapshot.focus.sessionID = nil
        snapshot.focus.endDate = nil
        snapshot.focus.isPaused = false
        snapshot.focus.pausedRemaining = 0
    }
    FocusSharedStore.enqueue(FocusCommand(
        kind: kind, sessionID: sessionID,
        extendSeconds: extendSeconds, queuedAt: now
    ))
    snapshot.generatedAt = now
    WidgetSharedStore.snapshot = snapshot
    WidgetSharedStore.postCommandNudge()
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFNotificationName(
            FocusActivityGroup.commandNotificationName as CFString
        ),
        nil, nil, true
    )
}

/// The lamp widget's play/pause while a session runs.
struct ToggleWidgetFocusIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or Resume Focus"
    static var isDiscoverable: Bool { false }

    init() {}

    func perform() async throws -> some IntentResult {
        let paused = FocusSharedStore.mirror?.state.isPaused
            ?? WidgetSharedStore.snapshot?.focus.isPaused ?? false
        await performWidgetFocusCommand(paused ? .resume : .pause)
        return .result()
    }
}

/// The lamp trio's plus-circle: add the Settings extend step.
struct ExtendWidgetFocusIntent: AppIntent {
    static let title: LocalizedStringResource = "Extend Focus"
    static var isDiscoverable: Bool { false }

    init() {}

    func perform() async throws -> some IntentResult {
        await performWidgetFocusCommand(.extend)
        return .result()
    }
}

/// The lamp trio's check: finish the session at tap time.
struct FinishWidgetFocusIntent: AppIntent {
    static let title: LocalizedStringResource = "Finish Focus"
    static var isDiscoverable: Bool { false }

    init() {}

    func perform() async throws -> some IntentResult {
        await performWidgetFocusCommand(.finish)
        return .result()
    }
}

/// The lamp widget's play button while idle: start Focus on the
/// next open task. Starting a session is only safe with the app
/// running (the record, the Live Activity and the end-of-focus
/// chime all live there), so this opens the app and queues the same
/// Focus command a notification Focus action queues; the drain on
/// launch/foreground starts the session at once. With no open task
/// it simply opens the app. It never fakes a running timer in the
/// widget while no session exists.
struct StartWidgetFocusIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Focus"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Task") var taskID: String?

    init() {}

    init(taskID: String?) {
        self.taskID = taskID
    }

    func perform() async throws -> some IntentResult {
        if let taskID, !taskID.isEmpty {
            PendingNotificationAction.enqueue(PendingNotificationAction(
                kind: .task, action: .focus, recordID: taskID,
                ownerKind: nil, originalDay: nil, queuedAt: Date()
            ))
            WidgetSharedStore.postCommandNudge()
        }
        return .result()
    }
}

/// The Control Center Focus tile: pause or resume the running
/// session, or start one on the next task. It lives here and not
/// beside the control, because an intent that opens the app has to
/// be in the app as well.
struct FocusControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Focus"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { true }

    init() {}

    func perform() async throws -> some IntentResult {
        let focus = ShortcutCommands.currentSnapshot?.focus
        if let focus, focus.isActive {
            _ = try await ToggleWidgetFocusIntent().perform()
        } else {
            _ = try await StartWidgetFocusIntent(taskID: focus?.nextTaskID).perform()
        }
        return .result()
    }
}
