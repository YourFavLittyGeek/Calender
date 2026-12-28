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
    private(set) var openTasks: [TaskRow] = [] { didSet { revision += 1 } }
    /// Every current task, completed ones included.
    private(set) var allTasks: [TaskRow] = [] {
        didSet { taskIndex = nil; revision += 1 }
    }
    /// Areas, in the order they are shown.
    private(set) var categories: [Domain.Category] = [] { didSet { revision += 1 } }
    private(set) var projects: [Project] = [] { didSet { revision += 1 } }
    private(set) var routines: [Routine] = [] { didSet { revision += 1 } }
    /// Milestones of every current project.
    private(set) var milestones: [Milestone] = []
    private(set) var dependencies: [TaskDependency] = []
    /// Work blocks and events overlapping the window around today that the
    /// calendar can show (about a year either way).
    private(set) var workBlocks: [ScheduledWorkBlock] = [] { didSet { revision += 1 } }
    private(set) var events: [CalendarEventSnapshot] = [] { didSet { revision += 1 } }
    /// Apple Calendar events the user chose to show (from EventKit;
    /// see AppleCalendar.swift). Never stored in the database: they
    /// are the iPhone calendars' own records, read fresh. The one
    /// calendar Calender writes — its dedicated write-back mirror —
    /// is excluded from this read (CalendarWriteBack.swift).
    private(set) var appleEvents: [AppleCalendarEvent] = [] {
        didSet { appleEventIndex = nil; revision += 1 }
    }
    /// Occurrences of routines and repeating tasks in the same window.
    private(set) var occurrenceRows: [CalendarOccurrence] = [] {
        didSet { occurrenceIndex = nil; revision += 1 }
    }
    /// Changes with any list above. Screens keep what they worked out from
    /// the lists until it does, instead of again for every frame.
    private(set) var revision = 0
    @ObservationIgnored private var taskIndex: [UUID: TaskRow]?
    @ObservationIgnored private var occurrenceIndex: [LocalDay: [CalendarOccurrence]]?
    @ObservationIgnored private var appleEventIndex: [LocalDay: [AppleCalendarEvent]]?
    /// Current streak per routine, counted from its occurrences.
    private(set) var routineStreaks: [UUID: Int] = [:]
    private(set) var workingHours: [WorkingHoursRule] = []
    /// The next reminders the user set, for Notifications.
    private(set) var reminderNotices: [ReminderNotice] = []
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
    private var isAddingCaptures = false
    var now: Moment { Moment(Date(), in: .current) }

    /// Today where the user is.
    var todayDay: LocalDay { now.today }

    func open() async {
        guard store == nil else { return }
        state = .opening
        // So Live Activity button commands can be applied through
        // this model (and a tap can nudge a live process to drain).
        FocusActivityController.shared.attach(self)
        // So a widget completion can apply at once while the app
        // process is alive (Darwin nudge; see WidgetSnapshot.swift).
        WidgetSnapshotWriter.shared.attach(self)
        // So a watch command can drain at once while alive.
        WatchSyncManager.shared.attach(self)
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
            // Notification actions tapped while the app was closed
            // were queued by the delegate; run them now the store is
            // open, through the same commands as swipe.
            await NotificationManager.shared.drainPendingActions()
            // Tasks queued by Shortcuts or the share sheet while
            // the app was closed (PendingCapture).
            await drainPendingCaptures()
            // Likewise Live Activity buttons tapped while closed:
            // applied at their tap times, then the activity is
            // re-synced from the authoritative session.
            await FocusActivityController.shared.drainCommands()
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
        await NotificationManager.shared.refreshAuthorization()
        refreshAppleEvents()
        await NotificationManager.shared.drainPendingActions()
        await drainPendingCaptures()
        await FocusActivityController.shared.drainCommands()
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

    func refresh() async {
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
        // Mostly there are none, and then there is nothing to work out.
        let hasReminders = try await !store.page(Reminder.self, .allReminders, limit: 1).items.isEmpty
        reminderNotices = hasReminders ? try await ReminderPlanner(store).next(at: moment).notices : []
        // Every data change lands here (store changes, foreground,
        // housekeeping), so the notification schedule and badge are
        // rebuilt from exactly what the screens now show. A completed
        // or skipped item simply stops being scheduled.
        NotificationManager.shared.recompute(from: self)
        // The Focus Live Activity follows the same read: started,
        // updated or ended to match the session now on screen.
        // No-op when the Settings toggle is off or iOS has Live
        // Activities disabled for Calender.
        FocusActivityController.shared.sync(from: self)
        refreshAppleEvents()
        // Write-back mirrors from the same read, so completing,
        // trashing, editing and undoing all reconcile through one
        // path. No-op when off or when nothing changed.
        syncWriteBack()
        // Widgets draw from a snapshot of this same read, written
        // to the App Group; timelines reload only on real change.
        WidgetSnapshotWriter.shared.write(from: self)
    }

    // MARK: Apple Calendar write-back

    func syncWriteBack(force: Bool = false) {
        CalendarWriteBackManager.shared.sync(
            desired: writeBackDesired(), force: force
        )
    }

    /// What the mirror should contain, by scope. Precedence keeps
    /// one event per task where possible: work blocks first, then
    /// the deadline, then the planned day. Undated tasks never
    /// sync. Archived and trashed records are absent from
    /// `allTasks`, so they fall out of the mirror — which is how
    /// trash deletes the event and undo re-creates it.
    private func writeBackDesired() -> [WriteBackDesired] {
        guard AppSettings.writeBackEnabled else { return [] }
        let scope = AppSettings.writeBackScope
        let completeRemoves = AppSettings.writeBackCompleteRemoves
        let todayStart = todayDay.start(in: .current)
        let windowStart = todayStart.addingTimeInterval(-7 * 86_400)
        let archivedOrTrashed = Set(archivedTasks.map(\.id))
            .union(trashedTasks.map(\.id))
        let deadProjects = Set(archivedProjects.map(\.id))
            .union(trashedProjects.map(\.id))
        let taskByID = Dictionary(
            allTasks.map { ($0.id, $0.task) }, uniquingKeysWith: { first, _ in first }
        )

        var desired: [WriteBackDesired] = []
        var tasksWithBlocks: Set<UUID> = []
        for block in workBlocks {
            if let taskID = block.taskID {
                if archivedOrTrashed.contains(taskID) { continue }
                if completeRemoves, taskByID[taskID]?.isCompleted == true { continue }
            }
            if let projectID = block.projectID, deadProjects.contains(projectID) {
                continue
            }
            guard block.endDate >= windowStart else { continue }
            if let taskID = block.taskID { tasksWithBlocks.insert(taskID) }
            desired.append(WriteBackDesired(
                key: "block:\(block.id.uuidString)", kind: .block,
                ownerID: block.id, originalDay: nil, title: block.title,
                start: block.startDate, end: block.endDate, isAllDay: false
            ))
        }

        for row in allTasks {
            let task = row.task
            if completeRemoves && task.isCompleted { continue }
            // A repeating task syncs by occurrence (Everything
            // scope), not by a single deadline/planned event.
            if task.schedule != nil { continue }
            if tasksWithBlocks.contains(task.id) { continue }
            if let deadline = task.deadline {
                switch deadline.due {
                case .moment(let moment):
                    let length = task.estimatedDuration ?? 30 * 60
                    desired.append(WriteBackDesired(
                        key: "deadline:\(task.id.uuidString)", kind: .deadline,
                        ownerID: task.id, originalDay: nil, title: task.title,
                        start: moment.addingTimeInterval(-length),
                        end: moment, isAllDay: false
                    ))
                case .day(let day):
                    desired.append(allDayDesired(
                        key: "deadline:\(task.id.uuidString)", kind: .deadline,
                        ownerID: task.id, title: task.title, day: day
                    ))
                }
            } else if scope != .timed, let planned = task.plannedDay {
                desired.append(allDayDesired(
                    key: "planned:\(task.id.uuidString)", kind: .planned,
                    ownerID: task.id, title: task.title, day: planned
                ))
            }
        }

        if scope == .everything {
            // Routines and repeating tasks: the next 90 days of
            // occurrences. Completed/paused occurrences stay out,
            // which removes their events when complete-removes is
            // on; with it off, completed occurrences remain.
            let horizon = todayStart.addingTimeInterval(90 * 86_400)
            for row in occurrenceRows {
                if row.isPaused { continue }
                if completeRemoves && row.isCompleted { continue }
                guard row.effectiveDate >= windowStart,
                      row.effectiveDate <= horizon else { continue }
                let kind: WriteBackDesired.Kind =
                    row.owner.kind == .routine ? .routineOccurrence : .taskOccurrence
                let length = row.estimatedDuration ?? 30 * 60
                desired.append(WriteBackDesired(
                    key: "\(kind.rawValue):\(row.owner.id.uuidString):\(row.originalDay)",
                    kind: kind, ownerID: row.owner.id,
                    originalDay: row.originalDay, title: row.title,
                    start: row.effectiveDate,
                    end: row.effectiveDate.addingTimeInterval(length),
                    isAllDay: false
                ))
            }
        }
        return desired.sorted { $0.key < $1.key }
    }

    private func allDayDesired(
        key: String, kind: WriteBackDesired.Kind,
        ownerID: UUID, title: String, day: LocalDay
    ) -> WriteBackDesired {
        WriteBackDesired(
            key: key, kind: kind, ownerID: ownerID, originalDay: nil,
            title: title, start: day.start(in: .current),
            end: day.adding(days: 1).start(in: .current), isAllDay: true
        )
    }

    /// The conflict sheet's pick. "Keep Apple" moves the Calender
    /// record itself (through the same core actions as everywhere
    /// else); the other two only touch the mirror.
    func resolveWriteBack(_ conflict: WriteBackConflict, _ choice: WriteBackChoice) async {
        let manager = CalendarWriteBackManager.shared
        switch choice {
        case .keepCalender:
            manager.resolveKeepCalender(conflict)
        case .keepBoth:
            manager.resolveSuppress(conflict)
        case .keepApple:
            if conflict.reason == .edited {
                await applyAppleSide(conflict)
                manager.finishKeepApple(conflict)
            } else {
                // Deleted there, or edited after Calender let go:
                // keeping Apple means the mirror lets go too.
                manager.resolveSuppress(conflict)
            }
        }
        syncWriteBack(force: true)
        refreshAppleEvents()
    }

    /// Move the Calender record to where Apple Calendar put it.
    /// Occurrence titles are not applied: renaming one mirrored
    /// occurrence must not rename the whole series.
    private func applyAppleSide(_ conflict: WriteBackConflict) async {
        guard let store,
              let appleTitle = conflict.appleTitle,
              let appleStart = conflict.appleStart,
              let appleEnd = conflict.appleEnd else { return }
        let item = conflict.desired
        await reportingProblems {
            let actions = PlanningActions(store)
            switch item.kind {
            case .block:
                _ = try await actions.edit(
                    ScheduledWorkBlock.self, [item.ownerID],
                    action: "writeBackKeepApple", at: now
                ) { block in
                    block.title = appleTitle
                    block.startDate = appleStart
                    block.endDate = max(appleEnd, appleStart.addingTimeInterval(60))
                }
            case .deadline:
                _ = try await actions.edit(
                    TaskItem.self, [item.ownerID],
                    action: "writeBackKeepApple", at: now
                ) { task in
                    task.title = appleTitle
                    task.deadline = conflict.appleIsAllDay
                        ? Deadline(due: .day(LocalDay(containing: appleStart, in: .current)))
                        : Deadline(due: .moment(appleEnd))
                }
            case .planned:
                _ = try await actions.edit(
                    TaskItem.self, [item.ownerID],
                    action: "writeBackKeepApple", at: now
                ) { task in
                    task.title = appleTitle
                    task.plannedDay = LocalDay(containing: appleStart, in: .current)
                }
            case .routineOccurrence:
                if let day = item.originalDay {
                    _ = try await actions.occurrence(
                        .move(LocalDateTime(appleStart, in: .current)),
                        of: Routine.self, item.ownerID, on: day, at: now
                    )
                }
            case .taskOccurrence:
                if let day = item.originalDay {
                    _ = try await actions.occurrence(
                        .move(LocalDateTime(appleStart, in: .current)),
                        of: TaskItem.self, item.ownerID, on: day, at: now
                    )
                }
            }
        }
        // Re-read before the snapshot is updated, so the reconcile
        // that follows compares the moved record — not the stale
        // one — against the Apple side and cannot undo the move.
        await refresh()
    }

    /// Apple Calendar: re-read the shown calendars (never the
    /// write-back mirror) for the same window the calendar can
    /// show. No-op without permission or with none chosen.
    func refreshAppleEvents() {
        let today = now.today
        appleEvents = AppleCalendarManager.shared.events(
            from: today.adding(days: -400).start(in: .current),
            to: today.adding(days: 400).start(in: .current)
        )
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
        let rows = allTasks
        if let taskIndex { return taskIndex[id] }
        let index = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        taskIndex = index
        return index[id]
    }

    /// The occurrences whose time falls on this day, earliest first.
    func occurrences(on day: LocalDay) -> [CalendarOccurrence] {
        let rows = occurrenceRows
        if let occurrenceIndex { return occurrenceIndex[day] ?? [] }
        let index = Dictionary(grouping: rows) { LocalDay(containing: $0.effectiveDate, in: .current) }
        occurrenceIndex = index
        return index[day] ?? []
    }

    /// The Apple Calendar events that touch this day.
    func appleEvents(on day: LocalDay) -> [AppleCalendarEvent] {
        let events = appleEvents
        if let appleEventIndex { return appleEventIndex[day] ?? [] }
        var index: [LocalDay: [AppleCalendarEvent]] = [:]
        for event in events {
            for touched in event.days() { index[touched, default: []].append(event) }
        }
        appleEventIndex = index
        return index[day] ?? []
    }

    func tasks(inProject projectID: UUID) -> [TaskRow] {
        allTasks.filter { $0.task.projectID == projectID }
    }

    /// Every tag on a current or archived task, alphabetically. Tags have
    /// no records of their own, so this is derived, never stored: a tag
    /// nobody carries is simply not here.
    var allTags: [String] {
        Set(allTasks.flatMap(\.task.tags) + archivedTasks.flatMap(\.tags)).sorted()
    }

    /// Current tasks carrying `tag` (typed with or without its `+`).
    func tasks(tagged raw: String) -> [TaskRow] {
        guard let tag = TaskItem.normalizedTag(raw) else { return [] }
        return allTasks.filter { $0.task.tags.contains(tag) }
    }

    func progress(of project: Project) -> Double {
        // Milestones are not shown in the UI, so a project still set
        // to milestone-based progress counts by tasks instead. The
        // stored records and setting are left untouched.
        var project = project
        if project.progressMethod == .milestoneBased {
            project.progressMethod = .taskCount
        }
        return ProjectProgressCalculator.progress(
            for: project,
            tasks: allTasks.map(\.task),
            milestones: []
        )
    }

    /// Open tasks with no work block still ahead of them: the calendar's
    /// unscheduled tray.
    var unscheduledTasks: [TaskRow] {
        let scheduled = Set(workBlocks.filter { $0.endDate > Date() }.compactMap(\.taskID))
        return openTasks.filter { !scheduled.contains($0.id) && $0.task.schedule == nil }
    }

    /// Whether 3/4 is 4 March here.
    private static var monthComesFirst: Bool {
        DateFormatter.dateFormat(fromTemplate: "dM", options: 0, locale: .current)?.hasPrefix("M") ?? false
    }

    // MARK: Capture

    /// What would be saved. `#Project` and `@Area` resolve against the real
    /// projects and areas; an unknown name is kept in the entry so the sheet
    /// can warn about it, and is put back into the title when saving (it is
    /// never created silently). `+tag` needs no existing record and is
    /// never unknown. `tags` are tags the entry starts with (a capture
    /// sheet's tag picker, later); typed ones are added to them.
    func understood(
        _ text: String, plannedToday: Bool, projectID: UUID? = nil, categoryID: UUID? = nil,
        plannedDay: LocalDay? = nil, ignoring: [String] = [], tags: [String] = []
    ) -> TypedEntry {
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
            day: plannedDay ?? (plannedToday ? now.today : nil),
            tags: tags
        )
        return EntryParser(
            projects: projects, categories: categories, dayComesFirst: !Self.monthComesFirst,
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
                    if let first = assistantAgenda.overlaps(interval, besides: nil).first {
                        warnings.append("That overlaps “\(first.title)”.")
                    }
                }
            default:
                break
            }
        }
        return warnings
    }

    /// - Returns: The created task's ID, or nil if it was not saved.
    ///   Capture's Repeat button needs the ID to apply the chosen
    ///   repetition to exactly the task it just saved.
    /// - Parameter tags: Extra tags beyond the entry's own `+tag`s, for a
    ///   capture sheet that picks tags without typing them. Validated
    ///   before anything is saved, so a bad tag saves nothing.
    func add(_ entry: TypedEntry, tags: [String] = []) async -> UUID? {
        guard let store else { return nil }
        var entry = entry
        do {
            entry.addTags(try TaskItem.normalizedTags(tags))
        } catch {
            problem = "That tag cannot be used. Tags look like +errands: a letter, then letters, numbers, - or _."
            return nil
        }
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
        return isSaved ? created : nil
    }

    /// The Event|Task sheet's task: every field chosen explicitly,
    /// nothing parsed out of the title except `+tag`s (the sheet
    /// strips those before calling). A chosen time books a work
    /// block for the task, exactly as a typed scheduled time does;
    /// a chosen day without a time is the planned day. Both records
    /// are built and validated before either is saved, so a bad
    /// tag or range saves nothing. Returns the task's ID, or nil
    /// with `problem` set; if only the block fails, the task is
    /// saved and the problem says so, so saving again must not
    /// create a second task (the sheet keeps the ID).
    func addTask(
        title: String, notes: String, projectID: UUID?,
        categoryID: UUID?, tags: [String], plannedDay: LocalDay?,
        scheduledStart: Date?, durationMinutes: Int
    ) async -> UUID? {
        guard let store else { return nil }
        let task: TaskItem
        let block: ScheduledWorkBlock?
        do {
            task = try TaskItem(
                title: title, notes: notes, categoryID: categoryID,
                projectID: projectID, tags: tags,
                plannedDay: scheduledStart == nil ? plannedDay : nil,
                estimatedDuration: scheduledStart == nil
                    ? nil : TimeInterval(max(1, durationMinutes) * 60),
                createdAt: now.date, updatedAt: now.date
            )
            block = try scheduledStart.map { start in
                try ScheduledWorkBlock(
                    taskID: task.id, projectID: projectID,
                    title: task.title, startDate: start,
                    endDate: start + TimeInterval(max(1, durationMinutes) * 60),
                    createdAt: now.date, updatedAt: now.date
                )
            }
        } catch {
            problem = Self.text(for: error)
            return nil
        }
        var created: UUID?
        let isSaved = await reportingProblems {
            try await PlanningActions(store).create(task, at: now)
            created = task.id
        }
        guard isSaved, let created else { return nil }
        if let block {
            await reportingProblems {
                do {
                    try await PlanningActions(store).create(block, at: now)
                } catch {
                    problem = "The task was saved, but its time could "
                        + "not be booked: \(Self.text(for: error))"
                    throw error
                }
            }
        }
        return created
    }

    /// The Event|Task sheet's event. An event created here is a
    /// manual work block — the core record that carries a project
    /// and a start/end (all-day is a midnight-to-midnight span).
    /// External event snapshots are never fabricated: they belong
    /// to Apple/Google and arrive read-only. Returns false with
    /// `problem` set when nothing was saved.
    func addEvent(
        title: String, projectID: UUID?, start: Date, end: Date
    ) async -> Bool {
        guard let store else { return false }
        return await reportingProblems {
            let block = try ScheduledWorkBlock(
                projectID: projectID, title: title,
                startDate: start, endDate: end,
                createdAt: now.date, updatedAt: now.date
            )
            try await PlanningActions(store).create(block, at: now)
        }
    }

    /// Events of one project the user created here (work blocks
    /// with no task of their own), soonest first. A task's booked
    /// block is not listed again as an event.
    func events(inProject projectID: UUID) -> [ScheduledWorkBlock] {
        workBlocks
            .filter { $0.projectID == projectID && $0.taskID == nil }
            .sorted { $0.startDate < $1.startDate }
    }

    /// The whole event moves to `day`, keeping its times (and its all-day
    /// shape). Undoable, like a task reschedule.
    func moveEvent(_ block: ScheduledWorkBlock, to day: LocalDay) async {
        guard let store else { return }
        let note = conflict(day: day, time: block, deadline: nil)
        await reportingProblems {
            let entry = try await PlanningActions(store).moveBlock(block.id, to: day, at: now)
            offerUndo(entry, message: "“\(block.title)” moved to \(day.shortText)" + (note.map { ". \($0)" } ?? ""))
        }
    }

    /// Saves an event that was edited. Returns false with `problem` set when nothing was saved.
    func updateEvent(_ block: ScheduledWorkBlock, title: String, projectID: UUID?, start: Date, end: Date) async -> Bool {
        guard let store else { return false }
        return await reportingProblems {
            try await PlanningActions(store).edit(ScheduledWorkBlock.self, [block.id], action: "workBlockEdited", at: now) {
                ($0.title, $0.projectID, $0.startDate, $0.endDate) = (title, projectID, start, end)
            }
        }
    }

    /// Whether a booked time already starts tomorrow, so moving it
    /// there would do nothing.
    func isTomorrow(_ block: ScheduledWorkBlock) -> Bool {
        LocalDay(containing: block.startDate, in: .current) == todayDay.adding(days: 1)
    }

    /// Long swipe-right on an event: to Trash, with Undo. Only
    /// blocks created here can go; external events are read-only.
    func trashEvent(_ block: ScheduledWorkBlock) async {
        guard let store else { return }
        await reportingProblems {
            let entry = try await PlanningActions(store).trash(
                [block.recordID], keepDays: AppSettings.trashKeepDays,
                at: now
            )
            offerUndo(
                entry,
                message: "Deleted \u{201C}\(block.title)\u{201D} to Trash",
                feedback: .warning
            )
        }
    }

    /// Tasks queued outside the app — Add Task shortcut, share
    /// sheet — created through the same parser as typed capture,
    /// so @Area/#Project/dates mean the same thing and creation
    /// lands in history with Undo. A capture whose text parses to
    /// no title (only "@Life", say) is dropped with a problem
    /// shown, never saved as an empty task; a save that fails
    /// keeps its capture and the rest queued for the next drain.
    /// A capture leaves the queue only after its task is saved.
    func drainPendingCaptures() async {
        guard state == .ready, store != nil else { return }
        // Two at once would add the same capture twice.
        guard !isAddingCaptures else { return }
        isAddingCaptures = true
        defer { isAddingCaptures = false }
        // Read again each time: another can arrive while one is saved.
        while let capture = PendingCapture.loadQueue().first {
            let plannedDay = capture.plannedDay.flatMap { text -> LocalDay? in
                let parts = text.split(separator: "-").map { Int($0) }
                guard parts.count == 3, let year = parts[0],
                      let month = parts[1], let day = parts[2]
                else { return nil }
                return try? LocalDay(year: year, month: month, day: day)
            }
            let entryText = capture.notes.isEmpty
                ? capture.text
                : capture.text + "\n" + capture.notes
            let entry = understood(
                entryText, plannedToday: false, plannedDay: plannedDay
            )
            if entry.title.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty {
                problem = "A shared task had no title, so it was not added."
            } else if await add(entry) == nil {
                return
            }
            // Only now. If the app ends just before this, the task is
            // there twice, which is better than not at all.
            PendingCapture.remove(capture.id)
        }
    }

    // MARK: Ask

    /// What Ask understood, as changes to show. Nothing is saved.
    func assistantPlan(_ requests: [AssistantRequest]) -> AssistantPlanner.Result {
        AssistantPlanner(
            rows: openTasks, projects: projects, categories: categories, dayComesFirst: !Self.monthComesFirst,
            firstWeekday: AppSettings.resolvedFirstWeekday, events: workBlocks.filter { $0.endDate > now.date }
        ).plan(requests, at: now)
    }

    var assistantNow: Moment { now }

    var assistantReader: AssistantReader {
        AssistantReader(
            places: projects.map(\.title) + categories.map(\.name), dayComesFirst: !Self.monthComesFirst,
            firstWeekday: AppSettings.resolvedFirstWeekday
        )
    }

    /// Everything that takes time, with what is done or paused left out.
    var assistantAgenda: AssistantAgenda {
        let day = todayDay.start(in: .current)
        let window = DateInterval(start: day, end: todayDay.adding(days: 400).start(in: .current))
        let open = workBlocks.filter { block in
            guard !block.isAllDaySpan else { return false }
            return block.taskID.map { taskRow($0)?.task.isCompleted == false } ?? true
        }
        let own = (try? PlanningCoordinator().evaluateConflicts(for: window, events: events, workBlocks: open)) ?? []
        var items = own.map { AssistantAgenda.Item(id: "\($0.sourceID)", title: $0.title, interval: $0.interval) }
        // A repeating task without a length only marks its day.
        items += occurrenceRows.filter { !$0.isCompleted && !$0.isPaused && $0.effectiveDate >= day }.compactMap { row in
            guard let length = row.estimatedDuration ?? (row.owner.kind == .routine ? assistantDuration : nil), length > 0 else { return nil }
            return .init(id: row.id, title: row.title, interval: DateInterval(start: row.effectiveDate, duration: length))
        }
        items += appleEvents.filter { !$0.isAllDay && $0.end > max($0.start, day) }.map {
            .init(id: "apple-\($0.id)", title: $0.title, interval: DateInterval(start: $0.start, end: $0.end))
        }
        return AssistantAgenda(items)
    }

    /// The cards of one answer. Each is checked against the calendar and against the cards before it.
    func assistantCards(_ proposals: [AssistantProposal]) -> [AskSession.Card] {
        var agenda = assistantAgenda
        return proposals.map { assistantCard($0, &agenda) }
    }

    /// When it would be, and what it moves. Nil if it takes no time of the day.
    private func assistantTime(_ proposal: AssistantProposal) -> (interval: DateInterval, moving: String?)? {
        func start(_ when: TypedEntry.When) -> Date? {
            guard when.meaning == .scheduled, let time = when.time else { return nil }
            return try? LocalDateTime(day: when.day, hour: time.hour, minute: time.minute).date(in: .current)
        }
        switch proposal.change {
        case .add(let when?, _, _, _):
            let length = proposal.minutes.map { TimeInterval($0 * 60) } ?? assistantDuration
            return start(when).map { (DateInterval(start: $0, duration: length), nil) }
        case .move(let id, let when):
            let own = taskRow(id)?.nextBlock
            let length = proposal.minutes.map { TimeInterval($0 * 60) } ?? own?.duration ?? taskRow(id)?.task.estimatedDuration ?? assistantDuration
            return start(when).map { (DateInterval(start: $0, duration: max(60, length)), own?.id.uuidString) }
        case .event(let interval, false, _): return (interval, nil)
        case .moveEvent(let id, let interval, false): return (interval, id.uuidString)
        case .edit(let id, .length(let minutes)):
            return taskRow(id.id)?.nextBlock.map { (DateInterval(start: $0.startDate, duration: TimeInterval(minutes * 60)), $0.id.uuidString) }
        case .addRepeating(_, let start, _, _):
            guard let minutes = proposal.minutes else { return nil }
            let date = start.date(in: .current)
            return (DateInterval(start: date, duration: TimeInterval(minutes * 60)), nil)
        default: return nil
        }
    }

    /// What to know before approving it, and better times if there are any.
    private func assistantWarning(_ proposal: AssistantProposal, _ agenda: inout AssistantAgenda) -> (text: String?, times: [Date]) {
        var lines: [String] = [], times: [Date] = []
        if let (interval, moving) = assistantTime(proposal) {
            if AppSettings.conflictWarnings {
                let found = agenda.overlaps(interval, besides: moving)
                if let first = found.first {
                    let rest = found.count > 1 ? " and \(found.count - 1) more" : ""
                    let isRepeating = if case .addRepeating = proposal.change { true } else { false }
                    lines.append("\(isRepeating ? "The first one" : "That") overlaps “\(first.title)” (\(first.interval.start.rangeText(to: first.interval.end)))\(rest).")
                    times = agenda.freeStarts(near: interval, besides: moving, at: now)
                        .filter { proposal.at($0, in: .current) != nil }
                }
            }
            agenda.set(.init(id: moving ?? UUID().uuidString, title: proposal.title, interval: interval))
        } else if AppSettings.conflictWarnings, let day = assistantDay(proposal), isWorkingDayFull(day) {
            lines.append("That day has no free time left in your working hours.")
        }
        switch proposal.change {
        case .move(let id, let when) where when.meaning != .deadline:
            if let day = taskRow(id)?.task.deadline?.day, day < when.day { lines.append("That is after its deadline, \(day.shortText).") }
        case .delete(let id):
            if id.kind == .workBlock { agenda.remove(id.id.uuidString) }
            if id.kind == .task {
                if taskRow(id.id)?.task.schedule != nil { lines.append("It repeats. This removes every time of it.") }
                if let block = taskRow(id.id)?.nextBlock { agenda.remove(block.id.uuidString) }
            }
        default: break
        }
        return (lines.isEmpty ? nil : lines.joined(separator: " "), times)
    }

    /// The day of a task that gets no time.
    private func assistantDay(_ proposal: AssistantProposal) -> LocalDay? {
        switch proposal.change {
        case .add(let when?, _, _, _) where when.meaning == .plannedDay: when.day
        case .move(_, let when) where when.meaning == .plannedDay: when.day
        default: nil
        }
    }

    func assistantCard(_ proposal: AssistantProposal, _ agenda: inout AssistantAgenda) -> AskSession.Card {
        func text(_ date: Date) -> String {
            date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        }
        func start(_ when: TypedEntry.When) -> Date? {
            when.time.flatMap { try? LocalDateTime(day: when.day, hour: $0.hour, minute: $0.minute).date(in: .current) }
        }
        func text(_ when: TypedEntry.When) -> String {
            let words = start(when).map(text)
                ?? when.day.start(in: .current).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            return when.meaning == .deadline ? "Due \(words)" : words
        }
        func text(_ reminder: AssistantProposal.Reminder) -> String {
            switch reminder {
            case .at(let date): return "Reminder \(text(date))"
            case .before(0): return "Reminder at its time"
            case .before(let minutes):
                let words = Duration.seconds(minutes * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide))
                return "Reminder \(words) before"
            }
        }
        func text(_ interval: DateInterval, _ isAllDay: Bool) -> String {
            let day = interval.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            guard isAllDay else { return "\(day), \(interval.start.rangeText(to: interval.end))" }
            let last = LocalDay(containing: interval.end, in: .current).adding(days: -1)
            return last == LocalDay(containing: interval.start, in: .current) ? "\(day), all day" : "\(day) – \(last.shortText)"
        }
        var details: [String]
        var symbol = "checkmark.circle"
        var isReminder = false
        switch proposal.change {
        case .add(let when, let projectID, let categoryID, let reminder):
            details = ["New task", when.map(text), proposal.minutes.map { durationText(TimeInterval($0 * 60)) },
                       proposal.priority.map { "\($0)".capitalized + " priority" }, reminder.map(text), project(projectID)?.title ?? category(categoryID)?.name]
                .compactMap { $0 }
            symbol = "plus.circle"
            isReminder = reminder != nil
        case .move(let id, let when):
            let row = taskRow(id)
            let old = when.meaning == .deadline
                ? row?.task.deadline.map { "Due \($0.text)" }
                : row?.nextBlock.map { text($0.startDate) } ?? row?.task.plannedDay?.shortText
            // The deadline shows why a planned time is where it is.
            let due = when.meaning == .deadline ? nil : row?.task.deadline.map { "Due \($0.day.shortText)" }
            details = [[old, text(when)].compactMap { $0 }.joined(separator: " → "), proposal.minutes.map { durationText(TimeInterval($0 * 60)) }, due].compactMap { $0 }
            symbol = "calendar"
        case .finish(let id):
            let row = taskRow(id)
            details = ["Mark as done", row?.nextBlock.map { text($0.startDate) } ?? row?.task.plannedDay?.shortText ?? row?.task.deadline.map { "Due \($0.day.shortText)" },
                       project(row?.task.projectID)?.title ?? category(row?.task.categoryID)?.name].compactMap { $0 }
        case .addRepeating(let rule, let start, let projectID, let categoryID):
            let first = "First \(text(start.date(in: .current)))"
            details = ["New repeating task", RepetitionDraft.summary(of: rule, start: start), first,
                       proposal.minutes.map { durationText(TimeInterval($0 * 60)) },
                       proposal.priority.map { "\($0)".capitalized + " priority" }, project(projectID)?.title ?? category(categoryID)?.name]
                .compactMap { $0 }
            symbol = "repeat"
        case .event(let interval, let isAllDay, let projectID):
            details = ["New event", text(interval, isAllDay), project(projectID)?.title].compactMap { $0 }
            symbol = "calendar.badge.plus"
        case .moveEvent(let id, let interval, let isAllDay):
            let old = workBlocks.first { $0.id == id }
            details = [[old.map { text(DateInterval(start: $0.startDate, end: $0.endDate), $0.isAllDaySpan) }, text(interval, isAllDay)]
                .compactMap { $0 }.joined(separator: " → ")]
            symbol = "calendar"
        case .delete(let id):
            let row = id.kind == .task ? taskRow(id.id) : nil
            let day = id.kind == .task ? row?.task.plannedDay?.shortText ?? row?.task.deadline.map { "Due \($0.day.shortText)" }
                : workBlocks.first { $0.id == id.id }.map { text(DateInterval(start: $0.startDate, end: $0.endDate), $0.isAllDaySpan) }
            details = [id.kind == .task ? "Move this task to the Trash" : "Move this event to the Trash", day,
                       project(row?.task.projectID)?.title ?? category(row?.task.categoryID)?.name].compactMap { $0 }
            symbol = "trash"
        case .edit(let id, let edit):
            let task = id.kind == .task ? taskRow(id.id)?.task : nil
            switch edit {
            case .title(let title): details = ["New name: \(title)"]
            case .priority(let priority):
                details = ["Priority: " + [task.map { "\($0.priority)".capitalized }, "\(priority)".capitalized].compactMap { $0 }.joined(separator: " → ")]
            case .note(let text): details = ["Note: \(text)"]
            case .project(let project): details = ["Move to the project \(self.project(project)?.title ?? "")"]
            case .category(let category): details = ["Move to the area \(self.category(category)?.name ?? "")"]
            case .length(let minutes):
                let old = task?.estimatedDuration.map(durationText)
                details = ["Length: " + [old, durationText(TimeInterval(minutes * 60))].compactMap { $0 }.joined(separator: " → ")]
            }
            symbol = "pencil"
        case .remindOfEvent(let id, let minutes):
            details = [text(.before(minutes: minutes)), workBlocks.first { $0.id == id }.map { text($0.startDate) }].compactMap { $0 }
            symbol = "bell"
            isReminder = true
        case .remind(_, let reminder):
            details = [text(reminder)]
            symbol = "bell"
            isReminder = true
        }
        if let minutes = proposal.minutesBefore {
            details.append(text(.before(minutes: minutes)))
            isReminder = true
        }
        let warning = assistantWarning(proposal, &agenda)
        return AskSession.Card(
            proposal: proposal, title: proposal.title, detail: details.joined(separator: " · "),
            symbol: symbol, warning: warning.text, times: warning.times, isReminder: isReminder
        )
    }

    var assistantDuration: TimeInterval {
        let minutes = AppSettings.defaultDurationMinutes
        return TimeInterval((minutes > 0 ? minutes : 30) * 60)
    }

    /// Saves one approved change, and returns the entry that undoes it.
    func carryOut(_ proposal: AssistantProposal) async -> Result<UUID, AskProblem> {
        guard let store else { return .failure(AskProblem(text: "Your data is not open.")) }
        do {
            return .success(try await PlanningActions(store).carryOut(
                proposal, blockDuration: assistantDuration, keepDays: AppSettings.trashKeepDays, at: now
            ).id)
        } catch AssistantError.hasOpenSubtasks {
            return .failure(AskProblem(text: "Complete its subtasks first."))
        } catch AssistantError.hasNoTime {
            return .failure(AskProblem(text: "It has no time any more, so nothing can come before it."))
        } catch {
            return .failure(AskProblem(text: Self.text(for: error)))
        }
    }

    /// Returns a readable problem, or nil.
    func undoAssistant(_ entry: UUID) async -> String? {
        guard let store else { return "Your data is not open." }
        do {
            try await store.undo(entry, at: now.date)
            return nil
        } catch {
            return Self.text(for: error)
        }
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

    /// The booked time that stands for a task; see `PlanningActions.booking`.
    func booking(of row: TaskRow) -> ScheduledWorkBlock? {
        row.nextBlock ?? PlanningActions.booking(of: row.task, among: workBlocks.filter { $0.taskID == row.id }, at: now)
    }

    /// Moves a task to another day, with its booked time: `block` if the card
    /// shows one, else the one that stands for it. The deadline is left alone:
    /// rescheduling when you will do something is not moving when it is due.
    func reschedule(_ row: TaskRow, to day: LocalDay, block: ScheduledWorkBlock? = nil) async {
        guard let store else { return }
        let booked = block ?? booking(of: row)
        let note = conflict(day: day, time: booked, deadline: row.task.deadline)
        await reportingProblems {
            let entry = try await PlanningActions(store).place(row.id, .day(day), booking: booked?.id, at: now)
            offerUndo(entry, message: "“\(row.task.title)” planned for \(day.shortText)" + (note.map { ". \($0)" } ?? ""))
        }
    }

    // MARK: Conflicts

    /// What is wrong with doing something then, in one sentence: it would be
    /// after its deadline, or at the time of something else. Nil if nothing is.
    func conflict(start: Date?, day: LocalDay, length: TimeInterval, deadline: Deadline?, besides id: UUID?) -> String? {
        if let deadline {
            let isLate = switch deadline.due {
            case .day(let due): day > due
            case .moment(let due): start.map { $0 >= due } ?? (day > deadline.day)
            }
            if isLate { return "That is after its deadline, \(deadline.text)." }
        }
        guard AppSettings.conflictWarnings, let start else { return nil }
        let interval = DateInterval(start: start, duration: max(60, length))
        return assistantAgenda.overlaps(interval, besides: id?.uuidString).first.map {
            "That overlaps “\($0.title)”, \($0.interval.start.rangeText(to: $0.interval.end))."
        }
    }

    /// The same for a booked time that goes to another day.
    private func conflict(day: LocalDay, time block: ScheduledWorkBlock?, deadline: Deadline?) -> String? {
        let start = block.flatMap { $0.isAllDaySpan ? nil : LocalDateTime($0.startDate, in: .current).on(day).date(in: .current) }
        return conflict(start: start, day: day, length: block?.duration ?? 0, deadline: deadline, besides: block?.id)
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

// MARK: Task editor

    /// What the editor saves in one go. Project is separate because
    /// moving a task to a project is a core move (subtasks and work
    /// blocks go with it), not a field edit.
    struct TaskEdits {
        var title: String
        var notes: String
        var categoryID: UUID?
        var projectID: UUID?
        var plannedDay: LocalDay?
        var deadline: Deadline?
        var estimatedDuration: TimeInterval?
        var priority: Priority
        /// Canonical or as typed (`+errands`); normalized on save, and a
        /// tag that cannot be one refuses the whole save.
        var tags: [String] = []
        /// Nil leaves the task where it is. Else it decides `plannedDay` too.
        var placement: TaskPlacement?
        /// The booked time that `placement` changes.
        var bookingID: UUID?
    }

    /// Saves the editor. Returns a readable problem, or nil. The
    /// title is validated before anything moves, so a refused save
    /// changes nothing; the field edit and the project move are two
    /// history entries (each undoable), fields first so a failed
    /// move never strands the task in a new project with old fields
    /// the user thought they had changed.
    func saveTaskEdits(_ task: TaskItem, _ edits: TaskEdits) async -> String? {
        guard let store else { return "Your data is not open." }
        let title = edits.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "A title is needed. Nothing was changed." }
        // Moving a subtask to a project would take it from its parent.
        guard task.parentTaskID == nil || edits.projectID == task.projectID else {
            return "A subtask stays in its parent's project. Nothing was changed."
        }
        let tags: [String]
        do {
            tags = try TaskItem.normalizedTags(edits.tags)
        } catch {
            return "That tag cannot be used. Tags look like +errands: a letter, then letters, numbers, - or _. Nothing was changed."
        }
        do {
            let actions = PlanningActions(store)
            // The day and the booked time change together, so that every
            // screen shows the same.
            try await actions.place(
                task.id, edits.placement, booking: edits.bookingID, action: "taskEdited", at: now
            ) { item in
                item.title = title
                item.notes = edits.notes
                item.categoryID = edits.categoryID
                if edits.placement == nil { item.plannedDay = edits.plannedDay }
                item.deadline = edits.deadline
                item.estimatedDuration = edits.estimatedDuration
                item.priority = edits.priority
                item.tags = tags
            }
            if edits.projectID != task.projectID {
                try await actions.move([task.id], toProject: edits.projectID, at: now)
            }
            return nil
        } catch {
            return Self.text(for: error)
        }
    }

    /// Adds a subtask under `parent`, inheriting its area; the core
    /// files it in the parent's project. Returns a problem, or nil.
    func addSubtask(to parent: TaskItem, title: String, tags: [String] = []) async -> String? {
        guard let store else { return "Your data is not open." }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "A title is needed." }
        do {
            let subtask = try TaskItem(
                title: trimmed,
                categoryID: parent.categoryID,
                parentTaskID: parent.id,
                tags: tags,
                createdAt: now.date, updatedAt: now.date
            )
            try await PlanningActions(store).create(subtask, at: now)
            return nil
        } catch {
            return Self.text(for: error)
        }
    }

    /// Direct subtasks of a task, in manual order, completed included.
    func subtasks(of taskID: UUID) -> [TaskRow] {
        allTasks
            .filter { $0.task.parentTaskID == taskID }
            .sorted { $0.task.sortOrder < $1.task.sortOrder }
    }

    // MARK: History ledger

    /// One load of the ledger: newest first, with each entry's undo
    /// state, so a row knows whether swiping it can do anything.
    struct HistorySnapshot {
        var entries: [HistoryEntry] = []
        var undoStates: [UUID: UndoState] = [:]
        var toggles = HistoryToggles([])
    }

    func loadHistory(limit: Int = 120) async -> HistorySnapshot {
        guard let store else { return HistorySnapshot() }
        do {
            let entries = try await store.history(of: nil, before: nil, limit: limit)
            var states: [UUID: UndoState] = [:]
            for entry in entries {
                states[entry.id] = try await store.undoState(of: entry.id)
            }
            return HistorySnapshot(
                entries: entries, undoStates: states, toggles: HistoryToggles(entries)
            )
        } catch {
            problem = Self.text(for: error)
            return HistorySnapshot()
        }
    }

    /// Undoes one history entry — or redoes, when the entry passed
    /// is itself an undo (undoing an undo is the redo; the core
    /// keeps both rows). Refuses honestly when the entry was changed
    /// since or erased. Returns a problem, or nil.
    func toggleHistory(_ entry: HistoryEntry) async -> String? {
        guard let store else { return "Your data is not open." }
        do {
            if undoOffer?.id == entry.id { dismissUndo() }
            try await store.undo(entry.id, at: now.date)
            return nil
        } catch {
            return Self.text(for: error)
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
    ///
    /// A past day is never changed silently: the effect on the
    /// streak is worked out first, the user is asked, and only then
    /// is the core's past correction (`confirmPast…`) saved. The
    /// app target does not link RecurrenceEngine, so the streak
    /// preview is counted from the same loaded occurrences the
    /// screens show, with this one occurrence changed in the copy.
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
            let change = PastChange(
                action: action, row: row,
                streakBefore: streak(of: row, changing: nil),
                streakAfter: streak(of: row, changing: action)
            )
            guard await confirm(Self.question(action, row, change)) else { return nil }
            return try await savePastChange(change, in: actions)
        }
    }

    /// A past correction waiting for the user's answer.
    struct PastChange {
        let action: PlanningActions.OccurrenceAction
        let row: CalendarOccurrence
        let streakBefore: Int?
        let streakAfter: Int?
    }

    /// The routine's streak as the screens count it, optionally with
    /// `action` applied to `row` in a copy. Nil for a task (no streak).
    private func streak(
        of row: CalendarOccurrence,
        changing action: PlanningActions.OccurrenceAction?
    ) -> Int? {
        guard row.owner.kind == .routine else { return nil }
        var rows = occurrenceRows
        if let action {
            switch action {
            case .complete:
                rows = rows.map { $0.id == row.id ? $0.with(isCompleted: true) : $0 }
            case .undo:
                rows = rows.map { $0.id == row.id ? $0.with(isCompleted: false) : $0 }
            case .skip:
                rows.removeAll { $0.id == row.id }
            case .move(let start):
                rows = rows.map {
                    $0.id == row.id
                        ? $0.with(effectiveDate: start.date(in: .current)) : $0
                }
            }
        }
        return Self.streak(of: row.owner.id, in: rows, today: todayDay)
    }

    private func savePastChange(
        _ change: PastChange, in actions: PlanningActions
    ) async throws -> HistoryEntry {
        let edit = PastEdit(
            action: change.action, day: change.row.originalDay,
            today: todayDay, date: now.date,
            completedAt: change.row.effectiveDate
        )
        switch change.row.owner.kind {
        case .routine:
            return try await actions.edit(
                Routine.self, [change.row.owner.id],
                action: "occurrenceCorrectedInPast", at: now
            ) { try edit.apply(to: &$0) }
        case .task:
            return try await actions.edit(
                TaskItem.self, [change.row.owner.id],
                action: "occurrenceCorrectedInPast", at: now
            ) { try edit.apply(to: &$0) }
        default:
            throw ActionError.notRepeating(change.row.owner)
        }
    }

    /// One past correction, as Sendable values for the edit closure.
    private struct PastEdit: Sendable {
        enum Kind: Sendable { case complete, skip, undo, move }
        let kind: Kind
        let moveStart: LocalDateTime?
        let day: LocalDay
        let today: LocalDay
        let date: Date
        let completedAt: Date

        init(
            action: PlanningActions.OccurrenceAction, day: LocalDay,
            today: LocalDay, date: Date, completedAt: Date
        ) {
            switch action {
            case .complete: (kind, moveStart) = (.complete, nil)
            case .skip: (kind, moveStart) = (.skip, nil)
            case .undo: (kind, moveStart) = (.undo, nil)
            case .move(let start): (kind, moveStart) = (.move, start)
            }
            self.day = day
            self.today = today
            self.date = date
            self.completedAt = completedAt
        }

        func apply<Item: RepeatingItem>(to item: inout Item) throws {
            switch kind {
            case .complete:
                _ = try item.confirmPastCompletion(
                    on: day, completedAt: completedAt, today: today, at: date
                )
            case .skip:
                _ = try item.confirmPastSkip(on: day, today: today, at: date)
            case .undo:
                _ = try item.confirmPastUndo(on: day, today: today, at: date)
            case .move:
                if let moveStart {
                    _ = try item.confirmPastMove(
                        on: day, to: moveStart, today: today, at: date
                    )
                }
            }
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
        _ row: CalendarOccurrence, day: LocalDay? = nil, undoMessage: String? = nil
    ) async -> OccurrenceOutcome {
        await move(row, to: day ?? todayDay.adding(days: 1), undoMessage: undoMessage)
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
    /// next one on if this one is past or already completed. Only for
    /// rules where one day later is unambiguous (daily, weekly,
    /// selected weekdays, every-X-days); monthly, quarterly, yearly
    /// and custom series are refused and pointed at the repetition
    /// editor. Implemented as a core schedule change from the next
    /// open occurrence, so the past, completions, skips and moves
    /// keep exactly what they had, and the series' count goes on.
    func moveFutureOccurrencesOneDayLater(_ row: CalendarOccurrence) async -> OccurrenceOutcome {
        guard let store else { return .failed("Your data is not open.") }
        do {
            let schedule: RecurrenceSchedule?
            switch row.owner.kind {
            case .routine:
                schedule = routines.first { $0.id == row.owner.id }?.schedule
            case .task:
                schedule = taskRow(row.owner.id)?.task.schedule
            default:
                schedule = nil
            }
            let floor = max(row.originalDay, todayDay)
            guard let next = occurrenceRows
                .filter({
                    $0.owner == row.owner && $0.originalDay >= floor
                        && !$0.isCompleted
                })
                .min(by: { $0.originalDay < $1.originalDay }),
                // The rule that this occurrence comes from; today's may
                // be an earlier one.
                let plan = schedule?.version(on: next.originalDay)?.plan
            else {
                throw SeriesError.nothingAhead
            }
            var rule = plan.rule
            switch rule.frequency {
            case .daily, .weekly, .everyXDays:
                break
            case .selectedWeekdays:
                let weekdays = rule.weekdays ?? []
                if rule.interval > 1, weekdays.contains(.sunday) {
                    throw SeriesError.shiftWouldSplitWeek
                }
                rule.weekdays = Set(weekdays.map {
                    Weekday(rawValue: $0.rawValue % 7 + 1) ?? $0
                })
            case .monthly, .quarterly, .yearly, .custom:
                throw SeriesError.cannotShift
            }
            // The count belongs to the series; nil keeps it.
            rule.occurrenceLimit = nil
            rule.anchorDayOfMonth = nil
            rule.monthlyPosition = nil
            if case .onDay(let end) = rule.end {
                rule.end = .onDay(end.adding(days: 1))
            }
            let shiftedRule = rule
            let start = LocalDateTime(next.originalDate, in: .current)
                .on(next.originalDay.adding(days: 1))
            let effectiveFrom = next.originalDay
            let today = todayDay
            if let planned = schedule?.plannedChange(
                onOrAfter: effectiveFrom, today: today
            ), !(await confirm(Self.replacing(planned, of: row.title))) {
                return .cancelled
            }
            let date = now.date
            let actions = PlanningActions(store)
            switch row.owner.kind {
            case .routine:
                try await actions.edit(
                    Routine.self, [row.owner.id],
                    action: "seriesShiftedOneDayLater", at: now
                ) {
                    try $0.changeSchedule(
                        to: shiftedRule, start: start, effectiveFrom: effectiveFrom,
                        today: today, replacingUpcoming: true, at: date
                    )
                }
            case .task:
                try await actions.edit(
                    TaskItem.self, [row.owner.id],
                    action: "seriesShiftedOneDayLater", at: now
                ) {
                    try $0.changeSchedule(
                        to: shiftedRule, start: start, effectiveFrom: effectiveFrom,
                        today: today, replacingUpcoming: true, at: date
                    )
                }
            default:
                throw ActionError.notRepeating(row.owner)
            }
            return .done
        } catch {
            return .failed(Self.text(for: error))
        }
    }

    private static func replacing(_ planned: ScheduleVersion, of title: String) -> Question {
        let day = planned.effectiveFrom.shortText
        return Question(
            title: "Replace what is planned?",
            message: planned.plan == nil
                ? "“\(title)” is set to end on \(day). Shifting the series removes that end, so it goes on."
                : "“\(title)” already has a change planned from \(day). Shifting the series replaces that change.",
            confirmTitle: "Shift and Replace"
        )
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

    // MARK: Projects and areas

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
    /// that tap, and the time must still be free when it is booked. A
    /// planned day moves along with it.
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
            try await PlanningActions(store).place(task.id, .time(interval.start, length: interval.duration), at: now)
        }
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

    /// `date` is when the action happened. In-app buttons use now;
    /// a Live Activity button queued while the app was closed is
    /// applied at its tap time, so focused time stays honest.
    func focus(_ action: PlanningActions.FocusAction, at date: Date? = nil) async {
        guard let store, let session = focusSession else { return }
        let finishedTaskID = action == .finish ? session.taskID : nil
        let moment = date.map { Moment($0, in: .current) } ?? now
        let done = await reportingProblems {
            try await PlanningActions(store).focus(action, session.id, at: moment)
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

    @discardableResult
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
            if categoryID != project.categoryID {
                try await PlanningActions(store).move(project: project.id, toCategory: categoryID, at: now)
            }
            try await PlanningActions(store).edit(
                Project.self, [project.id], action: "projectChanged", at: now
            ) { item in
                item.title = trimmed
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
            let entry = try await PlanningActions(store).edit(
                Project.self, [project.id], action: "projectArchived", at: now
            ) { $0.archive(at: date) }
            offerUndo(entry, message: "Archived “\(project.title)”")
        }
    }

    /// From the long-press menu: one thing at a time, with Undo.
    @discardableResult
    func changeProject(
        _ project: Project, _ message: String, title: String? = nil, colorHex: String? = nil
    ) async -> Bool {
        guard let store else { return false }
        return await reportingProblems {
            let entry = try await PlanningActions(store).edit(
                Project.self, [project.id], action: "projectChanged", at: now
            ) { item in
                if let title { item.title = title }
                if let colorHex { item.colorHex = colorHex }
            }
            offerUndo(entry, message: message)
        }
    }

    /// Its tasks go along, except those with an area of their own.
    func moveProject(_ project: Project, to area: Domain.Category?) async {
        guard let store, project.categoryID != area?.id else { return }
        await reportingProblems {
            let entry = try await PlanningActions(store).move(project: project.id, toCategory: area?.id, at: now)
            offerUndo(entry, message: "Moved “\(project.title)” to \(area?.name ?? "no area")")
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

    /// Deletes a project to Trash, with its tasks.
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

    // MARK: Repetition editor

    /// Areas → New Routine. Returns a readable problem, or nil.
    func createRoutine(
        title: String, notes: String, categoryID: UUID?,
        durationMinutes: Int, draft: RepetitionDraft
    ) async -> String? {
        guard let store else { return "Your data is not open." }
        do {
            let routine = try Routine(
                title: title, notes: notes, categoryID: categoryID,
                recurrenceRule: draft.rule,
                estimatedDuration: durationMinutes > 0
                    ? TimeInterval(durationMinutes * 60) : nil,
                start: draft.startDateTime,
                createdAt: now.date, updatedAt: now.date
            )
            try draft.rule.validateForSaving()
            if draft.rule.frequency == .custom {
                throw DomainError.unsupportedCustomRecurrence(
                    key: draft.rule.customRuleKey
                )
            }
            try await PlanningActions(store).create(routine, at: now)
            return nil
        } catch {
            return Self.text(for: error)
        }
    }

    /// Areas → tapping a routine. The schedule change and the field
    /// edits are one change: if the core refuses the new schedule,
    /// the title does not change either.
    func updateRoutine(
        _ routine: Routine, title: String, notes: String,
        categoryID: UUID?, durationMinutes: Int, draft: RepetitionDraft?
    ) async -> String? {
        guard let store else { return "Your data is not open." }
        let rule = draft?.rule
        let start = draft?.startDateTime
        let today = todayDay
        let date = now.date
        let startsNewSeries = draft?.startsNewSeries ?? false
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let duration: TimeInterval? = durationMinutes > 0
            ? TimeInterval(durationMinutes * 60) : nil
        do {
            try await PlanningActions(store).edit(
                Routine.self, [routine.id], action: "routineChanged", at: now
            ) { item in
                item.title = trimmedTitle
                item.notes = notes
                item.categoryID = categoryID
                item.estimatedDuration = duration
                // Nil: only the details changed, so the days stay.
                guard let rule, let start else { return }
                if startsNewSeries {
                    try item.startNewSeries(
                        with: rule, start: start, today: today,
                        replacingUpcoming: true, at: date
                    )
                } else {
                    try item.changeSchedule(
                        to: rule, start: start, today: today,
                        replacingUpcoming: true, at: date
                    )
                }
            }
            return nil
        } catch {
            return Self.text(for: error)
        }
    }

    /// Make a task repeat, or change how it repeats. A task that
    /// already repeats keeps its past; a stopped one starts again.
    func setTaskRepetition(
        _ taskID: UUID, draft: RepetitionDraft
    ) async -> String? {
        guard let store else { return "Your data is not open." }
        let rule = draft.rule
        let start = draft.startDateTime
        let today = todayDay
        let date = now.date
        let startsNewSeries = draft.startsNewSeries
        do {
            try await PlanningActions(store).edit(
                TaskItem.self, [taskID], action: "taskRepetitionChanged", at: now
            ) { item in
                if item.schedule == nil {
                    try item.startRepeating(rule, start: start, at: date)
                } else if startsNewSeries {
                    try item.startNewSeries(
                        with: rule, start: start, today: today,
                        replacingUpcoming: true, at: date
                    )
                } else {
                    try item.changeSchedule(
                        to: rule, start: start, today: today,
                        replacingUpcoming: true, at: date
                    )
                }
            }
            return nil
        } catch {
            return Self.text(for: error)
        }
    }

    /// Ends a series from today. The past is kept.
    func stopRepeating(_ owner: RecordID) async -> String? {
        await editRepeating(owner, edit: .stop)
    }

    /// Pauses from today until resumed.
    func pauseRepeating(_ owner: RecordID) async -> String? {
        await editRepeating(owner, edit: .pause)
    }

    /// Resumes from today; the paused days stay paused.
    func resumeRepeating(_ owner: RecordID) async -> String? {
        await editRepeating(owner, edit: .resume)
    }

    private enum RepetitionEdit {
        case stop, pause, resume
        var action: String {
            switch self {
            case .stop: "repetitionStopped"
            case .pause: "repetitionPaused"
            case .resume: "repetitionResumed"
            }
        }
        func apply<Item: RepeatingItem>(
            to item: inout Item, today: LocalDay, at date: Date
        ) throws {
            switch self {
            case .stop: try item.stopRepeating(today: today, at: date)
            case .pause: try item.pause(from: today, today: today, at: date)
            case .resume: try item.resume(on: today, today: today, at: date)
            }
        }
    }

    private func editRepeating(
        _ owner: RecordID, edit: RepetitionEdit
    ) async -> String? {
        guard let store else { return "Your data is not open." }
        let today = todayDay
        let date = now.date
        do {
            switch owner.kind {
            case .routine:
                try await PlanningActions(store).edit(
                    Routine.self, [owner.id], action: edit.action, at: now
                ) { try edit.apply(to: &$0, today: today, at: date) }
            case .task:
                try await PlanningActions(store).edit(
                    TaskItem.self, [owner.id], action: edit.action, at: now
                ) { try edit.apply(to: &$0, today: today, at: date) }
            default:
                return "That repeating item cannot be changed here."
            }
            return nil
        } catch {
            return Self.text(for: error)
        }
    }

    /// Deletes a routine to Trash, with Undo.
    func trashRoutine(_ routine: Routine) async {
        guard let store else { return }
        await reportingProblems {
            let entry = try await PlanningActions(store).trash(
                [routine.recordID], keepDays: AppSettings.trashKeepDays, at: now
            )
            offerUndo(
                entry, message: "Deleted routine “\(routine.title)” to Trash",
                feedback: .warning
            )
        }
    }

    // MARK: Import

    /// What an export file holds, checked record by record with the
    /// same validating decoders the core import uses, before
    /// anything is confirmed. `conflicting` counts records whose ID
    /// is already here with different content: the core import is
    /// merge-only and refuses the whole file if any exist, so the
    /// preview says so up front instead of after the tap.
    struct ImportPreview: Equatable {
        var counts: [(label: String, count: Int)] = []
        var total: Int = 0
        var alreadyHere: Int = 0
        var conflicting: Int = 0
        var newRecords: Int { total - alreadyHere - conflicting }

        static func == (lhs: ImportPreview, rhs: ImportPreview) -> Bool {
            lhs.total == rhs.total && lhs.alreadyHere == rhs.alreadyHere
                && lhs.conflicting == rhs.conflicting
                && lhs.counts.map(\.label) == rhs.counts.map(\.label)
                && lhs.counts.map(\.count) == rhs.counts.map(\.count)
        }
    }

    /// Validates an export file and counts it. Throws a readable
    /// problem for anything that is not a readable export.
    func importPreview(of data: Data) async throws -> ImportPreview {
        guard let store else { throw ImportProblem.notOpen }
        let records = try Self.decodeExport(data)
        var preview = ImportPreview(total: records.count)
        var byKind: [Record.Kind: Int] = [:]
        for (kind, id, record) in records {
            byKind[kind, default: 0] += 1
            if let present = try await store.record(RecordID(kind, id)) {
                if present.value == record {
                    preview.alreadyHere += 1
                } else {
                    preview.conflicting += 1
                }
            }
        }
        preview.counts = Record.Kind.allCases.compactMap { kind in
            byKind[kind].map { (label: Self.importLabel(kind), count: $0) }
        }
        return preview
    }

    /// Merges an export in, all or nothing, as one undoable change
    /// (the core's import). Records already here unchanged are
    /// skipped; a record already here with different content
    /// refuses the whole import and nothing changes. Replace is
    /// not offered: the core has no replace import, and deleting
    /// everything first would lose the data if the file then
    /// failed. Returns what happened, or a problem.
    func importData(_ data: Data) async -> ImportOutcome {
        guard let store else { return .failed("Your data is not open.") }
        do {
            let entry = try await store.importRecords(from: data, at: now.date)
            if let entry {
                offerUndo(entry, message: "Imported data", feedback: .success)
                return .done("Imported. Undo is offered for a few seconds; "
                    + "records that were already here unchanged were skipped.")
            }
            return .done("Nothing new to import: everything in that file is "
                + "already here, unchanged.")
        } catch {
            return .failed(Self.text(for: error))
        }
    }

    enum ImportOutcome: Equatable {
        case done(String)
        /// Nothing was imported.
        case failed(String)
    }

    enum ImportProblem: Error {
        case notOpen
        case notAnExport
        case newerVersion
        case unreadableRecord(Int)
    }

    /// The export format (Persistence `Exchange`): format, version,
    /// and records of kind + content, each content decoded through
    /// its validating initializer exactly as the core does.
    private static func decodeExport(
        _ data: Data
    ) throws -> [(kind: Record.Kind, id: UUID, record: Record)] {
        struct Envelope: Decodable {
            let format: String
            let version: Int
            let records: [Item]
            struct Item: Decodable {
                let kind: String
                let content: Content
                struct Content: Decodable {
                    let id: UUID
                }
            }
        }
        // First the envelope, for format and version; then each
        // record's content in full, from the raw JSON, so a record
        // the core would refuse is refused here with its number.
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw ImportProblem.notAnExport
        }
        guard envelope.format == "calender-export" else {
            throw ImportProblem.notAnExport
        }
        guard envelope.version <= 1 else { throw ImportProblem.newerVersion }
        guard let raw = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let rawRecords = raw["records"] as? [[String: Any]],
              rawRecords.count == envelope.records.count else {
            throw ImportProblem.notAnExport
        }
        var decoded: [(Record.Kind, UUID, Record)] = []
        for (index, item) in envelope.records.enumerated() {
            guard let kind = Record.Kind(rawValue: item.kind),
                  let content = rawRecords[index]["content"],
                  let contentData = try? JSONSerialization.data(
                      withJSONObject: content
                  ) else {
                throw ImportProblem.unreadableRecord(index + 1)
            }
            do {
                let record = try decodeRecord(kind, from: contentData)
                decoded.append((kind, item.content.id, record))
            } catch {
                throw ImportProblem.unreadableRecord(index + 1)
            }
        }
        return decoded
    }

    private static func decodeRecord(
        _ kind: Record.Kind, from data: Data
    ) throws -> Record {
        let decoder = JSONDecoder()
        switch kind {
        case .category:
            return try decoder.decode(Domain.Category.self, from: data).record
        case .task:
            return try decoder.decode(TaskItem.self, from: data).record
        case .dependency:
            return try decoder.decode(TaskDependency.self, from: data).record
        case .project:
            return try decoder.decode(Project.self, from: data).record
        case .milestone:
            return try decoder.decode(Milestone.self, from: data).record
        case .routine:
            return try decoder.decode(Routine.self, from: data).record
        case .workBlock:
            return try decoder.decode(ScheduledWorkBlock.self, from: data).record
        case .event:
            return try decoder.decode(CalendarEventSnapshot.self, from: data).record
        case .workingHours:
            return try decoder.decode(WorkingHoursRule.self, from: data).record
        case .reminder:
            return try decoder.decode(Reminder.self, from: data).record
        case .focusSession:
            return try decoder.decode(FocusSession.self, from: data).record
        case .trashEntry:
            return try decoder.decode(TrashEntry.self, from: data).record
        }
    }

    private static func importLabel(_ kind: Record.Kind) -> String {
        switch kind {
        case .category: "Areas"
        case .task: "Tasks"
        case .dependency: "Dependencies"
        case .project: "Projects"
        case .milestone: "Project items"
        case .routine: "Routines"
        case .workBlock: "Work blocks"
        case .event: "Events"
        case .workingHours: "Working hours"
        case .reminder: "Reminders"
        case .focusSession: "Focus sessions"
        case .trashEntry: "Trash entries"
        }
    }

    // MARK: Delete all data

    /// Deletes everything: the database (records, history and
    /// proposals), every backup, and the export file if one is
    /// waiting to be shared. Then the app starts as it did on first
    /// launch — the built-in areas are seeded again (the seeding
    /// flag is reset), and a default area pointing at a deleted
    /// custom area is cleared. Settings themselves are kept; this
    /// deletes data, not preferences. Notifications are rebuilt
    /// from the empty data (so pending reminders and the badge
    /// clear) and any Live Activity ends with its session gone.
    ///
    /// The wipe is at the file level, not record by record: history
    /// and proposals hold copies of record values, and only
    /// removing the files removes those too. Returns a problem, or
    /// nil. If reopening the fresh database fails, the app shows
    /// its failed state rather than pretending — the data is gone
    /// either way, which is what was asked for.
    func deleteAllData() async -> String? {
        guard let dataDirectory, let backupDirectory else {
            return "Your data is not open."
        }
        dismissUndo()
        listening?.cancel()
        listening = nil
        // Release the store before removing its files, so no open
        // pool is left writing to a deleted database.
        store = nil
        backups = nil
        let isDataGone = FolderContents.remove(in: dataDirectory)
        let areBackupsGone = FolderContents.remove(in: backupDirectory)
        removeExportFile()
        let isExportGone = !FileManager.default.fileExists(atPath: Self.exportURL.path)
        // Tasks and taps that still wait to be applied are data too:
        // opening would add them to the empty database.
        PendingCapture.saveQueue([])
        PendingNotificationAction.saveQueue([])
        FocusSharedStore.saveCommands([])
        if isDataGone {
            UserDefaults.standard.removeObject(forKey: "seededBuiltInAreas")
            UserDefaults.standard.removeObject(
                forKey: AppSettings.defaultAreaIDKey
            )
        }
        backupList = []
        newestBackup = nil
        backupStatus = nil
        await open()
        // The fresh, empty data mirrors to an empty Calender
        // calendar; write-back itself stays as the user left it.
        syncWriteBack(force: true)
        refreshNotifications()
        refreshLiveActivity()
        guard isDataGone, areBackupsGone, isExportGone else {
            let left = [
                isDataGone ? nil : "your data",
                areBackupsGone ? nil : "your backups",
                isExportGone ? nil : "the export file"
            ].compactMap { $0 }.formatted(.list(type: .and))
            let text = "Not everything was deleted. Some of \(left) is still on this iPhone. Try Delete All Data again."
            // Opening again closed the Settings sheet, so the rooms
            // have to say it.
            problem = text
            return text
        }
        if case .failed(let message) = state {
            return "Your data was deleted, but the fresh database "
                + "could not be opened: \(message)"
        }
        return nil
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
        case StorageError.unreadableExport(let record):
            return record.map {
                "That file cannot be imported: record \($0) in it cannot be read. Nothing was imported."
            } ?? "That is not a Calender export file. Nothing was imported."
        case StorageError.alreadyExists:
            return "Something in that file is already here with different content, so the whole import was refused. Nothing was changed. Importing merges; it never overwrites."
        case ImportProblem.notAnExport:
            return "That is not a Calender export file. Nothing was imported."
        case ImportProblem.newerVersion:
            return "That export was made by a newer version of the app. Nothing was imported."
        case ImportProblem.unreadableRecord(let record):
            return "That file cannot be imported: record \(record) in it cannot be read. Nothing was imported."
        case ImportProblem.notOpen:
            return "Your data is not open."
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
            return "Shifting a monthly, quarterly or yearly series one day later is not supported. Edit its repetition instead, or move only this occurrence."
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
        case .invalidTag: "That tag cannot be used. Tags look like +errands: a letter, then letters, numbers, - or _."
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
        case .emptyWeekdaySelection: "Choose at least one weekday."
        case .invalidRecurrenceInterval: "The interval must be at least 1."
        case .invalidOccurrenceLimit: "It must happen at least once."
        case .occurrenceLimitBelongsToSeries: "The number of times belongs to the whole series. Start counting again to change it."
        case .alreadyRepeating: "That already repeats."
        case .notRepeating: "That does not repeat."
        case .alreadyStopped: "That series has already stopped."
        case .notPaused: "That is not paused."
        case .overlappingPause: "That overlaps a pause that is already there."
        case .pauseInPast: "A pause cannot begin before today here."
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

    func with(isCompleted: Bool) -> CalendarOccurrence {
        CalendarOccurrence(
            owner: owner, title: title, estimatedDuration: estimatedDuration,
            originalDay: originalDay, originalDate: originalDate,
            effectiveDate: effectiveDate, isRescheduled: isRescheduled,
            isCompleted: isCompleted, isPaused: isPaused
        )
    }

    func with(effectiveDate: Date) -> CalendarOccurrence {
        CalendarOccurrence(
            owner: owner, title: title, estimatedDuration: estimatedDuration,
            originalDay: originalDay, originalDate: originalDate,
            effectiveDate: effectiveDate, isRescheduled: isRescheduled,
            isCompleted: isCompleted, isPaused: isPaused
        )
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

/// Why a series cannot be shifted one day later.
enum SeriesError: Error, Equatable {
    case cannotShift
    case shiftWouldSplitWeek
    case nothingAhead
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
