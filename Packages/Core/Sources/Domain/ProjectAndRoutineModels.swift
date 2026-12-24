import Foundation

/// Configurable method for calculating project progress.
public enum ProjectProgressMethod: String, Codable, CaseIterable, Sendable {
    case taskCount
    case priorityWeighted
    case durationWeighted
    case milestoneBased
    case manual
}

/// Project entity supporting milestones, templates, budget, attachments, and configurable progress.
public struct Project: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var summary: String
    public var categoryID: UUID?
    public var colorHex: String
    public var status: ProjectStatus
    public var progressMethod: ProjectProgressMethod
    public var manualProgress: Double?
    public var budgetAmount: Decimal?
    public var currencyCode: String?
    public var isTemplate: Bool
    public var attachments: [AttachmentReference]
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        summary: String = "",
        categoryID: UUID? = nil,
        colorHex: String = "#2563EB",
        status: ProjectStatus = .active,
        progressMethod: ProjectProgressMethod = .taskCount,
        manualProgress: Double? = nil,
        budgetAmount: Decimal? = nil,
        currencyCode: String? = nil,
        isTemplate: Bool = false,
        attachments: [AttachmentReference] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.emptyTitle }
        if let manualProgress, !(0.0...1.0).contains(manualProgress) {
            throw DomainError.invalidManualProgress(manualProgress)
        }
        if let budgetAmount, budgetAmount < 0 {
            throw DomainError.invalidBudgetAmount(budgetAmount)
        }
        self.id = id
        self.title = trimmed
        self.summary = summary
        self.categoryID = categoryID
        self.colorHex = colorHex
        self.status = status
        self.progressMethod = progressMethod
        self.manualProgress = manualProgress
        self.budgetAmount = budgetAmount
        self.currencyCode = currencyCode
        self.isTemplate = isTemplate
        self.attachments = attachments
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

/// Project milestone.
public struct Milestone: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var projectID: UUID
    public var title: String
    public var targetDate: Date?
    public var isCompleted: Bool
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
        projectID: UUID,
        title: String,
        targetDate: Date? = nil,
        isCompleted: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.emptyTitle }
        self.id = id
        self.projectID = projectID
        self.title = trimmed
        self.targetDate = targetDate
        self.isCompleted = isCompleted
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

/// Recurrence frequency supported across routines and recurring tasks.
public enum RecurrenceFrequency: String, Codable, CaseIterable, Sendable {
    case daily
    case weekly
    case selectedWeekdays
    case monthly
    case quarterly
    case yearly
    case everyXDays
    case custom
}

/// Structured recurrence rule supporting end dates, occurrence limits, and selected weekdays.
public struct RecurrenceRule: Codable, Equatable, Hashable, Sendable {
    public var frequency: RecurrenceFrequency
    public var interval: Int
    public var weekdays: Set<Weekday>?
    public var endDate: Date?
    public var occurrenceLimit: Int?
    /// Optional day-of-month anchor (1...31) for monthly/quarterly/yearly rules to avoid month-end drift.
    public var anchorDayOfMonth: Int?
    /// Optional human-readable identifier for custom rules.
    public var customRuleKey: String?

    public init(
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        weekdays: Set<Weekday>? = nil,
        endDate: Date? = nil,
        occurrenceLimit: Int? = nil,
        anchorDayOfMonth: Int? = nil,
        customRuleKey: String? = nil
    ) {
        self.frequency = frequency
        self.interval = interval
        self.weekdays = weekdays
        self.endDate = endDate
        self.occurrenceLimit = occurrenceLimit
        self.anchorDayOfMonth = anchorDayOfMonth
        self.customRuleKey = customRuleKey
    }

    public func validate() throws {
        guard interval >= 1 else {
            throw DomainError.invalidRecurrenceInterval(interval)
        }
        if let occurrenceLimit, occurrenceLimit < 1 {
            throw DomainError.invalidOccurrenceLimit(occurrenceLimit)
        }
        if let anchorDayOfMonth {
            switch frequency {
            case .monthly, .quarterly, .yearly:
                guard (1...31).contains(anchorDayOfMonth) else {
                    throw DomainError.invalidAnchorDayOfMonth(anchorDayOfMonth)
                }
            default:
                break
            }
        }
    }
}

/// Exception kind for a specific recurrence occurrence.
public enum RecurrenceExceptionKind: String, Codable, Sendable {
    case skipped
    case rescheduled
    case completed
}

/// Exception applied to a single occurrence of a recurring task or routine.
public struct RecurrenceException: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var ownerID: UUID
    public var originalDate: Date
    public var kind: RecurrenceExceptionKind
    public var overrideDate: Date?
    public var completedAt: Date?
    public var note: String?

    public init(
        id: UUID = UUID(),
        ownerID: UUID,
        originalDate: Date,
        kind: RecurrenceExceptionKind,
        overrideDate: Date? = nil,
        completedAt: Date? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.originalDate = originalDate
        self.kind = kind
        self.overrideDate = overrideDate
        self.completedAt = completedAt
        self.note = note
    }
}

/// Dedicated Routine model, intentionally separate from ordinary recurring `TaskItem`s.
public struct Routine: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var notes: String
    public var categoryID: UUID?
    public var recurrenceRule: RecurrenceRule
    public var estimatedDuration: TimeInterval?
    public var startDate: Date
    public var isActive: Bool
    public var completionHistory: [Date]
    public var exceptions: [RecurrenceException]
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        notes: String = "",
        categoryID: UUID? = nil,
        recurrenceRule: RecurrenceRule,
        estimatedDuration: TimeInterval? = nil,
        startDate: Date = Date(),
        isActive: Bool = true,
        completionHistory: [Date] = [],
        exceptions: [RecurrenceException] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.emptyTitle }
        if let estimatedDuration, estimatedDuration <= 0 {
            throw DomainError.invalidDuration(estimatedDuration)
        }
        try recurrenceRule.validate()
        self.id = id
        self.title = trimmed
        self.notes = notes
        self.categoryID = categoryID
        self.recurrenceRule = recurrenceRule
        self.estimatedDuration = estimatedDuration
        self.startDate = startDate
        self.isActive = isActive
        self.completionHistory = completionHistory
        self.exceptions = exceptions
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

/// Lightweight audit record attached to source entities (not an event-sourced ledger).
public struct ActivityLogEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var entityType: String
    public var entityID: UUID
    public var action: String
    public var summary: String
    public var actor: ActivityActor
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        entityType: String,
        entityID: UUID,
        action: String,
        summary: String,
        actor: ActivityActor = .user,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.entityType = entityType
        self.entityID = entityID
        self.action = action
        self.summary = summary
        self.actor = actor
        self.timestamp = timestamp
    }
}

/// Configurable working hours for a single weekday.
public struct WorkingHoursRule: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var weekday: Weekday
    public var isWorkingDay: Bool
    /// Minutes from local midnight (0...1440).
    public var startMinutes: Int
    /// Minutes from local midnight (0...1440). Must be > `startMinutes` when `isWorkingDay` is true.
    public var endMinutes: Int

    public init(
        id: UUID = UUID(),
        weekday: Weekday,
        isWorkingDay: Bool = true,
        startMinutes: Int = 9 * 60,
        endMinutes: Int = 17 * 60
    ) throws {
        if isWorkingDay {
            guard (0...1440).contains(startMinutes),
                  (0...1440).contains(endMinutes),
                  endMinutes > startMinutes else {
                throw DomainError.invalidWorkingHours(
                    weekday: weekday,
                    startMinutes: startMinutes,
                    endMinutes: endMinutes
                )
            }
        }
        self.id = id
        self.weekday = weekday
        self.isWorkingDay = isWorkingDay
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
    }

    public static var defaultMondayToFriday: [WorkingHoursRule] {
        Weekday.allCases.compactMap { day in
            let isWorkday = day != .saturday && day != .sunday
            return try? WorkingHoursRule(
                weekday: day,
                isWorkingDay: isWorkday,
                startMinutes: 9 * 60,
                endMinutes: 17 * 60
            )
        }
    }
}
