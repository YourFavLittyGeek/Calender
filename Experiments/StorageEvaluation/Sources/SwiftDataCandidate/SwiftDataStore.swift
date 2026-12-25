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
    private let lockURL: URL
    private let busyTimeout: TimeInterval

    public init(directory: URL, options: StoreOptions) throws {
        MigrationPlan.legacyTimeZone = options.legacyTimeZone
        lockURL = directory.appendingPathComponent("write.lock")
        busyTimeout = options.busyTimeout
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

    /// Only protects against writers that also use this lock. Without the variant it does nothing.
    private func writing<T>(_ body: () throws -> T) throws -> T {
        try Variant.usesFileLock ? withFileLock(lockURL, timeout: busyTimeout, body) : body()
    }

    // MARK: Reading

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
        let descriptor = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\TaskRecord.priority, order: .reverse), SortDescriptor(\TaskRecord.sortOrder)])
        return try newContext().fetch(descriptor).map { try $0.domain() }
    }

    public func filter(categoryID: UUID, minimumPriority: Priority, status: TaskStatus, limit: Int) throws -> [TaskItem] {
        let priority = minimumPriority.rawValue, statusText = status.rawValue
        let predicate = #Predicate<TaskRecord> { task in
            task.categoryUUID == categoryID && task.status == statusText && task.priority >= priority && task.deletedAt == nil
        }
        var descriptor = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\TaskRecord.sortOrder)])
        descriptor.fetchLimit = limit
        return try newContext().fetch(descriptor).map { try $0.domain() }
    }

    public func projectTree(_ id: UUID) throws -> ProjectTree {
        let context = newContext()
        guard let project = try context.fetch(FetchDescriptor<ProjectRecord>(predicate: #Predicate { $0.uuid == id })).first else {
            throw StoreError.notFound(id)
        }
        var descriptor = FetchDescriptor<TaskRecord>(predicate: #Predicate { $0.projectUUID == id }, sortBy: [SortDescriptor(\.sortOrder)])
        descriptor.relationshipKeyPathsForPrefetching = [\.dependencies]
        let tasks = try context.fetch(descriptor)
        let dependencies = Variant.usesNestedPredicate
            ? try context.fetch(FetchDescriptor<DependencyRecord>(predicate: #Predicate { $0.task?.project?.uuid == id }))
            : tasks.flatMap(\.dependencies)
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
        return try newContext().fetch(descriptor).map { try $0.domain() }
    }

    // MARK: Writing

    /// The version is compared after reading. The framework has no way to make that comparison part of the save.
    @discardableResult
    public func update(_ task: TaskItem, expecting version: Int64) throws -> Int64 {
        try writing {
            try task.validate()
            let context = newContext()
            guard let record = try fetchTask(task.id, in: context) else { throw StoreError.notFound(task.id) }
            guard record.version == version else { throw StoreError.conflict(id: task.id, expected: version, found: record.version) }
            try Failpoint.hit("before-write")
            let (categoryBefore, projectBefore, parentBefore) = (record.categoryUUID, record.projectUUID, record.parentUUID)
            try record.apply(task)
            if categoryBefore != task.categoryID { record.category = try findCategory(task.categoryID, in: context) }
            if projectBefore != task.projectID { record.project = try findProject(task.projectID, in: context) }
            if parentBefore != task.parentTaskID { record.parent = try task.parentTaskID.flatMap { try fetchTask($0, in: context) } }
            record.version = version + 1
            try replaceOccurrences(of: record, with: task.exceptions, in: context)
            try context.save()
            return version + 1
        }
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
        try writing {
            let context = newContext()
            guard let record = try fetchTask(taskID, in: context) else { throw StoreError.notFound(taskID) }
            guard record.version == version else { throw StoreError.conflict(id: taskID, expected: version, found: record.version) }
            let parent = try parentID.flatMap { try fetchTask($0, in: context) }
            var ancestor = parent, above: Set<UUID> = []
            while let current = ancestor {
                if current.uuid == taskID { throw DomainError.parentCycle(taskID: taskID, parentID: current.uuid) }
                above.insert(current.uuid)
                ancestor = current.parent
            }
            var level = [record]
            while !level.isEmpty {
                for link in level.flatMap({ $0.dependencies + $0.dependents }) where above.contains(link.taskUUID) || above.contains(link.dependsOnUUID) {
                    throw DomainError.dependencyWithinHierarchy(taskID: link.taskUUID, dependsOnTaskID: link.dependsOnUUID)
                }
                level = level.flatMap(\.children)
            }
            try Failpoint.hit("before-write")
            record.parent = parent
            record.parentUUID = parentID
            record.version += 1
            try context.save()
        }
    }

    public func insert(_ task: TaskItem) throws {
        try writing {
            try task.validate()
            let context = newContext(), record = try TaskRecord(task)
            context.insert(record)
            record.category = try findCategory(task.categoryID, in: context)
            record.project = try findProject(task.projectID, in: context)
            record.parent = try task.parentTaskID.flatMap { try fetchTask($0, in: context) }
            try replaceOccurrences(of: record, with: task.exceptions, in: context)
            try context.save()
        }
    }

    public func addDependency(_ dependency: TaskDependency) throws {
        try writing {
            let context = newContext(), fromID = dependency.taskID, toID = dependency.dependsOnTaskID
            guard let from = try fetchTask(fromID, in: context), let to = try fetchTask(toID, in: context) else { throw StoreError.notFound(fromID) }
            var stack = [to], visited: Set<UUID> = []
            while let task = stack.popLast() {
                if task.uuid == fromID { throw DomainError.dependencyCycle(from: fromID, to: toID) }
                if visited.insert(task.uuid).inserted { stack += task.dependencies.compactMap(\.dependsOn) }
            }
            for (task, other) in [(from, toID), (to, fromID)] {
                var ancestor = task.parent
                while let current = ancestor {
                    if current.uuid == other { throw DomainError.dependencyWithinHierarchy(taskID: fromID, dependsOnTaskID: toID) }
                    ancestor = current.parent
                }
            }
            try Failpoint.hit("before-write")
            let record = DependencyRecord(dependency)
            context.insert(record)
            record.task = from
            record.dependsOn = to
            try context.save()
        }
    }

    public func deleteTree(root: UUID) throws {
        try writing {
            let context = newContext()
            guard let record = try fetchTask(root, in: context) else { throw StoreError.notFound(root) }
            context.delete(record)
            try context.save()
        }
    }

    private func changeTree(root: UUID, _ change: (inout TaskItem) -> Bool) throws -> Int {
        try writing {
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
        try writing {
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

    /// What happens when a screen keeps its context, as `@Query` and `mainContext` do, and saves after someone else has.
    public static func editThroughLongLivedContext(directory: URL, task id: UUID) throws -> String? {
        let first = try SwiftDataStore(directory: directory, options: StoreOptions()), second = try SwiftDataStore(directory: directory, options: StoreOptions())
        let screen = first.newContext()
        guard let shown = try first.fetchTask(id, in: screen) else { throw StoreError.notFound(id) }
        let versionShown = shown.version, titleShown = shown.title
        var other = try second.task(id)!
        other.value.notes = "saved by the other connection"
        try second.update(other.value, expecting: other.version)
        return try withFileLock(first.lockURL, timeout: 5) {
            let versionInContext = try first.fetchTask(id, in: screen)?.version ?? -1
            guard versionInContext == versionShown else { return "conflict seen: the context now shows version \(versionInContext)" }
            shown.title = titleShown + " edited"
            shown.notes = "saved by the screen"
            shown.version = versionShown + 1
            do { try screen.save() } catch { return "refused: \(error)" }
            let stored = try second.task(id)!
            return "LOST: under the lock the context still showed version \(versionInContext), and saving replaced the other edit. Stored \"\(stored.value.notes)\" at version \(stored.version)"
        }
    }

    public func deleteThenRollBack(root: UUID, unrelated: UUID) throws {
        let context = newContext()
        guard let record = try fetchTask(root, in: context) else { throw StoreError.notFound(root) }
        context.delete(record)
        if !Variant.rollsBackWithoutReading {
            _ = try context.fetch(FetchDescriptor<TaskRecord>(predicate: #Predicate { $0.parentUUID == root })).count
        }
        if !Variant.discardsContext { context.rollback() }
        let next = Variant.discardsContext ? newContext() : context
        guard let other = try fetchTask(unrelated, in: next) else { throw StoreError.notFound(unrelated) }
        other.notes = "unrelated change"
        other.searchText = SearchText.stored(title: other.title, notes: other.notes)
        try next.save()
    }

    public static func probeConstraints(directory: URL, report: (String, String) -> Void) throws {
        let archive = try SwiftDataStore(directory: directory, options: StoreOptions()).exportArchive()
        let first = archive.tasks[0], second = archive.tasks[1], dependency = archive.dependencies[0], record = archive.occurrences[0]
        func attempt(_ rule: String, _ body: (SwiftDataStore, ModelContext) throws -> Void) throws {
            // A fresh copy each time, since an accepted probe changes the data.
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("eval-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: copy) }
            let store = try SwiftDataStore(directory: copy, options: StoreOptions()), before = archive
            try store.importArchive(archive)
            do {
                let context = store.newContext()
                try body(store, context)
                try context.save()
            } catch { return report(rule, "rejected: \(String("\(error)".prefix(200)))") }
            do {
                let after = try store.exportArchive()
                if after == before { report(rule, "ignored") }
                else { report(rule, "ACCEPTED, records \(before.recordCount) before and \(after.recordCount) after") }
            } catch { report(rule, "ACCEPTED by the store, which our code can then no longer read: \(error)") }
        }
        try attempt("Second record for one occurrence") { store, context in
            var copy = record; copy = RecurrenceException(ownerID: record.ownerID, originalDay: record.originalDay, kind: .skipped, note: "second")
            context.insert(OccurrenceRecord(copy))
        }
        try attempt("Duplicate dependency") { store, context in
            let copy = DependencyRecord(try TaskDependency(taskID: dependency.taskID, dependsOnTaskID: dependency.dependsOnTaskID))
            context.insert(copy)
            copy.task = try store.fetchTask(dependency.taskID, in: context)
            copy.dependsOn = try store.fetchTask(dependency.dependsOnTaskID, in: context)
        }
        try attempt("Blank task title") { store, context in try store.fetchTask(first.id, in: context)?.title = " " }
        try attempt("Task as its own parent") { store, context in
            let task = try store.fetchTask(second.id, in: context)
            task?.parent = task; task?.parentUUID = task?.uuid
        }
        try attempt("Duplicate task identifier") { store, context in
            let copy = try TaskRecord(second)
            copy.uuid = first.id
            context.insert(copy)
        }
        report("Task in a missing project", "a link cannot dangle, but the copied identifier next to it is unchecked")
        report("Task under a missing parent", "a link cannot dangle, but the copied identifier next to it is unchecked")
        try attempt("Parent cycle across two tasks") { store, context in
            let a = try store.fetchTask(archive.tasks[2].id, in: context), b = try store.fetchTask(archive.tasks[3].id, in: context)
            a?.parent = b; a?.parentUUID = b?.uuid
            b?.parent = a; b?.parentUUID = a?.uuid
        }
        try attempt("Deleting a project that has tasks") { store, context in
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
