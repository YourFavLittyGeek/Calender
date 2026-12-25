import Foundation
import Domain
import RecurrenceEngine
import SchedulingEngine

/// Free times for one task. Nothing is saved until the user chooses one: see `PlanningActions.schedule`.
public struct TimeSuggestions: Equatable, Sendable {
    /// Why a time is offered. Say it next to the time.
    public enum Reason: Equatable, Sendable {
        case onPlannedDay
        case beforeDeadline
        /// Only for a deadline that is not hard. Warn.
        case afterDeadline
        /// The task has neither a planned day nor a deadline that matters here.
        case free
    }

    public struct Suggestion: Identifiable, Equatable, Sendable {
        public let interval: DateInterval
        public let reason: Reason
        public var id: Date { interval.start }
    }

    /// Why there is nothing to offer.
    public enum Problem: Equatable, Sendable {
        /// Ask how long it takes, and offer to save that as the estimate.
        case needsDuration
        case needsWorkingHours
        case hardDeadlinePassed
        /// `longest` is the longest free time until `until`. Zero if there is none. Offer to split or shorten the task, or to
        /// choose a time freely.
        case noRoom(longest: TimeInterval, until: Date)
        /// Completed, archived or in Trash.
        case notOpen
    }

    /// The planned day first, then by time, and what is after the deadline last.
    public let suggestions: [Suggestion]
    /// Nil if there are suggestions.
    public let problem: Problem?
    /// How long each one is.
    public let duration: TimeInterval?
    /// The planned day is still ahead, but has no room.
    public let isPlannedDayFull: Bool

    fileprivate init(_ suggestions: [Suggestion] = [], problem: Problem? = nil, duration: TimeInterval? = nil, isPlannedDayFull: Bool = false) {
        (self.suggestions, self.problem, self.duration, self.isPlannedDayFull) = (suggestions, problem, duration, isPlannedDayFull)
    }
}

public extension PlanningLists {
    /// Times within the working hours that are free of busy events, work blocks, and routines and repeating tasks with an
    /// estimate.
    ///
    /// - A hard deadline is never passed. After another one, times are only offered last and marked.
    /// - Not before the last work block of a task that this one waits for.
    /// - Of different days if possible, within two weeks, or up to the planned day if that is later.
    ///
    /// - Parameter duration: Without it, what the work blocks leave of the estimate, or the whole estimate if they cover it.
    func suggestTimes(for taskID: UUID, duration: TimeInterval? = nil, limit: Int = 3, at now: Moment) async throws -> TimeSuggestions {
        guard let task = try await store.find(TaskItem.self, taskID)?.value else { throw ActionError.notFound(RecordID(.task, taskID)) }
        guard !task.isCompleted, !task.isArchived, task.deletedAt == nil else { return TimeSuggestions(problem: .notOpen) }

        let own = try await store.all(ScheduledWorkBlock.self, .workBlocksOfTask(taskID)).map(\.value)
        let left = task.estimatedDuration.map { $0 - own.reduce(0) { $0 + $1.duration } }
        guard let duration = duration ?? left.flatMap({ $0 > 0 ? $0 : nil }) ?? task.estimatedDuration else {
            return TimeSuggestions(problem: .needsDuration)
        }
        guard duration > 0, duration.isFinite else { throw DomainError.invalidDuration(duration) }
        let hours = try await store.all(WorkingHoursRule.self, .workingHours).map(\.value)
        guard hours.contains(where: \.isWorkingDay) else { return TimeSuggestions(problem: .needsWorkingHours, duration: duration) }

        // From when until when
        let zone = now.timeZone, today = now.today
        let deadline = task.deadline.map { deadline in
            switch deadline.due {
            case .moment(let date): date
            case .day(let day): day.adding(days: 1).start(in: zone)
            }
        }
        var start = now.date.roundedUp(toMinutes: 5)
        for id in try await PlanningActions(store).blockers(of: taskID) {
            for block in try await store.all(ScheduledWorkBlock.self, .workBlocksOfTask(id)) { start = max(start, block.value.endDate) }
        }
        let planned = task.plannedDay.flatMap { $0 >= today ? $0 : nil }
        var end = max(today.adding(days: 14), planned?.adding(days: 1) ?? today).start(in: zone)
        if task.deadline?.isHard == true, let deadline {
            if deadline <= now.date { return TimeSuggestions(problem: .hardDeadlinePassed, duration: duration) }
            end = min(end, deadline)
        }
        guard start < end else { return TimeSuggestions(problem: .noRoom(longest: 0, until: end), duration: duration) }

        let range = DateInterval(start: start, end: end)
        let gaps = try SchedulingEngine(calendar: now.calendar).availableSlots(
            within: range, workingHours: hours,
            events: try await store.all(CalendarEventSnapshot.self, .events(range, zone)).map(\.value),
            workBlocks: try await occupied(in: range, now)
        )

        // From the beginning of each gap, one after the other
        func reason(_ interval: DateInterval) -> TimeSuggestions.Reason {
            if let deadline, interval.end > deadline { return .afterDeadline }
            if let planned, LocalDay(containing: interval.start, in: zone) == planned { return .onPlannedDay }
            return deadline == nil ? .free : .beforeDeadline
        }
        var found: [TimeSuggestions.Suggestion] = []
        for gap in gaps {
            let starts = [gap.start.roundedUp(toMinutes: 15), gap.start.roundedUp(toMinutes: 5), gap.start]
            guard var next = starts.first(where: { $0 + duration <= gap.end }) else { continue }
            for _ in 0..<max(1, limit) where next + duration <= gap.end {
                let interval = DateInterval(start: next, duration: duration)
                found.append(.init(interval: interval, reason: reason(interval)))
                next = interval.end.roundedUp(toMinutes: 15)
            }
        }
        guard !found.isEmpty else {
            return TimeSuggestions(problem: .noRoom(longest: gaps.map(\.duration).max() ?? 0, until: end), duration: duration, isPlannedDayFull: planned != nil)
        }

        func place(_ reason: TimeSuggestions.Reason) -> Int {
            switch reason {
            case .onPlannedDay: 0
            case .beforeDeadline, .free: 1
            case .afterDeadline: 2
            }
        }
        // The first time of each day comes before a second one, but every time before the deadline comes before a later one.
        var days: Set<LocalDay> = []
        let ranked = found.map { (place: place($0.reason), isRepeated: !days.insert(LocalDay(containing: $0.interval.start, in: zone)).inserted, item: $0) }
        let chosen = ranked.sorted {
            ($0.place / 2, $0.isRepeated ? 1 : 0, $0.place, $0.item.interval.start)
                < ($1.place / 2, $1.isRepeated ? 1 : 0, $1.place, $1.item.interval.start)
        }.prefix(max(0, limit))
        return TimeSuggestions(
            chosen.sorted { ($0.place, $0.item.interval.start) < ($1.place, $1.item.interval.start) }.map(\.item), duration: duration,
            isPlannedDayFull: planned.map { !days.contains($0) } ?? false
        )
    }

    /// Work blocks of open tasks, and occurrences with an estimate as if they were blocks.
    internal func occupied(in range: DateInterval, _ now: Moment) async throws -> [ScheduledWorkBlock] {
        var blocks = try await store.all(ScheduledWorkBlock.self, .workBlocks(range)).map(\.value)
        let tasks = try await store.all(TaskItem.self, .tasksWithIDs(Set(blocks.compactMap(\.taskID)))).map(\.value)
        let completed = Set(tasks.filter(\.isCompleted).map(\.id))
        blocks.removeAll { $0.taskID.map(completed.contains) ?? false }

        let engine = RecurrenceEngine(calendar: now.calendar, firstWeekday: firstWeekday)
        func add(_ title: String, _ duration: TimeInterval?, _ occurrences: (DateInterval) throws -> [RecurrenceOccurrence]) throws {
            guard let duration, duration > 0 else { return }
            // One that began before the range can reach into it. What this version cannot calculate cannot be avoided either.
            let found = (try? occurrences(DateInterval(start: range.start - duration, end: range.end))) ?? []
            for occurrence in found where !occurrence.isCompleted {
                blocks.append(try ScheduledWorkBlock(
                    title: title, startDate: occurrence.effectiveDate, endDate: occurrence.effectiveDate + duration, createdAt: now.date, updatedAt: now.date
                ))
            }
        }
        for routine in try await store.all(Routine.self, .routines(.current)).map(\.value) {
            try add(routine.title, routine.estimatedDuration) { try engine.occurrences(for: routine, within: $0) }
        }
        // A repeating task matters since the distant past, so this reads all of them and nothing else.
        for task in try await store.all(TaskItem.self, .openTasks(mattersBefore: .distantPast + 1)).map(\.value) {
            try add(task.title, task.estimatedDuration) { try engine.occurrences(for: task, within: $0) }
        }
        return blocks
    }
}

public extension PlanningActions {
    enum ScheduleResult: Equatable, Sendable {
        case scheduled(HistoryEntry)
        /// Something else has taken this time since. Nothing was saved. Name it, and offer to schedule anyway.
        case overlaps([ScheduleConflict])
    }

    /// Saves a suggested time that the user chose, as a work block. Planned day and deadline stay as they are.
    ///
    /// - Parameter savesEstimate: Also makes its length the estimate, if the task has none.
    func schedule(
        _ interval: DateInterval, for taskID: UUID, savesEstimate: Bool = false, evenIfOverlapping: Bool = false, at now: Moment
    ) async throws -> ScheduleResult {
        guard var task = try await store.find(TaskItem.self, taskID), task.value.deletedAt == nil else {
            throw ActionError.notFound(RecordID(.task, taskID))
        }
        let coordinator = PlanningCoordinator(schedulingEngine: SchedulingEngine(calendar: now.calendar))
        if !evenIfOverlapping {
            let conflicts = try coordinator.evaluateConflicts(
                for: interval, events: try await store.all(CalendarEventSnapshot.self, .events(interval, now.timeZone)).map(\.value),
                workBlocks: try await PlanningLists(store).occupied(in: interval, now)
            )
            if !conflicts.isEmpty { return .overlaps(conflicts) }
        }
        var edits = try coordinator.accept(SuggestedSlot(interval: interval, taskID: taskID), for: task.value, at: now.date).edits
        if savesEstimate, task.value.estimatedDuration == nil {
            task.value.estimatedDuration = interval.duration
            task.value.updatedAt = now.date
            edits.append(.update(task))
        }
        return .scheduled(try await apply("workBlockAdded", edits, now))
    }
}

private extension Date {
    func roundedUp(toMinutes minutes: Double) -> Date {
        let step = minutes * 60
        return Date(timeIntervalSinceReferenceDate: (timeIntervalSinceReferenceDate / step).rounded(.up) * step)
    }
}
