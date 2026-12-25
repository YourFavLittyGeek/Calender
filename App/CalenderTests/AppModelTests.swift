import XCTest
import Domain
import Application
@testable import Calender

/// The app without its screens, on a real database in a folder of its own.
@MainActor
final class AppModelTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("app-\(UUID().uuidString)")

    private func open() async -> AppModel {
        let model = AppModel(folder: folder)
        await model.open()
        XCTAssertEqual(model.state, .ready)
        return model
    }

    /// Changes arrive a moment later.
    private func wait(_ text: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(condition(), text, line: line)
    }

    private func add(_ text: String, to model: AppModel) async throws -> TaskItem {
        let entry = model.understood(text, plannedToday: false)
        let isSaved = await model.add(entry)
        XCTAssertTrue(isSaved)
        try await wait("added") { model.openTasks.contains { $0.task.title == entry.title } }
        return try XCTUnwrap(model.openTasks.first { $0.task.title == entry.title }?.task)
    }

    func testTheAreasAreCreatedOnlyOnce() async throws {
        let model = await open()
        XCTAssertEqual(model.categories.map(\.id), Domain.Category.defaultCategories.map(\.id))
        for category in model.categories { await model.moveToTrash(category.recordID) }
        try await wait("removed") { model.categories.isEmpty }
        let again = await open()
        XCTAssertEqual(again.categories, [])
    }

    func testKnownAreasAreUnderstoodAndUnknownNamesStayInTheTitle() async throws {
        let model = await open()
        let task = try await add("Water plants @household @nowhere #garden", to: model)
        XCTAssertEqual(task.title, "Water plants @nowhere #garden")
        XCTAssertEqual(model.categories.first { $0.id == task.categoryID }?.name, "Household")
    }

    func testEachChangeCanBeUndone() async throws {
        let model = await open()
        let task = try await add("A", to: model)
        let area = model.categories[0]
        func current() -> TaskItem? { model.openTasks.first { $0.id == task.id }?.task }

        await model.setCategory(task, area)
        try await wait("area") { current()?.categoryID == area.id }
        await model.undo()
        try await wait("no area") { current() == task }

        await model.plan(task, daysFromToday: 0)
        try await wait("planned") { model.today?.toDo.count == 1 }
        await model.undo()
        try await wait("not planned") { model.today?.toDo.isEmpty == true && current() == task }

        await model.setCompleted(task, true)
        try await wait("completed") { current() == nil }
        await model.undo()
        try await wait("open") { current() == task }

        await model.moveToTrash(task.recordID)
        try await wait("in Trash") { current() == nil }
        await model.undo()
        try await wait("back") { current() == task }
        XCTAssertNil(model.lastChange)
        XCTAssertNil(model.problem)
    }

    func testUndoIsRefusedAfterALaterChange() async throws {
        let model = await open()
        let task = try await add("A", to: model)
        await model.plan(task, daysFromToday: 1)
        let other = AppModel(folder: folder)
        await other.open()
        await other.plan(task, daysFromToday: 0)
        await model.undo()
        XCTAssertEqual(model.problem, "This cannot be undone, because something in it was changed again since.")
    }

    func testInboxSearchArchiveAndTrash() async throws {
        let model = await open()
        let plants = try await add("Water plants", to: model), call = try await add("Call Mia", to: model)
        var inbox = await model.inbox()
        XCTAssertEqual(Set(inbox.map(\.task.title)), ["Water plants", "Call Mia"])
        XCTAssertEqual(model.today?.inboxCount, 2)

        await model.setCompleted(plants, true)
        await model.setArchived(plants, true)
        let archived = await model.archivedTasks()
        XCTAssertEqual(archived.map(\.title), ["Water plants"])
        await model.moveToTrash(call.recordID)
        let trash = await model.trash()
        XCTAssertEqual(trash.map(\.titles), [["Call Mia"]])
        inbox = await model.inbox()
        XCTAssertEqual(inbox, [])

        let found = await model.search("a", in: .current)
        XCTAssertEqual(found?.groups, [])
        XCTAssertEqual(found?.inArchive, 1)
        XCTAssertEqual(found?.inTrash, 1)

        let isRestored = await model.restore(trash[0])
        XCTAssertTrue(isRestored)
        inbox = await model.inbox()
        XCTAssertEqual(inbox.map(\.task.title), ["Call Mia"])
    }

    func testWorkingHoursAreSavedAndChecked() async throws {
        let model = await open()
        XCTAssertEqual(model.workingHours, [])
        XCTAssertNil(model.today?.workload.available)
        var rules = WorkingHoursRule.defaultMondayToFriday
        var isSaved = await model.save(rules)
        XCTAssertTrue(isSaved)
        try await wait("saved") { model.workingHours == rules && model.today?.workload.available != nil }

        rules[1].endMinutes = rules[1].startMinutes
        isSaved = await model.save(rules)
        XCTAssertFalse(isSaved)
        XCTAssertEqual(model.problem, "Working hours must end after they begin.")
        rules[1].endMinutes = 1_440
        isSaved = await model.save(rules)
        XCTAssertTrue(isSaved)
        try await wait("changed") { model.workingHours == rules }
    }

    func testADamagedFileIsNotReplaced() async throws {
        let data = folder.appendingPathComponent("Data")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let file = data.appendingPathComponent("calender.sqlite"), rubbish = Data(repeating: 7, count: 10_000)
        try rubbish.write(to: file)
        let model = AppModel(folder: folder)
        await model.open()
        guard case .failed = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(try Data(contentsOf: file), rubbish)
    }
}
