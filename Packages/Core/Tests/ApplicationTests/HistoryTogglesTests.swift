import XCTest
import Domain
import Application

final class HistoryTogglesTests: XCTestCase {
    func testUndoAndRedoCanBeRepeatedFromAnyRowOfTheChain() async throws {
        let now = Moment(Date(timeIntervalSince1970: 1_800_000_000), in: .gmt)
        let store = makeTestStore()
        let task = try TaskItem(title: "One", createdAt: now.date, updatedAt: now.date)
        try await PlanningActions(store).create(task, at: now)
        let edit = try await PlanningActions(store).edit(TaskItem.self, [task.id], action: "taskEdited", at: now) { $0.title = "Two" }

        var chain = [edit]
        for round in 0..<6 {
            let toggles = HistoryToggles(try await store.history(of: nil, before: nil, limit: 100))
            let isTakenBack = !round.isMultiple(of: 2)
            let title = try await store.find(TaskItem.self, task.id)?.value.title
            XCTAssertEqual(title, isTakenBack ? "One" : "Two")
            XCTAssertEqual(toggles.toggle(for: edit).isUndone, isTakenBack)
            for (index, entry) in chain.enumerated() {
                let toggle = toggles.toggle(for: entry)
                XCTAssertEqual(toggle.target.id, chain.last?.id, "row \(index), round \(round)")
                XCTAssertEqual(toggle.isRedo, isTakenBack, "row \(index), round \(round)")
                XCTAssertEqual(toggles.isUndo(entry), !index.isMultiple(of: 2))
            }
            let target = toggles.toggle(for: edit).target
            let state = try await store.undoState(of: target.id)
            XCTAssertEqual(state, .available)
            chain.append(try await store.undo(target.id, at: now.date))
        }
    }

    func testAnUndoWhoseOriginalIsNotInTheListIsStillAnUndo() async throws {
        let now = Moment(Date(timeIntervalSince1970: 1_800_000_000), in: .gmt)
        let store = makeTestStore()
        let task = try TaskItem(title: "One", createdAt: now.date, updatedAt: now.date)
        let created = try await PlanningActions(store).create(task, at: now)
        let undo = try await store.undo(created.id, at: now.date)
        let toggles = HistoryToggles([undo])
        XCTAssertTrue(toggles.isUndo(undo))
        XCTAssertEqual(toggles.toggle(for: undo), .init(target: undo, isUndone: false, isRedo: true))
    }
}
