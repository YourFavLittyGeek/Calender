import Foundation
import Domain
import Application
import GRDB

/// How a record is written: its content as JSON.
enum RecordBody {
    static func encode(_ record: Application.Record) throws -> String {
        let encoder = JSONEncoder()
        // Always the same text for the same content.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = switch record {
        case .category(let value): try encoder.encode(value)
        case .task(let value): try encoder.encode(value)
        case .dependency(let value): try encoder.encode(value)
        case .project(let value): try encoder.encode(value)
        case .milestone(let value): try encoder.encode(value)
        case .routine(let value): try encoder.encode(value)
        case .workBlock(let value): try encoder.encode(value)
        case .event(let value): try encoder.encode(value)
        case .workingHours(let value): try encoder.encode(value)
        case .reminder(let value): try encoder.encode(value)
        case .focusSession(let value): try encoder.encode(value)
        case .trashEntry(let value): try encoder.encode(value)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Reads through the validating initializers of Domain.
    static func decode(_ body: String, _ id: RecordID, with decoder: JSONDecoder = JSONDecoder()) throws -> Application.Record {
        do {
            let value = try decoder.decode(id.kind.type, from: Data(body.utf8))
            if value.recordID == id { return value.record }
        } catch {}
        throw StorageError.unreadableRecord(id)
    }
}

extension Application.Record.Kind {
    var type: any (Storable & Decodable).Type {
        switch self {
        case .category: Domain.Category.self
        case .task: TaskItem.self
        case .dependency: TaskDependency.self
        case .project: Project.self
        case .milestone: Milestone.self
        case .routine: Routine.self
        case .workBlock: ScheduledWorkBlock.self
        case .event: CalendarEventSnapshot.self
        case .workingHours: WorkingHoursRule.self
        case .reminder: Reminder.self
        case .focusSession: FocusSession.self
        case .trashEntry: TrashEntry.self
        }
    }
}

/// The values that lists filter and sort by. `StoredQuery` must agree with `RecordQuery.position(of:)`.
struct RecordColumns {
    var place = Place.current
    var position: Double
    var status: String?
    var categoryID: UUID?
    var projectID: UUID?
    var taskID: UUID?
    var otherID: UUID?
    var plannedDay: String?
    var startsAt: Double?
    var endsAt: Double?

    static let names = "place, position, status, categoryID, projectID, taskID, otherID, plannedDay, startsAt, endsAt"
    var arguments: StatementArguments {
        [place.number, position, status, categoryID?.uuidString, projectID?.uuidString, taskID?.uuidString,
         otherID?.uuidString, plannedDay, startsAt, endsAt]
    }

    init(_ record: Application.Record) throws {
        func seconds(_ date: Date) -> Double { date.timeIntervalSinceReferenceDate }
        place = Place(archivedAt: nil, deletedAt: record.deletedAt)
        switch record {
        case .category(let value): position = Double(value.sortOrder)
        case .task(let value):
            place = Place(archivedAt: value.archivedAt, deletedAt: value.deletedAt)
            position = Double(value.sortOrder)
            status = value.status.rawValue
            (categoryID, projectID, taskID) = (value.categoryID, value.projectID, value.parentTaskID)
            plannedDay = value.plannedDay?.description
            startsAt = value.mattersFrom.map(seconds)
            endsAt = value.isCompleted ? value.completedAt.map(seconds) : nil
        case .dependency(let value):
            position = seconds(value.createdAt)
            (taskID, otherID) = (value.taskID, value.dependsOnTaskID)
        case .project(let value):
            place = Place(archivedAt: value.archivedAt, deletedAt: value.deletedAt)
            position = seconds(value.createdAt)
        case .milestone(let value):
            position = Double(value.sortOrder)
            projectID = value.projectID
        case .routine(let value): position = seconds(value.createdAt)
        case .workBlock(let value):
            let interval = try value.interval()
            position = seconds(interval.start)
            (taskID, projectID) = (value.taskID, value.projectID)
            (startsAt, endsAt) = (seconds(interval.start), seconds(interval.end))
        case .event(let value):
            // The days of an all-day event begin at different moments around the world, at most a day from these.
            let interval = try value.interval(in: .gmt), margin: Double = value.isAllDay ? 86_400 : 0
            position = seconds(interval.start)
            (startsAt, endsAt) = (seconds(interval.start) - margin, seconds(interval.end) + margin)
        case .workingHours(let value): position = Double(value.weekday.rawValue)
        case .reminder(let value):
            position = seconds(value.createdAt)
            taskID = value.targetID
        case .focusSession(let value):
            position = seconds(value.startedAt)
            taskID = value.taskID
            status = value.isActive ? "active" : "finished"
        case .trashEntry(let value): position = -seconds(value.deletedAt)
        }
    }
}

extension Place {
    var number: Int {
        switch self {
        case .current: 0
        case .archive: 1
        case .trash: 2
        }
    }
}

/// A `RecordQuery` as SQL.
struct StoredQuery {
    let kind: Application.Record.Kind
    private(set) var conditions: [String] = []
    private(set) var arguments = StatementArguments()
    /// SQLite chooses by itself if this is nil. Set where it would rather read every record of the kind in order.
    private(set) var index: String?
    /// The columns cannot decide alone: `RecordQuery.position(of:)` filters and sorts what they find.
    private(set) var needsCheck = false

    init(_ query: RecordQuery) {
        func seconds(_ date: Date) -> Double { date.timeIntervalSinceReferenceDate }
        switch query {
        case .tasks(let filter):
            kind = .task
            add("place = ?", [filter.place.number])
            if filter.statuses.count < TaskStatus.allCases.count {
                let marks = filter.statuses.map { _ in "?" }.joined(separator: ", ")
                add("status IN (\(marks))", StatementArguments(filter.statuses.map(\.rawValue)))
            }
            add("categoryID", filter.category)
            add("projectID", filter.project)
            add("taskID", filter.parent)
            if case .toAny = filter.parent { index = "record_task" }
            if let days = filter.plannedDays {
                add("plannedDay BETWEEN ? AND ?", [days.lowerBound.description, days.upperBound.description])
            }
            // Every wanted tag, via the table step 3 built. Sorted so the same filter always makes the same SQL.
            for tag in filter.tags.sorted() {
                add("EXISTS (SELECT 1 FROM taskTag WHERE taskTag.taskID = record.id AND taskTag.tag = ?)", [tag])
            }
        case .openTasks(let date):
            (kind, conditions, arguments, index) = (.task, ["place = 0", "startsAt < ?"], [seconds(date)], "record_time")
        case .tasksCompleted(let range):
            (kind, conditions, index) = (.task, ["place = 0", "endsAt >= ? AND endsAt < ?"], "record_completed")
            arguments = [seconds(range.start), seconds(range.end)]
        case .tasksWithIDs(let ids):
            // The one of the primary key.
            (kind, conditions, index) = (.task, ["place <> 2", "id IN \(Self.list)"], "sqlite_autoindex_record_1")
            arguments = [Self.text(ids)]
        case .projects(let place): (kind, conditions, arguments) = (.project, ["place = ?"], [place.number])
        case .milestones(let projectID):
            (kind, conditions, arguments) = (.milestone, ["place = 0", "projectID = ?"], [projectID.uuidString])
        case .routines(let place): (kind, conditions, arguments) = (.routine, ["place = ?"], [place.number])
        case .categories(let place): (kind, conditions, arguments) = (.category, ["place = ?"], [place.number])
        case .dependencies(let taskID):
            (kind, conditions) = (.dependency, ["(taskID = ? OR otherID = ?)"])
            arguments = [taskID.uuidString, taskID.uuidString]
        case .dependenciesOf(let ids):
            (kind, conditions, arguments, index) = (.dependency, ["taskID IN \(Self.list)"], [Self.text(ids)], "record_task")
        case .allDependencies: kind = .dependency
        case .workBlocks(let range):
            (kind, conditions) = (.workBlock, ["place = 0", "startsAt < ? AND endsAt > ?"])
            arguments = [seconds(range.end), seconds(range.start)]
        case .workBlocksOfTask(let taskID):
            (kind, conditions, arguments) = (.workBlock, ["place = 0", "taskID = ?"], [taskID.uuidString])
        case .workBlocksOfTasks(let ids):
            (kind, conditions, index) = (.workBlock, ["place = 0", "taskID IN \(Self.list)"], "record_task")
            arguments = [Self.text(ids)]
        case .workBlocksOfProject(let projectID):
            (kind, conditions, arguments) = (.workBlock, ["place = 0", "projectID = ?"], [projectID.uuidString])
        case .events(let range, _):
            (kind, needsCheck) = (.event, true)
            conditions = ["startsAt < ? AND endsAt > ?"]
            arguments = [seconds(range.end), seconds(range.start)]
        case .workingHours: kind = .workingHours
        case .reminders(let targetID): (kind, conditions, arguments) = (.reminder, ["taskID = ?"], [targetID.uuidString])
        case .allReminders: kind = .reminder
        case .trash: kind = .trashEntry
        case .focusSessions(let taskID): (kind, conditions, arguments) = (.focusSession, ["taskID = ?"], [taskID.uuidString])
        case .activeFocusSessions: (kind, conditions) = (.focusSession, ["status = 'active'"])
        }
    }

    /// One argument for any number of identifiers.
    private static let list = "(SELECT value FROM json_each(?))"
    private static func text(_ ids: Set<UUID>) -> String { "[" + ids.map { "\"\($0.uuidString)\"" }.joined(separator: ",") + "]" }

    /// The table to read from.
    var source: String { index.map { "record INDEXED BY \($0)" } ?? "record" }

    private mutating func add(_ condition: String, _ values: StatementArguments) {
        conditions.append(condition)
        arguments += values
    }

    private mutating func add(_ column: String, _ link: TaskFilter.Link) {
        switch link {
        case .any: break
        case .none: conditions.append("\(column) IS NULL")
        case .to(let id): add("\(column) = ?", [id.uuidString])
        case .toAny(let ids): add("\(column) IN \(Self.list)", [Self.text(ids)])
        }
    }
}
