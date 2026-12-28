import Foundation

// MARK: - Watch, shared between phone, watch app and complications
//
// Compiled into the Calender app, CalenderWatch and
// CalenderWatchWidgets targets (explicit file reference in
// project.pbxproj). Pure Foundation on purpose: the other shared
// files import ActivityKit/AppIntents, which the watch targets
// must not need.
//
// The database never leaves the phone. The phone sends a value
// snapshot (a subset of WidgetSnapshot, converted in
// WatchSync.swift) as the WatchConnectivity application context —
// latest state wins, delivered whenever the watch is reachable.
// The watch sends commands back with transferUserInfo (queued by
// the system until the phone can take them) plus an immediate
// message when the phone is reachable; each command carries an ID
// and the phone applies each ID once. On the phone a command
// becomes exactly what a widget/notification tap becomes: a
// PendingNotificationAction (complete / tomorrow / focus) or a
// PendingCapture (dictated task), drained through the same paths,
// undo in History.
//
// Privacy: the snapshot is built from WidgetSnapshot, so when
// Hide task titles is on, titles and area names are already nil
// before anything crosses to the watch. Counts, times and colours
// still show.
//
// Honest limits: no paired watch, watch app not installed, or the
// phone app never opened today means the watch shows its stale
// state (correct date, no counts) rather than yesterday's numbers.
// A command queued while the phone is away applies when the phone
// next takes delivery; the watch's optimistic update is replaced
// by the phone's next snapshot either way.

/// WatchConnectivity payload keys, both directions.
enum WatchLink {
    static let snapshotKey = "watch.snapshot.v1"
    static let commandKey = "watch.command.v1"
    /// Deep links complications open in the watch app.
    static let deskURL = URL(string: "calender-watch://desk")!
    static let focusURL = URL(string: "calender-watch://focus")!
    static let captureURL = URL(string: "calender-watch://capture")!
}

/// One actionable row on the watch: the next task, and the few
/// behind it so completing one advances without a round trip.
/// Identity fields are exactly what PendingNotificationAction
/// needs on the phone.
struct WatchItem: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case task, occurrence }

    var id: String
    var kind: Kind
    var recordID: String
    var ownerKind: String?
    var originalDay: String?
    /// Nil when titles are hidden; the watch draws a neutral label.
    var title: String?
    var timeText: String?
    var colorHex: String?
    var iconName: String
    var isOverdue: Bool
    var areaID: String?
}

/// One mini shelf spine.
struct WatchArea: Codable, Equatable, Sendable, Identifiable {
    var id: String
    /// Nil when titles are hidden (icon + count only).
    var name: String?
    var colorHex: String
    var iconName: String
    var openCount: Int
}

/// Focus state for the watch: running session, or the next task a
/// tap would start. Starting is queued to the phone (the session
/// record lives there) — the watch never fakes a running timer.
struct WatchFocus: Codable, Equatable, Sendable {
    var isActive: Bool
    var isPaused: Bool
    var endDate: Date?
    var pausedRemaining: TimeInterval
    var taskTitle: String?
    var nextTaskID: String?
    var nextTaskTitle: String?
    var startMinutes: Int
    /// For the ring and the plus button. Optional, so snapshots
    /// stored before they existed still decode.
    var plannedDuration: TimeInterval?
    var extendMinutes: Int?
}

/// Everything the watch draws, as values.
struct WatchSnapshot: Codable, Equatable, Sendable {
    var generatedAt: Date
    /// Start of the day this describes, phone time zone. A watch
    /// showing a later day knows the counts are yesterday's.
    var dayStart: Date
    var hideTitles: Bool
    var doneCount: Int
    var totalCount: Int
    var overdueCount: Int
    /// Today's open rows in Today order, capped by the phone.
    var items: [WatchItem]
    var areas: [WatchArea]
    var focus: WatchFocus
    /// Settings → Design on the phone is Glow.
    var isGlow: Bool?

    var openCount: Int { max(0, totalCount - doneCount) }
    var doneFraction: Double {
        totalCount == 0 ? 0 : Double(doneCount) / Double(totalCount)
    }
    var nextItem: WatchItem? { items.first }

    /// What Focus would start: a task, or a repeating task's turn.
    /// A routine has no task to focus on.
    var nextToFocus: WatchItem? {
        items.first { $0.kind == .task } ?? items.first { $0.ownerKind == "task" }
    }

    private mutating func advanceFocus(past removed: WatchItem) {
        guard focus.nextTaskID == removed.recordID else { return }
        focus.nextTaskID = nextToFocus?.recordID
        focus.nextTaskTitle = nextToFocus?.title
    }

    func isStale(on day: Date = Date(), calendar: Calendar = .current) -> Bool {
        !calendar.isDate(dayStart, inSameDayAs: day)
    }

    /// Optimistic completion, same arithmetic as the widget's:
    /// row leaves, ring moves, its spine drops by one. The phone's
    /// next snapshot replaces this; a refused completion (open
    /// subtasks, already done) simply brings the row back then.
    mutating func applyOptimisticCompletion(of itemID: String) {
        guard let removed = items.first(where: { $0.id == itemID })
        else { return }
        items.removeAll { $0.id == itemID }
        doneCount += 1
        if removed.isOverdue { overdueCount = max(0, overdueCount - 1) }
        if let areaID = removed.areaID,
           let index = areas.firstIndex(where: { $0.id == areaID }) {
            areas[index].openCount = max(0, areas[index].openCount - 1)
        }
        advanceFocus(past: removed)
        generatedAt = Date()
    }

    /// Optimistic schedule-to-tomorrow: row leaves today, done
    /// count does not move, today's total drops, spine keeps its
    /// count — the widget sunrise's arithmetic.
    mutating func applyOptimisticSchedule(of itemID: String) {
        guard let removed = items.first(where: { $0.id == itemID })
        else { return }
        items.removeAll { $0.id == itemID }
        totalCount = max(doneCount, totalCount - 1)
        if removed.isOverdue { overdueCount = max(0, overdueCount - 1) }
        advanceFocus(past: removed)
        generatedAt = Date()
    }
}

/// One watch command for the phone. `id` deduplicates the queued
/// and immediate deliveries of the same tap.
struct WatchCommand: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case complete, tomorrow, focus, focusToggle, capture
        case focusExtend, focusFinish
    }

    var id: String
    var kind: Kind
    // Item commands (complete / tomorrow / focus).
    var itemKind: WatchItem.Kind?
    var recordID: String?
    var ownerKind: String?
    var originalDay: String?
    // Capture: dictated text, understood by the phone's parser.
    var text: String?
    var queuedAt: Date

    init(
        kind: Kind, item: WatchItem? = nil, recordID: String? = nil,
        text: String? = nil, queuedAt: Date = Date()
    ) {
        id = UUID().uuidString
        self.kind = kind
        itemKind = item?.kind
        self.recordID = recordID ?? item?.recordID
        ownerKind = item?.ownerKind
        originalDay = item?.originalDay
        self.text = text
        self.queuedAt = queuedAt
    }

    /// WatchConnectivity payload: JSON data under one key, so the
    /// dictionary stays property-list safe.
    var payload: [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return [WatchLink.commandKey: data]
    }

    init?(payload: [String: Any]) {
        guard let data = payload[WatchLink.commandKey] as? Data,
              let command = try? JSONDecoder().decode(
                  WatchCommand.self, from: data
              )
        else { return nil }
        self = command
    }
}

extension WatchSnapshot {
    var contextPayload: [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return [WatchLink.snapshotKey: data]
    }

    init?(context: [String: Any]) {
        guard let data = context[WatchLink.snapshotKey] as? Data,
              let snapshot = try? JSONDecoder().decode(
                  WatchSnapshot.self, from: data
              )
        else { return nil }
        self = snapshot
    }
}

/// The watch-side copy complications read: the last snapshot the
/// watch app received, in the App Group both watch targets share
/// (same group as the phone; falls back to standard defaults when
/// the group is not provisioned, so nothing crashes and the
/// complication simply stays in its stale state).
enum WatchLocalStore {
    private static let snapshotKey = "watch.localSnapshot.v1"
    static let appGroup = "group.com.yourfavlittygeek.calender"

    /// UserDefaults is documented as safe to use from any thread.
    private nonisolated(unsafe) static let defaults: UserDefaults = {
        guard let suite = UserDefaults(suiteName: appGroup) else {
            return .standard
        }
        let probe = "watch.groupProbe"
        suite.set(true, forKey: probe)
        let roundTrips = suite.bool(forKey: probe)
        suite.removeObject(forKey: probe)
        return roundTrips ? suite : .standard
    }()

    static var snapshot: WatchSnapshot? {
        get {
            guard let data = defaults.data(forKey: snapshotKey) else {
                return nil
            }
            return try? JSONDecoder().decode(WatchSnapshot.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: snapshotKey)
            } else {
                defaults.removeObject(forKey: snapshotKey)
            }
        }
    }
}

/// "#C96F2E" to components, and whether ink on that fill should be
/// dark — the spine/tile contrast rule the phone applies, kept
/// value-only so every target can use it.
enum WatchColor {
    static func components(
        of hex: String?
    ) -> (red: Double, green: Double, blue: Double)? {
        guard var text = hex else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16)
        else { return nil }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }

    /// True when dark text reads better on this fill (light fills
    /// like Health green); false for white text.
    static func prefersDarkInk(on hex: String?) -> Bool {
        guard let c = components(of: hex) else { return false }
        let luminance = 0.2126 * c.red + 0.7152 * c.green + 0.0722 * c.blue
        return luminance > 0.62
    }
}
