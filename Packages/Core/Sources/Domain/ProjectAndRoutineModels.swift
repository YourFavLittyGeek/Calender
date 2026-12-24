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
public struct Project: Identifiable, Equatable, Sendable {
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
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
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
        try validate()
    }

    public func validate() throws {
        try Validation.title(title)
        if let manualProgress, !(0.0...1.0).contains(manualProgress) {
            throw DomainError.invalidManualProgress(manualProgress)
        }
        if let budgetAmount, budgetAmount.isNaN || budgetAmount < 0 {
            throw DomainError.invalidBudgetAmount(budgetAmount)
        }
    }
}

extension Project: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, summary, categoryID, colorHex, status, progressMethod, manualProgress, budgetAmount,
            currencyCode, isTemplate, attachments, createdAt, updatedAt, deletedAt
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            title: container.decode(String.self, forKey: .title),
            summary: container.decode(String.self, forKey: .summary),
            categoryID: container.decodeIfPresent(UUID.self, forKey: .categoryID),
            colorHex: container.decode(String.self, forKey: .colorHex),
            status: container.decode(ProjectStatus.self, forKey: .status),
            progressMethod: container.decode(ProjectProgressMethod.self, forKey: .progressMethod),
            manualProgress: container.decodeIfPresent(Double.self, forKey: .manualProgress),
            budgetAmount: container.decodeIfPresent(Decimal.self, forKey: .budgetAmount),
            currencyCode: container.decodeIfPresent(String.self, forKey: .currencyCode),
            isTemplate: container.decode(Bool.self, forKey: .isTemplate),
            attachments: container.decode([AttachmentReference].self, forKey: .attachments),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            updatedAt: container.decode(Date.self, forKey: .updatedAt),
            deletedAt: container.decodeIfPresent(Date.self, forKey: .deletedAt)
        )
    }
}

/// Project milestone.
public struct Milestone: Identifiable, Equatable, Sendable {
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
        self.id = id
        self.projectID = projectID
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.targetDate = targetDate
        self.isCompleted = isCompleted
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        try validate()
    }

    public func validate() throws {
        try Validation.title(title)
    }
}

extension Milestone: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, projectID, title, targetDate, isCompleted, sortOrder, createdAt, updatedAt, deletedAt
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            projectID: container.decode(UUID.self, forKey: .projectID),
            title: container.decode(String.self, forKey: .title),
            targetDate: container.decodeIfPresent(Date.self, forKey: .targetDate),
            isCompleted: container.decode(Bool.self, forKey: .isCompleted),
            sortOrder: container.decode(Int.self, forKey: .sortOrder),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            updatedAt: container.decode(Date.self, forKey: .updatedAt),
            deletedAt: container.decodeIfPresent(Date.self, forKey: .deletedAt)
        )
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
    /// Reserved. Values are stored and round-trip unchanged, but expanding one throws
    /// `DomainError.unsupportedCustomRecurrence` until structured custom rules exist.
    case custom
}

/// The end of a recurrence, apart from any occurrence limit.
public enum RecurrenceEnd: Equatable, Hashable, Sendable {
    /// The last local day that can have an occurrence. The same day in every time zone.
    case onDay(LocalDay)
    /// An end written before local end days existed. Kept exactly as stored, and compared as an instant, so the last
    /// day can depend on the time zone. Do not create new ones; see `convertLegacyRecurrenceEnd(writtenIn:)`.
    case legacyInstant(Date)

    /// The local end day that gives the same occurrences as this end does in `timeZone`.
    func converted(start: LocalDateTime, writtenIn timeZone: TimeZone) -> RecurrenceEnd {
        guard case .legacyInstant(let instant) = self else { return self }
        let day = LocalDay(containing: instant, in: timeZone)
        // An instant earlier in the day than the occurrence time, such as midnight, excluded that day.
        let includesDay = start.on(day).date(in: timeZone) <= instant
        return .onDay(includesDay ? day : day.adding(days: -1))
    }
}

/// Structured recurrence rule supporting end dates, occurrence limits, and selected weekdays.
public struct RecurrenceRule: Equatable, Hashable, Sendable {
    public var frequency: RecurrenceFrequency
    public var interval: Int
    public var weekdays: Set<Weekday>?
    public var end: RecurrenceEnd?
    public var occurrenceLimit: Int?
    /// Optional day-of-month anchor (1...31) for monthly/quarterly/yearly rules to avoid month-end drift.
    public var anchorDayOfMonth: Int?
    /// Optional human-readable identifier for custom rules.
    public var customRuleKey: String?

    public init(
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        weekdays: Set<Weekday>? = nil,
        end: RecurrenceEnd? = nil,
        occurrenceLimit: Int? = nil,
        anchorDayOfMonth: Int? = nil,
        customRuleKey: String? = nil
    ) {
        self.frequency = frequency
        self.interval = interval
        self.weekdays = weekdays
        self.end = end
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
        if frequency == .selectedWeekdays, weekdays?.isEmpty ?? true {
            throw DomainError.emptyWeekdaySelection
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

extension RecurrenceRule: Codable {
    private enum CodingKeys: String, CodingKey {
        case frequency, interval, weekdays, endDay, endDate, occurrenceLimit, anchorDayOfMonth, customRuleKey
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let endDay = try container.decodeIfPresent(LocalDay.self, forKey: .endDay)
        let endInstant = try container.decodeIfPresent(Date.self, forKey: .endDate)
        if endDay != nil, endInstant != nil { throw DomainError.conflictingRecurrenceEnd }
        // An older instant is kept, not converted: its time zone and occurrence time are not known here.
        let end = endDay.map(RecurrenceEnd.onDay) ?? endInstant.map(RecurrenceEnd.legacyInstant)
        try self.init(
            frequency: container.decode(RecurrenceFrequency.self, forKey: .frequency),
            interval: container.decode(Int.self, forKey: .interval),
            weekdays: container.decodeIfPresent(Set<Weekday>.self, forKey: .weekdays),
            end: end,
            occurrenceLimit: container.decodeIfPresent(Int.self, forKey: .occurrenceLimit),
            anchorDayOfMonth: container.decodeIfPresent(Int.self, forKey: .anchorDayOfMonth),
            customRuleKey: container.decodeIfPresent(String.self, forKey: .customRuleKey)
        )
        try validate()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(interval, forKey: .interval)
        try container.encodeIfPresent(weekdays, forKey: .weekdays)
        switch end {
        case .onDay(let day): try container.encode(day, forKey: .endDay)
        case .legacyInstant(let instant): try container.encode(instant, forKey: .endDate)
        case nil: break
        }
        try container.encodeIfPresent(occurrenceLimit, forKey: .occurrenceLimit)
        try container.encodeIfPresent(anchorDayOfMonth, forKey: .anchorDayOfMonth)
        try container.encodeIfPresent(customRuleKey, forKey: .customRuleKey)
    }
}

/// Exception kind for a specific recurrence occurrence.
public enum RecurrenceExceptionKind: String, Codable, Sendable {
    case skipped
    case rescheduled
    case completed
}

/// What happened to a single occurrence of a recurring task or routine.
/// `ownerID` and `originalDay` identify the occurrence permanently, including after it is moved.
public struct RecurrenceException: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var ownerID: UUID
    /// The local day the rule originally produced. Never changes when the occurrence is moved.
    public var originalDay: LocalDay
    public var kind: RecurrenceExceptionKind
    /// New wall-clock time when `kind` is `.rescheduled`.
    public var overrideStart: LocalDateTime?
    public var completedAt: Date?
    public var note: String?

    public init(
        id: UUID = UUID(),
        ownerID: UUID,
        originalDay: LocalDay,
        kind: RecurrenceExceptionKind,
        overrideStart: LocalDateTime? = nil,
        completedAt: Date? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.originalDay = originalDay
        self.kind = kind
        self.overrideStart = overrideStart
        self.completedAt = completedAt
        self.note = note
    }

    /// Converts instants to the local days and times they show in `timeZone`.
    public init(
        id: UUID = UUID(),
        ownerID: UUID,
        originalDate: Date,
        kind: RecurrenceExceptionKind,
        overrideDate: Date? = nil,
        completedAt: Date? = nil,
        note: String? = nil,
        timeZone: TimeZone = .current
    ) {
        self.init(
            id: id,
            ownerID: ownerID,
            originalDay: LocalDay(containing: originalDate, in: timeZone),
            kind: kind,
            overrideStart: overrideDate.map { LocalDateTime($0, in: timeZone) },
            completedAt: completedAt,
            note: note
        )
    }

    public var isCompleted: Bool { kind == .completed || completedAt != nil }

    public func validate() throws {
        if kind == .rescheduled, overrideStart == nil {
            throw DomainError.missingOverrideDate(originalDay: originalDay)
        }
    }
}

extension RecurrenceException: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, ownerID, originalDay, kind, overrideStart, completedAt, note
    }
    private enum LegacyKeys: String, CodingKey { case originalDate, overrideDate }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        let timeZone = decoder.legacyTimeZone
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            ownerID: try container.decode(UUID.self, forKey: .ownerID),
            originalDay: try container.decodeIfPresent(LocalDay.self, forKey: .originalDay)
                ?? LocalDay(containing: legacy.decode(Date.self, forKey: .originalDate), in: timeZone),
            kind: try container.decode(RecurrenceExceptionKind.self, forKey: .kind),
            overrideStart: try container.decodeIfPresent(LocalDateTime.self, forKey: .overrideStart)
                ?? legacy.decodeIfPresent(Date.self, forKey: .overrideDate).map { LocalDateTime($0, in: timeZone) },
            completedAt: try container.decodeIfPresent(Date.self, forKey: .completedAt),
            note: try container.decodeIfPresent(String.self, forKey: .note)
        )
        try validate()
    }
}

public extension Array where Element == RecurrenceException {
    /// Marks one occurrence done. A moved occurrence stays moved.
    mutating func recordCompletion(ownerID: UUID, originalDay: LocalDay, at date: Date) {
        update(ownerID: ownerID, originalDay: originalDay) { record in
            if record.kind != .rescheduled { record.kind = .completed }
            record.completedAt = date
        }
    }

    mutating func recordSkip(ownerID: UUID, originalDay: LocalDay) {
        update(ownerID: ownerID, originalDay: originalDay) { record in
            record.kind = .skipped
            record.overrideStart = nil
            record.completedAt = nil
        }
    }

    /// Moves one occurrence. Moving it again replaces the earlier move and keeps its identity.
    mutating func recordReschedule(ownerID: UUID, originalDay: LocalDay, to start: LocalDateTime) {
        update(ownerID: ownerID, originalDay: originalDay) { record in
            record.kind = .rescheduled
            record.overrideStart = start
        }
    }

    private mutating func update(
        ownerID: UUID, originalDay: LocalDay, _ change: (inout RecurrenceException) -> Void
    ) {
        // The engine honors the last record for a day, so edit that one.
        if let index = lastIndex(where: { $0.ownerID == ownerID && $0.originalDay == originalDay }) {
            change(&self[index])
        } else {
            var record = RecurrenceException(ownerID: ownerID, originalDay: originalDay, kind: .completed)
            change(&record)
            append(record)
        }
    }
}

/// Dedicated Routine model, intentionally separate from ordinary recurring `TaskItem`s.
public struct Routine: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var notes: String
    public var categoryID: UUID?
    public var recurrenceRule: RecurrenceRule
    public var estimatedDuration: TimeInterval?
    /// First occurrence in local wall-clock time: a 9:00 routine stays at 9:00 when the user travels.
    public var start: LocalDateTime
    public var isActive: Bool
    /// Completion timestamps without occurrence identity, kept for older data. They are matched by day, so they can
    /// shift when the time zone changes. Record new completions with `exceptions.recordCompletion`.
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
        start: LocalDateTime,
        isActive: Bool = true,
        completionHistory: [Date] = [],
        exceptions: [RecurrenceException] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) throws {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes
        self.categoryID = categoryID
        self.recurrenceRule = recurrenceRule
        self.estimatedDuration = estimatedDuration
        self.start = start
        self.isActive = isActive
        self.completionHistory = completionHistory
        self.exceptions = exceptions
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        try validate()
    }

    /// Starts at the wall-clock time `startDate` shows in `timeZone`.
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
        deletedAt: Date? = nil,
        timeZone: TimeZone = .current
    ) throws {
        try self.init(
            id: id,
            title: title,
            notes: notes,
            categoryID: categoryID,
            recurrenceRule: recurrenceRule,
            estimatedDuration: estimatedDuration,
            start: LocalDateTime(startDate, in: timeZone),
            isActive: isActive,
            completionHistory: completionHistory,
            exceptions: exceptions,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }

    public func validate() throws {
        try Validation.title(title)
        try Validation.duration(estimatedDuration)
        try recurrenceRule.validate()
        try exceptions.forEach { try $0.validate() }
    }
}

extension Routine: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, notes, categoryID, recurrenceRule, estimatedDuration, start, isActive,
            completionHistory, exceptions, createdAt, updatedAt, deletedAt
    }
    private enum LegacyKeys: String, CodingKey { case startDate }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let start: LocalDateTime
        if let decoded = try container.decodeIfPresent(LocalDateTime.self, forKey: .start) {
            start = decoded
        } else {
            // Older payloads stored the start as an instant.
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            start = LocalDateTime(try legacy.decode(Date.self, forKey: .startDate), in: decoder.legacyTimeZone)
        }
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            title: container.decode(String.self, forKey: .title),
            notes: container.decode(String.self, forKey: .notes),
            categoryID: container.decodeIfPresent(UUID.self, forKey: .categoryID),
            recurrenceRule: container.decode(RecurrenceRule.self, forKey: .recurrenceRule),
            estimatedDuration: container.decodeIfPresent(TimeInterval.self, forKey: .estimatedDuration),
            start: start,
            isActive: container.decode(Bool.self, forKey: .isActive),
            completionHistory: container.decode([Date].self, forKey: .completionHistory),
            exceptions: container.decode([RecurrenceException].self, forKey: .exceptions),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            updatedAt: container.decode(Date.self, forKey: .updatedAt),
            deletedAt: container.decodeIfPresent(Date.self, forKey: .deletedAt)
        )
    }
}

public extension Routine {
    /// Replaces an older end instant with a local end day, keeping the same occurrences as in `timeZone`.
    /// Call only when the time zone it was written in is known or confirmed by the user. Other ends are unchanged.
    mutating func convertLegacyRecurrenceEnd(writtenIn timeZone: TimeZone) {
        recurrenceRule.end = recurrenceRule.end?.converted(start: start, writtenIn: timeZone)
    }
}

public extension TaskItem {
    /// See `Routine.convertLegacyRecurrenceEnd(writtenIn:)`. Does nothing without a `recurrenceStart`, which the
    /// conversion needs.
    mutating func convertLegacyRecurrenceEnd(writtenIn timeZone: TimeZone) {
        guard let recurrenceStart, let end = recurrenceRule?.end else { return }
        recurrenceRule?.end = end.converted(start: recurrenceStart, writtenIn: timeZone)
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
public struct WorkingHoursRule: Identifiable, Equatable, Sendable {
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
        self.id = id
        self.weekday = weekday
        self.isWorkingDay = isWorkingDay
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
        try validate()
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

    public func validate() throws {
        guard isWorkingDay else { return }
        guard (0...1440).contains(startMinutes), (0...1440).contains(endMinutes), endMinutes > startMinutes else {
            throw DomainError.invalidWorkingHours(weekday: weekday, startMinutes: startMinutes, endMinutes: endMinutes)
        }
    }
}

extension WorkingHoursRule: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, weekday, isWorkingDay, startMinutes, endMinutes
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            weekday: container.decode(Weekday.self, forKey: .weekday),
            isWorkingDay: container.decode(Bool.self, forKey: .isWorkingDay),
            startMinutes: container.decode(Int.self, forKey: .startMinutes),
            endMinutes: container.decode(Int.self, forKey: .endMinutes)
        )
    }
}
