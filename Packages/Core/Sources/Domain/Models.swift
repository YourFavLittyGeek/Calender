import Foundation

/// Value object representing a deadline, intentionally distinct from scheduled work time.
public struct Deadline: Codable, Equatable, Hashable, Sendable {
    public var dueDate: Date
    public var isAllDay: Bool
    public var isHard: Bool

    public init(dueDate: Date, isAllDay: Bool = false, isHard: Bool = true) {
        self.dueDate = dueDate
        self.isAllDay = isAllDay
        self.isHard = isHard
    }
}

/// Future-proof attachment reference storing metadata and a local/external locator rather than large binary blobs.
public struct AttachmentReference: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var fileName: String
    public var mimeType: String?
    public var byteSize: Int64?
    /// Relative path inside the app's managed attachment container, or an exported URI.
    public var localRelativePath: String?
    public var externalURL: URL?
    public var sha256Checksum: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        fileName: String,
        mimeType: String? = nil,
        byteSize: Int64? = nil,
        localRelativePath: String? = nil,
        externalURL: URL? = nil,
        sha256Checksum: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.fileName = fileName
        self.mimeType = mimeType
        self.byteSize = byteSize
        self.localRelativePath = localRelativePath
        self.externalURL = externalURL
        self.sha256Checksum = sha256Checksum
        self.createdAt = createdAt
    }
}

/// Flexible category for tasks, projects, and routines.
public struct Category: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var colorHex: String
    public var iconName: String
    public var isSystem: Bool
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
        name: String,
        colorHex: String,
        iconName: String = "tag",
        isSystem: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.emptyTitle }
        self.id = id
        self.name = trimmed
        self.colorHex = colorHex
        self.iconName = iconName
        self.isSystem = isSystem
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    public static var defaultCategories: [Category] {
        let specs: [(String, String, String)] = [
            ("Professional", "#2563EB", "briefcase"),
            ("Research", "#7C3AED", "magnifyingglass"),
            ("Personal", "#10B981", "person"),
            ("Financial", "#059669", "dollarsign.circle"),
            ("Learning", "#D97706", "book"),
            ("Administrative", "#64748B", "folder"),
            ("Travel", "#0891B2", "airplane"),
            ("Routines", "#EC4899", "repeat"),
            ("Household", "#EA580C", "house")
        ]
        return specs.enumerated().compactMap { index, spec in
            try? Category(
                name: spec.0,
                colorHex: spec.1,
                iconName: spec.2,
                isSystem: true,
                sortOrder: index
            )
        }
    }
}

/// Core task entity. Independent tasks and project-associated tasks coexist via optional `projectID`.
/// Ordinary recurring tasks use `recurrenceRule`; dedicated habit/routine tracking uses `Routine`.
public struct TaskItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var notes: String
    public var status: TaskStatus
    public var priority: Priority
    public var categoryID: UUID?
    public var projectID: UUID?
    public var parentTaskID: UUID?
    public var deadline: Deadline?
    public var estimatedDuration: TimeInterval?
    public var recurrenceRule: RecurrenceRule?
    public var attachments: [AttachmentReference]
    public var sensitivity: SensitivityLevel
    public var sortOrder: Int
    public var completedAt: Date?
    public var archivedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        notes: String = "",
        status: TaskStatus = .todo,
        priority: Priority = .medium,
        categoryID: UUID? = nil,
        projectID: UUID? = nil,
        parentTaskID: UUID? = nil,
        deadline: Deadline? = nil,
        estimatedDuration: TimeInterval? = nil,
        recurrenceRule: RecurrenceRule? = nil,
        attachments: [AttachmentReference] = [],
        sensitivity: SensitivityLevel = .standard,
        sortOrder: Int = 0,
        completedAt: Date? = nil,
        archivedAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.emptyTitle }
        if let estimatedDuration, estimatedDuration <= 0 {
            throw DomainError.invalidDuration(estimatedDuration)
        }
        if let recurrenceRule {
            try recurrenceRule.validate()
        }
        self.id = id
        self.title = trimmed
        self.notes = notes
        self.status = status
        self.priority = priority
        self.categoryID = categoryID
        self.projectID = projectID
        self.parentTaskID = parentTaskID
        self.deadline = deadline
        self.estimatedDuration = estimatedDuration
        self.recurrenceRule = recurrenceRule
        self.attachments = attachments
        self.sensitivity = sensitivity
        self.sortOrder = sortOrder
        self.completedAt = completedAt
        self.archivedAt = archivedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    /// Returns true if the task has a deadline before `referenceDate` and is not completed or archived.
    public func isOverdue(asOf referenceDate: Date) -> Bool {
        guard status != .completed && status != .archived && deletedAt == nil else {
            return false
        }
        guard let dueDate = deadline?.dueDate else {
            return false
        }
        return dueDate < referenceDate
    }
}

/// Directed dependency indicating `taskID` depends on `dependsOnTaskID` (finish-to-start).
public struct TaskDependency: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var taskID: UUID
    public var dependsOnTaskID: UUID
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        taskID: UUID,
        dependsOnTaskID: UUID,
        createdAt: Date = Date()
    ) throws {
        guard taskID != dependsOnTaskID else {
            throw DomainError.selfDependency(taskID: taskID)
        }
        self.id = id
        self.taskID = taskID
        self.dependsOnTaskID = dependsOnTaskID
        self.createdAt = createdAt
    }
}

/// Local scheduled work block for executing a task or project work. Distinct from `Deadline` and external `CalendarEvent`.
public struct ScheduledWorkBlock: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var taskID: UUID?
    public var projectID: UUID?
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var linkedCalendarEventID: UUID?
    public var source: ScheduleSource
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
        taskID: UUID? = nil,
        projectID: UUID? = nil,
        title: String,
        startDate: Date,
        endDate: Date,
        linkedCalendarEventID: UUID? = nil,
        source: ScheduleSource = .manual,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.emptyTitle }
        guard endDate > startDate else {
            throw DomainError.invalidDateRange(start: startDate, end: endDate)
        }
        self.id = id
        self.taskID = taskID
        self.projectID = projectID
        self.title = trimmed
        self.startDate = startDate
        self.endDate = endDate
        self.linkedCalendarEventID = linkedCalendarEventID
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    public var duration: TimeInterval {
        endDate.timeIntervalSince(startDate)
    }
}

/// Minimal representation of an external calendar event used by the scheduling engine.
public struct CalendarEventSnapshot: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var calendarSourceID: UUID
    public var provider: CalendarProviderKind
    public var externalEventID: String?
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var isAllDay: Bool
    public var isBusy: Bool
    public var syncState: CalendarSyncState

    public init(
        id: UUID = UUID(),
        calendarSourceID: UUID,
        provider: CalendarProviderKind,
        externalEventID: String? = nil,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        isBusy: Bool = true,
        syncState: CalendarSyncState = .synced
    ) throws {
        guard endDate >= startDate else {
            throw DomainError.invalidDateRange(start: startDate, end: endDate)
        }
        self.id = id
        self.calendarSourceID = calendarSourceID
        self.provider = provider
        self.externalEventID = externalEventID
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.isBusy = isBusy
        self.syncState = syncState
    }
}

/// Target type for a `Reminder`.
public enum ReminderTargetType: String, Codable, Sendable {
    case task
    case routine
    case deadline
    case calendarEvent
}

/// Custom reminder supporting multiple reminders per task or target.
public struct Reminder: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var targetType: ReminderTargetType
    public var targetID: UUID
    public var triggerDate: Date?
    /// Optional offset relative to target due/start time (e.g., -900 for 15 minutes before).
    public var relativeOffset: TimeInterval?
    public var isEnabled: Bool
    public var notificationIdentifier: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        targetType: ReminderTargetType,
        targetID: UUID,
        triggerDate: Date? = nil,
        relativeOffset: TimeInterval? = nil,
        isEnabled: Bool = true,
        notificationIdentifier: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.targetType = targetType
        self.targetID = targetID
        self.triggerDate = triggerDate
        self.relativeOffset = relativeOffset
        self.isEnabled = isEnabled
        self.notificationIdentifier = notificationIdentifier
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
