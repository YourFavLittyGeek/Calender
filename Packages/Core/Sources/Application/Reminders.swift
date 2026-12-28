import Foundation
import Domain
import RecurrenceEngine

/// A notification that should appear, worked out from the stored data. Nothing is stored about it.
public struct ReminderNotice: Identifiable, Equatable, Sendable {
    /// The same for as long as it is about the same thing at the same time, so it can name a system notification.
    public let id: String
    public let date: Date
    /// Nil if it follows from `ReminderDefaults`.
    public let reminderID: UUID?
    public let targetType: ReminderTargetType
    public let target: RecordID
    /// For a repeating item, the original day of the occurrence. Complete or skip it with this.
    public let occurrenceDay: LocalDay?
    /// When it begins or is due. Nil for a reminder at a time of its own.
    public let about: Date?
    /// Nil for a sensitive task. Show a neutral text then, never the title.
    public let title: String?
}

public struct ReminderPlan: Equatable, Sendable {
    /// By time.
    public let notices: [ReminderNotice]
    /// Everything before this moment is in `notices`. Plan again before then, and after every change of the data or the
    /// time zone.
    public let coveredUntil: Date
    /// Repetition that this version cannot calculate, so its reminders cannot appear. Say so instead of hiding it.
    public let unreadable: [RecordID]
}

/// For what has no reminder of its own. One that is switched off counts, so it silences a single item. One at a fixed time
/// does not count: "later" must not end the usual ones.
public struct ReminderDefaults: Equatable, Sendable {
    /// Such as -3600 for an hour before. Nil for none.
    public var deadlineOffset: TimeInterval?
    /// When an occurrence begins.
    public var remindsOfRoutines: Bool

    public init(deadlineOffset: TimeInterval? = nil, remindsOfRoutines: Bool = false) {
        self.deadlineOffset = deadlineOffset
        self.remindsOfRoutines = remindsOfRoutines
    }
}

/// Decides which notifications come next. Reads only. The system accepts at most 64 at a time, so it asks for the nearest.
///
/// What an offset counts from:
/// - `task`: each of its work blocks, and each occurrence if it repeats
/// - `deadline`: the deadline
/// - `routine`: each occurrence
/// - `calendarEvent`, `workBlock`: its start
///
/// Something without a time of day counts from `dayHour`. Whole days keep the time on the clock when the clocks change.
/// Nothing reminds of what is completed, skipped, paused, archived or in Trash.
public struct ReminderPlanner: Sendable {
    /// Reminders of days without a time, such as a deadline "Friday", count from this hour.
    public static let dayHour = 9
    /// How many days ahead to look. Further only if that gives fewer than asked for.
    private static let horizons = [7, 40, 400]

    private let store: any PlanningRepository
    private let firstWeekday: Weekday

    public init(_ store: any PlanningRepository, firstWeekday: Weekday = .monday) {
        self.store = store
        self.firstWeekday = firstWeekday
    }

    /// The nearest ones after `now`.
    public func next(_ limit: Int = 60, defaults: ReminderDefaults = ReminderDefaults(), at now: Moment) async throws -> ReminderPlan {
        let reminders = try await store.all(Reminder.self, .allReminders).map(\.value)
        var plan: ReminderPlan?
        for days in Self.horizons {
            let end = now.today.adding(days: days).start(in: now.timeZone)
            var search = Search(range: DateInterval(start: now.date, end: end), now, firstWeekday)
            try await collect(reminders, defaults, into: &search)
            let notices = search.notices.values.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
            plan = ReminderPlan(
                notices: Array(notices.prefix(limit)),
                coveredUntil: notices.count > limit ? notices[limit].date : end,
                unreadable: search.unreadable.sorted { $0.id.uuidString < $1.id.uuidString }
            )
            if notices.count >= limit { break }
        }
        return plan!
    }

    private func collect(_ reminders: [Reminder], _ defaults: ReminderDefaults, into search: inout Search) async throws {
        let own = Set(reminders.filter { $0.relativeOffset != nil }.map { OwnReminder(type: $0.targetType, target: $0.targetID) })
        let active = Dictionary(grouping: reminders.filter(\.isEnabled), by: \.targetID)

        // Tasks: those with a reminder, and those whose deadline has the usual one.
        var tasks = try await store.all(TaskItem.self, .tasksWithIDs(Set(active.keys))).map(\.value)
        let blocks = Dictionary(
            grouping: try await store.all(ScheduledWorkBlock.self, .workBlocksOfTasks(Set(tasks.map(\.id)))).map(\.value), by: \.taskID
        )
        if let offset = defaults.deadlineOffset {
            let known = Set(tasks.map(\.id)), end = search.range.end + abs(offset) + 2 * 86_400
            tasks += try await store.all(TaskItem.self, .openTasks(mattersBefore: end)).map(\.value).filter {
                !known.contains($0.id) && $0.deadline != nil
            }
        }
        for task in tasks where !task.isCompleted && !task.isArchived {
            let deadline = task.deadline.map { search.start(of: $0) }
            for reminder in active[task.id] ?? [] {
                let subject = Search.Subject(type: reminder.targetType, id: task.recordID, title: task.sensitivity == .sensitive ? nil : task.title)
                if let date = reminder.triggerDate {
                    search.add(subject, once: date, reminder.id, repeating: task)
                } else if let offset = reminder.relativeOffset {
                    if reminder.targetType == .deadline {
                        if let deadline { search.add(subject, about: deadline, offset, reminder.id) }
                    } else {
                        for block in blocks[task.id] ?? [] { search.add(subject, about: block.startDate, offset, reminder.id) }
                        search.add(subject, offset, reminder.id, repeating: task)
                    }
                }
            }
            if let offset = defaults.deadlineOffset, let deadline, !own.contains(OwnReminder(type: .deadline, target: task.id)) {
                let subject = Search.Subject(type: .deadline, id: task.recordID, title: task.sensitivity == .sensitive ? nil : task.title)
                search.add(subject, about: deadline, offset, nil)
            }
        }

        for routine in try await store.all(Routine.self, .routines(.current)).map(\.value) {
            let subject = Search.Subject(type: .routine, id: routine.recordID, title: routine.title)
            for reminder in active[routine.id] ?? [] {
                if let date = reminder.triggerDate {
                    search.add(subject, once: date, reminder.id, repeating: routine)
                } else if let offset = reminder.relativeOffset {
                    search.add(subject, offset, reminder.id, repeating: routine)
                }
            }
            if defaults.remindsOfRoutines, !own.contains(OwnReminder(type: .routine, target: routine.id)) {
                search.add(subject, 0, nil, repeating: routine)
            }
        }

        for reminder in reminders where reminder.isEnabled && reminder.targetType == .workBlock {
            guard let block = try await store.find(ScheduledWorkBlock.self, reminder.targetID)?.value, block.deletedAt == nil else { continue }
            let subject = Search.Subject(type: .workBlock, id: block.recordID, title: block.title)
            if let date = reminder.triggerDate {
                search.add(subject, at: date, about: nil, reminder.id)
            } else if let offset = reminder.relativeOffset {
                search.add(subject, about: search.start(of: block), offset, reminder.id)
            }
        }

        for reminder in reminders where reminder.isEnabled && reminder.targetType == .calendarEvent {
            guard let event = try await store.find(CalendarEventSnapshot.self, reminder.targetID)?.value,
                  event.syncState != .deletedRemotely else { continue }
            let subject = Search.Subject(type: .calendarEvent, id: event.recordID, title: event.title)
            if let date = reminder.triggerDate {
                search.add(subject, at: date, about: nil, reminder.id)
            } else if let offset = reminder.relativeOffset {
                let start = switch event.timing {
                case .timed(let start, _): start
                case .allDay(let first, _): search.start(of: first)
                }
                search.add(subject, about: start, offset, reminder.id)
            }
        }
    }
}

// MARK: - Details

private struct OwnReminder: Hashable {
    let type: ReminderTargetType
    let target: UUID
}

/// Collects the notices in one range of time.
private struct Search {
    struct Subject {
        let type: ReminderTargetType
        let id: RecordID
        let title: String?
    }

    /// After its start, and until its end.
    let range: DateInterval
    private let zone: TimeZone
    private let engine: RecurrenceEngine
    private(set) var notices: [String: ReminderNotice] = [:]
    private(set) var unreadable: Set<RecordID> = []

    init(range: DateInterval, _ now: Moment, _ firstWeekday: Weekday) {
        self.range = range
        zone = now.timeZone
        engine = RecurrenceEngine(calendar: now.calendar, firstWeekday: firstWeekday)
    }

    func start(of day: LocalDay) -> Date { day.start(in: zone, hour: ReminderPlanner.dayHour) }

    /// One from midnight to midnight is all day, and counts from the morning.
    func start(of block: ScheduledWorkBlock) -> Date {
        let day = LocalDay(containing: block.startDate, in: zone), last = LocalDay(containing: block.endDate, in: zone)
        return day.start(in: zone) == block.startDate && last.start(in: zone) == block.endDate && last > day ? start(of: day) : block.startDate
    }

    func start(of deadline: Deadline) -> Date {
        switch deadline.due {
        case .moment(let date): date
        case .day(let day): start(of: day)
        }
    }

    private func shifted(_ date: Date, by offset: TimeInterval) -> Date {
        guard offset != 0, offset.truncatingRemainder(dividingBy: 86_400) == 0, abs(offset) < 86_400 * 100_000 else { return date + offset }
        let local = LocalDateTime(date, in: zone)
        return local.on(local.day.adding(days: Int(offset / 86_400))).date(in: zone)
    }

    /// At its start, or before or after it.
    mutating func add(_ subject: Subject, about start: Date, _ offset: TimeInterval, _ reminder: UUID?, day: LocalDay? = nil) {
        add(subject, at: shifted(start, by: offset), about: start, reminder, day: day)
    }

    mutating func add(_ subject: Subject, at date: Date, about: Date?, _ reminder: UUID?, day: LocalDay? = nil) {
        guard date > range.start, date < range.end else { return }
        // Two reminders of one thing at the same moment are one notification.
        let name = [subject.type.rawValue, subject.id.id.uuidString, day?.description ?? "", String(Int(date.timeIntervalSince1970))]
        let id = name.joined(separator: "/")
        let notice = ReminderNotice(
            id: id, date: date, reminderID: reminder, targetType: subject.type, target: subject.id, occurrenceDay: day, about: about,
            title: subject.title
        )
        if let other = notices[id], (other.reminderID?.uuidString ?? "") <= (reminder?.uuidString ?? "") { return }
        notices[id] = notice
    }

    /// Each open occurrence. Nothing for a task that does not repeat.
    mutating func add(_ subject: Subject, _ offset: TimeInterval, _ reminder: UUID?, repeating item: some RepeatingItem) {
        // A day more on each side, because a change of the clocks can move a whole day by hours.
        let from = range.start - offset - 86_400, to = range.end - offset + 86_400
        guard let occurrences = occurrences(of: item, DateInterval(start: from, end: to), subject.id) else { return }
        for occurrence in occurrences where !occurrence.isCompleted {
            add(subject, about: occurrence.effectiveDate, offset, reminder, day: occurrence.id.originalDay)
        }
    }

    /// At a time of its own. For a repeating item it is about the occurrence of the last two days, so "later" stays silent
    /// once that is completed or skipped.
    mutating func add(_ subject: Subject, once date: Date, _ reminder: UUID, repeating item: some RepeatingItem) {
        guard date > range.start, date < range.end else { return }
        let before = DateInterval(start: date - 2 * 86_400, end: date + 1)
        var latest = (occurrences(of: item, before, subject.id) ?? [])
            .filter { before.start <= $0.effectiveDate && $0.effectiveDate <= date }
            .map { (date: $0.effectiveDate, day: $0.id.originalDay, isDone: $0.isCompleted) }
        for record in item.exceptions where record.kind == .skipped {
            guard let time = item.schedule?.version(on: record.originalDay)?.plan?.start else { continue }
            let skipped = (record.overrideStart ?? time.on(record.originalDay)).date(in: zone)
            if before.start <= skipped, skipped <= date { latest.append((skipped, record.originalDay, true)) }
        }
        let last = latest.max { ($0.date, $0.day) < ($1.date, $1.day) }
        if last?.isDone != true { add(subject, at: date, about: nil, reminder, day: last?.day) }
    }

    private mutating func occurrences(of item: some RepeatingItem, _ range: DateInterval, _ id: RecordID) -> [RecurrenceOccurrence]? {
        do {
            switch item {
            case let routine as Routine: return try engine.occurrences(for: routine, within: range)
            case let task as TaskItem: return try engine.occurrences(for: task, within: range)
            default: return nil
            }
        } catch {
            unreadable.insert(id)
            return nil
        }
    }
}

private extension LocalDay {
    func start(in timeZone: TimeZone, hour: Int) -> Date {
        // Every hour from 0 to 23 is valid.
        try! LocalDateTime(day: self, hour: hour).date(in: timeZone)
    }
}

public extension PlanningActions {
    /// "Later" on a notification. Moves this reminder, never the deadline, the occurrence or the work block. The other
    /// reminders stay, also the next one of the same routine.
    @discardableResult
    func remindLater(_ notice: ReminderNotice, until date: Date, at now: Moment) async throws -> HistoryEntry {
        guard date > now.date else { throw DomainError.invalidReminderTime }
        if let id = notice.reminderID, let reminder = try await store.find(Reminder.self, id), reminder.value.triggerDate != nil {
            return try await edit(Reminder.self, [id], action: "reminderMoved", at: now) { $0.triggerDate = date }
        }
        let later = try Reminder(
            targetType: notice.targetType, targetID: notice.target.id, triggerDate: date, createdAt: now.date, updatedAt: now.date
        )
        return try await apply("reminderMoved", [.create(later)], now)
    }

    @discardableResult
    func removeReminder(_ id: UUID, at now: Moment) async throws -> HistoryEntry {
        guard let reminder = try await store.find(Reminder.self, id) else { throw ActionError.notFound(RecordID(.reminder, id)) }
        return try await apply("reminderRemoved", [.remove(reminder)], now)
    }
}
