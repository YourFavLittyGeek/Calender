import XCTest
import Domain
import SchedulingEngine
import Application
import InMemoryStore

final class PlanningCoordinatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testAnAcceptedSlotBecomesAWorkBlockAndNothingElse() async throws {
        let store = InMemoryStore()
        let day = try LocalDay(year: 2027, month: 1, day: 15)
        let task = try TaskItem(title: "Report", plannedDay: day, deadline: Deadline(due: .day(day)), createdAt: now, updatedAt: now)
        try await store.apply(ChangeSet(action: "test", edits: [.create(task)], at: now))
        let slot = SuggestedSlot(interval: DateInterval(start: now + 3600, duration: 1800), taskID: task.id)
        let change = try PlanningCoordinator().accept(slot, for: task, at: now)
        let none = try await store.page(ScheduledWorkBlock.self, .workBlocksOfTask(task.id))
        XCTAssertEqual(none.items.count, 0)

        let entry = try await store.apply(change)
        let block = try await store.page(ScheduledWorkBlock.self, .workBlocksOfTask(task.id)).items.first?.value
        XCTAssertEqual(try block?.interval(), slot.interval)
        XCTAssertEqual(block?.source, .suggestedApproved)
        let unchanged = try await store.find(TaskItem.self, task.id)
        XCTAssertEqual(unchanged?.value, task)
        try await store.undo(entry.id, at: now)
        let after = try await store.page(ScheduledWorkBlock.self, .workBlocksOfTask(task.id))
        XCTAssertEqual(after.items.count, 0)
    }

    func testAMovedBlockDoesNotConflictWithItself() throws {
        let block = try ScheduledWorkBlock(title: "A", startDate: now, endDate: now + 3600)
        let other = try ScheduledWorkBlock(title: "B", startDate: now + 1800, endDate: now + 3600)
        let place = DateInterval(start: now + 600, duration: 3600)
        let coordinator = PlanningCoordinator()
        XCTAssertEqual(try coordinator.evaluateConflicts(for: place, events: [], workBlocks: [block, other]).count, 2)
        let moving = try coordinator.evaluateConflicts(for: place, events: [], workBlocks: [block, other], moving: block.id)
        XCTAssertEqual(moving.map(\.sourceID), [other.id])
    }

    func testThePlannedDayIsStoredAndOptional() throws {
        let day = try LocalDay(year: 2027, month: 1, day: 15)
        var task = try TaskItem(title: "A", plannedDay: day, createdAt: now, updatedAt: now)
        let coded = try JSONEncoder().encode(task)
        XCTAssertEqual(try JSONDecoder().decode(TaskItem.self, from: coded), task)
        XCTAssertFalse(task.isOverdue(asOf: now + 1_000_000_000, in: .gmt))
        task.plannedDay = nil
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(task), as: UTF8.self).contains("plannedDay"))
    }
}
