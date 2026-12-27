import Foundation
import Observation
import SwiftUI
@preconcurrency import UserNotifications
import Domain
import Application

// MARK: - Notifications (design B, compact)
//
// Local notifications only: no push, no server, no account. The chosen
// look is B compact — task on the left, day/date on the right with a
// bold Didot number over a mono month, realistic clips — which the
// *system* banner cannot draw. iOS renders title/subtitle/body and
// text action buttons; the B layout needs a notification content
// extension (long-press / expanded view) in
// App/CalenderNotificationContent/ (its own target since stage 2,
// embedded in the app). The banner itself stays a plain system
// banner, and the userInfo payload below carries everything the
// extension needs to draw B. See docs/notifications-design.md.
//
// Actions run the same AppModel commands as the swipe actions
// (complete, reschedule to tomorrow, start Focus, skip an occurrence).
// The delegate cannot assume the model is open — a background launch
// from an action may have no scene yet — so actions are queued in
// UserDefaults and drained on launch/foreground, and immediately when
// the model is already ready. Snooze needs no model and is handled in
// the delegate at once.
//
// Nothing here asks for permission on launch. The only request path is
// Settings → Notifications → enable, which shows the paper-slip
// priming sheet first and then the system prompt.

/// Identifiers, categories, actions and payload keys. One place, so the
/// content extension (stage 2) and the scheduler agree by construction.
enum NotificationID {
    /// Every request this app schedules. Recompute removes and rebuilds
    /// exactly these, which is also how completed/skipped items lose
    /// their pending reminders.
    static let prefix = "calender.notif."
    /// Snoozed copies. Excluded from the rebuild (a recompute must not
    /// eat a snooze), but removed when their task/occurrence is done.
    static let snoozePrefix = "calender.snooze."

    static let taskCategory = "calender.category.task"
    static let occurrenceCategory = "calender.category.occurrence"
    static let morningCategory = "calender.category.digest.morning"
    static let eveningCategory = "calender.category.digest.evening"

    static let completeAction = "calender.action.complete"
    static let tomorrowAction = "calender.action.tomorrow"
    static let focusAction = "calender.action.focus"
    static let snoozeAction = "calender.action.snooze"
    static let skipAction = "calender.action.skip"
    static let planAction = "calender.action.plan"
    static let reviewAction = "calender.action.review"

    // userInfo payload keys. Values are strings (plist-safe) so the
    // content extension can read them without sharing code. When
    // "Hide task titles" is on, `title`/`context` are absent entirely —
    // the payload must not leak what the banner hides.
    static let kindKey = "calender.kind"            // task | occurrence | digest-morning | digest-evening
    static let recordIDKey = "calender.recordID"    // task or occurrence-owner UUID
    static let ownerKindKey = "calender.ownerKind"  // Record.Kind raw value (occurrences)
    static let originalDayKey = "calender.originalDay" // YYYY-MM-DD (occurrences)
    static let titleKey = "calender.title"
    static let contextKey = "calender.context"      // area · project, when known
    static let dayNumberKey = "calender.dayNumber"  // "25" — Didot in B
    static let monthKey = "calender.month"          // "DEC" — mono in B
    static let weekdayKey = "calender.weekday"      // "THU"
    static let snoozeCountKey = "calender.snoozeCount"
}

// PendingNotificationAction — the queue type — lives in
// App/Shared/WidgetSnapshotShared.swift, shared with the widget
// extension so widget completions queue into this same queue.

@MainActor @Observable
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    /// Mirrors iOS, refreshed on install, on foreground and after a
    /// permission request. Settings reads this to show the real state
    /// (including "denied in iOS Settings") instead of guessing.
    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private weak var model: AppModel?
    /// Drops stale recompute passes when data changes faster than the
    /// notification center answers.
    private var recomputeGeneration = 0

    private override init() { super.init() }

    private var center: UNUserNotificationCenter { .current() }

    var isAuthorized: Bool {
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    /// Called once from `CalenderApp.init`, before any scene exists, so
    /// a launch caused by tapping a notification still reaches the
    /// delegate. Registers categories; never requests permission.
    func install() {
        center.delegate = self
        registerCategories()
        Task { await refreshAuthorization() }
    }

    func attach(_ model: AppModel) {
        self.model = model
    }

    func refreshAuthorization() async {
        authorizationStatus = await center.notificationSettings().authorizationStatus
    }

    /// The system prompt. Only ever called from the priming sheet's
    /// Continue button — never on launch, never silently.
    @discardableResult
    func requestAuthorization() async -> Bool {
        let granted = (try? await center.requestAuthorization(
            options: [.alert, .badge, .sound]
        )) ?? false
        await refreshAuthorization()
        return granted
    }

    /// iOS renders action buttons as text. The B-compact preview in the
    /// priming sheet shows icons, and says so honestly; these titles
    /// are what the user actually taps.
    /// Consistent Trio (chosen 2026-12-25): exactly three actions,
    /// same order and positions on every notification, no Delete.
    ///   Task/deadline:  Complete · Tomorrow · Focus
    ///   Routine:        Complete · Skip · Snooze (15m/1h/tomorrow)
    ///   Morning digest: Plan · Tomorrow · Focus
    ///   Evening digest: Review · Tomorrow · Snooze (15m/1h/tomorrow)
    /// Position 1 = do it, 2 = defer/skip, 3 = engage/snooze.
    /// Rich extension draws these as 34pt icon circles
    /// (checkmark · sunrise · scope / forward.end / moon / calendar);
    /// iOS banner buttons remain text in this same order.
    private func registerCategories() {
        let complete = UNNotificationAction(
            identifier: NotificationID.completeAction, title: "Complete",
            options: []
        )
        let tomorrow = UNNotificationAction(
            identifier: NotificationID.tomorrowAction, title: "Tomorrow",
            options: []
        )
        let focus = UNNotificationAction(
            identifier: NotificationID.focusAction, title: "Focus",
            options: [.foreground]
        )
        let snooze = UNNotificationAction(
            identifier: NotificationID.snoozeAction, title: "Snooze",
            options: []
        )
        let skip = UNNotificationAction(
            identifier: NotificationID.skipAction, title: "Skip",
            options: []
        )
        let plan = UNNotificationAction(
            identifier: NotificationID.planAction, title: "Plan",
            options: [.foreground]
        )
        let review = UNNotificationAction(
            identifier: NotificationID.reviewAction, title: "Review",
            options: [.foreground]
        )
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: NotificationID.taskCategory,
                actions: [complete, tomorrow, focus],
                intentIdentifiers: [], options: []
            ),
            UNNotificationCategory(
                identifier: NotificationID.occurrenceCategory,
                actions: [complete, skip, snooze],
                intentIdentifiers: [], options: []
            ),
            UNNotificationCategory(
                identifier: NotificationID.morningCategory,
                actions: [plan, tomorrow, focus],
                intentIdentifiers: [], options: []
            ),
            UNNotificationCategory(
                identifier: NotificationID.eveningCategory,
                actions: [review, tomorrow, snooze],
                intentIdentifiers: [], options: []
            )
        ])
    }

    // MARK: Delegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // In the foreground the banner still shows (a deadline should
        // not vanish because the app is open); sound follows the
        // setting, and the badge is owned by recompute, not delivery.
        AppSettings.notificationPreferences.sound == .default
            ? [.banner, .list, .sound]
            : [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let content = response.notification.request.content
        let info = content.userInfo
        // Extract Sendable values before hopping to the main actor;
        // UNNotificationContent itself is not Sendable.
        let extracted = ExtractedResponse(
            actionID: response.actionIdentifier,
            kind: info[NotificationID.kindKey] as? String,
            recordID: info[NotificationID.recordIDKey] as? String,
            ownerKind: info[NotificationID.ownerKindKey] as? String,
            originalDay: info[NotificationID.originalDayKey] as? String,
            title: content.title,
            subtitle: content.subtitle,
            body: content.body,
            categoryID: content.categoryIdentifier,
            threadID: content.threadIdentifier,
            interruptionLevel: content.interruptionLevel,
            userInfo: info.reduce(into: [:]) { result, entry in
                if let key = entry.key as? String, let value = entry.value as? String {
                    result[key] = value
                }
            },
            snoozeCount: (info[NotificationID.snoozeCountKey] as? NSNumber)?.intValue ?? 0
        )
        await handle(extracted)
    }

    private struct ExtractedResponse: Sendable {
        var actionID: String
        var kind: String?
        var recordID: String?
        var ownerKind: String?
        var originalDay: String?
        var title: String
        var subtitle: String
        var body: String
        var categoryID: String
        var threadID: String
        var interruptionLevel: UNNotificationInterruptionLevel
        var userInfo: [String: String]
        var snoozeCount: Int
    }

    private func handle(_ response: ExtractedResponse) async {
        switch response.actionID {
        case UNNotificationDefaultActionIdentifier,
             UNNotificationDismissActionIdentifier:
            // A tap just opens the app (Today). No deep link yet.
            return
        case NotificationID.snoozeAction:
            await snooze(response)
        case NotificationID.planAction, NotificationID.reviewAction:
            // Foreground actions: opening the app (Today) is the action.
            return
        case NotificationID.tomorrowAction
            where response.kind?.hasPrefix("digest") == true:
            // Digest Tomorrow: re-deliver this digest tomorrow at the
            // same time (planning moves a day, nothing is completed).
            await snooze(response, fixedInterval: 24 * 3600)
        case NotificationID.focusAction
            where response.kind?.hasPrefix("digest") == true:
            // Morning Focus opens the app; starting a session needs a
            // task choice, so no session is faked from a digest.
            return
        default:
            let action: PendingNotificationAction.Action? = switch response.actionID {
            case NotificationID.completeAction: .complete
            case NotificationID.tomorrowAction: .tomorrow
            case NotificationID.focusAction: .focus
            case NotificationID.skipAction: .skip
            default: nil
            }
            guard let action, let recordID = response.recordID else { return }
            PendingNotificationAction.enqueue(PendingNotificationAction(
                kind: response.kind == "occurrence" ? .occurrence : .task,
                action: action,
                recordID: recordID,
                ownerKind: response.ownerKind,
                originalDay: response.originalDay,
                queuedAt: Date()
            ))
            // Apply now if the model is open; otherwise the queue is
            // drained by AppModel.open()/returned().
            await drainPendingActions()
        }
    }

    /// Snooze needs no model: copy the delivered content and fire
    /// again. Moon cycles 15m -> 1h -> tomorrow (same time next day)
    /// -> 15m..., tracked by snoozeCount in the payload. The copy
    /// keeps its payload, so the trio still works on the snoozed
    /// banner. Recompute removes snoozed copies whose
    /// task/occurrence has since been completed/skipped.
    private func snooze(
        _ response: ExtractedResponse, fixedInterval: TimeInterval? = nil
    ) async {
        let content = UNMutableNotificationContent()
        content.title = response.title
        content.subtitle = response.subtitle
        content.body = response.body
        content.categoryIdentifier = response.categoryID
        content.threadIdentifier = response.threadID
        content.interruptionLevel = response.interruptionLevel
        if AppSettings.notificationPreferences.sound == .default {
            content.sound = .default
        }
        var info: [String: Any] = response.userInfo
        info[NotificationID.snoozeCountKey] = NSNumber(value: response.snoozeCount + 1)
        content.userInfo = info
        let steps: [TimeInterval] = [15 * 60, 3600, 24 * 3600]
        let interval = fixedInterval ?? steps[response.snoozeCount % 3]
        let request = UNNotificationRequest(
            identifier: NotificationID.snoozePrefix + UUID().uuidString,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(
                timeInterval: interval, repeats: false
            )
        )
        try? await center.add(request)
    }

    /// Applies queued actions through the same AppModel commands the
    /// swipe actions use. Called after open, on foreground, and right
    /// after an action arrives while the app is running.
    func drainPendingActions() async {
        guard let model, model.state == .ready else { return }
        let queue = PendingNotificationAction.loadQueue()
        guard !queue.isEmpty else { return }
        PendingNotificationAction.saveQueue([])
        for pending in queue {
            await model.applyNotificationAction(pending)
        }
        // Read once more, also when nothing changed: this recomputes
        // the schedule, and an action the app refused comes back in
        // the widgets, which had already taken its row away.
        await model.refresh()
    }
}

// MARK: - Scheduling
//
// Recompute is a full rebuild: remove every `calender.notif.` request,
// then add the current set (nearest first, capped under iOS's 64
// pending limit). That one mechanism covers data changes, settings
// changes, completion/skip cancellation and foreground refresh — there
// is no incremental bookkeeping to drift. It runs after every model
// read (store changes included) and after Settings changes.
//
// Horizons: digests and routine reminders cover the next 7 days,
// deadline reminders the next 30. Anything further out appears as the
// horizon rolls forward on later recomputes; a task due in 60 days
// gets its reminder when it enters the window, provided the app is
// opened (or foregrounded) in between — the honest limit of local
// notifications without a background refresh task.

extension NotificationManager {
    /// Rebuilds the schedule from the model's current data. Cheap
    /// enough to call on every read; stale passes drop themselves.
    func recompute(from model: AppModel) {
        let snapshot = NotificationSnapshot(model)
        recomputeGeneration += 1
        let generation = recomputeGeneration
        Task { await performRecompute(snapshot, generation: generation) }
    }

    private func performRecompute(
        _ snapshot: NotificationSnapshot, generation: Int
    ) async {
        await refreshAuthorization()
        guard generation == recomputeGeneration else { return }
        let prefs = AppSettings.notificationPreferences
        let pending = await center.pendingNotificationRequests()
        guard generation == recomputeGeneration else { return }

        let ours = pending.filter {
            $0.identifier.hasPrefix(NotificationID.prefix)
                || $0.identifier.hasPrefix(NotificationID.snoozePrefix)
        }

        guard prefs.enabled, isAuthorized else {
            // Master off (or permission revoked): no pending reminders,
            // no badge. Snoozed copies go too — off means off.
            center.removePendingNotificationRequests(
                withIdentifiers: ours.map(\.identifier)
            )
            try? await center.setBadgeCount(0)
            return
        }

        let planned = plannedNotifications(snapshot, prefs)
            .sorted { $0.fireDate < $1.fireDate }
            .prefix(60)

        // Rebuild ours; keep snoozed copies unless their task or
        // occurrence is no longer open (completed/skipped/deleted).
        let openIDs = snapshot.openRecordIDs
        let openOccurrences = snapshot.openOccurrenceKeys
        let staleSnoozes = ours.filter { request in
            guard request.identifier.hasPrefix(NotificationID.snoozePrefix)
            else { return false }
            // A summary belongs to no task: its snooze stays as long
            // as that summary is on.
            switch request.content.userInfo[NotificationID.kindKey] as? String {
            case "digest-morning": return !prefs.morningPlanning
            case "digest-evening": return !prefs.eveningReview
            default: break
            }
            let recordID = request.content.userInfo[NotificationID.recordIDKey] as? String
            // About one occurrence: the series being open is not enough.
            if let recordID, let day = request.content.userInfo[NotificationID.originalDayKey] as? String {
                return !openOccurrences.contains(recordID + "/" + day)
            }
            return recordID.map { !openIDs.contains($0) } ?? true
        }
        center.removePendingNotificationRequests(
            withIdentifiers: ours
                .filter { $0.identifier.hasPrefix(NotificationID.prefix) }
                .map(\.identifier) + staleSnoozes.map(\.identifier)
        )
        for item in planned {
            // Calendar trigger, not an interval: an 8:00 reminder
            // stays 8:00 local if the user travels before it fires.
            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second],
                from: item.fireDate
            )
            try? await center.add(UNNotificationRequest(
                identifier: item.identifier,
                content: item.content,
                trigger: UNCalendarNotificationTrigger(
                    dateMatching: components, repeats: false
                )
            ))
        }

        let badge = switch prefs.badgeMode {
        case .off: 0
        case .today: snapshot.todayOpenCount
        case .overdue: snapshot.overdueCount
        }
        // Throws if the user turned badges off in iOS Settings; the
        // in-app setting then simply has no visible effect, which the
        // Settings footer says.
        try? await center.setBadgeCount(badge)
    }

    private struct Planned {
        var fireDate: Date
        var identifier: String
        var content: UNMutableNotificationContent
    }

    private func plannedNotifications(
        _ snapshot: NotificationSnapshot, _ prefs: NotificationPreferences
    ) -> [Planned] {
        let now = Date()
        var planned: [Planned] = []
        planned += digestNotifications(snapshot, prefs, now: now)
        planned += deadlineNotifications(snapshot, prefs, now: now)
        planned += routineNotifications(snapshot, prefs, now: now)
        planned += ownReminders(snapshot, prefs)
        return planned.filter { $0.fireDate > now.addingTimeInterval(30) }
    }

    // MARK: Morning planning / evening review

    /// Next 7 days each. Counts are computed for the day each digest
    /// fires, from planned/deadline days and occurrences — they can
    /// still drift if data changes while the app stays closed, which
    /// is why the body says counts, never titles.
    private func digestNotifications(
        _ snapshot: NotificationSnapshot, _ prefs: NotificationPreferences,
        now: Date
    ) -> [Planned] {
        var planned: [Planned] = []
        for offset in 0..<7 {
            let day = snapshot.today.adding(days: offset)
            if prefs.morningPlanning {
                let count = snapshot.plannedCount(on: day)
                let overdue = offset == 0 ? snapshot.overdueCount : 0
                var body = count == 0
                    ? "Nothing planned. A clear page."
                    : "\(count) planned for today."
                if overdue > 0 { body += " \(overdue) overdue." }
                planned.append(makePlanned(
                    fireDate: date(on: day, minutes: prefs.morningMinutes),
                    identifier: NotificationID.prefix + "morning.\(day)",
                    title: "Morning planning",
                    subtitle: day.shortText,
                    body: body,
                    category: NotificationID.morningCategory,
                    level: .active,
                    prefs: prefs,
                    payload: payload(kind: "digest-morning", day: day)
                ))
            }
            if prefs.eveningReview {
                let body: String
                if offset == 0 {
                    let open = snapshot.todayOpenCount
                    body = open == 0
                        ? "Everything for today is done. Plan tomorrow?"
                        : "\(snapshot.doneTodayCount) done, \(open) still open. Plan tomorrow?"
                } else {
                    let tomorrow = snapshot.plannedCount(on: day.adding(days: 1))
                    body = tomorrow == 0
                        ? "Review today and plan tomorrow."
                        : "Review today — \(tomorrow) already planned for tomorrow."
                }
                planned.append(makePlanned(
                    fireDate: date(on: day, minutes: prefs.eveningMinutes),
                    identifier: NotificationID.prefix + "evening.\(day)",
                    title: "Evening review",
                    subtitle: day.shortText,
                    body: body,
                    category: NotificationID.eveningCategory,
                    level: .passive,
                    prefs: prefs,
                    payload: payload(kind: "digest-evening", day: day)
                ))
            }
        }
        return planned
    }

    // MARK: Deadline lead

    /// Open, non-repeating tasks with a deadline in the next 30 days.
    /// Timed deadlines fire `lead` before the moment; all-day deadlines
    /// have no moment, so they fire at the morning-planning time on the
    /// deadline day (the day before, when the lead is a day or more).
    /// A reminder whose fire time has already passed is not scheduled
    /// late — no catch-up spam. Time-sensitive needs an entitlement
    /// that only a paid membership can sign, so the app does not request
    /// it and iOS delivers these as active: they do not break through
    /// Focus modes.
    private func deadlineNotifications(
        _ snapshot: NotificationSnapshot, _ prefs: NotificationPreferences,
        now: Date
    ) -> [Planned] {
        guard prefs.deadlineLeadMinutes >= 0 else { return [] }
        let horizon = now.addingTimeInterval(30 * 24 * 3600)
        var planned: [Planned] = []
        for task in snapshot.openTasks where !task.isRepeating {
            guard let deadline = task.deadline else { continue }
            let fireDate: Date
            let dueDay: LocalDay
            let dueText: String
            switch deadline.due {
            case .moment(let moment):
                fireDate = moment.addingTimeInterval(
                    -Double(prefs.deadlineLeadMinutes * 60)
                )
                dueDay = LocalDay(containing: moment, in: .current)
                dueText = "Due \(dueDay.shortText) at \(moment.formatted(date: .omitted, time: .shortened))"
            case .day(let day):
                dueDay = day
                let fireDay = prefs.deadlineLeadMinutes >= 24 * 60
                    ? day.adding(days: -1) : day
                fireDate = date(on: fireDay, minutes: prefs.morningMinutes)
                dueText = "Due \(day.shortText)"
            }
            guard fireDate <= horizon else { continue }
            let title = prefs.hideTitles ? "Deadline soon" : task.title
            let body = prefs.hideTitles
                ? "A task is due soon. Open Calender to see it."
                : [dueText, task.context].compactMap { $0 }.joined(separator: " · ")
            var payload = payload(kind: "task", day: dueDay)
            payload[NotificationID.recordIDKey] = task.id.uuidString
            if !prefs.hideTitles {
                payload[NotificationID.titleKey] = task.title
                payload[NotificationID.contextKey] = task.context
            }
            planned.append(makePlanned(
                fireDate: fireDate,
                identifier: NotificationID.prefix + "deadline.\(task.id.uuidString)",
                title: title,
                subtitle: dueText,
                body: body,
                category: NotificationID.taskCategory,
                level: .timeSensitive,
                prefs: prefs,
                payload: payload,
                thread: "calender.task.\(task.id.uuidString)"
            ))
        }
        return planned
    }

    // MARK: Routine (and repeating-task) reminders

    /// Occurrences in the next 7 days that are neither completed nor
    /// paused. Skipped occurrences never reach the model, so a skip
    /// cancels its reminder at the next recompute by construction.
    /// Midnight occurrences (no real time) fire at the morning time.
    /// Quiet hours, when on, hold a reminder that falls before the
    /// working day until it starts, and drop one that falls after it
    /// ends or on a non-working day; with no Working Hours set, quiet
    /// hours do nothing.
    private func routineNotifications(
        _ snapshot: NotificationSnapshot, _ prefs: NotificationPreferences,
        now: Date
    ) -> [Planned] {
        guard prefs.routineReminders else { return [] }
        let horizon = now.addingTimeInterval(7 * 24 * 3600)
        var planned: [Planned] = []
        for occurrence in snapshot.occurrences
        where !occurrence.isCompleted && !occurrence.isPaused {
            var fireDate = occurrence.effectiveDate
            let parts = Calendar.current.dateComponents(
                [.hour, .minute], from: fireDate
            )
            if parts.hour == 0, parts.minute == 0 {
                fireDate = date(
                    on: LocalDay(containing: fireDate, in: .current),
                    minutes: prefs.morningMinutes
                )
            }
            if prefs.quietHours {
                guard let adjusted = quietAdjusted(fireDate, snapshot) else {
                    continue
                }
                fireDate = adjusted
            }
            guard fireDate <= horizon else { continue }
            let day = LocalDay(containing: occurrence.effectiveDate, in: .current)
            let isRoutine = occurrence.ownerKind == Record.Kind.routine.rawValue
            let title = prefs.hideTitles
                ? (isRoutine ? "Routine" : "Repeating task")
                : occurrence.title
            let body = prefs.hideTitles
                ? "Open Calender to see it."
                : (isRoutine ? "Routine · \(day.shortText)" : "Repeating · \(day.shortText)")
            var payload = payload(kind: "occurrence", day: day)
            payload[NotificationID.recordIDKey] = occurrence.ownerID.uuidString
            payload[NotificationID.ownerKindKey] = occurrence.ownerKind
            payload[NotificationID.originalDayKey] = occurrence.originalDay.description
            if !prefs.hideTitles {
                payload[NotificationID.titleKey] = occurrence.title
            }
            planned.append(makePlanned(
                fireDate: fireDate,
                identifier: NotificationID.prefix
                    + "occurrence.\(occurrence.ownerID.uuidString).\(occurrence.originalDay)",
                title: title,
                subtitle: day.shortText,
                body: body,
                category: NotificationID.occurrenceCategory,
                level: .active,
                prefs: prefs,
                payload: payload,
                thread: "calender.occurrence.\(occurrence.ownerID.uuidString)"
            ))
        }
        return planned
    }

    /// Nil = drop this reminder (after working hours / non-working
    /// day). Before working hours, hold until the day starts.
    private func quietAdjusted(
        _ date: Date, _ snapshot: NotificationSnapshot
    ) -> Date? {
        guard !snapshot.workingHours.isEmpty else { return date }
        let day = LocalDay(containing: date, in: .current)
        guard let rule = snapshot.workingHours.first(where: {
            $0.weekday == day.weekday
        }), rule.isWorkingDay else { return nil }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if minutes < rule.startMinutes {
            return self.date(on: day, minutes: rule.startMinutes)
        }
        if minutes >= rule.endMinutes { return nil }
        return date
    }

    // MARK: Reminders the user set

    /// At exactly the time that was asked for: quiet hours are for what
    /// the app sends by itself. Works for one-time tasks, and for each
    /// day of what repeats.
    private func ownReminders(
        _ snapshot: NotificationSnapshot, _ prefs: NotificationPreferences
    ) -> [Planned] {
        snapshot.reminders.map { notice in
            let day = LocalDay(containing: notice.about ?? notice.date, in: .current)
            let name = prefs.hideTitles ? nil : notice.title
            let isOccurrence = notice.occurrenceDay != nil
            var payload = payload(kind: isOccurrence ? "occurrence" : "task", day: day)
            payload[NotificationID.recordIDKey] = notice.target.id.uuidString
            payload[NotificationID.ownerKindKey] = notice.target.kind.rawValue
            payload[NotificationID.originalDayKey] = notice.occurrenceDay?.description
            payload[NotificationID.titleKey] = name
            let time = notice.about.map { "At \($0.formatted(date: .omitted, time: .shortened))" }
            let category = isOccurrence ? NotificationID.occurrenceCategory
                : notice.target.kind == .task ? NotificationID.taskCategory : ""
            return makePlanned(
                fireDate: notice.date,
                identifier: NotificationID.prefix + "reminder.\(notice.id)",
                title: name ?? "Reminder",
                subtitle: day.shortText,
                body: name == nil ? "Open Calender to see it." : time ?? "Reminder",
                category: category,
                level: .timeSensitive,
                prefs: prefs,
                payload: payload,
                thread: "calender.task.\(notice.target.id.uuidString)"
            )
        }
    }

    // MARK: Building requests

    private func makePlanned(
        fireDate: Date,
        identifier: String, title: String, subtitle: String, body: String,
        category: String, level: UNNotificationInterruptionLevel,
        prefs: NotificationPreferences, payload: [String: String],
        thread: String = "calender.digest"
    ) -> Planned {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.categoryIdentifier = category
        content.threadIdentifier = thread
        content.interruptionLevel = level
        content.relevanceScore = level == .timeSensitive ? 1 : 0.5
        if prefs.sound == .default { content.sound = .default }
        content.userInfo = payload
        return Planned(fireDate: fireDate, identifier: identifier, content: content)
    }

    /// B-compact payload: the extension draws the day/date block from
    /// these three strings (bold Didot number, mono month, weekday).
    private func payload(kind: String, day: LocalDay) -> [String: String] {
        let date = day.start(in: .current)
        return [
            NotificationID.kindKey: kind,
            NotificationID.dayNumberKey: "\(day.day)",
            NotificationID.monthKey: date
                .formatted(.dateTime.month(.abbreviated)).uppercased(),
            NotificationID.weekdayKey: date
                .formatted(.dateTime.weekday(.abbreviated)).uppercased()
        ]
    }

    private func date(on day: LocalDay, minutes: Int) -> Date {
        let clamped = min(max(minutes, 0), 23 * 60 + 59)
        return Calendar.current.date(
            bySettingHour: clamped / 60, minute: clamped % 60, second: 0,
            of: day.start(in: .current)
        ) ?? day.start(in: .current).addingTimeInterval(Double(clamped * 60))
    }
}

// MARK: - Snapshot of the model, for one recompute pass

/// Value copy of everything scheduling needs, taken on the main actor
/// so the async pass never reads a half-refreshed model.
private struct NotificationSnapshot: Sendable {
    struct TaskInfo: Sendable {
        var id: UUID
        var title: String
        var context: String?
        var plannedDay: LocalDay?
        var deadline: Deadline?
        var isRepeating: Bool
    }

    struct OccurrenceInfo: Sendable {
        var ownerID: UUID
        var ownerKind: String
        var title: String
        var originalDay: LocalDay
        var effectiveDate: Date
        var isCompleted: Bool
        var isPaused: Bool
    }

    var today: LocalDay
    /// Open items counting toward today: overdue + due/planned today +
    /// today's open occurrences, each once. This is the badge number.
    var todayOpenCount: Int
    var overdueCount: Int
    var doneTodayCount: Int
    var openTasks: [TaskInfo]
    var occurrences: [OccurrenceInfo]
    var workingHours: [WorkingHoursRule]
    var reminders: [ReminderNotice]

    /// Record IDs that are still open, for pruning snoozed copies.
    var openRecordIDs: Set<String> {
        Set(openTasks.map { $0.id.uuidString })
            .union(occurrences.filter { !$0.isCompleted }
                .map { $0.ownerID.uuidString })
    }

    /// Series and original day of what is neither completed, skipped
    /// (those never reach the model) nor paused.
    var openOccurrenceKeys: Set<String> {
        Set(occurrences.filter { !$0.isCompleted && !$0.isPaused }
            .map { $0.ownerID.uuidString + "/" + $0.originalDay.description })
    }

    /// Open tasks planned or due that day, plus that day's open
    /// occurrences. Digest bodies only — never titles.
    func plannedCount(on day: LocalDay) -> Int {
        let tasks = openTasks.filter { task in
            if task.plannedDay == day { return true }
            switch task.deadline?.due {
            case .day(let dueDay): return dueDay == day
            case .moment(let moment):
                return LocalDay(containing: moment, in: .current) == day
            case nil: return false
            }
        }.count
        let occurrences = occurrences.filter {
            !$0.isCompleted && !$0.isPaused
                && LocalDay(containing: $0.effectiveDate, in: .current) == day
        }.count
        return tasks + occurrences
    }

    @MainActor
    init(_ model: AppModel) {
        today = model.todayDay
        let todayLists = model.today
        var openKeys = Set<String>()
        for item in todayLists?.overdue ?? [] {
            switch item {
            case .task(let row): openKeys.insert("task-\(row.id.uuidString)")
            case .occurrence(let row):
                openKeys.insert(
                    "occ-\(row.owner.id.uuidString)-\(row.occurrence.id.originalDay)"
                )
            }
        }
        for row in todayLists?.toDo ?? [] {
            openKeys.insert("task-\(row.id.uuidString)")
        }
        for entry in todayLists?.schedule ?? [] {
            if case .occurrence(let row) = entry, !row.occurrence.isCompleted {
                openKeys.insert(
                    "occ-\(row.owner.id.uuidString)-\(row.occurrence.id.originalDay)"
                )
            }
        }
        todayOpenCount = openKeys.count
        overdueCount = todayLists?.overdue.count ?? 0
        doneTodayCount = todayLists?.done.count ?? 0
        openTasks = model.openTasks.map { row in
            let task = row.task
            let context = [
                model.category(task.categoryID)?.name,
                model.project(task.projectID)?.title
            ].compactMap { $0 }.joined(separator: " · ")
            return TaskInfo(
                id: task.id,
                title: task.title,
                context: context.isEmpty ? nil : context,
                plannedDay: task.plannedDay,
                deadline: task.deadline,
                isRepeating: task.schedule != nil
            )
        }
        occurrences = model.occurrenceRows.map { row in
            OccurrenceInfo(
                ownerID: row.owner.id,
                ownerKind: row.owner.kind.rawValue,
                title: row.title,
                originalDay: row.originalDay,
                effectiveDate: row.effectiveDate,
                isCompleted: row.isCompleted,
                isPaused: row.isPaused
            )
        }
        workingHours = model.workingHours
        reminders = model.reminderNotices
    }
}

// MARK: - Applying notification actions (same commands as swipe)

extension AppModel {
    /// Settings changed a notification preference: rebuild now.
    func refreshNotifications() {
        NotificationManager.shared.recompute(from: self)
    }

    /// The day after the tap, which may have waited in the queue.
    private func tomorrow(for pending: PendingNotificationAction) -> LocalDay {
        .tomorrow(tappedAt: pending.queuedAt, carriedOutOn: todayDay, in: .current)
    }

    /// One queued action from a notification. Mirrors the swipe
    /// actions exactly: Complete completes, Tomorrow moves the planned
    /// day (deadline untouched) or the single occurrence, Focus starts
    /// a session of the Settings length, Skip skips one occurrence.
    /// No undo toast: the action may have been tapped hours ago in the
    /// background, and a surprise toast on launch would be wrong.
    /// Anything already done/skipped/deleted is a quiet no-op.
    func applyNotificationAction(_ pending: PendingNotificationAction) async {
        guard let id = UUID(uuidString: pending.recordID) else { return }
        switch pending.kind {
        case .task:
            guard let row = taskRow(id), !row.task.isCompleted else { return }
            switch pending.action {
            case .complete:
                await setCompleted(row, true)
            case .tomorrow:
                await reschedule(row, to: tomorrow(for: pending))
            case .focus:
                await startFocus(
                    on: id,
                    minutes: AppSettings.focusMinutes(
                        estimate: row.task.estimatedDuration
                    )
                )
            case .skip:
                return // Tasks are not skipped; occurrences are.
            }
        case .occurrence:
            guard let row = occurrenceRows.first(where: {
                $0.owner.id == id
                    && $0.originalDay.description == pending.originalDay
            }), !row.isCompleted else { return }
            switch pending.action {
            case .complete:
                report(await occurrence(.complete, of: row))
            case .skip:
                report(await occurrence(.skip, of: row))
            case .tomorrow:
                report(await moveOccurrenceToTomorrow(
                    row, day: tomorrow(for: pending)
                ))
            case .focus:
                await startFocus(
                    on: id,
                    minutes: AppSettings.focusMinutes(
                        estimate: row.estimatedDuration
                    )
                )
            }
        }
    }
}

// MARK: - Permission priming (paper slip)

/// Shown only from Settings → Notifications → enable, never on launch.
/// A paper slip with the B-compact preview, honest about what happens
/// next: iOS shows its own prompt, and its action buttons are text.
struct NotificationPrimingSheet: View {
    /// Called after the system prompt grants permission.
    var onGranted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isAsking = false
    @State private var wasDenied = false

    private var manager: NotificationManager { .shared }

    var body: some View {
        VStack(spacing: Spacing.l) {
            slip
            Text("iOS will ask next, in its own prompt. You can change your mind any time in Settings — here or in iOS Settings. Notification actions are always the same trio in the same order — Complete, Tomorrow, Focus (routines: Complete, Skip, Snooze). iOS draws them as text buttons on the banner; the icons above are the expanded-view design.")
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .multilineTextAlignment(.center)
            if wasDenied || manager.authorizationStatus == .denied {
                Text("Notifications are off for Calender in iOS Settings, so nothing can be sent until they are turned on there.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.overdue)
                    .multilineTextAlignment(.center)
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Open iOS Settings")
                        .font(TypeScale.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.ink, in: Capsule())
                        .foregroundStyle(Color.page)
                }
                .accessibilityIdentifier("notification-priming-open-settings")
            } else {
                Button {
                    isAsking = true
                    Task {
                        let granted = await manager.requestAuthorization()
                        isAsking = false
                        if granted {
                            onGranted()
                            dismiss()
                        } else {
                            wasDenied = true
                        }
                    }
                } label: {
                    Text(isAsking ? "Asking iOS…" : "Continue")
                        .font(TypeScale.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.ink, in: Capsule())
                        .foregroundStyle(Color.page)
                }
                .disabled(isAsking)
                .accessibilityIdentifier("notification-priming-continue")
            }
            Button("Not now") { dismiss() }
                .font(TypeScale.body)
                .foregroundStyle(Color.secondaryText)
                .frame(minHeight: 44)
                .accessibilityIdentifier("notification-priming-not-now")
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
        .presentationDetents([.medium, .large])
        .task { await manager.refreshAuthorization() }
    }

    /// The slip: perforated top edge, B-compact preview, receipt lines
    /// for what will actually be sent.
    private var slip: some View {
        VStack(alignment: .leading, spacing: 14) {
            perforation
            Text("Notifications")
                .font(TypeScale.micro)
                .tracking(1.4)
                .textCase(.uppercase)
                .foregroundStyle(Color.secondaryText)
                .padding(.horizontal, 20)
            NotificationPreviewB()
                .padding(.horizontal, 20)
            VStack(alignment: .leading, spacing: 8) {
                receiptRow("Morning planning", "only if you turn it on")
                receiptRow("Deadline reminder", "1 hour before, by default")
                receiptRow("Routine reminders", "at their time")
                receiptRow("Sent from", "this iPhone — no account, no server")
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color.paperTop, Color.paperBottom],
                    startPoint: .top, endPoint: .bottom
                ))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.paperBorder, lineWidth: 1)
        }
        .tokenShadow(.card)
    }

    private var perforation: some View {
        ZStack {
            DottedLeader(dash: [6, 5])
                .padding(.horizontal, 16)
            HStack {
                Circle()
                    .fill(Color.page)
                    .frame(width: 18, height: 18)
                    .offset(x: -9)
                Spacer()
                Circle()
                    .fill(Color.page)
                    .frame(width: 18, height: 18)
                    .offset(x: 9)
            }
        }
        .frame(height: 26)
        .accessibilityHidden(true)
    }

    private func receiptRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(TypeScale.captionSemibold)
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundStyle(Color.secondaryText)
                .lineLimit(1)
            DottedLeader(dash: [1.5, 3.5])
                .layoutPriority(-1)
            Text(value)
                .font(TypeScale.mono(14))
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// Design B, compact, as approved: task on the left, icon actions
/// under it, day/date block on the right (bold Didot number, mono
/// month), realistic metal clips over the top edge. This exact layout
/// is what the content extension will draw when expanded; the system
/// banner itself stays iOS's.
struct NotificationPreviewB: View {
    var title: String = "Send the report"
    var context: String = "Work · Due 5:00 PM"
    var day: LocalDay = LocalDay(containing: Date(), in: .current)

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.l) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(TypeScale.headline)
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                Text(context)
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    previewAction("checkmark")
                    previewAction("sunrise")
                    previewAction("scope")
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                Text(day.start(in: .current)
                    .formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(TypeScale.mono(10, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Color.overdue)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .offset(x: 0.6)
                Text("\(day.day)")
                    .font(TypeScale.displayBold(34))
                    .foregroundStyle(Color.ink)
                    .monospacedDigit()
                Text(day.start(in: .current)
                    .formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(TypeScale.mono(11, weight: .semibold))
                    .tracking(2)
                    .foregroundStyle(Color.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .offset(x: 1)
            }
            .frame(width: 64)
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .background {
            // Through-paper clips (STEP 5, shared SpiralClips):
            // loop + back legs behind the paper card, front
            // legs over it into their holes. Two clips at their
            // existing centres (39 from each edge), 10x26.
            ZStack(alignment: .top) {
                SpiralClips(
                    count: 2, layer: .behindPaper,
                    distribution: .edgeCentres,
                    horizontalPadding: 39,
                    clipWidth: 10, clipHeight: 26, clipOffsetY: -7
                )
                RoundedRectangle(
                    cornerRadius: Radius.card, style: .continuous
                )
                .fill(LinearGradient(
                    colors: [Color.paperTop, Color.paperBottom],
                    startPoint: .top, endPoint: .bottom
                ))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Color.paperBorder, lineWidth: 1)
        }
        .overlay(alignment: .top) {
            SpiralClips(
                count: 2, layer: .overPaper,
                distribution: .edgeCentres,
                horizontalPadding: 39,
                clipWidth: 10, clipHeight: 26, clipOffsetY: -7
            )
        }
        .tokenShadow(.card)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of a Calender notification: \(title), \(context), \(day.shortText). Actions: Complete, Tomorrow, Focus.")
    }

    private func previewAction(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(TypeScale.icon(.row))
            .foregroundStyle(Color.secondaryText)
            .frame(width: 34, height: 34)
            .background(Color.pill, in: Circle())
            .accessibilityHidden(true)
    }
}
