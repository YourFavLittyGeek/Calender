import Foundation
import Observation
import Domain
import Application
import Persistence

/// Opens the database and holds what the screens show. Reads again after every change.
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
    private(set) var openTasks: [TaskRow] = []
    private(set) var newestBackup: LocalDay?
    /// For an alert. Nil when there is nothing to say.
    var problem: String?

    private var store: DatabaseStore?
    private var backups: Backups?
    private var listening: Task<Void, Never>?
    private var now: Moment { Moment(Date(), in: .current) }

    func open() async {
        guard store == nil else { return }
        state = .opening
        do {
            let (store, backups) = try await Self.openFiles()
            (self.store, self.backups) = (store, backups)
            // Before the first reading, so that no change is missed.
            let changes = await store.changes()
            listening = Task { [weak self] in
                for await _ in changes { await self?.refresh() }
            }
            today = try await PlanningLists(store).today(at: now)
            state = .ready
            await refresh()
            await makeBackup()
        } catch {
            store = nil
            state = .failed(Self.text(for: error))
        }
    }

    /// On a background thread, because updating a large database can take a moment.
    private nonisolated static func openFiles() async throws -> (DatabaseStore, Backups) {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let data = folder.appendingPathComponent("Data"), copies = folder.appendingPathComponent("Backups")
        for folder in [data, copies] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        return (try DatabaseStore(directory: data), Backups(directory: copies))
    }

    /// The app is in front again: the day may have changed.
    func returned() async {
        guard state == .ready else { return }
        await refresh()
        await makeBackup()
    }

    private func refresh() async {
        guard let store else { return }
        await reportingProblems { try await read(store) }
    }

    private func read(_ store: DatabaseStore) async throws {
        let lists = PlanningLists(store)
        var options = TaskListOptions()
        options.showsCompleted = false
        today = try await lists.today(at: now)
        openTasks = try await lists.tasks(options, at: now).groups.flatMap(\.rows)
    }

    private func makeBackup() async {
        guard let store, let backups else { return }
        await reportingProblems {
            try await backups.make(of: store, on: now.today)
            newestBackup = try backups.all().compactMap(\.day).first
        }
    }

    // MARK: Actions

    /// What would be saved. A project or category that does not exist stays in the title: there is no screen to create one yet.
    func understood(_ text: String, plannedToday: Bool) -> TypedEntry {
        let monthFirst = DateFormatter.dateFormat(fromTemplate: "dM", options: 0, locale: .current)?.hasPrefix("M") ?? false
        var entry = EntryParser(dayComesFirst: !monthFirst)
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
        guard let store else { return false }
        return await reportingProblems { try await PlanningActions(store).add([entry], at: now) }
    }

    func setCompleted(_ row: TaskRow, _ isCompleted: Bool) async {
        guard let store else { return }
        await reportingProblems {
            let actions = PlanningActions(store)
            if isCompleted {
                if case .hasOpenSubtasks = try await actions.complete([row.id], at: now) {
                    problem = "Complete its subtasks first."
                }
            } else {
                try await actions.reopen([row.id], at: now)
            }
        }
    }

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

    private static func text(for error: any Error) -> String {
        switch error {
        case StorageError.newerVersion:
            "Your data was saved by a newer version of the app. Install that version to open it. Nothing was changed."
        case StorageError.damagedDatabase:
            "The file with your data is damaged. It was left as it is, and your backups are still there."
        case DomainError.emptyTitle:
            "A task needs a title."
        case StoreError.changedMeanwhile:
            "This was changed in the meantime. Please try again."
        default:
            "That did not work, and nothing was changed. (\(error))"
        }
    }
}
