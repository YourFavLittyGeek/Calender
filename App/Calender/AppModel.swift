import Foundation
import Observation
import Domain
import Application
import Persistence

/// Opens the database and holds what the screens show. Reads again after every change.
///
/// Everything the rooms display comes from one read of the real store:
/// today's lists, all current tasks (completed ones included, for progress
/// and the calendar), areas (categories), projects, routines, milestones,
/// dependencies, work blocks and events around the present, working hours,
/// the active focus session, and what is in Archive and Trash (for those
/// surfaces). There is no demo data anywhere.
@MainActor @Observable
final class AppModel {
    enum State: Equatable {
        case opening
        case ready
        /// The data could not be opened. Never continue with an empty database instead.
        case failed(String)
    }

    private(set) var state = State.opening
    private(set) var today: Today?
    /// Open tasks only, in manual order.
    private(set) var openTasks: [TaskRow] = []
    /// Every current task, completed ones included.
    private(set) var allTasks: [TaskRow] = []
    /// Areas, in the order they are shown.
    private(set) var categories: [Domain.Category] = []
    private(set) var projects: [Project] = []
    private(set) var routines: [Routine] = []
    /// Milestones of every current project.
    private(set) var milestones: [Milestone] = []
    private(set) var dependencies: [TaskDependency] = []
    /// Work blocks and events overlapping the window around today that the
    /// calendar can show (about a year either way).
    private(set) var workBlocks: [ScheduledWorkBlock] = []
    private(set) var events: [CalendarEventSnapshot] = []
    /// Occurrences of routines and repeating tasks in the same window.
    private(set) var occurrenceRows: [CalendarOccurrence] = []
    /// Current streak per routine, counted from its occurrences.
    private(set) var routineStreaks: [UUID: Int] = [:]
    private(set) var workingHours: [WorkingHoursRule] = []
    /// Archived tasks and projects, most recently archived first
    /// (Archive surface; also searched).
    private(set) var archivedTasks: [TaskItem] = []
    private(set) var archivedProjects: [Project] = []
    /// One entry per deletion, newest first (Trash surface). The entry
    /// holds only IDs, so the trashed records themselves are loaded
    /// alongside to show real titles; milestones and work blocks have
    /// no trashed query in the core and only ever ride along as
    /// members of a project/task deletion, never as roots from the UI.
    private(set) var trashEntries: [TrashEntry] = []
    private(set) var trashedTasks: [TaskItem] = []
    private(set) var trashedProjects: [Project] = []
    private(set) var trashedCategories: [Domain.Category] = []
    private(set) var trashedRoutines: [Routine] = []
    /// The focus session that runs or is paused, if any.
    private(set) var focusSession: FocusSession?
    private(set) var newestBackup: LocalDay?
    /// Every backup that exists, newest first (Settings → Data and Backup).
    private(set) var backupList: [Backups.Backup] = []
    /// What the last Back Up Now / Restore did, for Settings to show.
    private(set) var backupStatus: String?
    /// For an alert. Nil when there is nothing to say.
    var problem: String?
    /// A question before something is changed. It keeps its text while the
    /// alert closes; `asksQuestion` is whether it shows.
    private(set) var question: Question?
    var asksQuestion = false
    private var answer: CheckedContinuation<Bool, Never>?
    /// The rooms and the open sheets, the one in front last. See Feedback.swift.
    private(set) var feedbackHosts: [UUID] = []
    /// A swipe action that can still be taken back, shown as a toast with
    /// an Undo button for a few seconds. Backed by the real history entry
    /// the action returned; undoing applies the store's own undo, which
    /// refuses if the record changed since — it is never faked.
    private(set) var undoOffer: UndoOffer?
    private var undoTask: Task<Void, Never>?

    struct UndoOffer: Identifiable, Equatable {
        /// The history entry to undo.
        let id: UUID
        let message: String
        /// Haptic for the toast, by what just happened: completing is a
        /// success, deleting is a warning, everything else a tick. The
        /// toast used to buzz "success" for deletions too.
        let feedback: Feedback

        enum Feedback: Equatable {
            case success, warning, selection
        }
    }

    /// How long the undo toast stays. RootView's countdown bar uses the
    /// same number, so what the bar shows is what Undo allows.
    static let undoOfferSeconds: Double = 6

    private var store: DatabaseStore?
    private var backups: Backups?
    /// Where the database and its backups live, for storage reporting.
    private var dataDirectory: URL?
    private var backupDirectory: URL?
    private var listening: Task<Void, Never>?
    private var now: Moment { Moment(Date(), in: .current) }

    /// Today where the user is.
    var todayDay: LocalDay { now.today }

    func open() async {
        guard store == nil else { return }
        state = .opening
        do {
            let (store, backups, data, copies) = try await Self.openFiles()
            (self.store, self.backups) = (store, backups)
            (dataDirectory, backupDirectory) = (data, copies)
            // Before the first reading, so that no change is missed.
            let changes = await store.changes()
            listening = Task { [weak self] in
                for await _ in changes { await self?.refresh() }
            }
            try await read(store)
            state = .ready
            await seedBuiltInAreasIfNeeded()
            await runHousekeeping()
            await makeBackup()
        } catch {
            store = nil
            state = .failed(Self.text(for: error))
        }
    }

    /// On a background thread, because updating a large database can take a moment.
    private nonisolated static func openFiles() async throws -> (DatabaseStore, Backups, URL, URL) {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let data = folder.appendingPathComponent("Data"), copies = folder.appendingPathComponent("Backups")
        for folder in [data, copies] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        return (try DatabaseStore(directory: data), Backups(directory: copies), data, copies)
    }

    /// The nine built-in areas, once. Their IDs are permanent by design, so
    /// this never duplicates them; the flag keeps a later deliberate removal
    /// from being undone. They are real records the user can rename or
    /// recolor, not display-only mock data.
    private func seedBuiltInAreasIfNeeded() async {
        let key = "seededBuiltInAreas"
        guard let store, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard categories.isEmpty else { return }
        await reportingProblems {
            let actions = PlanningActions(store)
            for category in Domain.Category.defaultCategories {
                try await actions.create(category, at: now)
            }
        }
    }

    /// The app is in front again: the day may have changed.
    func returned() async {
        guard state == .ready else { return }
        await refresh()
        await runHousekeeping()
        await makeBackup()
    }

    /// Settings-driven housekeeping, on open and on return: auto-archive
    /// completed tasks when the user asked for it, and remove Trash items
    /// past the retention the user chose. Both are core actions; nothing
    /// here invents a deletion the settings did not ask for.
    private func runHousekeeping() async {
        guard let store else { return }
        await reportingProblems {
            let actions = PlanningActions(store)
            let days = AppSettings.autoArchiveDays
            if days > 0 {
                try await actions.archiveFinished(afterDays: days, at: now)
            }
            try await actions.removeExpiredTrash(at: now)
        }
    }

    private func refresh() async {
        guard let store else { return }
        await reportingProblems { try await read(store) }
    }

    private func read(_ store: DatabaseStore) async throws {
        let moment = now
        let lists = PlanningLists(store)
        var openOptions = TaskListOptions()
        openOptions.showsCompleted = false
        today = try await lists.today(at: moment)
        openTasks = try await lists.tasks(openOptions, at: moment).groups.flatMap(\.rows)
        allTasks = try await lists.tasks(TaskListOptions(), at: moment).groups.flatMap(\.rows)
        categories = try await all(Domain.Category.self, .categories(.current), from: store)
        projects = try await all(Project.self, .projects(.current), from: store)
        routines = try await all(Routine.self, .routines(.current), from: store)
        dependencies = try await all(TaskDependency.self, .allDependencies, from: store)
        workingHours = try await all(WorkingHoursRule.self, .workingHours, from: store)
        archivedTasks = try await all(
            TaskItem.self, .tasks(TaskFilter(place: .archive)), from: store
        ).sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
        archivedProjects = try await all(Project.self, .projects(.archive), from: store)
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
        // The trash query is already newest deletion first.
        trashEntries = try await all(TrashEntry.self, .trash, from: store)
        trashedTasks = try await all(
            TaskItem.self, .tasks(TaskFilter(place: .trash)), from: store
        )
        trashedProjects = try await all(Project.self, .projects(.trash), from: store)
        trashedCategories = try await all(Domain.Category.self, .categories(.trash), from: store)
        trashedRoutines = try await all(Routine.self, .routines(.trash), from: store)

        var foundMilestones: [Milestone] = []
        for project in projects {
            foundMilestones += try await all(Milestone.self, .milestones(projectID: project.id), from: store)
        }
        milestones = foundMilestones

        // About a year either way: every month the calendar can be flipped
        // to in practice, without reading the whole history.
        let window = DateInterval(
            start: moment.today.adding(days: -400).start(in: moment.timeZone),
            end: moment.today.adding(days: 400).start(in: moment.timeZone)
        )
        workBlocks = try await all(ScheduledWorkBlock.self, .workBlocks(window), from: store)
        events = try await all(CalendarEventSnapshot.self, .events(window, moment.timeZone), from: store)
        focusSession = try await PlanningActions(store).activeFocus()?.value

        // Occurrences, through the coordinator. One unreadable series must
        // not hide the rest; Today already reports those by name count.
        let coordinator = PlanningCoordinator()
        var rows: [CalendarOccurrence] = []
        for routine in routines {
            let found = (try? coordinator.routineOccurrences(for: routine, within: window)) ?? []
            rows += found.map { occurrence in
                CalendarOccurrence(
                    owner: routine.recordID, title: routine.title,
                    estimatedDuration: routine.estimatedDuration,
                    originalDay: occurrence.id.originalDay,
                    originalDate: occurrence.originalDate,
                    effectiveDate: occurrence.effectiveDate,
                    isRescheduled: occurrence.isRescheduled,
                    isCompleted: occurrence.isCompleted,
                    isPaused: occurrence.isPaused
                )
            }
        }
        for row in allTasks where row.task.schedule != nil && !row.task.isCompleted {
            let task = row.task
            let found = (try? coordinator.taskOccurrences(for: task, within: window)) ?? []
            rows += found.map { occurrence in
                CalendarOccurrence(
                    owner: task.recordID, title: task.title,
                    estimatedDuration: task.estimatedDuration,
                    originalDay: occurrence.id.originalDay,
                    originalDate: occurrence.originalDate,
                    effectiveDate: occurrence.effectiveDate,
                    isRescheduled: occurrence.isRescheduled,
                    isCompleted: occurrence.isCompleted,
                    isPaused: occurrence.isPaused
                )
            }
        }
        occurrenceRows = rows.sorted { $0.effectiveDate < $1.effectiveDate }
        routineStreaks = Dictionary(uniqueKeysWithValues: routines.map { routine in
            (routine.id, Self.streak(of: routine.id, in: occurrenceRows, today: moment.today))
        })
    }

    /// Consecutive completed occurrences ending today or yesterday. A missed
    /// day ends the streak; a paused, uncompleted day and today's still-open
    /// occurrence neither add to it nor break it. (The engine's own streak
    /// counter is not reachable from the app target, which does not link
    /// RecurrenceEngine; this counts the same occurrences it would.)
    private static func streak(of routineID: UUID, in rows: [CalendarOccurrence], today: LocalDay) -> Int {
        let mine = rows
            .filter { $0.owner.kind == .routine && $0.owner.id == routineID }
            .filter { LocalDay(containing: $0.effectiveDate, in: .current) <= today }
            .sorted { $0.effectiveDate > $1.effectiveDate }
        var count = 0
        for row in mine {
            let day = LocalDay(containing: row.effectiveDate, in: .current)
            if row.isCompleted {
                count += 1
            } else if day == today || row.isPaused {
                continue
            } else {
                break
            }
        }
        return count
    }

    /// Every page of a query. (The core's own paging helper is internal to
    /// the Application module, so the app pages through the public API.)
    private func all<Value: Storable>(
        _ type: Value.Type, _ query: RecordQuery, from store: DatabaseStore
    ) async throws -> [Value] {
        var items: [Value] = []
        var cursor: PageCursor?
        repeat {
            let page = try await store.page(type, query, after: cursor, limit: Page<Value>.maximumLimit)
            items += page.items.map(\.value)
            cursor = page.next
        } while cursor != nil
        return items
    }

    private func makeBackup() async {
        guard let store, let backups else { return }
        await reportingProblems {
            try await backups.make(of: store, on: now.today)
            refreshBackupList()
        }
    }

    private func refreshBackupList() {
        guard let backups else { return }
        backupList = (try? backups.all()) ?? []
        newestBackup = backupList.compactMap(\.day).first
    }

    // MARK: Lookups the screens share

    func category(_ id: UUID?) -> Domain.Category? {
        guard let id else { return nil }
        return categories.first { $0.id == id }
    }

    func project(_ id: UUID?) -> Project? {
        guard let id else { return nil }
        return projects.first { $0.id == id }
    }

    func taskRow(_ id: UUID?) -> TaskRow? {
        guard let id else { return nil }
        return allTasks.first { $0.id == id }
    }

    func tasks(inProject projectID: UUID) -> [TaskRow] {
        allTasks.filter { $0.task.projectID == projectID }
    }

    func milestones(inProject projectID: UUID) -> [Milestone] {
        milestones.filter { $0.projectID == projectID }
    }

    func progress(of project: Project) -> Double {
        ProjectProgressCalculator.progress(
            for: project,
            tasks: allTasks.map(\.task),
            milestones: milestones
        )
    }

    /// Open tasks with no work block still ahead of them: the calendar's
    /// unscheduled tray.
    var unscheduledTasks: [TaskRow] {
        let scheduled = Set(workBlocks.filter { $0.endDate > Date() }.compactMap(\.taskID))
        return openTasks.filter { !scheduled.contains($0.id) && $0.task.schedule == nil }
    }

    // MARK: Capture

    /// What would be saved. `#Project` and `@Area` resolve against the real
    /// projects and areas; an unknown name is kept in the entry so the sheet
    /// can warn about it, and is put back into the title when saving (it is
    /// never created silently).
    func understood(
        _ text: String, plannedToday: Bool, projectID: UUID? = nil, categoryID: UUID? = nil,
        plannedDay: LocalDay? = nil, ignoring: [String] = []
    ) -> TypedEntry {
        let monthFirst = DateFormatter.dateFormat(fromTemplate: "dM", options: 0, locale: .current)?.hasPrefix("M") ?? false
        // Settings → Default area fills in only when the entry was not
        // opened in a project's context and no @Area is typed (typed wins,
        // inside the parser). It shows as a pill before saving.
        let place = EntryParser.Place(
            projectID: projectID,
            categoryID: categoryID ?? AppSettings.defaultAreaID.flatMap { id in
                categories.contains { $0.id == id } ? id : nil
            },
            // An explicit day (Calendar's add-on-day) wins over plannedToday;
            // a day typed in the entry still wins over both, inside the parser.
            day: plannedDay ?? (plannedToday ? now.today : nil)
        )
        return EntryParser(
            projects: projects, categories: categories, dayComesFirst: !monthFirst,
            firstWeekday: AppSettings.resolvedFirstWeekday
        ).parse(text, from: place, ignoring: ignoring, at: now)
    }

    /// Warnings worth showing before saving: a scheduled time outside
    /// working hours, or one that overlaps something already there.
    func captureWarnings(for entry: TypedEntry) -> [String] {
        var warnings: [String] = []
        for part in entry.parts {
            switch part.value {
            case .project(.unknown(let name)):
                warnings.append("No project called “\(name)” yet — it stays in the title. Create it in Areas first to file tasks under it.")
            case .category(.unknown(let name)):
                warnings.append("No area called “\(name)” yet — it stays in the title. Create it in Areas first to file tasks under it.")
            case .when(let when) where when.meaning == .scheduled:
                // Settings → Conflict warnings. Unknown-name warnings above
                // always show: they change what gets saved.
                guard AppSettings.conflictWarnings, let time = when.time else { break }
                if let rule = workingHours.first(where: { $0.weekday == when.day.weekday }) {
                    let minutes = time.hour * 60 + time.minute
                    if !rule.isWorkingDay || minutes < rule.startMinutes || minutes >= rule.endMinutes {
                        warnings.append("That time is outside your working hours.")
                    }
                }
                if let start = try? LocalDateTime(day: when.day, hour: time.hour, minute: time.minute).date(in: .current) {
                    let duration = entry.parts.compactMap { part -> TimeInterval? in
                        if case .duration(let seconds) = part.value { return seconds }
                        return nil
                    }.first ?? 30 * 60
                    let interval = DateInterval(start: start, duration: duration)
                    let found = (try? PlanningCoordinator().evaluateConflicts(
                        for: interval, events: events, workBlocks: workBlocks
                    )) ?? []
                    if let first = found.first {
                        warnings.append("That overlaps “\(first.title)”.")
                    }
                }
            default:
                break
            }
        }
        return warnings
    }

    /// - Returns: Whether it was saved.
    func add(_ entry: TypedEntry) async -> Bool {
        guard let store else { return false }
        var entry = entry
        // Unknown names go back into the title; nothing is created silently.
        for index in entry.parts.indices.reversed() {
            switch entry.parts[index].value {
            case .project(.unknown), .category(.unknown): entry.remove(index)
            default: break
            }
        }
        let defaultMinutes = AppSettings.defaultDurationMinutes
        let hasDuration = entry.parts.contains {
            if case .duration = $0.value { true } else { false }
        }
        var created: UUID?
        let isSaved = await reportingProblems {
            let history = try await PlanningActions(store).add(
                [entry],
                blockDuration: defaultMinutes > 0 ? TimeInterval(defaultMinutes * 60) : 30 * 60,
                at: now
            )
            created = history.changes.first { $0.id.kind == .task && $0.before == nil }?.id.id
        }
        // On its own: if only this fails, the task is saved all the same,
        // and saving again would make a second one.
        if defaultMinutes > 0, !hasDuration, let created {
            // Settings → Default task duration: the estimate the sheet
            // showed as a "default" pill. The typed entry cannot carry a
            // part the user did not type, so it is set on the created
            // task right after, in its own history entry.
            let seconds = TimeInterval(defaultMinutes * 60)
            await reportingProblems {
                try await PlanningActions(store).edit(
                    TaskItem.self, [created],
                    action: "taskEstimateSet", at: now
                ) { $0.estimatedDuration = seconds }
            }
        }
        return isSaved
    }

    // MARK: Undo toast

    /// Offers to take back the change `entry` made. A newer offer replaces
    /// the older one; the toast dismisses itself after `undoOfferSeconds`.
    private func offerUndo(
        _ entry: HistoryEntry, message: String,
        feedback: UndoOffer.Feedback = .selection
    ) {
        undoOffer = UndoOffer(id: entry.id, message: message, feedback: feedback)
        undoTask?.cancel()
        let id = entry.id
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoOfferSeconds))
            guard !Task.isCancelled, let self, undoOffer?.id == id else { return }
            undoOffer = nil
        }
    }

    func dismissUndo() {
        undoTask?.cancel()
        undoOffer = nil
    }

    func undoLast() async {
        guard let store, let offer = undoOffer else { return }
        dismissUndo()
        await reportingProblems {
            try await store.undo(offer.id, at: now.date)
        }
    }

    // MARK: Tasks

    /// - Parameter undoable: Offer the undo toast (swipe and menu actions
    ///   in Today). The checkbox does not: tapping it again is the undo.
    func setCompleted(_ row: TaskRow, _ isCompleted: Bool, undoable: Bool = false) async {
        guard let store else { return }
        await reportingProblems {
            let actions = PlanningActions(store)
            if isCompleted {
                switch try await actions.complete([row.id], at: now) {
                case .hasOpenSubtasks:
                    problem = "Complete its subtasks first."
                case .completed(let entry, _):
                    if undoable { offerUndo(entry, message: "Completed “\(row.task.title)”", feedback: .success) }
                case .alreadyCompleted:
                    break
                }
            } else {
                let entry = try await actions.reopen([row.id], at: now)
                if undoable { offerUndo(entry, message: "Reopened “\(row.task.title)”") }
            }
        }
    }

    /// Moves a task's planned day. The deadline is left alone: rescheduling
    /// when you will do something is not moving when it is due.
    func reschedule(_ row: TaskRow, to day: LocalDay) async {
        guard let store else { return }
        await reportingProblems {
            let entry = try await PlanningActions(store).edit(
                TaskItem.self, [row.id], action: "taskRescheduled", at: now
            ) { $0.plannedDay = day }
            offerUndo(entry, message: "“\(row.task.title)” planned for \(day.shortText)")
        }
    }

    /// Archives a completed task. The core refuses open tasks (and open
    /// subtasks), so the swipe action is only offered where it can work.
    func archive(_ row: TaskRow) async {
        guard let store else { return }
        await reportingProblems {
            let entry = try await PlanningActions(store).archive([row.id], at: now)
            offerUndo(entry, message: "Archived “\(row.task.title)”")
        }
    }

    /// Takes an archived task back out, with its archived subtasks (the
    /// core's rule). It stays completed. Returns a readable problem, or
    /// nil on success, so the Archive sheet can show it inline; no undo
    /// toast, because the sheet is covering the rooms where it shows
    /// and the row leaving the list is the feedback.
    func unarchiveTask(_ task: TaskItem) async -> String? {
        guard let store else { return "Your data is not open." }
        guard task.isArchived else { return nil }
        do {
            try await PlanningActions(store).unarchive([task.id], at: now)
            return nil
        } catch {
            return Self.text(for: error)
        }
    }

    /// What restoring one Trash entry did. `needsPlace` means nothing
    /// changed yet: something it belongs to (its project or parent) is
    /// in Trash too, and the user must choose between restoring that
    /// as well and restoring this on its own.
    enum RestoreOutcome: Equatable {
        case restored
        case needsPlace
        case failed(String)
    }

    /// Brings back everything one deletion took to Trash. The first
    /// call passes `.ask`; if that answers `needsPlace`, the sheet
    /// asks and calls again with the chosen place. No undo toast, for
    /// the same reason as `unarchiveTask`.
    func restoreFromTrash(
        _ entry: TrashEntry, place: PlanningActions.RestorePlace = .ask
    ) async -> RestoreOutcome {
        guard let store else { return .failed("Your data is not open.") }
        do {
            switch try await PlanningActions(store).restore(entry.id, place: place, at: now) {
            case .restored:
                return .restored
            case .needsPlace:
                if case .ask = place { return .needsPlace }
                // Chosen, but it cannot exist on its own (a milestone
                // without its project). Nothing was changed.
                return .failed(
                    "That cannot be restored on its own. Restore it together "
                        + "with what it belongs to instead. Nothing was changed."
                )
            }
        } catch {
            return .failed(Self.text(for: error))
        }
    }

    /// Deletes a task to Trash — with its subtasks and work blocks — never
    /// permanently. Undo brings the whole change back.
    func trash(_ row: TaskRow) async {
        guard let store else { return }
        await reportingProblems {
            let entry = try await PlanningActions(store).trash(
                [row.task.recordID], keepDays: AppSettings.trashKeepDays, at: now
            )
            offerUndo(entry, message: "Deleted “\(row.task.title)” to Trash", feedback: .warning)
        }
    }

    // MARK: Occurrences

    enum OccurrenceOutcome: Equatable {
        case done
        /// The user did not want to change a past day. Nothing was changed.
        case cancelled
        /// A readable problem. Nothing was changed.
        case failed(String)
    }

    /// Shows a problem as an alert. A sheet can show it inline instead.
    func report(_ outcome: OccurrenceOutcome) {
        if case .failed(let text) = outcome { problem = text }
    }

    /// Acts on one occurrence. If it was on a past day, this first shows
    /// the effect and asks. With `undoMessage`, success also offers the
    /// undo toast (swipe actions).
    func occurrence(
        _ action: PlanningActions.OccurrenceAction, of row: CalendarOccurrence,
        undoMessage: String? = nil
    ) async -> OccurrenceOutcome {
        guard let store else { return .failed("Your data is not open.") }
        do {
            guard let entry = try await change(action, of: row, in: PlanningActions(store)) else { return .cancelled }
            if let undoMessage {
                offerUndo(
                    entry, message: undoMessage,
                    feedback: action == .complete ? .success : .selection
                )
            }
            return .done
        } catch {
            return .failed(Self.text(for: error))
        }
    }

    /// Nil if the user said no.
    private func change(
        _ action: PlanningActions.OccurrenceAction, of row: CalendarOccurrence, in actions: PlanningActions
    ) async throws -> HistoryEntry? {
        do {
            switch row.owner.kind {
            case .routine:
                return try await actions.occurrence(action, of: Routine.self, row.owner.id, on: row.originalDay, at: now)
            case .task:
                return try await actions.occurrence(action, of: TaskItem.self, row.owner.id, on: row.originalDay, at: now)
            default:
                throw ActionError.notRepeating(row.owner)
            }
        } catch DomainError.occurrenceInPast {
            let change = try await actions.proposePastChange(action, of: row.owner, on: row.originalDay, at: now)
            guard await confirm(Self.question(action, row, change)) else { return nil }
            return try await actions.save(change)
        }
    }

    private static func question(
        _ action: PlanningActions.OccurrenceAction, _ row: CalendarOccurrence, _ change: PastChange
    ) -> Question {
        let day = LocalDay(containing: row.effectiveDate, in: .current).shortText
        var lines = ["“\(row.title)” was on \(day)."]
        if let before = change.streakBefore, let after = change.streakAfter {
            lines.append(before == after ? "Your streak stays at \(after)." : "Your streak changes from \(before) to \(after).")
        }
        if let before = change.remainingBefore, let after = change.remainingAfter, before != after {
            lines.append("Occurrences left change from \(before) to \(after).")
        }
        let confirmTitle = switch action {
        case .complete: "Complete"
        case .skip: "Skip"
        case .undo: "Reopen"
        case .move(let start): "Move to \(start.day.shortText)"
        }
        return Question(title: "Change a past day?", message: lines.joined(separator: " "), confirmTitle: confirmTitle)
    }

    func isTomorrow(_ row: CalendarOccurrence) -> Bool {
        LocalDay(containing: row.effectiveDate, in: .current) == todayDay.adding(days: 1)
    }

    /// Moves only this occurrence to the day after today, whatever day it
    /// was on, keeping its time of day.
    func moveOccurrenceToTomorrow(
        _ row: CalendarOccurrence, undoMessage: String? = nil
    ) async -> OccurrenceOutcome {
        await move(row, to: todayDay.adding(days: 1), undoMessage: undoMessage)
    }

    /// Moves only this occurrence to `day`, keeping its time of day. The
    /// rest of the series is unchanged.
    func moveOccurrence(_ row: CalendarOccurrence, to day: LocalDay) async -> OccurrenceOutcome {
        await move(row, to: day, undoMessage: "“\(row.title)” moved to \(day.shortText)")
    }

    private func move(
        _ row: CalendarOccurrence, to day: LocalDay, undoMessage: String?
    ) async -> OccurrenceOutcome {
        let current = LocalDateTime(row.effectiveDate, in: .current)
        return await occurrence(.move(current.on(day)), of: row, undoMessage: undoMessage)
    }

    /// Shifts this and every later occurrence one day later, or from the
    /// next one on if this one is past. Only for rules where one day later
    /// is unambiguous; the core refuses the others.
    func moveFutureOccurrencesOneDayLater(_ row: CalendarOccurrence) async -> OccurrenceOutcome {
        guard let store else { return .failed("Your data is not open.") }
        do {
            try await PlanningActions(store).shiftSeriesOneDayLater(of: row.owner, from: row.originalDay, at: now)
            return .done
        } catch {
            return .failed(Self.text(for: error))
        }
    }

    // MARK: Questions, and where messages show

    struct Question: Equatable {
        let title: String
        let message: String
        let confirmTitle: String
    }

    /// Waits for an answer. A new question answers an open one with no.
    private func confirm(_ question: Question) async -> Bool {
        answerQuestion(false)
        self.question = question
        asksQuestion = true
        return await withCheckedContinuation { answer = $0 }
    }

    func answerQuestion(_ isConfirmed: Bool) {
        let waiting = answer
        answer = nil
        waiting?.resume(returning: isConfirmed)
    }

    func feedbackHostAppeared(_ id: UUID) {
        if !feedbackHosts.contains(id) { feedbackHosts.append(id) }
    }

    func feedbackHostDisappeared(_ id: UUID) {
        feedbackHosts.removeAll { $0 == id }
    }

    // MARK: Projects, areas, milestones

    func createProject(title: String, categoryID: UUID?, colorHex: String) async -> Bool {
        guard let store else { return false }
        return await reportingProblems {
            let project = try Project(
                title: title, categoryID: categoryID, colorHex: colorHex,
                progressMethod: AppSettings.projectProgressMethod,
                createdAt: now.date, updatedAt: now.date
            )
            try await PlanningActions(store).create(project, at: now)
        }
    }

    func createCategory(name: String, colorHex: String, iconName: String) async -> Bool {
        guard let store else { return false }
        return await reportingProblems {
            let category = try Domain.Category(
                name: name, colorHex: colorHex, iconName: iconName,
                sortOrder: (categories.map(\.sortOrder).max() ?? -1) + 1,
                createdAt: now.date, updatedAt: now.date
            )
            try await PlanningActions(store).create(category, at: now)
        }
    }

    func createMilestone(projectID: UUID, title: String, targetDay: LocalDay?) async -> Bool {
        guard let store else { return false }
        return await reportingProblems {
            let milestone = try Milestone(
                projectID: projectID, title: title, targetDay: targetDay,
                sortOrder: milestones(inProject: projectID).count,
                createdAt: now.date, updatedAt: now.date
            )
            try await PlanningActions(store).create(milestone, at: now)
        }
    }

    func setMilestoneCompleted(_ milestone: Milestone, _ isCompleted: Bool) async {
        guard let store else { return }
        let date = now.date
        await reportingProblems {
            try await PlanningActions(store).edit(
                Milestone.self, [milestone.id],
                action: isCompleted ? "milestoneCompleted" : "milestoneReopened", at: now
            ) { item in
                if isCompleted { item.complete(at: date) } else { item.reopen(at: date) }
            }
        }
    }

    /// Links `taskID` to wait for `otherID`, validating first so the panel
    /// can show exactly why a link is refused (itself, a duplicate, a cycle,
    /// or its own subtask/parent). Returns a problem, or nil on success.
    func addDependency(of taskID: UUID, on otherID: UUID) async -> String? {
        guard let store else { return "Your data is not open." }
        do {
            let dependency = try TaskDependency(
                taskID: taskID, dependsOnTaskID: otherID, createdAt: now.date
            )
            try DependencyValidator.validateAdding(dependency, to: dependencies)
            try TaskHierarchyValidator.validate(dependency, in: allTasks.map(\.task))
            try await PlanningActions(store).addDependency(of: taskID, on: otherID, at: now)
            return nil
        } catch {
            return Self.text(for: error)
        }
    }

    func removeDependency(_ dependency: TaskDependency) async {
        guard let store else { return }
        await reportingProblems {
            try await PlanningActions(store).removeDependency(dependency.id, at: now)
        }
    }

    // MARK: Scheduling

    /// Real free slots for a task, from now (never the past) to its deadline
    /// or a week ahead, inside working hours and clear of events and blocks.
    /// Returned as intervals: the app target does not link SchedulingEngine,
    /// so it cannot name `SuggestedSlot`; accepting re-checks the interval
    /// against fresh suggestions and hands the real slot to the coordinator.
    func suggestions(for task: TaskItem) -> [DateInterval] {
        let moment = now
        var end = moment.date.addingTimeInterval(7 * 24 * 3600)
        if let deadline = task.deadline {
            switch deadline.due {
            case .moment(let date): end = min(end, date)
            case .day(let day): end = min(end, day.adding(days: 1).start(in: moment.timeZone))
            }
        }
        guard end > moment.date else { return [] }
        let range = DateInterval(start: moment.date, end: end)
        let slots = (try? PlanningCoordinator().suggestSchedule(
            for: task, within: range,
            workingHours: workingHours, events: events, workBlocks: workBlocks
        )) ?? []
        let intervals = slots.map(\.interval)
        // Settings → Buffer between blocks: a suggestion must leave the
        // chosen gap clear of every existing block and timed event.
        let buffer = TimeInterval(AppSettings.bufferMinutes * 60)
        guard buffer > 0 else { return intervals }
        var busy: [DateInterval] = workBlocks.map {
            DateInterval(start: $0.startDate, end: $0.endDate)
        }
        for event in events {
            if case .timed(let start, let end) = event.timing {
                busy.append(DateInterval(start: start, end: end))
            }
        }
        return intervals.filter { slot in
            busy.allSatisfy { other in
                slot.end.addingTimeInterval(buffer) <= other.start
                    || other.end.addingTimeInterval(buffer) <= slot.start
            }
        }
    }

    /// Books a suggested slot the user tapped. Nothing is scheduled without
    /// that tap, and the time must still be free when it is booked. This
    /// creates exactly the work block `PlanningCoordinator.accept` would
    /// (source `.suggestedApproved`); the coordinator's slot type itself
    /// cannot be named from the app target.
    func acceptSuggestion(_ interval: DateInterval, for task: TaskItem) async {
        guard let store else { return }
        await reportingProblems {
            let collisions = try PlanningCoordinator().evaluateConflicts(
                for: interval, events: events, workBlocks: workBlocks
            )
            guard collisions.isEmpty else {
                problem = "That time is no longer free. Nothing was scheduled."
                return
            }
            let block = try ScheduledWorkBlock(
                taskID: task.id, projectID: task.projectID, title: task.title,
                startDate: interval.start, endDate: interval.end,
                source: .suggestedApproved, createdAt: now.date, updatedAt: now.date
            )
            try await PlanningActions(store).create(block, at: now)
        }
    }

    /// Titles a proposed time would collide with, for the week timeline.
    func conflictTitles(for interval: DateInterval) -> [String] {
        let found = (try? PlanningCoordinator().evaluateConflicts(
            for: interval, events: events, workBlocks: workBlocks
        )) ?? []
        return found.map(\.title)
    }

    /// The working window of a day, if working hours are set for it.
    func workingWindow(on day: LocalDay) -> DateInterval? {
        guard let rule = workingHours.first(where: { $0.weekday == day.weekday }),
              rule.isWorkingDay else { return nil }
        let start = day.start(in: .current)
        let from = start.addingTimeInterval(TimeInterval(rule.startMinutes * 60))
        let to = start.addingTimeInterval(TimeInterval(rule.endMinutes * 60))
        guard to > from else { return nil }
        return DateInterval(start: from, end: to)
    }

    /// One tap in the calendar, only when no working hours exist yet:
    /// Monday to Friday, 9 to 5, as real editable records.
    func useDefaultWorkingHours() async {
        guard let store, workingHours.isEmpty else { return }
        await reportingProblems {
            let actions = PlanningActions(store)
            for rule in WorkingHoursRule.defaultMondayToFriday {
                try await actions.create(rule, at: now)
            }
        }
    }

    // MARK: Focus

    func startFocus(on taskID: UUID?, minutes: Int = 25) async {
        guard let store else { return }
        await reportingProblems {
            try await PlanningActions(store).startFocus(
                on: taskID, for: TimeInterval(minutes * 60), at: now
            )
        }
    }

    func focus(_ action: PlanningActions.FocusAction) async {
        guard let store, let session = focusSession else { return }
        let finishedTaskID = action == .finish ? session.taskID : nil
        let done = await reportingProblems {
            try await PlanningActions(store).focus(action, session.id, at: now)
        }
        // Settings → Complete task when focus finishes.
        if done, AppSettings.focusCompleteOnFinish,
           let row = taskRow(finishedTaskID), !row.task.isCompleted {
            await setCompleted(row, true)
        }
    }

    // MARK: Settings actions

    /// Settings → Back up now. Backups are one per day by design, so when
    /// today's already exists this says so instead of pretending to make
    /// another.
    func backupNow() async {
        guard let store, let backups else { return }
        await reportingProblems {
            let made = try await backups.make(of: store, on: now.today)
            refreshBackupList()
            backupStatus = made
                ? "Backed up today, \(now.today.text)."
                : "Today's backup already exists (\(now.today.text)). A new one is made each day you use the app."
        }
    }

    /// Settings → Restore. The core checks the backup before changing
    /// anything and keeps the present state as a backup first; the screen
    /// confirms before calling this.
    func restore(_ backup: Backups.Backup) async {
        guard let store, let backups else { return }
        let done = await reportingProblems {
            try await backups.restore(backup, into: store)
            try await read(store)
            refreshBackupList()
        }
        if done {
            backupStatus = backup.day.map {
                "Restored the backup from \($0.text). The state before restoring was kept as a backup too."
            } ?? "Restored the copy kept before the last restore."
        }
    }

    /// Settings → Export data: every record as readable JSON (the
    /// Persistence exchange format), written to a file to share. History
    /// and proposals are not in an export; they are in backups.
    func exportFile() async -> URL? {
        guard let store else { return nil }
        do {
            let data = try await store.export()
            try data.write(to: Self.exportURL, options: [.atomic, .completeFileProtection])
            return Self.exportURL
        } catch {
            problem = Self.text(for: error)
            return nil
        }
    }

    /// After sharing, since the file holds everything.
    func removeExportFile() {
        try? FileManager.default.removeItem(at: Self.exportURL)
    }

    private static var exportURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Calender-export.json")
    }

    /// Settings → Storage used: the database and its backups, on disk.
    var storageUsedText: String {
        var total: Int64 = 0
        for directory in [dataDirectory, backupDirectory].compactMap({ $0 }) {
            guard let files = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: [.fileSizeKey]
            ) else { continue }
            for case let file as URL in files {
                total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    /// Settings → Keep deleted items in Trash, applied to what is already
    /// in Trash. A shorter time never brings a removal forward (the core
    /// guarantees that); it applies to new deletions through `trash`.
    func applyTrashRetention() async {
        guard let store else { return }
        await reportingProblems {
            try await PlanningActions(store).keepTrash(
                forDays: AppSettings.trashKeepDays, at: now
            )
        }
    }

    /// Settings → Working Hours editor. One real record per weekday:
    /// existing rules are edited, missing ones created. The screen
    /// validates start before end; the core validates again.
    /// - Returns: Whether it saved.
    func saveWorkingHours(_ drafts: [WorkingHoursDraft]) async -> Bool {
        guard let store else { return false }
        return await reportingProblems {
            let actions = PlanningActions(store)
            for draft in drafts {
                if let existing = workingHours.first(where: { $0.weekday == draft.weekday }) {
                    let isWorkingDay = draft.isWorkingDay
                    let start = draft.startMinutes, end = draft.endMinutes
                    try await actions.edit(
                        WorkingHoursRule.self, [existing.id],
                        action: "workingHoursChanged", at: now
                    ) { rule in
                        rule.isWorkingDay = isWorkingDay
                        rule.startMinutes = start
                        rule.endMinutes = end
                    }
                } else {
                    try await actions.create(
                        try WorkingHoursRule(
                            weekday: draft.weekday,
                            isWorkingDay: draft.isWorkingDay,
                            startMinutes: draft.startMinutes,
                            endMinutes: draft.endMinutes
                        ),
                        at: now
                    )
                }
            }
        }
    }

    // MARK: Manage areas and projects (Settings)

    func updateCategory(
        _ category: Domain.Category, name: String, colorHex: String, iconName: String
    ) async -> Bool {
        guard let store else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return await reportingProblems {
            try await PlanningActions(store).edit(
                Domain.Category.self, [category.id], action: "categoryChanged", at: now
            ) { item in
                item.name = trimmed
                item.colorHex = colorHex
                item.iconName = iconName
            }
        }
    }

    /// Reorders areas to `orderedIDs`, rewriting sort orders in one edit
    /// per area. Areas are few; clarity beats cleverness here.
    func reorderCategories(_ orderedIDs: [UUID]) async {
        guard let store else { return }
        await reportingProblems {
            let actions = PlanningActions(store)
            for (index, id) in orderedIDs.enumerated() {
                let order = index
                try await actions.edit(
                    Domain.Category.self, [id], action: "categoryReordered", at: now
                ) { $0.sortOrder = order }
            }
        }
    }

    /// Deletes an area to Trash. Its tasks, projects and routines stay
    /// where they are, unfiled; restoring the area files them again.
    /// Built-in areas can be deleted too — the one-time seeding flag
    /// means they are not silently recreated.
    func trashCategory(_ category: Domain.Category) async {
        guard let store else { return }
        await reportingProblems {
            let entry = try await PlanningActions(store).trash(
                [category.recordID], keepDays: AppSettings.trashKeepDays, at: now
            )
            offerUndo(entry, message: "Deleted area “\(category.name)” to Trash", feedback: .warning)
        }
    }

    func updateProject(
        _ project: Project, title: String, categoryID: UUID?,
        colorHex: String, progressMethod: ProjectProgressMethod
    ) async -> Bool {
        guard let store else { return false }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return await reportingProblems {
            try await PlanningActions(store).edit(
                Project.self, [project.id], action: "projectChanged", at: now
            ) { item in
                item.title = trimmed
                item.categoryID = categoryID
                item.colorHex = colorHex
                item.progressMethod = progressMethod
            }
        }
    }

    /// Puts a project away. It leaves Areas and this list; the Archive
    /// surface lists it and can bring it back.
    func archiveProject(_ project: Project) async {
        guard let store else { return }
        let date = now.date
        await reportingProblems {
            try await PlanningActions(store).edit(
                Project.self, [project.id], action: "projectArchived", at: now
            ) { $0.archive(at: date) }
        }
    }

    /// Takes an archived project back out; its status is unchanged.
    /// The core has no project unarchive action (only tasks), so this
    /// is the same edit `archiveProject` makes, in reverse. Returns a
    /// readable problem, or nil on success, for the Archive sheet.
    func unarchiveProject(_ project: Project) async -> String? {
        guard let store else { return "Your data is not open." }
        guard project.isArchived else { return nil }
        let date = now.date
        do {
            try await PlanningActions(store).edit(
                Project.self, [project.id], action: "projectUnarchived", at: now
            ) { $0.unarchive(at: date) }
            return nil
        } catch {
            return Self.text(for: error)
        }
    }

    /// Deletes a project to Trash, with its tasks and milestones.
    func trashProject(_ project: Project) async {
        guard let store else { return }
        await reportingProblems {
            let entry = try await PlanningActions(store).trash(
                [project.recordID], keepDays: AppSettings.trashKeepDays, at: now
            )
            offerUndo(entry, message: "Deleted project “\(project.title)” to Trash", feedback: .warning)
        }
    }

    /// Settings → Export diagnostics: counts and versions only, never
    /// task titles or other content.
    var diagnosticsText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return """
        Calender \(version) (\(build))
        iOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        Areas: \(categories.count) · Projects: \(projects.count) · Routines: \(routines.count)
        Tasks: \(allTasks.count) (\(openTasks.count) open) · Work blocks: \(workBlocks.count)
        Working hours set: \(workingHours.isEmpty ? "no" : "yes")
        Newest backup: \(newestBackup?.text ?? "none")
        Storage used: \(storageUsedText)
        """
    }

    // MARK: Problems

    @discardableResult
    private func reportingProblems(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            problem = Self.text(for: error)
            return false
        }
    }

    /// The one place errors become sentences.
    static func text(for error: any Error) -> String {
        switch error {
        case StorageError.newerVersion:
            return "Your data was saved by a newer version of the app. Install that version to open it. Nothing was changed."
        case StorageError.damagedDatabase:
            return "The file with your data is damaged. It was left as it is, and your backups are still there."
        case StoreError.changedMeanwhile:
            return "This was changed in the meantime. Please try again."
        case ActionError.focusAlreadyActive:
            return "A focus session is already running. Finish it first."
        case ActionError.unknownNames(let names):
            return "These do not exist yet: \(names.joined(separator: ", ")). Nothing was saved."
        case ActionError.notFound:
            return "That no longer exists. Nothing was changed."
        case ActionError.notCompleted:
            return "Only a completed task can be archived, and its subtasks must be completed too. Nothing was changed."
        case ActionError.notRepeating:
            return "That repeating item cannot be changed here."
        case SeriesError.cannotShift:
            return "Shifting a monthly or yearly series needs the repetition editor, which is not built yet. Moving only this occurrence works."
        case SeriesError.shiftWouldSplitWeek:
            return "This repeats every few weeks on several days, and Sunday would move into another week. Nothing was changed. Moving only this occurrence works."
        case SeriesError.nothingAhead:
            return "No open occurrence is left to move. Nothing was changed."
        case ActionError.cannotTrash:
            return "That cannot be deleted here. Nothing was changed."
        case StoreError.cannotUndo:
            return "That can no longer be undone, because it was changed since."
        case let domain as DomainError:
            return text(for: domain)
        default:
            return "That did not work, and nothing was changed. (\(error))"
        }
    }

    private static func text(for error: DomainError) -> String {
        switch error {
        case .emptyTitle: "A title is needed."
        case .selfDependency: "A task cannot wait for itself."
        case .duplicateDependency: "That link already exists."
        case .dependencyCycle: "That would make a circle: each task waiting for the next, and none able to start. The link was not added."
        case .dependencyWithinHierarchy: "A task cannot wait for its own subtask or parent."
        case .invalidColor: "That color cannot be used."
        case .invalidDuration: "That length of time cannot be used."
        case .invalidDateRange, .invalidDayRange: "Those dates are the wrong way round."
        case .occurrenceAlreadyCompleted: "That occurrence is already done."
        case .occurrenceSkipped: "That occurrence was skipped. Undo the skip first."
        case .occurrenceInPast: "That day is in the past, so it cannot be changed this way."
        case .noOccurrence: "Nothing repeats on that day."
        case .cannotCompleteRepeatingTask: "This repeats, so complete one occurrence instead."
        case .conflictingScheduleChange: "Another schedule change is already planned from that day."
        case .scheduleChangeInPast: "A schedule cannot change before today."
        case .scheduleChangeWouldHideCompletion: "Something was already completed that day. Choose a later day."
        case .focusNotRunning: "That focus session is not running."
        case .focusNotPaused: "That focus session is not paused."
        case .focusFinished: "That focus session is already finished."
        case .unsupportedCustomRecurrence: "This version cannot show that kind of repetition."
        default: "That did not work, and nothing was changed. (\(error))"
        }
    }
}

/// One occurrence of a routine or repeating task, as the screens need it.
///
/// The core's `OccurrenceRow` has no public initializer and its
/// `RecurrenceOccurrence` lives in a module the app does not link, so the
/// app carries the fields it displays in its own value. Identity is the
/// owner plus the original day, which moving an occurrence never changes.
struct CalendarOccurrence: Identifiable, Equatable, Sendable {
    let owner: RecordID
    let title: String
    let estimatedDuration: TimeInterval?
    let originalDay: LocalDay
    let originalDate: Date
    let effectiveDate: Date
    let isRescheduled: Bool
    let isCompleted: Bool
    let isPaused: Bool

    var id: String { "\(owner.kind.rawValue)-\(owner.id.uuidString)-\(originalDay)" }

    init(
        owner: RecordID, title: String, estimatedDuration: TimeInterval?,
        originalDay: LocalDay, originalDate: Date, effectiveDate: Date,
        isRescheduled: Bool, isCompleted: Bool, isPaused: Bool
    ) {
        self.owner = owner
        self.title = title
        self.estimatedDuration = estimatedDuration
        self.originalDay = originalDay
        self.originalDate = originalDate
        self.effectiveDate = effectiveDate
        self.isRescheduled = isRescheduled
        self.isCompleted = isCompleted
        self.isPaused = isPaused
    }

    /// From a row of the Today lists.
    init(_ row: OccurrenceRow) {
        self.init(
            owner: row.owner, title: row.title, estimatedDuration: row.estimatedDuration,
            originalDay: row.occurrence.id.originalDay,
            originalDate: row.occurrence.originalDate,
            effectiveDate: row.occurrence.effectiveDate,
            isRescheduled: row.occurrence.isRescheduled,
            isCompleted: row.occurrence.isCompleted,
            isPaused: row.occurrence.isPaused
        )
    }
}

/// One weekday in the Working Hours editor, before it is saved as a
/// `WorkingHoursRule` record.
struct WorkingHoursDraft: Identifiable, Equatable {
    let weekday: Weekday
    var isWorkingDay: Bool
    var startMinutes: Int
    var endMinutes: Int

    var id: Int { weekday.rawValue }
    var isValid: Bool { !isWorkingDay || endMinutes > startMinutes }
}
