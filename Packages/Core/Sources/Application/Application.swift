import Foundation
import Domain
import RecurrenceEngine
import SchedulingEngine

/// Repository boundary for tasks. Concrete SwiftData implementation arrives in Phase 2.
public protocol TaskRepositoryProtocol: Sendable {
    func fetchTasks() async throws -> [TaskItem]
    func saveTask(_ task: TaskItem) async throws
}

/// Repository boundary for projects and milestones.
public protocol ProjectRepositoryProtocol: Sendable {
    func fetchProjects() async throws -> [Project]
    func fetchMilestones(for projectID: UUID) async throws -> [Milestone]
    func saveProject(_ project: Project) async throws
}

/// Repository boundary for routines.
public protocol RoutineRepositoryProtocol: Sendable {
    func fetchRoutines() async throws -> [Routine]
    func saveRoutine(_ routine: Routine) async throws
}

/// Repository boundary for lightweight activity history entries.
public protocol ActivityLogRepositoryProtocol: Sendable {
    func append(_ entry: ActivityLogEntry) async throws
    func entries(for entityID: UUID) async throws -> [ActivityLogEntry]
}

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

    public func evaluateConflicts(
        for proposed: DateInterval,
        events: [CalendarEventSnapshot],
        workBlocks: [ScheduledWorkBlock]
    ) -> [ScheduleConflict] {
        schedulingEngine.conflicts(for: proposed, events: events, workBlocks: workBlocks)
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
