#if canImport(SwiftData)
import Foundation
import Domain
import EvalSupport
import SwiftData

// SwiftData needs a full copy of the model classes for every schema version that a migration can start from.

enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [CategoryRecord.self, ProjectRecord.self, TaskRecord.self, DependencyRecord.self, RoutineRecord.self]
    }

    @Model final class CategoryRecord {
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var name: String
        var colorHex: String
        var iconName: String
        var isSystem: Bool
        var sortOrder: Int
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        init(_ value: Domain.Category) {
            uuid = value.id; version = 1; name = value.name; colorHex = value.colorHex; iconName = value.iconName
            isSystem = value.isSystem; sortOrder = value.sortOrder
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class ProjectRecord {
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var title: String
        var summary: String
        var category: CategoryRecord?
        var colorHex: String
        var status: String
        var progressMethod: String
        var manualProgress: Double?
        /// Decimal text, so amounts are exact.
        var budgetAmount: String?
        var currencyCode: String?
        var isTemplate: Bool
        var attachments: String
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        @Relationship(deleteRule: .deny, inverse: \TaskRecord.project) var tasks: [TaskRecord] = []
        init(_ value: Project) throws {
            uuid = value.id; version = 1; title = value.title; summary = value.summary; colorHex = value.colorHex
            status = value.status.rawValue; progressMethod = value.progressMethod.rawValue; manualProgress = value.manualProgress
            budgetAmount = value.budgetAmount.map { "\($0)" }
            currencyCode = value.currencyCode; isTemplate = value.isTemplate; attachments = try Stored.json(value.attachments)
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class TaskRecord {
        #Index<TaskRecord>([\.priority], [\.categoryUUID, \.status, \.sortOrder], [\.projectUUID])
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var title: String
        var notes: String
        var searchText: String
        var status: String
        var priority: Int
        var category: CategoryRecord?
        var project: ProjectRecord?
        var parent: TaskRecord?
        /// Copies of the linked identifiers. Reading them through a link loads one object at a time.
        var categoryUUID: UUID?
        var projectUUID: UUID?
        var parentUUID: UUID?
        @Relationship(deleteRule: .cascade, inverse: \TaskRecord.parent) var children: [TaskRecord] = []
        var deadlineJSON: String?
        var exceptionsJSON: String = "[]"
        @Relationship(deleteRule: .cascade, inverse: \DependencyRecord.task) var dependencies: [DependencyRecord] = []
        @Relationship(deleteRule: .cascade, inverse: \DependencyRecord.dependsOn) var dependents: [DependencyRecord] = []
        var estimatedDuration: Double?
        var recurrenceRule: String?
        var recurrenceStart: String?
        var attachments: String
        var sensitivity: String
        var sortOrder: Int
        var completedAt: Date?
        var archivedAt: Date?
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        init(_ value: TaskItem) throws {
            uuid = value.id; version = 1; title = value.title; notes = value.notes
            searchText = SearchText.stored(title: value.title, notes: value.notes)
            status = value.status.rawValue; priority = value.priority.rawValue
            categoryUUID = value.categoryID; projectUUID = value.projectID; parentUUID = value.parentTaskID
            estimatedDuration = value.estimatedDuration
            recurrenceRule = try value.recurrenceRule.map(Stored.json)
            recurrenceStart = value.recurrenceStart.map(Stored.text)
            attachments = try Stored.json(value.attachments); sensitivity = value.sensitivity.rawValue; sortOrder = value.sortOrder
            completedAt = value.completedAt; archivedAt = value.archivedAt
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class DependencyRecord {
        @Attribute(.unique) var uuid: UUID
        /// Both task identifiers, because a unique constraint cannot cover relationships.
        @Attribute(.unique) var pair: String
        var task: TaskRecord?
        var dependsOn: TaskRecord?
        var taskUUID: UUID
        var dependsOnUUID: UUID
        var createdAt: Date
        init(_ value: TaskDependency) {
            uuid = value.id; pair = "\(value.taskID) \(value.dependsOnTaskID)"; createdAt = value.createdAt
            taskUUID = value.taskID; dependsOnUUID = value.dependsOnTaskID
        }
    }

    @Model final class RoutineRecord {
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var title: String
        var notes: String
        var category: CategoryRecord?
        var recurrenceRule: String
        var estimatedDuration: Double?
        var start: String
        var isActive: Bool
        var completionHistory: String
        var exceptionsJSON: String = "[]"
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        init(_ value: Routine) throws {
            uuid = value.id; version = 1; title = value.title; notes = value.notes
            recurrenceRule = try Stored.json(value.recurrenceRule); estimatedDuration = value.estimatedDuration
            start = Stored.text(value.start); isActive = value.isActive
            completionHistory = try Stored.json(value.completionHistory)
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }
}

enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [CategoryRecord.self, ProjectRecord.self, TaskRecord.self, DependencyRecord.self, RoutineRecord.self, OccurrenceRecord.self]
    }

    @Model final class CategoryRecord {
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var name: String
        var colorHex: String
        var iconName: String
        var isSystem: Bool
        var sortOrder: Int
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        init(_ value: Domain.Category) {
            uuid = value.id; version = 1; name = value.name; colorHex = value.colorHex; iconName = value.iconName
            isSystem = value.isSystem; sortOrder = value.sortOrder
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class ProjectRecord {
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var title: String
        var summary: String
        var category: CategoryRecord?
        var colorHex: String
        var status: String
        var progressMethod: String
        var manualProgress: Double?
        /// Decimal text, so amounts are exact.
        var budgetAmount: String?
        var currencyCode: String?
        var isTemplate: Bool
        var attachments: String
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        @Relationship(deleteRule: .deny, inverse: \TaskRecord.project) var tasks: [TaskRecord] = []
        init(_ value: Project) throws {
            uuid = value.id; version = 1; title = value.title; summary = value.summary; colorHex = value.colorHex
            status = value.status.rawValue; progressMethod = value.progressMethod.rawValue; manualProgress = value.manualProgress
            budgetAmount = value.budgetAmount.map { "\($0)" }
            currencyCode = value.currencyCode; isTemplate = value.isTemplate; attachments = try Stored.json(value.attachments)
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class TaskRecord {
        #Index<TaskRecord>([\.priority], [\.categoryUUID, \.status, \.sortOrder], [\.projectUUID])
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var title: String
        var notes: String
        var searchText: String
        var status: String
        var priority: Int
        var category: CategoryRecord?
        var project: ProjectRecord?
        var parent: TaskRecord?
        /// Copies of the linked identifiers. Reading them through a link loads one object at a time.
        var categoryUUID: UUID?
        var projectUUID: UUID?
        var parentUUID: UUID?
        @Relationship(deleteRule: .cascade, inverse: \TaskRecord.parent) var children: [TaskRecord] = []
        var deadlineJSON: String?
        var exceptionsJSON: String = "[]"
        var deadlineAt: Date?
        var deadlineDay: String?
        var deadlineIsHard: Bool?
        @Relationship(deleteRule: .cascade, inverse: \OccurrenceRecord.task) var occurrences: [OccurrenceRecord] = []
        @Relationship(deleteRule: .cascade, inverse: \DependencyRecord.task) var dependencies: [DependencyRecord] = []
        @Relationship(deleteRule: .cascade, inverse: \DependencyRecord.dependsOn) var dependents: [DependencyRecord] = []
        var estimatedDuration: Double?
        var recurrenceRule: String?
        var recurrenceStart: String?
        var attachments: String
        var sensitivity: String
        var sortOrder: Int
        var completedAt: Date?
        var archivedAt: Date?
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        init(_ value: TaskItem) throws {
            uuid = value.id; version = 1; title = value.title; notes = value.notes
            searchText = SearchText.stored(title: value.title, notes: value.notes)
            status = value.status.rawValue; priority = value.priority.rawValue
            categoryUUID = value.categoryID; projectUUID = value.projectID; parentUUID = value.parentTaskID
            switch value.deadline?.due {
            case .moment(let date): deadlineAt = date
            case .day(let day): deadlineDay = day.description
            case nil: break
            }
            deadlineIsHard = value.deadline?.isHard
            estimatedDuration = value.estimatedDuration
            recurrenceRule = try value.recurrenceRule.map(Stored.json)
            recurrenceStart = value.recurrenceStart.map(Stored.text)
            attachments = try Stored.json(value.attachments); sensitivity = value.sensitivity.rawValue; sortOrder = value.sortOrder
            completedAt = value.completedAt; archivedAt = value.archivedAt
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class DependencyRecord {
        @Attribute(.unique) var uuid: UUID
        /// Both task identifiers, because a unique constraint cannot cover relationships.
        @Attribute(.unique) var pair: String
        var task: TaskRecord?
        var dependsOn: TaskRecord?
        var taskUUID: UUID
        var dependsOnUUID: UUID
        var createdAt: Date
        init(_ value: TaskDependency) {
            uuid = value.id; pair = "\(value.taskID) \(value.dependsOnTaskID)"; createdAt = value.createdAt
            taskUUID = value.taskID; dependsOnUUID = value.dependsOnTaskID
        }
    }

    @Model final class RoutineRecord {
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var title: String
        var notes: String
        var category: CategoryRecord?
        var recurrenceRule: String
        var estimatedDuration: Double?
        var start: String
        var isActive: Bool
        var completionHistory: String
        var exceptionsJSON: String = "[]"
        @Relationship(deleteRule: .cascade, inverse: \OccurrenceRecord.routine) var occurrences: [OccurrenceRecord] = []
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        init(_ value: Routine) throws {
            uuid = value.id; version = 1; title = value.title; notes = value.notes
            recurrenceRule = try Stored.json(value.recurrenceRule); estimatedDuration = value.estimatedDuration
            start = Stored.text(value.start); isActive = value.isActive
            completionHistory = try Stored.json(value.completionHistory)
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class OccurrenceRecord {
        #Unique<OccurrenceRecord>([\.ownerUUID, \.originalDay])
        #Index<OccurrenceRecord>([\.ownerUUID])
        @Attribute(.unique) var uuid: UUID
        /// Copy of the owner's identifier, because a unique constraint cannot cover relationships.
        var ownerUUID: UUID
        var task: TaskRecord?
        var routine: RoutineRecord?
        var originalDay: String
        var kind: String
        var overrideStart: String?
        var completedAt: Date?
        var note: String?
        init(_ value: RecurrenceException) {
            uuid = value.id; ownerUUID = value.ownerID; originalDay = value.originalDay.description; kind = value.kind.rawValue
            overrideStart = value.overrideStart.map(Stored.text); completedAt = value.completedAt; note = value.note
        }
    }
}

enum SchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [CategoryRecord.self, ProjectRecord.self, TaskRecord.self, DependencyRecord.self, RoutineRecord.self, OccurrenceRecord.self]
    }

    @Model final class CategoryRecord {
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var name: String
        var colorHex: String
        var iconName: String
        var isSystem: Bool
        var sortOrder: Int
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        init(_ value: Domain.Category) {
            uuid = value.id; version = 1; name = value.name; colorHex = value.colorHex; iconName = value.iconName
            isSystem = value.isSystem; sortOrder = value.sortOrder
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class ProjectRecord {
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var title: String
        var summary: String
        var category: CategoryRecord?
        var colorHex: String
        var status: String
        var progressMethod: String
        var manualProgress: Double?
        /// Decimal text, so amounts are exact.
        var budgetAmount: String?
        var currencyCode: String?
        var isTemplate: Bool
        var attachments: String
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        @Relationship(deleteRule: .deny, inverse: \TaskRecord.project) var tasks: [TaskRecord] = []
        init(_ value: Project) throws {
            uuid = value.id; version = 1; title = value.title; summary = value.summary; colorHex = value.colorHex
            status = value.status.rawValue; progressMethod = value.progressMethod.rawValue; manualProgress = value.manualProgress
            budgetAmount = value.budgetAmount.map { "\($0)" }
            currencyCode = value.currencyCode; isTemplate = value.isTemplate; attachments = try Stored.json(value.attachments)
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class TaskRecord {
        #Index<TaskRecord>([\.priority], [\.categoryUUID, \.status, \.sortOrder], [\.projectUUID])
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var title: String
        var notes: String
        var searchText: String
        var status: String
        var priority: Int
        var category: CategoryRecord?
        var project: ProjectRecord?
        var parent: TaskRecord?
        /// Copies of the linked identifiers. Reading them through a link loads one object at a time.
        var categoryUUID: UUID?
        var projectUUID: UUID?
        var parentUUID: UUID?
        @Relationship(deleteRule: .cascade, inverse: \TaskRecord.parent) var children: [TaskRecord] = []
        var deadlineAt: Date?
        var deadlineDay: String?
        var deadlineIsHard: Bool?
        @Relationship(deleteRule: .cascade, inverse: \OccurrenceRecord.task) var occurrences: [OccurrenceRecord] = []
        @Relationship(deleteRule: .cascade, inverse: \DependencyRecord.task) var dependencies: [DependencyRecord] = []
        @Relationship(deleteRule: .cascade, inverse: \DependencyRecord.dependsOn) var dependents: [DependencyRecord] = []
        var estimatedDuration: Double?
        var recurrenceRule: String?
        var recurrenceStart: String?
        var attachments: String
        var sensitivity: String
        var sortOrder: Int
        var completedAt: Date?
        var archivedAt: Date?
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        init(_ value: TaskItem) throws {
            uuid = value.id; version = 1; title = value.title; notes = value.notes
            searchText = SearchText.stored(title: value.title, notes: value.notes)
            status = value.status.rawValue; priority = value.priority.rawValue
            categoryUUID = value.categoryID; projectUUID = value.projectID; parentUUID = value.parentTaskID
            switch value.deadline?.due {
            case .moment(let date): deadlineAt = date
            case .day(let day): deadlineDay = day.description
            case nil: break
            }
            deadlineIsHard = value.deadline?.isHard
            estimatedDuration = value.estimatedDuration
            recurrenceRule = try value.recurrenceRule.map(Stored.json)
            recurrenceStart = value.recurrenceStart.map(Stored.text)
            attachments = try Stored.json(value.attachments); sensitivity = value.sensitivity.rawValue; sortOrder = value.sortOrder
            completedAt = value.completedAt; archivedAt = value.archivedAt
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class DependencyRecord {
        @Attribute(.unique) var uuid: UUID
        /// Both task identifiers, because a unique constraint cannot cover relationships.
        @Attribute(.unique) var pair: String
        var task: TaskRecord?
        var dependsOn: TaskRecord?
        var taskUUID: UUID
        var dependsOnUUID: UUID
        var createdAt: Date
        init(_ value: TaskDependency) {
            uuid = value.id; pair = "\(value.taskID) \(value.dependsOnTaskID)"; createdAt = value.createdAt
            taskUUID = value.taskID; dependsOnUUID = value.dependsOnTaskID
        }
    }

    @Model final class RoutineRecord {
        @Attribute(.unique) var uuid: UUID
        var version: Int64
        var title: String
        var notes: String
        var category: CategoryRecord?
        var recurrenceRule: String
        var estimatedDuration: Double?
        var start: String
        var isActive: Bool
        var completionHistory: String
        @Relationship(deleteRule: .cascade, inverse: \OccurrenceRecord.routine) var occurrences: [OccurrenceRecord] = []
        var createdAt: Date
        var updatedAt: Date
        var deletedAt: Date?
        init(_ value: Routine) throws {
            uuid = value.id; version = 1; title = value.title; notes = value.notes
            recurrenceRule = try Stored.json(value.recurrenceRule); estimatedDuration = value.estimatedDuration
            start = Stored.text(value.start); isActive = value.isActive
            completionHistory = try Stored.json(value.completionHistory)
            createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
        }
    }

    @Model final class OccurrenceRecord {
        #Unique<OccurrenceRecord>([\.ownerUUID, \.originalDay])
        #Index<OccurrenceRecord>([\.ownerUUID])
        @Attribute(.unique) var uuid: UUID
        /// Copy of the owner's identifier, because a unique constraint cannot cover relationships.
        var ownerUUID: UUID
        var task: TaskRecord?
        var routine: RoutineRecord?
        var originalDay: String
        var kind: String
        var overrideStart: String?
        var completedAt: Date?
        var note: String?
        init(_ value: RecurrenceException) {
            uuid = value.id; ownerUUID = value.ownerID; originalDay = value.originalDay.description; kind = value.kind.rawValue
            overrideStart = value.overrideStart.map(Stored.text); completedAt = value.completedAt; note = value.note
        }
    }
}
#endif
