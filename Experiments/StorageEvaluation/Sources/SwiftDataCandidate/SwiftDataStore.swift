#if canImport(SwiftData)
import Foundation
import Domain
import EvalSupport
import SwiftData

typealias CategoryRecord = SchemaV3.CategoryRecord
typealias ProjectRecord = SchemaV3.ProjectRecord
typealias TaskRecord = SchemaV3.TaskRecord
typealias DependencyRecord = SchemaV3.DependencyRecord
typealias RoutineRecord = SchemaV3.RoutineRecord
typealias OccurrenceRecord = SchemaV3.OccurrenceRecord

/// Each unit of work uses its own context, which is dropped if anything throws. Autosave is off.
public final class SwiftDataStore: EvaluationStore {
    public static let name = "SwiftData"
    public static let databaseFile = "store.sqlite"
    private let container: ModelContainer

    public init(directory: URL, options: StoreOptions) throws {
        MigrationPlan.legacyTimeZone = options.legacyTimeZone
        let schema = Schema(versionedSchema: SchemaV3.self)
        container = try ModelContainer(for: schema, migrationPlan: MigrationPlan.self, configurations: [Self.configuration(schema, directory)])
    }

    private static func configuration(_ schema: Schema, _ directory: URL) -> ModelConfiguration {
        ModelConfiguration(schema: schema, url: directory.appendingPathComponent(databaseFile), cloudKitDatabase: .none)
    }

    private func newContext() -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    // MARK: Reading

    /// Loads the linked records that `domain()` reads in batches, rather than one at a time.
    private static let linkedToTask: [PartialKeyPath<TaskRecord>] = [\.category, \.project, \.parent]

    private func fetchTask(_ id: UUID, in context: ModelContext) throws -> TaskRecord? {
        var descriptor = FetchDescriptor<TaskRecord>(predicate: #Predicate { $0.uuid == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    public func task(_ id: UUID) throws -> Versioned<TaskItem>? {
        let context = newContext()
        return try fetchTask(id, in: context).map { Versioned(try $0.domain(), version: $0.version) }
    }

    public func today(endOfDay: Date, day: LocalDay) throws -> [TaskItem] {
        let done = "completed", dayText = day.description, noDate = Date.distantFuture, noDay = "9999-12-31"
        let predicate = #Predicate<TaskRecord> { task in
            task.status != done && task.archivedAt == nil && task.deletedAt == nil
                && (task.priority >= 2 || (task.deadlineAt ?? noDate) < endOfDay || (task.deadlineDay ?? noDay) <= dayText)
        }
        var descriptor = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\TaskRecord.priority, order: .reverse), SortDescriptor(\TaskRecord.sortOrder)])
        descriptor.relationshipKeyPathsForPrefetching = Self.linkedToTask
        return try newContext().fetch(descriptor).map { try $0.domain() }
    }

    public func filter(categoryID: UUID, minimumPriority: Priority, status: TaskStatus, limit: Int) throws -> [TaskItem] {
        let priority = minimumPriority.rawValue, statusText = status.rawValue
        let predicate = #Predicate<TaskRecord> { task in
            task.category?.uuid == categoryID && task.status == statusText && task.priority >= priority && task.deletedAt == nil
        }
        var descriptor = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\TaskRecord.sortOrder)])
        descriptor.fetchLimit = limit
        descriptor.relationshipKeyPathsForPrefetching = Self.linkedToTask
        return try newContext().fetch(descriptor).map { try $0.domain() }
    }

    public func projectTree(_ id: UUID) throws -> ProjectTree {
        let context = newContext()
        guard let project = try context.fetch(FetchDescriptor<ProjectRecord>(predicate: #Predicate { $0.uuid == id })).first else {
            throw StoreError.notFound(id)
        }
        var taskDescriptor = FetchDescriptor<TaskRecord>(predicate: #Predicate { $0.project?.uuid == id }, sortBy: [SortDescriptor(\.sortOrder)])
        taskDescriptor.relationshipKeyPathsForPrefetching = Self.linkedToTask
        let tasks = try context.fetch(taskDescriptor)
        var dependencyDescriptor = FetchDescriptor<DependencyRecord>(predicate: #Predicate { $0.task?.project?.uuid == id })
        dependencyDescriptor.relationshipKeyPathsForPrefetching = [\.task, \.dependsOn]
        let dependencies = try context.fetch(dependencyDescriptor)
        return ProjectTree(project: try project.domain(), tasks: try tasks.map { try $0.domain() }, dependencies: try dependencies.map { try $0.domain() })
    }

    public func search(_ query: String, mode: SearchMode, limit: Int?) throws -> [TaskItem]? {
        let predicate: Predicate<TaskRecord>
        switch mode {
        case .baseline:
            predicate = #Predicate { $0.title.localizedStandardContains(query) || $0.notes.localizedStandardContains(query) }
        case .folded:
            let folded = SearchText.fold(query)
            predicate = #Predicate { $0.searchText.contains(folded) }
        case .indexed:
            return nil
        }
        var descriptor = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\TaskRecord.sortOrder)])
        descriptor.fetchLimit = limit
        descriptor.relationshipKeyPathsForPrefetching = Self.linkedToTask
        return try newContext().fetch(descriptor).map { try $0.domain() }
    }

    // MARK: Writing

    /// The version is compared after reading. The framework has no way to make that comparison part of the save.
    @discardableResult
    public func update(_ task: TaskItem, expecting version: Int64) throws -> Int64 {
        try task.validate()
        let context = newContext()
        guard let record = try fetchTask(task.id, in: context) else { throw StoreError.notFound(task.id) }
        guard record.version == version else { throw StoreError.conflict(id: task.id, expected: version, found: record.version) }
        try Failpoint.hit("before-write")
        try record.apply(task)
        if record.category?.uuid != task.categoryID { record.category = try findCategory(task.categoryID, in: context) }
        if record.project?.uuid != task.projectID { record.project = try findProject(task.projectID, in: context) }
        if record.parent?.uuid != task.parentTaskID { record.parent = try task.parentTaskID.flatMap { try fetchTask($0, in: context) } }
        record.version = version + 1
        try replaceOccurrences(of: record, with: task.exceptions, in: context)
        try context.save()
        return version + 1
    }

    private func findCategory(_ id: UUID?, in context: ModelContext) throws -> CategoryRecord? {
        guard let id else { return nil }
        return try context.fetch(FetchDescriptor<CategoryRecord>(predicate: #Predicate { $0.uuid == id })).first
    }

    private func findProject(_ id: UUID?, in context: ModelContext) throws -> ProjectRecord? {
        guard let id else { return nil }
        return try context.fetch(FetchDescriptor<ProjectRecord>(predicate: #Predicate { $0.uuid == id })).first
    }

    /// Changes records in place. Deleting and inserting the same occurrence in one save would break its unique key.
    private func replaceOccurrences(of record: TaskRecord, with values: [RecurrenceException], in context: ModelContext) throws {
        if values.isEmpty && record.recurrenceRule == nil { return }
        var existing = Dictionary(uniqueKeysWithValues: record.occurrences.map { ($0.originalDay, $0) })
        for value in values {
            if let current = existing.removeValue(forKey: value.originalDay.description) {
                current.uuid = value.id; current.kind = value.kind.rawValue
                current.overrideStart = value.overrideStart.map(Stored.text); current.completedAt = value.completedAt; current.note = value.note
            } else {
                let added = OccurrenceRecord(value)
                context.insert(added)
                added.task = record
            }
        }
        for removed in existing.values { context.delete(removed) }
    }

    public func setParent(_ parentID: UUID?, of taskID: UUID, expecting version: Int64) throws {
        let context = newContext()
        guard let record = try fetchTask(taskID, in: context) else { throw StoreError.notFound(taskID) }
        guard record.version == version else { throw StoreError.conflict(id: taskID, expected: version, found: record.version) }
        let parent = try parentID.flatMap { try fetchTask($0, in: context) }
        var ancestor = parent
        while let current = ancestor {
            if current.uuid == taskID { throw DomainError.parentCycle(taskID: taskID, parentID: current.uuid) }
            ancestor = current.parent
        }
        try Failpoint.hit("before-write")
        record.parent = parent
        record.version += 1
        try context.save()
    }

    private func changeTree(root: UUID, _ change: (inout TaskItem) -> Bool) throws -> Int {
        let context = newContext()
        guard let record = try fetchTask(root, in: context) else { throw StoreError.notFound(root) }
        var level = [record], changed = 0
        while !level.isEmpty {
            for record in level {
                var item = try record.domain()
                guard change(&item) else { continue }
                try Failpoint.hit("completeTree")
                try record.apply(item)
                record.version += 1
                changed += 1
            }
            level = level.flatMap(\.children)
        }
        try context.save()
        return changed
    }

    @discardableResult
    public func completeTree(root: UUID, at date: Date) throws -> Int {
        try changeTree(root: root) { task in
            if task.isCompleted { return false }
            task.complete(at: date)
            return true
        }
    }

    public func reopenTree(root: UUID, at date: Date) throws {
        _ = try changeTree(root: root) { $0.reopen(at: date); return true }
    }

    public func writeGeneration(_ generation: Int, project: UUID) throws {
        let context = newContext(), text = "gen \(generation)"
        guard let record = try findProject(project, in: context) else { throw StoreError.notFound(project) }
        record.summary = text
        record.version += 1
        for task in record.tasks {
            task.notes = text
            task.searchText = SearchText.stored(title: task.title, notes: text)
            task.version += 1
        }
        try context.save()
    }

    public func readGenerations(project: UUID) throws -> Set<String> {
        guard let record = try findProject(project, in: newContext()) else { throw StoreError.notFound(project) }
        return Set(record.tasks.map(\.notes)).union([record.summary])
    }

    // MARK: Archive

    public func importArchive(_ archive: Archive) throws {
        let archive = archive.canonical(), context = newContext()
        var categories: [UUID: CategoryRecord] = [:], projects: [UUID: ProjectRecord] = [:]
        var tasks: [UUID: TaskRecord] = [:], routines: [UUID: RoutineRecord] = [:]
        for item in archive.categories {
            let record = CategoryRecord(item); context.insert(record); categories[item.id] = record
        }
        for item in archive.projects {
            let record = try ProjectRecord(item); context.insert(record); projects[item.id] = record
            record.category = item.categoryID.flatMap { categories[$0] }
        }
        for item in archive.tasks {
            try Failpoint.hit("import")
            let record = try TaskRecord(item); context.insert(record); tasks[item.id] = record
            record.category = item.categoryID.flatMap { categories[$0] }
            record.project = item.projectID.flatMap { projects[$0] }
        }
        for item in archive.tasks {
            if let parent = item.parentTaskID { tasks[item.id]?.parent = tasks[parent] }
        }
        for item in archive.dependencies {
            let record = DependencyRecord(item); context.insert(record)
            record.task = tasks[item.taskID]; record.dependsOn = tasks[item.dependsOnTaskID]
        }
        for item in archive.routines {
            let record = try RoutineRecord(item); context.insert(record); routines[item.id] = record
            record.category = item.categoryID.flatMap { categories[$0] }
        }
        for item in archive.occurrences {
            let record = OccurrenceRecord(item); context.insert(record)
            if let task = tasks[item.ownerID] { record.task = task } else { record.routine = routines[item.ownerID] }
        }
        try context.save()
    }

    public func exportArchive() throws -> Archive {
        let context = newContext()
        var archive = Archive()
        archive.categories = try context.fetch(FetchDescriptor<CategoryRecord>()).map { try $0.domain() }
        archive.projects = try context.fetch(FetchDescriptor<ProjectRecord>()).map { try $0.domain() }
        archive.tasks = try context.fetch(FetchDescriptor<TaskRecord>()).map { try $0.domain(includingOccurrences: false) }
        archive.dependencies = try context.fetch(FetchDescriptor<DependencyRecord>()).map { try $0.domain() }
        archive.routines = try context.fetch(FetchDescriptor<RoutineRecord>()).map { try $0.domain() }
        archive.occurrences = try context.fetch(FetchDescriptor<OccurrenceRecord>()).map { try $0.domain() }
        return archive.canonical()
    }

    public func onlineBackup(to directory: URL) throws -> Bool { false }

    // MARK: Probes

    public func deleteThenRollBack(root: UUID, unrelated: UUID) throws {
        let context = newContext()
        guard let record = try fetchTask(root, in: context) else { throw StoreError.notFound(root) }
        context.delete(record)
        _ = try context.fetch(FetchDescriptor<TaskRecord>(predicate: #Predicate { $0.parent?.uuid == root })).count
        context.rollback()
        guard let other = try fetchTask(unrelated, in: context) else { throw StoreError.notFound(unrelated) }
        other.notes = "unrelated change"
        other.searchText = SearchText.stored(title: other.title, notes: other.notes)
        try context.save()
    }

    public static func probeConstraints(directory: URL, report: (String, String) -> Void) throws {
        let store = try SwiftDataStore(directory: directory, options: StoreOptions())
        let archive = try store.exportArchive()
        let first = archive.tasks[0], second = archive.tasks[1], dependency = archive.dependencies[0], record = archive.occurrences[0]
        func attempt(_ rule: String, _ body: (ModelContext) throws -> Void) throws {
            let before = try store.exportArchive()
            do {
                let context = store.newContext()
                try body(context)
                try context.save()
                let after = try store.exportArchive()
                if after == before { report(rule, "ignored") }
                else if after.recordCount == before.recordCount { report(rule, "ACCEPTED, record count unchanged") }
                else { report(rule, "ACCEPTED, \(after.recordCount - before.recordCount) records") }
            } catch { report(rule, "rejected: \(error)") }
        }
        try attempt("Second record for one occurrence") { context in
            var copy = record; copy = RecurrenceException(ownerID: record.ownerID, originalDay: record.originalDay, kind: .skipped, note: "second")
            context.insert(OccurrenceRecord(copy))
        }
        try attempt("Duplicate dependency") { context in
            context.insert(DependencyRecord(try TaskDependency(taskID: dependency.taskID, dependsOnTaskID: dependency.dependsOnTaskID)))
        }
        try attempt("Blank task title") { context in try store.fetchTask(first.id, in: context)?.title = " " }
        try attempt("Task as its own parent") { context in
            let task = try store.fetchTask(second.id, in: context)
            task?.parent = task
        }
        try attempt("Duplicate task identifier") { context in
            let copy = try TaskRecord(second)
            copy.uuid = first.id
            context.insert(copy)
        }
        report("Task in a missing project", "cannot be expressed: links are object references")
        report("Task under a missing parent", "cannot be expressed: links are object references")
        try attempt("Parent cycle across two tasks") { context in
            let a = try store.fetchTask(archive.tasks[2].id, in: context), b = try store.fetchTask(archive.tasks[3].id, in: context)
            a?.parent = b
            b?.parent = a
        }
        try attempt("Deleting a project that has tasks") { context in
            if let project = try context.fetch(FetchDescriptor<ProjectRecord>()).first(where: { !$0.tasks.isEmpty }) { context.delete(project) }
        }
    }

    public static func createVersion1(directory: URL, archive: Archive, rawExceptions: [UUID: String], rawDeadlines: [UUID: String]) throws {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let container = try ModelContainer(for: schema, configurations: [configuration(schema, directory)])
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let records = archive.canonical().occurrencesByOwner()
        var categories: [UUID: SchemaV1.CategoryRecord] = [:], projects: [UUID: SchemaV1.ProjectRecord] = [:], tasks: [UUID: SchemaV1.TaskRecord] = [:]
        for item in archive.categories {
            let record = SchemaV1.CategoryRecord(item); context.insert(record); categories[item.id] = record
        }
        for item in archive.projects {
            let record = try SchemaV1.ProjectRecord(item); context.insert(record); projects[item.id] = record
            record.category = item.categoryID.flatMap { categories[$0] }
        }
        for item in archive.tasks {
            let record = try SchemaV1.TaskRecord(item); context.insert(record); tasks[item.id] = record
            record.category = item.categoryID.flatMap { categories[$0] }
            record.project = item.projectID.flatMap { projects[$0] }
            record.deadlineJSON = try rawDeadlines[item.id] ?? item.deadline.map(Stored.json)
            record.exceptionsJSON = try rawExceptions[item.id] ?? Stored.json(records[item.id] ?? [])
        }
        for item in archive.tasks {
            if let parent = item.parentTaskID { tasks[item.id]?.parent = tasks[parent] }
        }
        for item in archive.dependencies {
            let record = SchemaV1.DependencyRecord(item); context.insert(record)
            record.task = tasks[item.taskID]; record.dependsOn = tasks[item.dependsOnTaskID]
        }
        for item in archive.routines {
            let record = try SchemaV1.RoutineRecord(item); context.insert(record)
            record.category = item.categoryID.flatMap { categories[$0] }
            record.exceptionsJSON = try rawExceptions[item.id] ?? Stored.json(records[item.id] ?? [])
        }
        try context.save()
    }
}
#endif
