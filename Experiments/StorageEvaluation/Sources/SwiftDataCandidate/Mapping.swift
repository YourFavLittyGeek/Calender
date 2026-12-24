#if canImport(SwiftData)
import Foundation
import Domain
import EvalSupport
import SwiftData

extension SchemaV3.CategoryRecord {
    func domain() throws -> Domain.Category {
        try Domain.Category(
            id: uuid, name: name, colorHex: colorHex, iconName: iconName, isSystem: isSystem, sortOrder: sortOrder,
            createdAt: createdAt, updatedAt: updatedAt, deletedAt: deletedAt
        )
    }
}

extension SchemaV3.ProjectRecord {
    func domain() throws -> Project {
        guard let status = ProjectStatus(rawValue: status), let method = ProjectProgressMethod(rawValue: progressMethod) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return try Project(
            id: uuid, title: title, summary: summary, categoryID: category?.uuid, colorHex: colorHex, status: status,
            progressMethod: method, manualProgress: manualProgress,
            budgetAmount: budgetAmount.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) },
            currencyCode: currencyCode, isTemplate: isTemplate,
            attachments: Stored.decode([AttachmentReference].self, attachments),
            createdAt: createdAt, updatedAt: updatedAt, deletedAt: deletedAt
        )
    }
}

extension SchemaV3.TaskRecord {
    func domain(includingOccurrences: Bool = true) throws -> TaskItem {
        guard let status = TaskStatus(rawValue: status), let priority = Priority(rawValue: priority),
              let sensitivity = SensitivityLevel(rawValue: sensitivity) else { throw CocoaError(.coderReadCorrupt) }
        let due = try deadlineAt.map(Deadline.Due.moment) ?? deadlineDay.map { .day(try Stored.localDay($0)) }
        let records = includingOccurrences && recurrenceRule != nil ? occurrences.sorted { $0.originalDay < $1.originalDay } : []
        return try TaskItem(
            id: uuid, title: title, notes: notes, status: status, priority: priority, categoryID: category?.uuid,
            projectID: project?.uuid, parentTaskID: parent?.uuid,
            deadline: due.map { Deadline(due: $0, isHard: deadlineIsHard ?? true) }, estimatedDuration: estimatedDuration,
            recurrenceRule: recurrenceRule.map { try Stored.decode(RecurrenceRule.self, $0) },
            recurrenceStart: recurrenceStart.map(Stored.localDateTime), exceptions: records.map { try $0.domain() },
            attachments: attachments == "[]" ? [] : Stored.decode([AttachmentReference].self, attachments),
            sensitivity: sensitivity, sortOrder: sortOrder, completedAt: completedAt, archivedAt: archivedAt,
            createdAt: createdAt, updatedAt: updatedAt, deletedAt: deletedAt
        )
    }

    /// Everything except links to other records and the version.
    func apply(_ value: TaskItem) throws {
        title = value.title; notes = value.notes
        searchText = SearchText.stored(title: value.title, notes: value.notes)
        status = value.status.rawValue; priority = value.priority.rawValue
        deadlineAt = nil; deadlineDay = nil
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

extension SchemaV3.DependencyRecord {
    func domain() throws -> TaskDependency {
        guard let from = task?.uuid, let to = dependsOn?.uuid else { throw CocoaError(.coderReadCorrupt) }
        return try TaskDependency(id: uuid, taskID: from, dependsOnTaskID: to, createdAt: createdAt)
    }
}

extension SchemaV3.RoutineRecord {
    /// Occurrence records are exported separately.
    func domain() throws -> Routine {
        try Routine(
            id: uuid, title: title, notes: notes, categoryID: category?.uuid,
            recurrenceRule: Stored.decode(RecurrenceRule.self, recurrenceRule), estimatedDuration: estimatedDuration,
            start: Stored.localDateTime(start), isActive: isActive,
            completionHistory: Stored.decode([Date].self, completionHistory),
            createdAt: createdAt, updatedAt: updatedAt, deletedAt: deletedAt
        )
    }
}

extension SchemaV3.OccurrenceRecord {
    func domain() throws -> RecurrenceException {
        guard let kind = RecurrenceExceptionKind(rawValue: kind) else { throw CocoaError(.coderReadCorrupt) }
        return RecurrenceException(
            id: uuid, ownerID: ownerUUID, originalDay: try Stored.localDay(originalDay), kind: kind,
            overrideStart: try overrideStart.map(Stored.localDateTime), completedAt: completedAt, note: note
        )
    }
}
#endif
