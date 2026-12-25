import Foundation
import Domain
import RecurrenceEngine
import SchedulingEngine

/// Coordinates non-destructive scheduling suggestions that always require user approval before saving.
public struct PlanningCoordinator: Sendable {
    private let schedulingEngine: SchedulingEngine
    private let recurrenceEngine: RecurrenceEngine

    public init(
        schedulingEngine: SchedulingEngine = SchedulingEngine(),
        recurrenceEngine: RecurrenceEngine = RecurrenceEngine()
    ) {
        self.schedulingEngine = schedulingEngine
        self.recurrenceEngine = recurrenceEngine
    }

    public func suggestSchedule(
        for task: TaskItem,
        within range: DateInterval,
        workingHours: [WorkingHoursRule],
        events: [CalendarEventSnapshot],
        workBlocks: [ScheduledWorkBlock],
        defaultDuration: TimeInterval = 30 * 60
    ) throws -> [SuggestedSlot] {
        let duration = task.estimatedDuration ?? defaultDuration
        return try schedulingEngine.suggestSlots(
            forTaskID: task.id,
            duration: duration,
            within: range,
            workingHours: workingHours,
            events: events,
            workBlocks: workBlocks
        )
    }

    /// - Parameter movedBlockID: The block being moved, which must not conflict with itself.
    public func evaluateConflicts(
        for proposed: DateInterval,
        events: [CalendarEventSnapshot],
        workBlocks: [ScheduledWorkBlock],
        moving movedBlockID: UUID? = nil
    ) throws -> [ScheduleConflict] {
        try schedulingEngine.conflicts(for: proposed, events: events, workBlocks: workBlocks.filter { $0.id != movedBlockID })
    }

    /// The change that turns a suggested time into a work block. Apply it only after the user chose this time.
    /// Neither the planned day nor the deadline changes.
    public func accept(_ slot: SuggestedSlot, for task: TaskItem, at date: Date) throws -> ChangeSet {
        let block = try ScheduledWorkBlock(
            taskID: task.id, projectID: task.projectID, title: task.title,
            startDate: slot.interval.start, endDate: slot.interval.end,
            source: .suggestedApproved, createdAt: date, updatedAt: date
        )
        return ChangeSet(action: "workBlockAdded", edits: [.create(block)], at: date)
    }

    public func routineOccurrences(
        for routine: Routine,
        within range: DateInterval
    ) throws -> [RecurrenceOccurrence] {
        try recurrenceEngine.occurrences(for: routine, within: range)
    }

    public func taskOccurrences(
        for task: TaskItem,
        within range: DateInterval
    ) throws -> [RecurrenceOccurrence] {
        try recurrenceEngine.occurrences(for: task, within: range)
    }
}
