import Foundation
import Domain
import EvalSupport
import GRDB

/// Dates are stored as seconds since the reference date, which loses nothing.
protocol Row: Codable, FetchableRecord, PersistableRecord {}
extension Row {
    static func databaseDateEncodingStrategy(for column: String) -> DatabaseDateEncodingStrategy { .timeIntervalSinceReferenceDate }
    static func databaseDateDecodingStrategy(for column: String) -> DatabaseDateDecodingStrategy { .timeIntervalSinceReferenceDate }
}

struct CategoryRow: Row {
    static let databaseTableName = "category"
    var id: UUID, version: Int64 = 1
    var name: String, colorHex: String, iconName: String, isSystem: Bool, sortOrder: Int
    var createdAt: Date, updatedAt: Date, deletedAt: Date?

    init(_ value: Domain.Category) {
        id = value.id; name = value.name; colorHex = value.colorHex; iconName = value.iconName
        isSystem = value.isSystem; sortOrder = value.sortOrder
        createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
    }

    func domain() throws -> Domain.Category {
        try Domain.Category(
            id: id, name: name, colorHex: colorHex, iconName: iconName, isSystem: isSystem, sortOrder: sortOrder,
            createdAt: createdAt, updatedAt: updatedAt, deletedAt: deletedAt
        )
    }
}

struct ProjectRow: Row {
    static let databaseTableName = "project"
    var id: UUID, version: Int64 = 1
    var title: String, summary: String, categoryID: UUID?, colorHex: String
    var status: String, progressMethod: String, manualProgress: Double?
    /// Decimal text, so amounts are exact.
    var budgetAmount: String?
    var currencyCode: String?, isTemplate: Bool, attachments: String
    var createdAt: Date, updatedAt: Date, deletedAt: Date?

    init(_ value: Project) throws {
        id = value.id; title = value.title; summary = value.summary; categoryID = value.categoryID; colorHex = value.colorHex
        status = value.status.rawValue; progressMethod = value.progressMethod.rawValue; manualProgress = value.manualProgress
        budgetAmount = value.budgetAmount.map { "\($0)" }
        currencyCode = value.currencyCode; isTemplate = value.isTemplate; attachments = try Stored.json(value.attachments)
        createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
    }

    func domain() throws -> Project {
        guard let status = ProjectStatus(rawValue: status), let method = ProjectProgressMethod(rawValue: progressMethod) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return try Project(
            id: id, title: title, summary: summary, categoryID: categoryID, colorHex: colorHex, status: status,
            progressMethod: method, manualProgress: manualProgress,
            budgetAmount: budgetAmount.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) },
            currencyCode: currencyCode, isTemplate: isTemplate,
            attachments: Stored.decode([AttachmentReference].self, attachments),
            createdAt: createdAt, updatedAt: updatedAt, deletedAt: deletedAt
        )
    }
}

struct TaskRow: Row {
    static let databaseTableName = "task"
    var id: UUID, version: Int64 = 1
    var title: String, notes: String, searchText: String, status: String, priority: Int
    var categoryID: UUID?, projectID: UUID?, parentTaskID: UUID?
    var deadlineAt: Date?, deadlineDay: String?, deadlineIsHard: Bool?
    var estimatedDuration: Double?, recurrenceRule: String?, recurrenceStart: String?
    var attachments: String, sensitivity: String, sortOrder: Int
    var completedAt: Date?, archivedAt: Date?, createdAt: Date, updatedAt: Date, deletedAt: Date?

    init(_ value: TaskItem) throws {
        id = value.id; title = value.title; notes = value.notes
        searchText = SearchText.stored(title: value.title, notes: value.notes)
        status = value.status.rawValue; priority = value.priority.rawValue
        categoryID = value.categoryID; projectID = value.projectID; parentTaskID = value.parentTaskID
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

    func domain(exceptions: [RecurrenceException]) throws -> TaskItem {
        guard let status = TaskStatus(rawValue: status), let priority = Priority(rawValue: priority),
              let sensitivity = SensitivityLevel(rawValue: sensitivity) else { throw CocoaError(.coderReadCorrupt) }
        let due = try deadlineAt.map(Deadline.Due.moment) ?? deadlineDay.map { .day(try Stored.localDay($0)) }
        return try TaskItem(
            id: id, title: title, notes: notes, status: status, priority: priority, categoryID: categoryID,
            projectID: projectID, parentTaskID: parentTaskID,
            deadline: due.map { Deadline(due: $0, isHard: deadlineIsHard ?? true) }, estimatedDuration: estimatedDuration,
            recurrenceRule: recurrenceRule.map { try Stored.decode(RecurrenceRule.self, $0) },
            recurrenceStart: recurrenceStart.map(Stored.localDateTime), exceptions: exceptions,
            attachments: attachments == "[]" ? [] : Stored.decode([AttachmentReference].self, attachments),
            sensitivity: sensitivity, sortOrder: sortOrder, completedAt: completedAt, archivedAt: archivedAt,
            createdAt: createdAt, updatedAt: updatedAt, deletedAt: deletedAt
        )
    }
}

struct DependencyRow: Row {
    static let databaseTableName = "taskDependency"
    var id: UUID, taskID: UUID, dependsOnTaskID: UUID, createdAt: Date

    init(_ value: TaskDependency) {
        id = value.id; taskID = value.taskID; dependsOnTaskID = value.dependsOnTaskID; createdAt = value.createdAt
    }

    func domain() throws -> TaskDependency {
        try TaskDependency(id: id, taskID: taskID, dependsOnTaskID: dependsOnTaskID, createdAt: createdAt)
    }
}

struct RoutineRow: Row {
    static let databaseTableName = "routine"
    var id: UUID, version: Int64 = 1
    var title: String, notes: String, categoryID: UUID?, recurrenceRule: String, estimatedDuration: Double?
    var start: String, isActive: Bool, completionHistory: String
    var createdAt: Date, updatedAt: Date, deletedAt: Date?

    init(_ value: Routine) throws {
        id = value.id; title = value.title; notes = value.notes; categoryID = value.categoryID
        recurrenceRule = try Stored.json(value.recurrenceRule); estimatedDuration = value.estimatedDuration
        start = Stored.text(value.start); isActive = value.isActive
        completionHistory = try Stored.json(value.completionHistory)
        createdAt = value.createdAt; updatedAt = value.updatedAt; deletedAt = value.deletedAt
    }

    func domain(exceptions: [RecurrenceException]) throws -> Routine {
        try Routine(
            id: id, title: title, notes: notes, categoryID: categoryID,
            recurrenceRule: Stored.decode(RecurrenceRule.self, recurrenceRule), estimatedDuration: estimatedDuration,
            start: Stored.localDateTime(start), isActive: isActive,
            completionHistory: Stored.decode([Date].self, completionHistory), exceptions: exceptions,
            createdAt: createdAt, updatedAt: updatedAt, deletedAt: deletedAt
        )
    }
}

struct OccurrenceRow: Row {
    static let databaseTableName = "occurrence"
    var id: UUID, taskID: UUID?, routineID: UUID?, originalDay: String, kind: String
    var overrideStart: String?, completedAt: Date?, note: String?

    init(_ value: RecurrenceException, ownerIsTask: Bool) {
        id = value.id
        if ownerIsTask { taskID = value.ownerID } else { routineID = value.ownerID }
        originalDay = value.originalDay.description; kind = value.kind.rawValue
        overrideStart = value.overrideStart.map(Stored.text); completedAt = value.completedAt; note = value.note
    }

    func domain() throws -> RecurrenceException {
        guard let kind = RecurrenceExceptionKind(rawValue: kind), let ownerID = taskID ?? routineID else {
            throw CocoaError(.coderReadCorrupt)
        }
        return RecurrenceException(
            id: id, ownerID: ownerID, originalDay: try Stored.localDay(originalDay), kind: kind,
            overrideStart: try overrideStart.map(Stored.localDateTime), completedAt: completedAt, note: note
        )
    }
}
