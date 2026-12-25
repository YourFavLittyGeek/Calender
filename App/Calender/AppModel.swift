import Foundation
import Observation
import Domain
import Application
import Persistence

/// Opens the database and holds what the screens show. Reads again after every change.
///
/// What grows with time is not held here but read when a screen asks: search, archive, Trash, milestones and work blocks.
@MainActor @Observable
final class AppModel {
    enum State: Equatable {
        case opening
        case ready
        /// The data could not be opened. Never continue with an empty database instead.
        case failed(String)
    }

    /// The last change, for as long as Undo is offered.
    struct Change: Equatable, Identifiable {
        let id: UUID
        let text: String
    }

    private(set) var state = State.opening
    private(set) var today: Today?
    private(set) var openTasks: [TaskRow] = []
    /// The interface calls them areas.
    private(set) var categories: [Domain.Category] = []
    private(set) var projects: [Project] = []
    private(set) var routines: [Routine] = []
    private(set) var workingHours: [WorkingHoursRule] = []
    private(set) var activeFocusSession: FocusSession?
    private(set) var newestBackup: LocalDay?
    /// Grows with every change. Screens that read for themselves do so again.
    private(set) var revision = 0
    private(set) var lastChange: Change?
    /// For an alert. Nil when there is nothing to say.
    var problem: String?

    /// Where the data is. Tests use a folder of their own.
    private let folder: URL?
    private var store: DatabaseStore?
    private var backups: Backups?
    private var listening: Task<Void, Never>?
    private var now: Moment { Moment(Date(), in: .current) }
    private let firstWeekday = Weekday(rawValue: Calendar.current.firstWeekday) ?? .monday

    init(folder: URL? = nil) { self.folder = folder }

    func open() async {
        guard store == nil else { return }
        state = .opening
        do {
            let (store, backups) = try await Self.openFiles(in: folder)
            try await Self.addDefaultCategories(to: store)
            (self.store, self.backups) = (store, backups)
            // Before the first reading, so that no change is missed.
            let changes = await store.changes()
            listening = Task { [weak self] in
                for await _ in changes { await self?.refresh() }
            }
            today = try await lists(store).today(at: now)
            state = .ready
            await refresh()
            await doDailyWork()
        } catch {
            store = nil
            state = .failed(ErrorText.text(for: error))
        }
    }

    /// On a background thread, because updating a large database can take a moment.
    private nonisolated static func openFiles(in folder: URL?) async throws -> (DatabaseStore, Backups) {
        let folder = try folder
            ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let data = folder.appendingPathComponent("Data"), copies = folder.appendingPathComponent("Backups")
        for folder in [data, copies] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        return (try DatabaseStore(directory: data), Backups(directory: copies))
    }

    /// Once. Areas that you change or delete stay as you left them.
    private nonisolated static func addDefaultCategories(to store: DatabaseStore) async throws {
        for place in [Place.current, .trash] {
            guard try await store.page(Domain.Category.self, .categories(place), limit: 1).items.isEmpty else { return }
        }
        let edits = Domain.Category.defaultCategories.map { Edit.create($0) }
        try await store.apply(ChangeSet(action: "defaultCategoriesCreated", edits: edits, by: .automation, at: Date()))
    }

    /// The app is in front again: the day may have changed.
    func returned() async {
        guard state == .ready else { return }
        await refresh()
        await doDailyWork()
    }

    // MARK: Reading

    private func lists(_ store: DatabaseStore) -> PlanningLists { PlanningLists(store, firstWeekday: firstWeekday) }

    private func refresh() async {
        guard let store else { return }
        await reportingProblems {
            let lists = lists(store)
            today = try await lists.today(at: now)
            categories = try await Self.all(.categories(.current), in: store)
            projects = try await Self.all(.projects(.current), in: store)
            routines = try await Self.all(.routines(.current), in: store)
            workingHours = try await Self.all(.workingHours, in: store)
            activeFocusSession = try await store.page(FocusSession.self, .activeFocusSessions, limit: 1).items.first?.value
            var options = TaskListOptions()
            options.showsCompleted = false
            openTasks = try await lists.tasks(options, at: now).groups.flatMap(\.rows)
        }
        revision += 1
    }

    /// Every page of a query.
    private nonisolated static func all<Value: Storable>(_ query: RecordQuery, in store: DatabaseStore) async throws -> [Value] {
        var values: [Value] = []
        var cursor: PageCursor?
        repeat {
            let page = try await store.page(Value.self, query, after: cursor, limit: Page<Value>.maximumLimit)
            values += page.items.map(\.value)
            cursor = page.next
        } while cursor != nil
        return values
    }

    private func reading<Value: Sendable>(_ empty: Value, _ read: (DatabaseStore) async throws -> Value) async -> Value {
        guard let store else { return empty }
        do {
            return try await read(store)
        } catch is CancellationError {
            return empty
        } catch {
            problem = ErrorText.text(for: error)
            return empty
        }
    }

    func inbox() async -> [TaskRow] { await reading([]) { try await lists($0).inbox(at: now) } }

    func milestones(of projectID: UUID) async -> [Milestone] {
        await reading([]) { try await Self.all(.milestones(projectID: projectID), in: $0) }
    }

    func workBlocks(in range: DateInterval) async -> [ScheduledWorkBlock] {
        await reading([]) { try await Self.all(.workBlocks(range), in: $0) }
    }

    func search(_ text: String, in place: Place) async -> SearchResults? {
        await reading(nil) { try await lists($0).search(text, in: place, at: now) }
    }

    /// Latest completion first.
    func archivedTasks() async -> [TaskItem] {
        await reading([]) { store in
            let tasks: [TaskItem] = try await Self.all(.tasks(TaskFilter(place: .archive)), in: store)
            return tasks.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        }
    }

    struct TrashItem: Identifiable, Equatable {
        let entry: TrashEntry
        let titles: [String]
        /// What went with it, such as subtasks.
        var othersCount: Int { entry.members.count - entry.roots.count }
        var id: UUID { entry.id }
    }

    /// Latest deletion first.
    func trash() async -> [TrashItem] {
        await reading([]) { store in
            var items: [TrashItem] = []
            let entries: [TrashEntry] = try await Self.all(.trash, in: store)
            for entry in entries {
                var titles: [String] = []
                for id in entry.roots { if let title = try await store.record(id)?.value.title { titles.append(title) } }
                items.append(TrashItem(entry: entry, titles: titles.sorted()))
            }
            return items
        }
    }

    // MARK: Daily work

    /// Makes the backup of the day first. Only then finished tasks go to the archive, and what was in Trash for its whole
    /// time is removed.
    private func doDailyWork() async {
        guard let store, let backups else { return }
        await reportingProblems {
            try await backups.make(of: store, on: now.today)
            newestBackup = try backups.all().compactMap(\.day).first
            let actions = PlanningActions(store)
            try await actions.archiveFinished(at: now)
            try await actions.removeExpiredTrash(at: now)
        }
    }

    // MARK: Actions

    /// What would be saved. A project or area that does not exist stays in the title: there is no screen to create one yet.
    func understood(_ text: String, plannedToday: Bool) -> TypedEntry {
        let monthFirst = DateFormatter.dateFormat(fromTemplate: "dM", options: 0, locale: .current)?.hasPrefix("M") ?? false
        var entry = EntryParser(projects: projects, categories: categories, dayComesFirst: !monthFirst, firstWeekday: firstWeekday)
            .parse(text, from: .init(day: plannedToday ? now.today : nil), at: now)
        for index in entry.parts.indices.reversed() {
            switch entry.parts[index].value {
            case .project(.unknown), .category(.unknown): entry.remove(index)
            default: break
            }
        }
        return entry
    }

    /// - Returns: Whether it was saved.
    func add(_ entry: TypedEntry) async -> Bool {
        await change("Added") { try await $0.add([entry], at: now) }
    }

    func setCompleted(_ task: TaskItem, _ isCompleted: Bool) async {
        await change(isCompleted ? "Completed" : "Reopened") { actions in
            guard isCompleted else { return try await actions.reopen([task.id], at: now) }
            switch try await actions.complete([task.id], at: now) {
            case .completed(let entry, _): return entry
            case .hasOpenSubtasks: problem = "Complete its subtasks first."
            case .alreadyCompleted: break
            }
            return nil
        }
    }

    func plan(_ task: TaskItem, daysFromToday days: Int?) async {
        let day = days.map { now.today.adding(days: $0) }
        await change(day.map { "Planned for \($0.text)" } ?? "Day removed") { actions in
            try await actions.edit(TaskItem.self, [task.id], action: "taskPlanned", at: now) { $0.plannedDay = day }
        }
    }

    func setCategory(_ task: TaskItem, _ category: Domain.Category?) async {
        let id = category?.id
        await change(category.map { "Moved to \($0.name)" } ?? "Area removed") { actions in
            try await actions.edit(TaskItem.self, [task.id], action: "taskCategoryChanged", at: now) { $0.categoryID = id }
        }
    }

    func setArchived(_ task: TaskItem, _ isArchived: Bool) async {
        await change(isArchived ? "Archived" : "Taken out of the archive") { actions in
            isArchived ? try await actions.archive([task.id], at: now) : try await actions.unarchive([task.id], at: now)
        }
    }

    func moveToTrash(_ id: RecordID) async {
        await change("Moved to Trash") { try await $0.trash([id], at: now) }
    }

    /// - Returns: False if you have to choose a place first, because its project or parent is in Trash too.
    func restore(_ item: TrashItem, place: PlanningActions.RestorePlace = .ask) async -> Bool {
        var needsPlace = false
        await change("Restored") { actions in
            switch try await actions.restore(item.id, place: place, at: now) {
            case .restored(let entry): return entry
            case .needsPlace:
                needsPlace = true
                if place != .ask { problem = "This belongs to a project that is in Trash. Restore the project first." }
                return nil
            }
        }
        return !needsPlace
    }

    /// - Returns: Whether it was saved.
    func save(_ rules: [WorkingHoursRule]) async -> Bool {
        guard let store else { return false }
        return await change("Working hours saved") { _ in
            var edits: [Edit] = []
            for rule in rules {
                try rule.validate()
                if var saved = try await store.find(WorkingHoursRule.self, rule.id) {
                    saved.value = rule
                    edits.append(.update(saved))
                } else {
                    edits.append(.create(rule))
                }
            }
            return try await store.apply(ChangeSet(action: "workingHoursChanged", edits: edits, at: now.date))
        }
    }

    // MARK: Undo

    /// Returns everything in the last change to exactly how it was. Refused if something in it was changed again since.
    func undo() async {
        guard let store, let change = lastChange else { return }
        lastChange = nil
        await reportingProblems { try await store.undo(change.id, at: now.date) }
    }

    func forget(_ change: Change) {
        if lastChange == change { lastChange = nil }
    }

    /// - Parameter work: Returns nil if nothing was changed.
    /// - Returns: Whether it worked.
    @discardableResult
    private func change(_ text: String, _ work: (PlanningActions) async throws -> HistoryEntry?) async -> Bool {
        guard let store else { return false }
        return await reportingProblems {
            if let entry = try await work(PlanningActions(store)) { lastChange = Change(id: entry.id, text: text) }
        }
    }

    @discardableResult
    private func reportingProblems(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            problem = ErrorText.text(for: error)
            return false
        }
    }
}

extension Record {
    /// Nil for what has none, such as working hours.
    var title: String? {
        switch self {
        case .task(let value): value.title
        case .project(let value): value.title
        case .routine(let value): value.title
        case .milestone(let value): value.title
        case .workBlock(let value): value.title
        case .event(let value): value.title
        case .category(let value): value.name
        default: nil
        }
    }
}
