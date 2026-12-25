import XCTest
import Domain
import SchedulingEngine
@testable import Application

final class TimeSuggestionTests: XCTestCase {
    /// Thursday, 14 May 2026, 10:02 in New York. Working hours are Monday to Friday, 9 to 17.
    private static let zone = TimeZone(identifier: "America/New_York")!
    private static let today = try! LocalDay(year: 2026, month: 5, day: 14)
    private let now = at(0, 10, 2)
    private lazy var store = makeTestStore()
    private var actions: PlanningActions { PlanningActions(store) }
    private var lists: PlanningLists { PlanningLists(store) }

    private static func day(_ offset: Int) -> LocalDay { today.adding(days: offset) }
    private static func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Moment {
        Moment(try! LocalDateTime(day: day(offset), hour: hour, minute: minute).date(in: zone), in: zone)
    }

    private func addHours() async throws { for rule in WorkingHoursRule.defaultMondayToFriday { try await actions.create(rule, at: now) } }

    private func add(_ title: String, minutes: Double? = 60, _ change: (inout TaskItem) throws -> Void = { _ in }) async throws -> TaskItem {
        var task = try TaskItem(title: title, estimatedDuration: minutes.map { $0 * 60 }, createdAt: now.date, updatedAt: now.date)
        try change(&task)
        try await actions.create(task, at: now)
        return task
    }

    private func block(_ task: TaskItem?, _ start: Moment, _ end: Moment) async throws {
        try await actions.create(
            ScheduledWorkBlock(taskID: task?.id, title: "Busy", startDate: start.date, endDate: end.date, createdAt: now.date, updatedAt: now.date), at: now
        )
    }

    private func suggest(_ task: TaskItem, duration: TimeInterval? = nil, limit: Int = 3) async throws -> TimeSuggestions {
        try await lists.suggestTimes(for: task.id, duration: duration, limit: limit, at: now)
    }

    /// Such as "0 10:15 free".
    private func texts(_ result: TimeSuggestions) -> [String] {
        result.suggestions.map {
            let start = LocalDateTime($0.interval.start, in: Self.zone)
            return "\(start.day.daysSinceEpoch - Self.today.daysSinceEpoch) \(start.hour):\(start.minute) \($0.reason)"
        }
    }

    // MARK: Which times

    func testThreeDaysWithoutPlanOrDeadline() async throws {
        try await addHours()
        let result = try await suggest(add("A"))
        // Not on the weekend.
        XCTAssertEqual(texts(result), ["0 10:15 free", "1 9:0 free", "4 9:0 free"])
        XCTAssertNil(result.problem)
        XCTAssertEqual(result.duration, 3_600)
    }

    func testThePlannedDayComesFirst() async throws {
        try await addHours()
        let task = try await add("A") {
            $0.plannedDay = Self.day(1)
            $0.deadline = Deadline(due: .day(Self.day(4)), isHard: false)
        }
        var result = try await suggest(task)
        XCTAssertEqual(texts(result), ["1 9:0 onPlannedDay", "0 10:15 beforeDeadline", "4 9:0 beforeDeadline"])
        XCTAssertFalse(result.isPlannedDayFull)
        try await block(nil, Self.at(1, 8), Self.at(1, 18))
        result = try await suggest(task)
        XCTAssertEqual(texts(result), ["0 10:15 beforeDeadline", "0 11:15 beforeDeadline", "4 9:0 beforeDeadline"])
        XCTAssertTrue(result.isPlannedDayFull)
    }

    func testAPlannedDayFarAwayIsReached() async throws {
        try await addHours()
        let result = try await suggest(add("A") { $0.plannedDay = Self.day(28) }, limit: 1)
        XCTAssertEqual(texts(result), ["28 9:0 onPlannedDay"])
    }

    func testOnlyASoftDeadlineCanBePassed() async throws {
        try await addHours()
        try await block(nil, Self.at(0, 11, 30), Self.at(0, 17))
        for isHard in [true, false] {
            let task = try await add("A") { $0.deadline = Deadline(due: .moment(Self.at(1, 10).date), isHard: isHard) }
            let result = try await suggest(task, limit: 4)
            XCTAssertEqual(texts(result), ["0 10:15 beforeDeadline", "1 9:0 beforeDeadline"] + (isHard ? [] : ["4 9:0 afterDeadline", "5 9:0 afterDeadline"]))
        }
        // All of Friday counts for a deadline "Friday".
        let friday = try await add("B", minutes: 480) { $0.deadline = Deadline(due: .day(Self.day(1))) }
        let result = try await suggest(friday)
        XCTAssertEqual(texts(result), ["1 9:0 beforeDeadline"])
    }

    func testWhatIsBusy() async throws {
        try await addHours()
        let done = try await add("Done")
        try await block(done, Self.at(0, 10), Self.at(0, 12))
        _ = try await actions.complete([done.id], at: now)
        try await block(nil, Self.at(0, 12), Self.at(0, 13, 5))
        let first = LocalDateTime(Self.at(0, 13, 30).date, in: Self.zone)
        let stretch = try Routine(
            title: "Stretch", recurrenceRule: RecurrenceRule(frequency: .daily), estimatedDuration: 5_400, start: first, createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(stretch, at: now)
        _ = try await add("Bins", minutes: 60) { try $0.startRepeating(.init(frequency: .daily), start: .init(day: Self.day(0), hour: 15), at: self.now.date) }
        let party = try CalendarEventSnapshot(
            calendarSourceID: UUID(), provider: .appleEventKit, title: "Holiday", timing: .allDay(first: Self.day(1), last: Self.day(1))
        )
        try await actions.create(party, at: now)
        let short = try await suggest(add("A", minutes: 25) { $0.deadline = Deadline(due: .day(Self.day(1))) }, limit: 20)
        // The completed task no longer takes time. The gap from 13:05 has no room for 25 minutes after a quarter hour.
        XCTAssertEqual(texts(short).map { $0.split(separator: " ")[1] }, ["10:15", "10:45", "11:15", "13:5", "16:0", "16:30"])
        try await actions.occurrence(.complete, of: Routine.self, stretch.id, on: Self.day(0), at: now)
        let after = try await suggest(add("B", minutes: 90) { $0.deadline = Deadline(due: .day(Self.day(0))) }, limit: 20)
        XCTAssertEqual(texts(after).map { $0.split(separator: " ")[1] }, ["10:15", "13:15"])
    }

    func testARoutineThatHasBegunTakesTimeUntilItsEnd() async throws {
        try await addHours()
        let routine = try Routine(
            title: "Class", recurrenceRule: RecurrenceRule(frequency: .daily), estimatedDuration: 7_200, start: .init(day: Self.day(0), hour: 9),
            createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(routine, at: now)
        let result = try await suggest(add("A"), limit: 1)
        XCTAssertEqual(texts(result), ["0 11:0 free"])
    }

    func testAfterTheTasksItWaitsFor() async throws {
        try await addHours()
        let first = try await add("First"), second = try await add("Second")
        try await actions.addDependency(of: second.id, on: first.id, at: now)
        try await block(first, Self.at(1, 11), Self.at(1, 12))
        var result = try await suggest(second, limit: 1)
        XCTAssertEqual(texts(result), ["1 12:0 free"])
        _ = try await actions.complete([first.id], at: now)
        result = try await suggest(second, limit: 1)
        XCTAssertEqual(texts(result), ["0 10:15 free"])
    }

    // MARK: How long, and nothing to offer

    func testTheLengthIsWhatIsLeftOfTheEstimate() async throws {
        try await addHours()
        let task = try await add("A", minutes: 120)
        try await block(task, Self.at(0, 14), Self.at(0, 15, 30))
        var result = try await suggest(task)
        XCTAssertEqual(result.duration, 1_800)
        try await block(task, Self.at(0, 16), Self.at(0, 17))
        result = try await suggest(task)
        XCTAssertEqual(result.duration, 7_200)
        result = try await suggest(task, duration: 600)
        XCTAssertEqual(result.suggestions.first?.interval.duration, 600)
    }

    func testItSaysWhyThereIsNothing() async throws {
        let task = try await add("A")
        func problem(_ task: TaskItem) async throws -> TimeSuggestions.Problem? {
            let result = try await suggest(task)
            XCTAssertEqual(result.suggestions, [])
            return result.problem
        }
        let hours = try await problem(task)
        XCTAssertEqual(hours, .needsWorkingHours)
        try await addHours()
        let length = try await problem(add("B", minutes: nil))
        XCTAssertEqual(length, .needsDuration)
        let late = try await problem(add("C") { $0.deadline = Deadline(due: .moment(Self.at(0, 9).date)) })
        XCTAssertEqual(late, .hardDeadlinePassed)
        // From 10:05 until 17:00.
        let long = try await problem(add("D", minutes: 480) { $0.deadline = Deadline(due: .day(Self.day(0))) })
        XCTAssertEqual(long, .noRoom(longest: 415 * 60, until: Self.at(1, 0).date))
        _ = try await actions.complete([task.id], at: now)
        let done = try await problem(task)
        XCTAssertEqual(done, .notOpen)
    }

    // MARK: Choosing one

    func testChoosingSavesOnlyAWorkBlock() async throws {
        try await addHours()
        let task = try await add("A", minutes: nil) { $0.plannedDay = Self.day(1) }
        let time = try await suggest(task, duration: 1_800).suggestions[0].interval
        guard case .scheduled(let entry) = try await actions.schedule(time, for: task.id, savesEstimate: true, at: now) else { return XCTFail("not saved") }
        let blocks = try await store.all(ScheduledWorkBlock.self, .workBlocksOfTask(task.id)).map(\.value)
        XCTAssertEqual(blocks.map(\.startDate), [time.start])
        XCTAssertEqual(blocks.map(\.source), [.suggestedApproved])
        var saved = try await store.find(TaskItem.self, task.id)?.value
        XCTAssertEqual(saved?.estimatedDuration, 1_800)
        XCTAssertEqual(saved?.plannedDay, Self.day(1))
        // One step back removes both.
        try await store.undo(entry.id, at: now.date)
        saved = try await store.find(TaskItem.self, task.id)?.value
        XCTAssertEqual(saved, task)
        let left = try await store.all(ScheduledWorkBlock.self, .workBlocksOfTask(task.id))
        XCTAssertEqual(left.count, 0)
    }

    func testATimeThatWasTakenMeanwhileIsNotSaved() async throws {
        try await addHours()
        let task = try await add("A"), time = try await suggest(task).suggestions[0].interval
        try await block(nil, Self.at(0, 11), Self.at(0, 12))
        guard case .overlaps(let conflicts) = try await actions.schedule(time, for: task.id, at: now) else { return XCTFail("saved") }
        XCTAssertEqual(conflicts.map(\.title), ["Busy"])
        XCTAssertEqual(conflicts.map(\.interval), [DateInterval(start: Self.at(0, 11).date, end: time.end)])
        let blocks = try await store.all(ScheduledWorkBlock.self, .workBlocksOfTask(task.id))
        XCTAssertEqual(blocks.count, 0)
        guard case .scheduled = try await actions.schedule(time, for: task.id, evenIfOverlapping: true, at: now) else { return XCTFail("not saved") }
    }

    func testAnEstimateIsNotReplaced() async throws {
        let task = try await add("A", minutes: 60), start = Self.at(0, 11).date
        _ = try await actions.schedule(DateInterval(start: start, duration: 600), for: task.id, savesEstimate: true, at: now)
        let saved = try await store.find(TaskItem.self, task.id)?.value
        XCTAssertEqual(saved, task)
    }

    // MARK: Any calendar

    /// Compared with trying every five minutes.
    func testNoRoomIsOnlySaidIfThereIsNone() async throws {
        var random = SeededRandom(state: 5), withRoom = 0, without = 0
        for round in 0..<60 {
            store = makeTestStore()
            try await addHours()
            // Around the change of the clocks, too.
            let zone = Self.zone, first = try LocalDay(year: 2026, month: round % 2 == 0 ? 10 : 3, day: round % 2 == 0 ? 28 : 5)
            func time(_ day: Int, _ minutes: Int) -> Date {
                try! LocalDateTime(day: first.adding(days: day), hour: minutes / 60, minute: minutes % 60).date(in: zone)
            }
            let now = Moment(time(0, 5 * .random(in: 0..<280, using: &random)), in: zone)
            var busy: [DateInterval] = [], edits: [Edit] = []
            for day in 0..<15 {
                for _ in 0..<Int.random(in: 1...4, using: &random) {
                    let start = time(day, 5 * .random(in: 96..<200, using: &random)), length = Double(300 * Int.random(in: 6...80, using: &random))
                    busy.append(DateInterval(start: start, duration: length))
                    edits.append(.create(try ScheduledWorkBlock(title: "B", startDate: start, endDate: start + length, createdAt: now.date, updatedAt: now.date)))
                }
            }
            let length = Double(300 * Int.random(in: 3...90, using: &random)), isHard = Bool.random(using: &random)
            let due = first.adding(days: .random(in: 0...6, using: &random)), planned = first.adding(days: .random(in: 0...8, using: &random))
            let task = try TaskItem(title: "T", plannedDay: planned, deadline: Deadline(due: .day(due), isHard: isHard), estimatedDuration: length)
            edits.append(.create(task))
            try await store.apply(ChangeSet(action: "x", edits: edits, at: now.date))

            let dueEnd = due.adding(days: 1).start(in: zone), end = isHard ? dueEnd : first.adding(days: 14).start(in: zone)
            func isFree(_ interval: DateInterval) -> Bool {
                let start = LocalDateTime(interval.start, in: zone), stop = LocalDateTime(interval.end, in: zone)
                return interval.start >= now.date && interval.end <= end && start.day == stop.day && start.day.weekday != .saturday && start.day.weekday != .sunday
                    && start.hour >= 9 && (stop.hour < 17 || (stop.hour == 17 && stop.minute == 0))
                    && busy.allSatisfy { $0.end <= interval.start || $0.start >= interval.end }
            }
            var possible: [DateInterval] = [], date = now.date
            while date < end {
                let interval = DateInterval(start: date, duration: length)
                if isFree(interval) { possible.append(interval) }
                date += 300
            }
            let result = try await lists.suggestTimes(for: task.id, at: now)
            XCTAssertEqual(result.suggestions.isEmpty, possible.isEmpty, "\(round)")
            XCTAssertEqual(result.problem == nil, !possible.isEmpty, "\(round)")
            XCTAssertTrue(result.suggestions.allSatisfy { isFree($0.interval) && $0.interval.duration == length }, "\(round)")
            XCTAssertTrue(result.suggestions.allSatisfy { ($0.interval.end > dueEnd) == ($0.reason == .afterDeadline) }, "\(round)")
            func isPlanned(_ interval: DateInterval) -> Bool { LocalDay(containing: interval.start, in: zone) == planned }
            if possible.contains(where: { isPlanned($0) && $0.end <= dueEnd }) { XCTAssertEqual(result.suggestions.first?.reason, .onPlannedDay, "\(round)") }
            if possible.contains(where: { $0.end <= dueEnd }) { XCTAssertNotEqual(result.suggestions.first?.reason, .afterDeadline, "\(round)") }
            XCTAssertEqual(result.isPlannedDayFull, !possible.contains(where: isPlanned), "\(round)")
            if possible.isEmpty { without += 1 } else { withRoom += 1 }
        }
        XCTAssertGreaterThan(withRoom, 15)
        XCTAssertGreaterThan(without, 5)
    }
}
