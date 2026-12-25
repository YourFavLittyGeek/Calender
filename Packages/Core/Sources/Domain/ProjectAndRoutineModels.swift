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
    /// Set when the project is put away. Independent of `status`, so archiving never hides whether it was completed.
    public var archivedAt: Date?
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
        archivedAt: Date? = nil,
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
        self.archivedAt = archivedAt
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

    /// See `Validation`: stricter than `validate()`. Call it before saving.
    public func validateForSaving() throws {
        try validate()
        try Validation.color(colorHex)
        if budgetAmount != nil, currencyCode?.isEmpty ?? true { throw DomainError.missingCurrency }
    }

    public var isArchived: Bool { archivedAt != nil }

    /// Puts the project away without changing its status.
    public mutating func archive(at date: Date) {
        archivedAt = archivedAt ?? date
        updatedAt = date
    }

    public mutating func unarchive(at date: Date) {
        archivedAt = nil
        updatedAt = date
    }
}

extension Project: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, summary, categoryID, colorHex, status, progressMethod, manualProgress, budgetAmount,
            currencyCode, isTemplate, attachments, archivedAt, createdAt, updatedAt, deletedAt
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Older payloads spelled archiving as a status, which erased whether the project was completed. It is not guessed.
        let legacyArchived = try container.decode(String.self, forKey: .status) == "archived"
        let updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            title: container.decode(String.self, forKey: .title),
            summary: container.decode(String.self, forKey: .summary),
            categoryID: container.decodeIfPresent(UUID.self, forKey: .categoryID),
            colorHex: container.decode(String.self, forKey: .colorHex),
            status: legacyArchived ? .active : container.decode(ProjectStatus.self, forKey: .status),
            progressMethod: container.decode(ProjectProgressMethod.self, forKey: .progressMethod),
            manualProgress: container.decodeIfPresent(Double.self, forKey: .manualProgress),
            budgetAmount: container.decodeIfPresent(Decimal.self, forKey: .budgetAmount),
            currencyCode: container.decodeIfPresent(String.self, forKey: .currencyCode),
            isTemplate: container.decode(Bool.self, forKey: .isTemplate),
            attachments: container.decode([AttachmentReference].self, forKey: .attachments),
            archivedAt: container.decodeIfPresent(Date.self, forKey: .archivedAt) ?? (legacyArchived ? updatedAt : nil),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            updatedAt: updatedAt,
            deletedAt: container.decodeIfPresent(Date.self, forKey: .deletedAt)
        )
    }
}

/// Project milestone.
public struct Milestone: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var projectID: UUID
    public var title: String
    /// The same day wherever the user is.
    public var targetDay: LocalDay?
    public var isCompleted: Bool
    /// Unknown for milestones completed before this was recorded.
    public var completedAt: Date?
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
        projectID: UUID,
        title: String,
        targetDay: LocalDay? = nil,
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) throws {
        self.id = id
        self.projectID = projectID
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.targetDay = targetDay
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        try validate()
    }

    /// Keeps the first completion time if it was already completed.
    public mutating func complete(at date: Date) {
        completedAt = isCompleted ? completedAt : date
        isCompleted = true
        updatedAt = date
    }

    public mutating func reopen(at date: Date) {
        isCompleted = false
        completedAt = nil
        updatedAt = date
    }

    public func validate() throws {
        try Validation.title(title)
    }

    /// See `Validation`: stricter than `validate()`. Call it before saving.
    public func validateForSaving() throws {
        try validate()
        if completedAt != nil, !isCompleted { throw DomainError.completionTimeWithoutCompletion(id: id) }
    }
}

extension Milestone: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, projectID, title, targetDay, isCompleted, completedAt, sortOrder, createdAt, updatedAt, deletedAt
    }
    private enum LegacyKeys: String, CodingKey { case targetDate }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var targetDay = try container.decodeIfPresent(LocalDay.self, forKey: .targetDay)
        // Older payloads stored the day as an instant.
        if targetDay == nil,
           let date = try decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(Date.self, forKey: .targetDate) {
            targetDay = LocalDay(containing: date, in: try decoder.legacyTimeZone(for: "targetDate"))
        }
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            projectID: container.decode(UUID.self, forKey: .projectID),
            title: container.decode(String.self, forKey: .title),
            targetDay: targetDay,
            isCompleted: container.decode(Bool.self, forKey: .isCompleted),
            completedAt: container.decodeIfPresent(Date.self, forKey: .completedAt),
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
    /// Optional place in the month, such as the last Friday, for monthly/quarterly/yearly rules. Replaces the anchor.
    public var monthlyPosition: MonthlyPosition?
    /// Optional human-readable identifier for custom rules.
    public var customRuleKey: String?

    public init(
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        weekdays: Set<Weekday>? = nil,
        end: RecurrenceEnd? = nil,
        occurrenceLimit: Int? = nil,
        anchorDayOfMonth: Int? = nil,
        monthlyPosition: MonthlyPosition? = nil,
        customRuleKey: String? = nil
    ) {
        self.frequency = frequency
        self.interval = interval
        self.weekdays = weekdays
        self.end = end
        self.occurrenceLimit = occurrenceLimit
        self.anchorDayOfMonth = anchorDayOfMonth
        self.monthlyPosition = monthlyPosition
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
        if monthlyPosition != nil {
            guard [.monthly, .quarterly, .yearly].contains(frequency), anchorDayOfMonth == nil else {
                throw DomainError.invalidMonthlyPosition(frequency)
            }
        }
    }

    /// See `Validation`: stricter than `validate()`. Call it before saving.
    public func validateForSaving() throws {
        try validate()
        // Earlier versions accepted chosen weekdays here and then ignored them.
        if weekdays != nil, frequency != .selectedWeekdays, frequency != .custom { throw DomainError.weekdaysNotUsed(frequency) }
    }
}

extension RecurrenceRule: Codable {
    private enum CodingKeys: String, CodingKey {
        case frequency, interval, weekdays, endDay, endDate, occurrenceLimit, anchorDayOfMonth,
            monthlyPosition, customRuleKey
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
            monthlyPosition: container.decodeIfPresent(MonthlyPosition.self, forKey: .monthlyPosition),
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
        try container.encodeIfPresent(monthlyPosition, forKey: .monthlyPosition)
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
    /// The schedule version that produced the occurrence. Nil in older data, where the day alone decides.
    public package(set) var scheduleVersionID: UUID?
    public var kind: RecurrenceExceptionKind
    /// New wall-clock time when `kind` is `.rescheduled`. A skipped occurrence that had been moved keeps it, for undo.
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
        note: String? = nil,
        scheduleVersionID: UUID? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.originalDay = originalDay
        self.scheduleVersionID = scheduleVersionID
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

    /// The day it takes place on, or did before it was skipped.
    package var effectiveDay: LocalDay { overrideStart?.day ?? originalDay }

    public func validate() throws {
        if kind == .rescheduled, overrideStart == nil {
            throw DomainError.missingOverrideDate(originalDay: originalDay)
        }
    }
}

extension RecurrenceException: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, ownerID, originalDay, scheduleVersionID, kind, overrideStart, completedAt, note
    }
    private enum LegacyKeys: String, CodingKey { case originalDate, overrideDate }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        func legacyInstant(_ key: LegacyKeys) throws -> (date: Date, timeZone: TimeZone)? {
            guard let date = try legacy.decodeIfPresent(Date.self, forKey: key) else { return nil }
            return (date, try decoder.legacyTimeZone(for: key.stringValue))
        }
        let originalDay: LocalDay
        if let day = try container.decodeIfPresent(LocalDay.self, forKey: .originalDay) {
            originalDay = day
        } else if let (date, timeZone) = try legacyInstant(.originalDate) {
            originalDay = LocalDay(containing: date, in: timeZone)
        } else {
            originalDay = try container.decode(LocalDay.self, forKey: .originalDay) // Reports the missing key.
        }
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            ownerID: try container.decode(UUID.self, forKey: .ownerID),
            originalDay: originalDay,
            kind: try container.decode(RecurrenceExceptionKind.self, forKey: .kind),
            overrideStart: try container.decodeIfPresent(LocalDateTime.self, forKey: .overrideStart)
                ?? (try legacyInstant(.overrideDate)).map { LocalDateTime($0.date, in: $0.timeZone) },
            completedAt: try container.decodeIfPresent(Date.self, forKey: .completedAt),
            note: try container.decodeIfPresent(String.self, forKey: .note),
            scheduleVersionID: try container.decodeIfPresent(UUID.self, forKey: .scheduleVersionID)
        )
        try validate()
    }
}

/// Raw edits without checks. Everything outside this package uses the operations of `RepeatingItem`.
package extension Array where Element == RecurrenceException {
    /// Marks one occurrence done. A moved occurrence stays moved.
    mutating func recordCompletion(ownerID: UUID, originalDay: LocalDay, at date: Date, scheduleVersionID: UUID? = nil) {
        update(ownerID, originalDay, scheduleVersionID) { record in
            if record.kind != .rescheduled { record.kind = .completed }
            record.completedAt = date
        }
    }

    mutating func recordSkip(ownerID: UUID, originalDay: LocalDay, scheduleVersionID: UUID? = nil) {
        update(ownerID, originalDay, scheduleVersionID) { record in
            record.kind = .skipped
            record.completedAt = nil
        }
    }

    /// Moves one occurrence. Moving it again replaces the earlier move and keeps its identity.
    mutating func recordReschedule(ownerID: UUID, originalDay: LocalDay, to start: LocalDateTime, scheduleVersionID: UUID? = nil) {
        update(ownerID, originalDay, scheduleVersionID) { record in
            record.kind = .rescheduled
            record.overrideStart = start
        }
    }

    private mutating func update(
        _ ownerID: UUID, _ originalDay: LocalDay, _ scheduleVersionID: UUID?, _ change: (inout RecurrenceException) -> Void
    ) {
        // The engine honors the last record for a day, so edit that one.
        if let index = lastIndex(where: { $0.ownerID == ownerID && $0.originalDay == originalDay }) {
            change(&self[index])
            self[index].scheduleVersionID = scheduleVersionID ?? self[index].scheduleVersionID
        } else {
            var record = RecurrenceException(
                ownerID: ownerID, originalDay: originalDay, kind: .completed, scheduleVersionID: scheduleVersionID
            )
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
    /// The first schedule. Later ones are in `scheduleChanges`; use `schedule` to find the one for a day.
    public package(set) var recurrenceRule: RecurrenceRule
    public var estimatedDuration: TimeInterval?
    /// First occurrence in local wall-clock time: a 9:00 routine stays at 9:00 when the user travels.
    public package(set) var start: LocalDateTime
    /// Schedules after the first one, oldest first.
    public private(set) var scheduleChanges: [ScheduleVersion]
    public private(set) var pauses: [PausePeriod]
    /// Completion timestamps without occurrence identity, kept for older data. They are matched by day, so they can
    /// shift when the time zone changes. Record new completions with `completeOccurrence`.
    public package(set) var completionHistory: [Date]
    public package(set) var exceptions: [RecurrenceException]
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
        scheduleChanges: [ScheduleVersion] = [],
        pauses: [PausePeriod] = [],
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
        self.scheduleChanges = scheduleChanges
        self.pauses = pauses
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
        try versionedSchedule.validate()
        try exceptions.forEach { try $0.validate() }
    }

    /// See `Validation`: stricter than `validate()`. Call it before saving.
    public func validateForSaving() throws {
        try validate()
        try recurrenceRule.validateForSaving()
        try validateRecords()
    }
}

extension Routine: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, notes, categoryID, recurrenceRule, estimatedDuration, start, scheduleChanges,
            pauses, isActive, completionHistory, exceptions, createdAt, updatedAt, deletedAt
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
            let date = try legacy.decode(Date.self, forKey: .startDate)
            start = LocalDateTime(date, in: try decoder.legacyTimeZone(for: "startDate"))
        }
        let updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        var pauses = try container.decodeIfPresent([PausePeriod].self, forKey: .pauses)
        let id = try container.decode(UUID.self, forKey: .id)
        if pauses == nil, try !container.decode(Bool.self, forKey: .isActive) {
            // Older data did not say since when. Pausing was an edit, so the last edit is the latest possible day; an
            // earlier start would hide missed days without evidence.
            let day = LocalDay(containing: updatedAt, in: try decoder.legacyTimeZone(for: "isActive"))
            pauses = [PausePeriod(id: id, firstDay: day)]
        }
        try self.init(
            id: id,
            title: container.decode(String.self, forKey: .title),
            notes: container.decode(String.self, forKey: .notes),
            categoryID: container.decodeIfPresent(UUID.self, forKey: .categoryID),
            recurrenceRule: container.decode(RecurrenceRule.self, forKey: .recurrenceRule),
            estimatedDuration: container.decodeIfPresent(TimeInterval.self, forKey: .estimatedDuration),
            start: start,
            scheduleChanges: container.decodeIfPresent([ScheduleVersion].self, forKey: .scheduleChanges) ?? [],
            pauses: pauses ?? [],
            completionHistory: container.decode([Date].self, forKey: .completionHistory),
            exceptions: container.decode([RecurrenceException].self, forKey: .exceptions),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            updatedAt: updatedAt,
            deletedAt: container.decodeIfPresent(Date.self, forKey: .deletedAt)
        )
    }
}

public extension Routine {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(notes, forKey: .notes)
        try container.encodeIfPresent(categoryID, forKey: .categoryID)
        try container.encode(recurrenceRule, forKey: .recurrenceRule)
        try container.encodeIfPresent(estimatedDuration, forKey: .estimatedDuration)
        try container.encode(start, forKey: .start)
        if !scheduleChanges.isEmpty { try container.encode(scheduleChanges, forKey: .scheduleChanges) }
        if !pauses.isEmpty { try container.encode(pauses, forKey: .pauses) }
        // Kept so that a routine without changes or pauses is written exactly as before. Ignored next to `pauses`.
        try container.encode(pauses.last.map { $0.lastDay != nil } ?? true, forKey: .isActive)
        try container.encode(completionHistory, forKey: .completionHistory)
        try container.encode(exceptions, forKey: .exceptions)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(deletedAt, forKey: .deletedAt)
    }
}

extension Routine: RepeatingItem {
    public static let entityType = "routine"

    public var schedule: RecurrenceSchedule? { versionedSchedule }

    /// A routine always has a schedule.
    package var versionedSchedule: RecurrenceSchedule {
        let first = ScheduleVersion(id: id, effectiveFrom: start.day, plan: .init(start: start, rule: recurrenceRule))
        return RecurrenceSchedule(versions: [first] + scheduleChanges, pauses: pauses)
    }

    public mutating func updateRecurrence(at date: Date, _ change: (inout RecurrenceState) throws -> Void) throws {
        var state = RecurrenceState(schedule: versionedSchedule, records: exceptions, undatedCompletions: completionHistory)
        try change(&state)
        store(state.schedule)
        exceptions = state.records
        updatedAt = date
    }

    /// Replaces an older end instant with a local end day, keeping the same occurrences as in `timeZone`.
    /// Call only when the time zone it was written in is known or confirmed by the user. Other ends are unchanged.
    public mutating func convertLegacyRecurrenceEnd(writtenIn timeZone: TimeZone) {
        var schedule = versionedSchedule
        schedule.convertLegacyEnds(writtenIn: timeZone)
        store(schedule)
    }

    private mutating func store(_ schedule: RecurrenceSchedule) {
        if let plan = schedule.versions[0].plan {
            recurrenceRule = plan.rule
            start = plan.start
        }
        scheduleChanges = Array(schedule.versions.dropFirst())
        pauses = schedule.pauses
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
