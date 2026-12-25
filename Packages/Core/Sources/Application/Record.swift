import Foundation
import Domain

/// Anything the app stores and changes.
public enum Record: Equatable, Sendable {
    case category(Domain.Category)
    case task(TaskItem)
    case dependency(TaskDependency)
    case project(Project)
    case milestone(Milestone)
    case routine(Routine)
    case workBlock(ScheduledWorkBlock)
    case event(CalendarEventSnapshot)
    case workingHours(WorkingHoursRule)
    case reminder(Reminder)

    public enum Kind: String, CaseIterable, Codable, Sendable {
        case category, task, dependency, project, milestone, routine, workBlock, event, workingHours, reminder
    }
}

public struct RecordID: Hashable, Codable, Sendable {
    public let kind: Record.Kind
    public let id: UUID

    public init(_ kind: Record.Kind, _ id: UUID) {
        self.kind = kind
        self.id = id
    }
}

/// A type that can be stored, so that callers can use `TaskItem` instead of taking a `Record` apart.
public protocol Storable: Equatable, Sendable {
    static var kind: Record.Kind { get }
    var id: UUID { get }
    var record: Record { get }
    init?(_ record: Record)
}

public extension Storable {
    var recordID: RecordID { RecordID(Self.kind, id) }
}

extension Domain.Category: Storable {
    public static let kind = Record.Kind.category
    public var record: Record { .category(self) }
    public init?(_ record: Record) { guard case .category(let value) = record else { return nil }; self = value }
}

extension TaskItem: Storable {
    public static let kind = Record.Kind.task
    public var record: Record { .task(self) }
    public init?(_ record: Record) { guard case .task(let value) = record else { return nil }; self = value }
}

extension TaskDependency: Storable {
    public static let kind = Record.Kind.dependency
    public var record: Record { .dependency(self) }
    public init?(_ record: Record) { guard case .dependency(let value) = record else { return nil }; self = value }
}

extension Project: Storable {
    public static let kind = Record.Kind.project
    public var record: Record { .project(self) }
    public init?(_ record: Record) { guard case .project(let value) = record else { return nil }; self = value }
}

extension Milestone: Storable {
    public static let kind = Record.Kind.milestone
    public var record: Record { .milestone(self) }
    public init?(_ record: Record) { guard case .milestone(let value) = record else { return nil }; self = value }
}

extension Routine: Storable {
    public static let kind = Record.Kind.routine
    public var record: Record { .routine(self) }
    public init?(_ record: Record) { guard case .routine(let value) = record else { return nil }; self = value }
}

extension ScheduledWorkBlock: Storable {
    public static let kind = Record.Kind.workBlock
    public var record: Record { .workBlock(self) }
    public init?(_ record: Record) { guard case .workBlock(let value) = record else { return nil }; self = value }
}

extension CalendarEventSnapshot: Storable {
    public static let kind = Record.Kind.event
    public var record: Record { .event(self) }
    public init?(_ record: Record) { guard case .event(let value) = record else { return nil }; self = value }
}

extension WorkingHoursRule: Storable {
    public static let kind = Record.Kind.workingHours
    public var record: Record { .workingHours(self) }
    public init?(_ record: Record) { guard case .workingHours(let value) = record else { return nil }; self = value }
}

extension Reminder: Storable {
    public static let kind = Record.Kind.reminder
    public var record: Record { .reminder(self) }
    public init?(_ record: Record) { guard case .reminder(let value) = record else { return nil }; self = value }
}

public extension Record {
    private var value: any Storable {
        switch self {
        case .category(let value): value
        case .task(let value): value
        case .dependency(let value): value
        case .project(let value): value
        case .milestone(let value): value
        case .routine(let value): value
        case .workBlock(let value): value
        case .event(let value): value
        case .workingHours(let value): value
        case .reminder(let value): value
        }
    }

    var id: RecordID { value.recordID }

    /// When it was moved to Trash. Nil for kinds without a Trash.
    var deletedAt: Date? {
        switch self {
        case .category(let value): value.deletedAt
        case .task(let value): value.deletedAt
        case .project(let value): value.deletedAt
        case .milestone(let value): value.deletedAt
        case .routine(let value): value.deletedAt
        case .workBlock(let value): value.deletedAt
        case .dependency, .event, .workingHours, .reminder: nil
        }
    }

    func validateForSaving() throws {
        switch self {
        case .category(let value): try value.validateForSaving()
        case .task(let value): try value.validateForSaving()
        case .dependency(let value): try value.validate()
        case .project(let value): try value.validateForSaving()
        case .milestone(let value): try value.validateForSaving()
        case .routine(let value): try value.validateForSaving()
        case .workBlock(let value): try value.validate()
        case .event(let value): try value.validate()
        case .workingHours(let value): try value.validate()
        case .reminder(let value): try value.validateForSaving()
        }
    }

    /// Records that must exist as long as this one does.
    var references: Set<RecordID> {
        func some(_ kind: Kind, _ id: UUID?) -> [RecordID] { id.map { [RecordID(kind, $0)] } ?? [] }
        return switch self {
        case .category, .event, .workingHours: []
        case .task(let value):
            Set(some(.category, value.categoryID) + some(.project, value.projectID) + some(.task, value.parentTaskID))
        case .dependency(let value): [RecordID(.task, value.taskID), RecordID(.task, value.dependsOnTaskID)]
        case .project(let value): Set(some(.category, value.categoryID))
        case .milestone(let value): [RecordID(.project, value.projectID)]
        case .routine(let value): Set(some(.category, value.categoryID))
        case .workBlock(let value):
            Set(some(.task, value.taskID) + some(.project, value.projectID) + some(.event, value.linkedCalendarEventID))
        case .reminder(let value):
            switch value.targetType {
            case .task, .deadline: [RecordID(.task, value.targetID)]
            case .routine: [RecordID(.routine, value.targetID)]
            case .calendarEvent: [RecordID(.event, value.targetID)]
            }
        }
    }
}
