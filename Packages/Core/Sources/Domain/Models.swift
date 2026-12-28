import Foundation

/// Value object representing a deadline, intentionally distinct from scheduled work time.
public struct Deadline: Equatable, Hashable, Sendable {
    public enum Due: Equatable, Hashable, Sendable {
        /// Due at an exact instant.
        case moment(Date)
        /// Due by the end of a local day, whichever time zone the user is in.
        case day(LocalDay)
    }

    public var due: Due
    public var isHard: Bool

    public init(due: Due, isHard: Bool = true) {
        self.due = due
        self.isHard = isHard
    }

    /// For an all-day deadline, keeps only the day that `dueDate` falls on in `timeZone`.
    public init(dueDate: Date, isAllDay: Bool = false, isHard: Bool = true, timeZone: TimeZone = .current) {
        self.init(due: isAllDay ? .day(LocalDay(containing: dueDate, in: timeZone)) : .moment(dueDate), isHard: isHard)
    }

    public var isAllDay: Bool {
        if case .day = due { return true }
        return false
    }

    /// Timed deadlines are overdue after their instant; all-day deadlines once their day has ended.
    public func isOverdue(asOf referenceDate: Date, in timeZone: TimeZone = .current) -> Bool {
        switch due {
        case .moment(let date): return date < referenceDate
        case .day(let day): return day < LocalDay(containing: referenceDate, in: timeZone)
        }
    }
}

extension Deadline: Codable {
    private enum CodingKeys: String, CodingKey { case dueDate, dueDay, isAllDay, isHard }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let isHard = try container.decode(Bool.self, forKey: .isHard)
        if let day = try container.decodeIfPresent(LocalDay.self, forKey: .dueDay) {
            self.init(due: .day(day), isHard: isHard)
        } else {
            let date = try container.decode(Date.self, forKey: .dueDate)
            let isAllDay = try container.decode(Bool.self, forKey: .isAllDay)
            self.init(
                due: isAllDay ? .day(LocalDay(containing: date, in: try decoder.legacyTimeZone(for: "dueDate"))) : .moment(date),
                isHard: isHard
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isAllDay, forKey: .isAllDay)
        try container.encode(isHard, forKey: .isHard)
        switch due {
        case .moment(let date): try container.encode(date, forKey: .dueDate)
        case .day(let day): try container.encode(day, forKey: .dueDay)
        }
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
public struct Category: Identifiable, Equatable, Sendable {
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
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.colorHex = colorHex
        self.iconName = iconName
        self.isSystem = isSystem
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        try validate()
    }

    /// Built-in categories. IDs and timestamps are permanent so that relaunching or syncing never duplicates them,
    /// and so that any user edit is newer than the built-in version. Never change an ID below.
    public static let defaultCategories: [Category] = {
        let specs: [(id: String, name: String, colorHex: String, iconName: String)] = [
            ("A0A4E502-3440-45F2-861D-B86425919B5C", "Professional", "#2563EB", "briefcase"),
            ("458B82C9-4723-4243-8A51-8151BCAAFE33", "Research", "#7C3AED", "magnifyingglass"),
            ("C9C9E8AB-D9C7-43D3-9F74-3CF359041AF4", "Personal", "#10B981", "person"),
            ("6C56F306-732C-4A9C-9DC6-C10E5EFCEDB7", "Financial", "#059669", "dollarsign.circle"),
            ("7A442D05-9D8E-4AB8-8CFA-F4AB8AA51F50", "Learning", "#D97706", "book"),
            ("7FB023C1-D213-413E-AB2D-E544BBC5C55D", "Administrative", "#64748B", "folder"),
            ("9C6C3A86-7C6C-4665-9174-A02326DB8015", "Travel", "#0891B2", "airplane"),
            ("7B2A6D7E-AD0E-4970-92EA-A656C15828A6", "Routines", "#EC4899", "repeat"),
            ("D65FBF0F-7764-4E69-AAEB-A8E8B472E0EB", "Household", "#EA580C", "house")
        ]
        let builtInDate = Date(timeIntervalSince1970: 0)
        return specs.enumerated().map { index, spec in
            Category(
                builtInID: UUID(uuidString: spec.id)!,
                name: spec.name,
                colorHex: spec.colorHex,
                iconName: spec.iconName,
                sortOrder: index,
                date: builtInDate
            )
        }
    }()

    private init(builtInID: UUID, name: String, colorHex: String, iconName: String, sortOrder: Int, date: Date) {
        id = builtInID
        self.name = name
        self.colorHex = colorHex
        self.iconName = iconName
        isSystem = true
        self.sortOrder = sortOrder
        createdAt = date
        updatedAt = date
        deletedAt = nil
    }

    public func validate() throws {
        try Validation.title(name)
    }

    /// See `Validation`: stricter than `validate()`. Call it before saving.
    public func validateForSaving() throws {
        try validate()
        try Validation.color(colorHex)
    }
}

extension Category: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, colorHex, iconName, isSystem, sortOrder, createdAt, updatedAt, deletedAt
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            name: container.decode(String.self, forKey: .name),
            colorHex: container.decode(String.self, forKey: .colorHex),
            iconName: container.decode(String.self, forKey: .iconName),
            isSystem: container.decode(Bool.self, forKey: .isSystem),
            sortOrder: container.decode(Int.self, forKey: .sortOrder),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            updatedAt: container.decode(Date.self, forKey: .updatedAt),
            deletedAt: container.decodeIfPresent(Date.self, forKey: .deletedAt)
        )
    }
}

/// Core task entity. Independent tasks and project-associated tasks coexist via optional `projectID`.
/// Ordinary recurring tasks use `recurrenceRule`; dedicated habit/routine tracking uses `Routine`.
public struct TaskItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var notes: String
    public var status: TaskStatus
    public var priority: Priority
    public var categoryID: UUID?
    public var projectID: UUID?
    public var parentTaskID: UUID?
    /// Free-form labels, canonical (see `normalizedTag`): lower case, no `+`. Typed as `+tag` in capture, because
    /// `#` names a project and `@` an area. A tag needs no record of its own and is never created separately:
    /// using it is creating it, and the last task to drop it removes it.
    public var tags: [String]
    /// The day you want to do it. Reserves no time and never makes a task overdue. Independent of the deadline and of
    /// work blocks.
    public var plannedDay: LocalDay?
    public var deadline: Deadline?
    public var estimatedDuration: TimeInterval?
    /// The first schedule. Later ones are in `scheduleChanges`; use `schedule` to find the one for a day.
    public package(set) var recurrenceRule: RecurrenceRule?
    /// First occurrence, in local wall-clock time. Missing only in data from Phase 1; see `startRepeating`.
    public package(set) var recurrenceStart: LocalDateTime?
    /// Schedules after the first one, oldest first.
    public private(set) var scheduleChanges: [ScheduleVersion]
    public private(set) var pauses: [PausePeriod]
    /// Completed, skipped and moved occurrences, identified by their original day.
    public package(set) var exceptions: [RecurrenceException]
    public var attachments: [AttachmentReference]
    public var sensitivity: SensitivityLevel
    public var sortOrder: Int
    public var completedAt: Date?
    /// Set when the task is put away. Independent of `status`, so archiving never implies completion.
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
        tags: [String] = [],
        plannedDay: LocalDay? = nil,
        deadline: Deadline? = nil,
        estimatedDuration: TimeInterval? = nil,
        recurrenceRule: RecurrenceRule? = nil,
        recurrenceStart: LocalDateTime? = nil,
        scheduleChanges: [ScheduleVersion] = [],
        pauses: [PausePeriod] = [],
        exceptions: [RecurrenceException] = [],
        attachments: [AttachmentReference] = [],
        sensitivity: SensitivityLevel = .standard,
        sortOrder: Int = 0,
        completedAt: Date? = nil,
        archivedAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) throws {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes
        self.status = status
        self.priority = priority
        self.categoryID = categoryID
        self.projectID = projectID
        self.parentTaskID = parentTaskID
        self.tags = try Self.normalizedTags(tags)
        self.plannedDay = plannedDay
        self.deadline = deadline
        self.estimatedDuration = estimatedDuration
        self.recurrenceRule = recurrenceRule
        self.recurrenceStart = recurrenceStart
        self.scheduleChanges = scheduleChanges
        self.pauses = pauses
        self.exceptions = exceptions
        self.attachments = attachments
        self.sensitivity = sensitivity
        self.sortOrder = sortOrder
        self.completedAt = completedAt
        self.archivedAt = archivedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        try validate()
    }

    public static let maximumTags = 20
    public static let maximumTagLength = 40

    /// The canonical form of one tag, or nil if it cannot be one: an optional leading `+`, then a letter, then
    /// letters, numbers, `-` or `_`, lower-cased. `+Errands` and `errands` are the same tag; `+3` is not a tag.
    public static func normalizedTag(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("+") { text.removeFirst() }
        let tag = text.lowercased()
        guard !tag.isEmpty, tag.count <= maximumTagLength, tag.first?.isLetter ?? false,
              tag.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        return tag
    }

    /// Canonical tags, in the order given, each once. Throws `DomainError.invalidTag` rather than dropping a tag
    /// the user typed, so a refused save changes nothing instead of silently losing a label.
    public static func normalizedTags(_ raw: [String]) throws -> [String] {
        var seen: Set<String> = [], tags: [String] = []
        for value in raw {
            guard let tag = normalizedTag(value) else { throw DomainError.invalidTag(value) }
            if seen.insert(tag).inserted { tags.append(tag) }
        }
        guard tags.count <= maximumTags else { throw DomainError.invalidTag(tags[maximumTags]) }
        return tags
    }

    public func hasTag(_ raw: String) -> Bool {
        Self.normalizedTag(raw).map(tags.contains) ?? false
    }

    public var isCompleted: Bool { status == .completed }
    public var isArchived: Bool { archivedAt != nil }

    /// Returns true if the deadline has passed and the task is neither completed, archived nor deleted.
    public func isOverdue(asOf referenceDate: Date, in timeZone: TimeZone = .current) -> Bool {
        guard !isCompleted, !isArchived, deletedAt == nil, let deadline else { return false }
        return deadline.isOverdue(asOf: referenceDate, in: timeZone)
    }

    /// Keeps the first completion time if the task was already completed.
    /// Refused while the task repeats: use `completeOccurrence` for one day, or `stopRepeating` first.
    public mutating func complete(at date: Date, today: LocalDay) throws {
        if schedule?.repeats(onOrAfter: today) ?? false {
            throw DomainError.cannotCompleteRepeatingTask(taskID: id)
        }
        completedAt = isCompleted ? completedAt ?? date : date
        status = .completed
        updatedAt = date
    }

    /// Returns the task to active work, which also takes it out of the archive.
    public mutating func reopen(at date: Date) {
        status = .todo
        completedAt = nil
        archivedAt = nil
        updatedAt = date
    }

    /// Puts the task away without changing whether it was completed.
    public mutating func archive(at date: Date) {
        archivedAt = archivedAt ?? date
        updatedAt = date
    }

    public mutating func unarchive(at date: Date) {
        archivedAt = nil
        updatedAt = date
    }

    public func validate() throws {
        try Validation.title(title)
        try Validation.tags(tags)
        try Validation.duration(estimatedDuration)
        try recurrenceRule?.validate()
        try schedule?.validate()
        if schedule == nil, !scheduleChanges.isEmpty || !pauses.isEmpty { throw DomainError.invalidScheduleHistory }
        try exceptions.forEach { try $0.validate() }
        if parentTaskID == id { throw DomainError.selfParent(taskID: id) }
    }

    /// See `Validation`: stricter than `validate()`. Call it before saving.
    public func validateForSaving() throws {
        try validate()
        try recurrenceRule?.validateForSaving()
        if recurrenceRule != nil, recurrenceStart == nil { throw DomainError.missingRecurrenceStart(taskID: id) }
        if completedAt != nil, !isCompleted { throw DomainError.completionTimeWithoutCompletion(id: id) }
        if isCompleted, schedule?.versions.last?.plan != nil { throw DomainError.cannotCompleteRepeatingTask(taskID: id) }
        try validateRecords()
    }
}

extension TaskItem: RepeatingItem {
    public static let entityType = "task"

    /// Nil if the task does not repeat, or has a rule from Phase 1 without a start.
    public var schedule: RecurrenceSchedule? {
        guard let recurrenceRule, let recurrenceStart else { return nil }
        let plan = RecurrencePlan(start: recurrenceStart, rule: recurrenceRule)
        let first = ScheduleVersion(id: id, effectiveFrom: recurrenceStart.day, plan: plan)
        return RecurrenceSchedule(versions: [first] + scheduleChanges, pauses: pauses)
    }

    /// Makes an ordinary task repeat, or gives a rule from Phase 1 its missing start.
    public mutating func startRepeating(_ rule: RecurrenceRule, start: LocalDateTime, at date: Date) throws {
        guard schedule == nil else { throw DomainError.alreadyRepeating(id: id) }
        try rule.validateForSaving()
        if rule.frequency == .custom { throw DomainError.unsupportedCustomRecurrence(key: rule.customRuleKey) }
        if isCompleted { throw DomainError.cannotCompleteRepeatingTask(taskID: id) }
        recurrenceRule = rule
        recurrenceStart = start
        updatedAt = date
    }

    public mutating func updateRecurrence(at date: Date, _ change: (inout RecurrenceState) throws -> Void) throws {
        guard let schedule else {
            throw recurrenceRule == nil ? DomainError.notRepeating(id: id) : .missingRecurrenceStart(taskID: id)
        }
        var state = RecurrenceState(schedule: schedule, records: exceptions, undatedCompletions: [])
        try change(&state)
        store(state.schedule)
        exceptions = state.records
        updatedAt = date
    }

    /// See `Routine.convertLegacyRecurrenceEnd(writtenIn:)`. Does nothing without a `recurrenceStart`, which the
    /// conversion needs.
    public mutating func convertLegacyRecurrenceEnd(writtenIn timeZone: TimeZone) {
        guard var schedule else { return }
        schedule.convertLegacyEnds(writtenIn: timeZone)
        store(schedule)
    }

    private mutating func store(_ schedule: RecurrenceSchedule) {
        recurrenceRule = schedule.versions[0].plan?.rule
        recurrenceStart = schedule.versions[0].plan?.start
        scheduleChanges = Array(schedule.versions.dropFirst())
        pauses = schedule.pauses
    }
}

extension TaskItem: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, notes, status, priority, categoryID, projectID, parentTaskID, tags, plannedDay, deadline,
            estimatedDuration, recurrenceRule, recurrenceStart, scheduleChanges, pauses, exceptions, attachments,
            sensitivity, sortOrder, completedAt, archivedAt, createdAt, updatedAt, deletedAt
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Older payloads spelled archiving as a status, losing whether the task was done. `completedAt` recovers it.
        let legacyArchived = try container.decode(String.self, forKey: .status) == "archived"
        let completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        let updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            title: container.decode(String.self, forKey: .title),
            notes: container.decode(String.self, forKey: .notes),
            status: legacyArchived
                ? (completedAt == nil ? .todo : .completed)
                : container.decode(TaskStatus.self, forKey: .status),
            priority: container.decode(Priority.self, forKey: .priority),
            categoryID: container.decodeIfPresent(UUID.self, forKey: .categoryID),
            projectID: container.decodeIfPresent(UUID.self, forKey: .projectID),
            parentTaskID: container.decodeIfPresent(UUID.self, forKey: .parentTaskID),
            // Absent only in data written before tags existed. Present but unreadable still throws.
            tags: container.decodeIfPresent([String].self, forKey: .tags) ?? [],
            plannedDay: container.decodeIfPresent(LocalDay.self, forKey: .plannedDay),
            deadline: container.decodeIfPresent(Deadline.self, forKey: .deadline),
            estimatedDuration: container.decodeIfPresent(TimeInterval.self, forKey: .estimatedDuration),
            recurrenceRule: container.decodeIfPresent(RecurrenceRule.self, forKey: .recurrenceRule),
            recurrenceStart: container.decodeIfPresent(LocalDateTime.self, forKey: .recurrenceStart),
            scheduleChanges: container.decodeIfPresent([ScheduleVersion].self, forKey: .scheduleChanges) ?? [],
            pauses: container.decodeIfPresent([PausePeriod].self, forKey: .pauses) ?? [],
            exceptions: container.decodeIfPresent([RecurrenceException].self, forKey: .exceptions) ?? [],
            attachments: container.decode([AttachmentReference].self, forKey: .attachments),
            sensitivity: container.decode(SensitivityLevel.self, forKey: .sensitivity),
            sortOrder: container.decode(Int.self, forKey: .sortOrder),
            completedAt: completedAt,
            archivedAt: container.decodeIfPresent(Date.self, forKey: .archivedAt) ?? (legacyArchived ? updatedAt : nil),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            updatedAt: updatedAt,
            deletedAt: container.decodeIfPresent(Date.self, forKey: .deletedAt)
        )
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(notes, forKey: .notes)
        try container.encode(status, forKey: .status)
        try container.encode(priority, forKey: .priority)
        try container.encodeIfPresent(categoryID, forKey: .categoryID)
        try container.encodeIfPresent(projectID, forKey: .projectID)
        try container.encodeIfPresent(parentTaskID, forKey: .parentTaskID)
        // Omitted when empty, so an untagged task keeps the exact bytes it had before tags.
        if !tags.isEmpty { try container.encode(tags, forKey: .tags) }
        try container.encodeIfPresent(plannedDay, forKey: .plannedDay)
        try container.encodeIfPresent(deadline, forKey: .deadline)
        try container.encodeIfPresent(estimatedDuration, forKey: .estimatedDuration)
        try container.encodeIfPresent(recurrenceRule, forKey: .recurrenceRule)
        try container.encodeIfPresent(recurrenceStart, forKey: .recurrenceStart)
        if !scheduleChanges.isEmpty { try container.encode(scheduleChanges, forKey: .scheduleChanges) }
        if !pauses.isEmpty { try container.encode(pauses, forKey: .pauses) }
        try container.encode(exceptions, forKey: .exceptions)
        try container.encode(attachments, forKey: .attachments)
        try container.encode(sensitivity, forKey: .sensitivity)
        try container.encode(sortOrder, forKey: .sortOrder)
        try container.encodeIfPresent(completedAt, forKey: .completedAt)
        try container.encodeIfPresent(archivedAt, forKey: .archivedAt)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(deletedAt, forKey: .deletedAt)
    }
}

/// Directed dependency indicating `taskID` depends on `dependsOnTaskID` (finish-to-start).
public struct TaskDependency: Identifiable, Equatable, Hashable, Sendable {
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
        self.id = id
        self.taskID = taskID
        self.dependsOnTaskID = dependsOnTaskID
        self.createdAt = createdAt
        try validate()
    }

    public func validate() throws {
        if taskID == dependsOnTaskID { throw DomainError.selfDependency(taskID: taskID) }
    }
}

extension TaskDependency: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, taskID, dependsOnTaskID, createdAt
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            taskID: container.decode(UUID.self, forKey: .taskID),
            dependsOnTaskID: container.decode(UUID.self, forKey: .dependsOnTaskID),
            createdAt: container.decode(Date.self, forKey: .createdAt)
        )
    }
}

/// Local scheduled work block for executing a task or project work. Distinct from `Deadline` and external `CalendarEvent`.
public struct ScheduledWorkBlock: Identifiable, Equatable, Sendable {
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
        self.id = id
        self.taskID = taskID
        self.projectID = projectID
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.startDate = startDate
        self.endDate = endDate
        self.linkedCalendarEventID = linkedCalendarEventID
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        try validate()
    }

    public var duration: TimeInterval {
        endDate.timeIntervalSince(startDate)
    }

    /// Throws if the block was edited into an invalid state.
    public func interval() throws -> DateInterval {
        try validate()
        return DateInterval(start: startDate, end: endDate)
    }

    public func validate() throws {
        try Validation.title(title)
        guard endDate > startDate else { throw DomainError.invalidDateRange(start: startDate, end: endDate) }
    }
}

extension ScheduledWorkBlock: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, taskID, projectID, title, startDate, endDate, linkedCalendarEventID, source, createdAt,
            updatedAt, deletedAt
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            taskID: container.decodeIfPresent(UUID.self, forKey: .taskID),
            projectID: container.decodeIfPresent(UUID.self, forKey: .projectID),
            title: container.decode(String.self, forKey: .title),
            startDate: container.decode(Date.self, forKey: .startDate),
            endDate: container.decode(Date.self, forKey: .endDate),
            linkedCalendarEventID: container.decodeIfPresent(UUID.self, forKey: .linkedCalendarEventID),
            source: container.decode(ScheduleSource.self, forKey: .source),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            updatedAt: container.decode(Date.self, forKey: .updatedAt),
            deletedAt: container.decodeIfPresent(Date.self, forKey: .deletedAt)
        )
    }
}

/// Minimal representation of an external calendar event used by the scheduling engine.
public struct CalendarEventSnapshot: Identifiable, Equatable, Sendable {
    public enum Timing: Equatable, Hashable, Sendable {
        case timed(start: Date, end: Date)
        /// Whole local days, both included. The same days wherever the user is.
        case allDay(first: LocalDay, last: LocalDay)
    }

    public let id: UUID
    public var calendarSourceID: UUID
    public var provider: CalendarProviderKind
    public var externalEventID: String?
    public var title: String
    public var timing: Timing
    public var isBusy: Bool
    public var syncState: CalendarSyncState

    public init(
        id: UUID = UUID(),
        calendarSourceID: UUID,
        provider: CalendarProviderKind,
        externalEventID: String? = nil,
        title: String,
        timing: Timing,
        isBusy: Bool = true,
        syncState: CalendarSyncState = .synced
    ) throws {
        self.id = id
        self.calendarSourceID = calendarSourceID
        self.provider = provider
        self.externalEventID = externalEventID
        self.title = title
        self.timing = timing
        self.isBusy = isBusy
        self.syncState = syncState
        try validate()
    }

    /// An event with a start and end time.
    public init(
        id: UUID = UUID(),
        calendarSourceID: UUID,
        provider: CalendarProviderKind,
        externalEventID: String? = nil,
        title: String,
        startDate: Date,
        endDate: Date,
        isBusy: Bool = true,
        syncState: CalendarSyncState = .synced
    ) throws {
        try self.init(
            id: id, calendarSourceID: calendarSourceID, provider: provider, externalEventID: externalEventID, title: title,
            timing: .timed(start: startDate, end: endDate), isBusy: isBusy, syncState: syncState
        )
    }

    public var isAllDay: Bool {
        if case .allDay = timing { return true }
        return false
    }

    /// The time the event takes up for someone in `timeZone`. Throws if the event was edited into an invalid state.
    public func interval(in timeZone: TimeZone) throws -> DateInterval {
        try validate()
        switch timing {
        case .timed(let start, let end): return DateInterval(start: start, end: end)
        case .allDay(let first, let last):
            return DateInterval(start: first.start(in: timeZone), end: last.adding(days: 1).start(in: timeZone))
        }
    }

    public func validate() throws {
        switch timing {
        case .timed(let start, let end):
            // `end >= start` would accept a date that is not a number.
            guard end.timeIntervalSince(start) >= 0 else { throw DomainError.invalidDateRange(start: start, end: end) }
        case .allDay(let first, let last):
            guard last >= first else { throw DomainError.invalidDayRange(first: first, last: last) }
        }
    }
}

extension CalendarEventSnapshot: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, calendarSourceID, provider, externalEventID, title, startDate, endDate, firstDay, lastDay, isAllDay,
            isBusy, syncState
    }

    /// Decodes through the validating initializer, so stored or imported data obeys the same rules as user input.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let timing: Timing
        if let first = try container.decodeIfPresent(LocalDay.self, forKey: .firstDay) {
            timing = .allDay(first: first, last: try container.decode(LocalDay.self, forKey: .lastDay))
        } else {
            let start = try container.decode(Date.self, forKey: .startDate)
            let end = try container.decode(Date.self, forKey: .endDate)
            if try container.decode(Bool.self, forKey: .isAllDay) {
                timing = Self.allDay(from: start, to: end, writtenIn: try decoder.legacyTimeZone(for: "startDate"))
            } else {
                timing = .timed(start: start, end: end)
            }
        }
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            calendarSourceID: container.decode(UUID.self, forKey: .calendarSourceID),
            provider: container.decode(CalendarProviderKind.self, forKey: .provider),
            externalEventID: container.decodeIfPresent(String.self, forKey: .externalEventID),
            title: container.decode(String.self, forKey: .title),
            timing: timing,
            isBusy: container.decode(Bool.self, forKey: .isBusy),
            syncState: container.decode(CalendarSyncState.self, forKey: .syncState)
        )
    }

    /// Reads older all-day events. An end at the start of a day excludes that day, as calendars commonly store it.
    private static func allDay(from start: Date, to end: Date, writtenIn timeZone: TimeZone) -> Timing {
        let first = LocalDay(containing: start, in: timeZone)
        var last = LocalDay(containing: end, in: timeZone)
        if last > first, last.start(in: timeZone) == end { last = last.adding(days: -1) }
        return .allDay(first: first, last: last)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(calendarSourceID, forKey: .calendarSourceID)
        try container.encode(provider, forKey: .provider)
        try container.encodeIfPresent(externalEventID, forKey: .externalEventID)
        try container.encode(title, forKey: .title)
        try container.encode(isAllDay, forKey: .isAllDay)
        switch timing {
        case .timed(let start, let end):
            try container.encode(start, forKey: .startDate)
            try container.encode(end, forKey: .endDate)
        case .allDay(let first, let last):
            try container.encode(first, forKey: .firstDay)
            try container.encode(last, forKey: .lastDay)
        }
        try container.encode(isBusy, forKey: .isBusy)
        try container.encode(syncState, forKey: .syncState)
    }
}

/// Target type for a `Reminder`.
public enum ReminderTargetType: String, Codable, Sendable {
    case task
    case routine
    case deadline
    case calendarEvent
    /// An event that was made in the app.
    case workBlock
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
    ) throws {
        self.id = id
        self.targetType = targetType
        self.targetID = targetID
        self.triggerDate = triggerDate
        self.relativeOffset = relativeOffset
        self.isEnabled = isEnabled
        self.notificationIdentifier = notificationIdentifier
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        try validateForSaving()
    }

    /// Decoding does not call this, because earlier versions accepted a reminder without any time.
    public func validateForSaving() throws {
        guard (triggerDate == nil) != (relativeOffset == nil), relativeOffset?.isFinite ?? true else {
            throw DomainError.invalidReminderTime
        }
    }
}
