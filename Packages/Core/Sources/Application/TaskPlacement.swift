import Foundation
import Domain

/// Where a task is in time. Its day and its booked time are stored apart (`plannedDay`, `ScheduledWorkBlock`), so
/// everything that moves a task goes through here: both change together, or another screen goes on showing the old one.
public enum TaskPlacement: Equatable, Sendable {
    /// On this day. A booked time comes along and keeps its time of day.
    case day(LocalDay)
    /// From this moment on. `length` nil keeps the booked one, or takes the estimate.
    case time(Date, length: TimeInterval?)
    /// On this day, without a time.
    case dayOnly(LocalDay)
    case nowhere
}

extension PlanningActions {
    /// The booked time that stands for a task: its next one, or the last one if none is to come.
    /// A time that has passed no longer counts once the task is planned for a later day.
    public static func booking(of task: TaskItem, among blocks: [ScheduledWorkBlock], at now: Moment) -> ScheduledWorkBlock? {
        if let next = blocks.filter({ $0.endDate > now.date }).min(by: { $0.startDate < $1.startDate }) { return next }
        guard let last = blocks.max(by: { $0.startDate < $1.startDate }) else { return nil }
        return task.plannedDay.map { $0 > LocalDay(containing: last.startDate, in: now.timeZone) } ?? false ? nil : last
    }

    /// Changes a task and where it is, as one step in the history.
    /// - Parameters:
    ///   - placement: Nil leaves the task where it is.
    ///   - bookingID: Which of several booked times is meant. Nil for the one that stands for the task.
    ///   - change: For other fields. The booked time gets the title and project of the task.
    @discardableResult
    public func place(
        _ taskID: UUID, _ placement: TaskPlacement?, booking bookingID: UUID? = nil, defaultLength: TimeInterval = 30 * 60,
        action: String = "taskRescheduled", by actor: ActivityActor = .user, at now: Moment,
        _ change: @Sendable (inout TaskItem) throws -> Void = { _ in }
    ) async throws -> HistoryEntry {
        guard var task = try await store.find(TaskItem.self, taskID) else { throw ActionError.notFound(RecordID(.task, taskID)) }
        let blocks = try await store.all(ScheduledWorkBlock.self, .workBlocksOfTasks([taskID]))
        let chosen = bookingID ?? Self.booking(of: task.value, among: blocks.map(\.value), at: now)?.id
        var booked = blocks.first { $0.value.id == chosen }
        let before = booked?.value
        let oldDay = before.map { LocalDay(containing: $0.startDate, in: now.timeZone) }

        try change(&task.value)
        var edits: [Edit] = []
        var newDay: LocalDay?
        switch placement {
        case nil: break
        case .day(let day):
            newDay = day
            if let block = before, let oldDay {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = now.timeZone
                let days = day.daysSinceEpoch - oldDay.daysSinceEpoch
                booked?.value.startDate = calendar.date(byAdding: .day, value: days, to: block.startDate) ?? block.startDate
                booked?.value.endDate = calendar.date(byAdding: .day, value: days, to: block.endDate) ?? block.endDate
            } else {
                task.value.plannedDay = day
            }
        case .time(let start, let length):
            newDay = LocalDay(containing: start, in: now.timeZone)
            let end = start + (length ?? before?.duration ?? task.value.estimatedDuration ?? defaultLength)
            if booked != nil {
                booked?.value.startDate = start
                booked?.value.endDate = end
            } else {
                edits.append(.create(try ScheduledWorkBlock(
                    taskID: taskID, projectID: task.value.projectID, title: task.value.title, startDate: start, endDate: end,
                    createdAt: now.date, updatedAt: now.date
                )))
            }
        case .dayOnly(let day):
            task.value.plannedDay = day
            if let block = booked { edits.append(.remove(block)); booked = nil }
        case .nowhere:
            task.value.plannedDay = nil
            if let block = booked { edits.append(.remove(block)); booked = nil }
        }
        // A task may be planned for one day and have several times on others. Then only its own day comes along.
        if let newDay, let planned = task.value.plannedDay, planned == oldDay || oldDay == nil || blocks.count < 2 { task.value.plannedDay = newDay }

        booked?.value.title = task.value.title
        booked?.value.projectID = task.value.projectID
        if let block = booked, block.value != before { edits.append(try touched(block, now)) }
        edits.append(try touched(task, now))
        return try await apply(action, edits, now, by: actor)
    }
}
