import Foundation

/// Domain-level errors thrown by validation, dependency, and progress logic.
public enum DomainError: Error, Equatable, Sendable {
    case emptyTitle
    /// A tag that is not in canonical form (see `TaskItem.normalizedTag`).
    case invalidTag(String)
    case invalidDuration(TimeInterval)
    case invalidDateRange(start: Date, end: Date)
    case selfDependency(taskID: UUID)
    case dependencyCycle(from: UUID, to: UUID)
    case duplicateDependency(taskID: UUID, dependsOnTaskID: UUID)
    case invalidRecurrenceInterval(Int)
    case invalidOccurrenceLimit(Int)
    case invalidAnchorDayOfMonth(Int)
    case invalidWorkingHours(weekday: Weekday, startMinutes: Int, endMinutes: Int)
    case invalidManualProgress(Double)
    case invalidBudgetAmount(Decimal)
    case invalidLocalDay(year: Int, month: Int, day: Int)
    case invalidTimeOfDay(hour: Int, minute: Int, second: Int)
    case emptyWeekdaySelection
    /// A payload has both a local end day and an older end instant, so its meaning is unclear.
    case conflictingRecurrenceEnd
    case missingRecurrenceStart(taskID: UUID)
    case missingOverrideDate(originalDay: LocalDay)
    /// The rule is stored safely but this version cannot expand it.
    case unsupportedCustomRecurrence(key: String?)
    /// More occurrences exist in the requested window than the caller allowed. Nothing was truncated.
    case recurrenceExpansionLimitExceeded(limit: Int)
    case selfParent(taskID: UUID)
    case parentCycle(taskID: UUID, parentID: UUID)
    /// A task cannot depend on its own ancestor or descendant.
    case dependencyWithinHierarchy(taskID: UUID, dependsOnTaskID: UUID)

    // Schedules and pauses
    case scheduleChangeInPast(effectiveFrom: LocalDay, today: LocalDay)
    /// Another change is already planned to begin on this day.
    case conflictingScheduleChange(existing: LocalDay)
    case scheduleStartsBeforeEffectiveDay(start: LocalDay, effectiveFrom: LocalDay)
    /// Choose a later day, on which nothing has been completed yet.
    case scheduleChangeWouldHideCompletion
    case invalidScheduleHistory
    case unknownScheduleVersion(UUID)
    case notRepeating(id: UUID)
    case alreadyRepeating(id: UUID)
    case alreadyStopped
    case invalidDayRange(first: LocalDay, last: LocalDay)
    case overlappingPause(firstDay: LocalDay)
    /// It would change past days, and so perhaps a streak. Ask first, then use `confirmPastPause`, `confirmPastResume` or
    /// `confirmPastPauseChange`.
    case pauseInPast(day: LocalDay, today: LocalDay)
    case unknownPause(id: UUID)
    case pauseUnchanged(id: UUID)
    /// Only a past day needs confirmation.
    case notInPast(day: LocalDay, today: LocalDay)
    /// The limit counts for the whole series and cannot change with the schedule. See `startNewSeries`.
    case occurrenceLimitBelongsToSeries(limit: Int?)
    case notPaused(day: LocalDay)

    // Single occurrences
    /// The item does not repeat on this day, for example because the series was stopped.
    case noOccurrence(originalDay: LocalDay)
    case noOccurrenceRecord(originalDay: LocalDay)
    case occurrenceAlreadyCompleted(originalDay: LocalDay)
    case occurrenceSkipped(originalDay: LocalDay)
    /// The occurrence took place before today, or would. Ask first, then use one of the `confirmPast…` operations.
    case occurrenceInPast(day: LocalDay, today: LocalDay)
    /// Nothing is expected on a paused day, so there is nothing to skip.
    case occurrencePaused(originalDay: LocalDay)
    case completionInFuture(Date)
    /// Every occurrence of the series has been used.
    case occurrenceLimitReached(limit: Int)
    /// Complete one occurrence, or stop the series first.
    case cannotCompleteRepeatingTask(taskID: UUID)

    // Older data
    /// This older value is an instant that stands for a local day. Set `CodingUserInfoKey.legacyTimeZone`.
    case legacyTimeZoneRequired(field: String)

    // Found only by `validateForSaving()`
    case weekdaysNotUsed(RecurrenceFrequency)
    case invalidMonthlyPosition(RecurrenceFrequency)
    case foreignOccurrenceRecord(ownerID: UUID)
    case duplicateOccurrenceRecord(originalDay: LocalDay)
    case completionTimeWithoutCompletion(id: UUID)
    case missingCurrency
    case invalidColor(String)
    /// A reminder needs either a time or an offset, not both.
    case invalidReminderTime
    case focusNotRunning(id: UUID)
    case focusNotPaused(id: UUID)
    case focusFinished(id: UUID)
}

/// Priority levels supported for tasks.
public enum Priority: Int, Codable, CaseIterable, Comparable, Sendable {
    case low = 0
    case medium = 1
    case high = 2
    case urgent = 3

    public static func < (lhs: Priority, rhs: Priority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var weight: Double {
        switch self {
        case .low: return 1.0
        case .medium: return 2.0
        case .high: return 3.0
        case .urgent: return 4.0
        }
    }
}

/// Lifecycle status of a task. Archiving is separate: see `TaskItem.archivedAt`.
public enum TaskStatus: String, Codable, CaseIterable, Sendable {
    case todo
    case inProgress
    case completed
}

/// Lifecycle status of a project. Archiving is separate: see `Project.archivedAt`.
public enum ProjectStatus: String, Codable, CaseIterable, Sendable {
    case active
    case onHold
    case completed
}

/// Privacy classification used to guard cloud AI and external integrations.
public enum SensitivityLevel: String, Codable, CaseIterable, Sendable {
    case standard
    case sensitive
}

/// Weekday representation using Foundation weekday values (1 = Sunday ... 7 = Saturday).
public enum Weekday: Int, Codable, CaseIterable, Hashable, Comparable, Sendable {
    case sunday = 1
    case monday = 2
    case tuesday = 3
    case wednesday = 4
    case thursday = 5
    case friday = 6
    case saturday = 7

    public static func < (lhs: Weekday, rhs: Weekday) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Configurable week start day. Default is Monday per product requirements.
public enum WeekStartDay: String, Codable, CaseIterable, Sendable {
    case monday
    case sunday
}

/// Actor responsible for an activity log record.
public enum ActivityActor: String, Codable, Sendable {
    case user
    case automation
    case aiApproved
    case sync
}

/// Source of a scheduled work block.
public enum ScheduleSource: String, Codable, Sendable {
    case manual
    case suggestedApproved
}

/// Distinguishes calendar access providers with differing capabilities.
public enum CalendarProviderKind: String, Codable, Sendable {
    /// Apple EventKit access to calendars configured on the device (including Google calendars synced via iOS/macOS Settings).
    case appleEventKit
    /// Direct Google Calendar API access via independent OAuth.
    case googleOAuth
}

/// Sync state for external calendar events.
public enum CalendarSyncState: String, Codable, Sendable {
    case localOnly
    case synced
    case pendingPush
    case conflict
    case deletedRemotely
}
