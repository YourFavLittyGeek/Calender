import XCTest
import Domain
import RecurrenceEngine
@testable import Application

final class ReminderTests: XCTestCase {
    /// Thursday, 14 May 2026, 10:00 in New York.
    private static let zone = TimeZone(identifier: "America/New_York")!
    private static let today = try! LocalDay(year: 2026, month: 5, day: 14)
    private let now = at(0, 10)
    private lazy var store = makeTestStore()
    private var actions: PlanningActions { PlanningActions(store) }
    private let hour: TimeInterval = 3_600, day: TimeInterval = 86_400

    private static func day(_ offset: Int) -> LocalDay { today.adding(days: offset) }
    private static func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Moment {
        Moment(try! LocalDateTime(day: day(offset), hour: hour, minute: minute).date(in: zone), in: zone)
    }

    private func add(_ title: String, _ change: (inout TaskItem) throws -> Void = { _ in }) async throws -> TaskItem {
        var task = try TaskItem(title: title, createdAt: now.date, updatedAt: now.date)
        try change(&task)
        try await actions.create(task, at: now)
        return task
    }

    private func addRoutine(_ title: String, from offset: Int = 0, hour: Int) async throws -> Routine {
        let routine = try Routine(
            title: title, recurrenceRule: RecurrenceRule(frequency: .daily), start: LocalDateTime(day: Self.day(offset), hour: hour),
            createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(routine, at: now)
        return routine
    }

    @discardableResult
    private func remind(
        _ type: ReminderTargetType, _ target: UUID, before: TimeInterval? = nil, at date: Date? = nil, isEnabled: Bool = true
    ) async throws -> Reminder {
        let reminder = try Reminder(
            targetType: type, targetID: target, triggerDate: date, relativeOffset: before.map { -$0 }, isEnabled: isEnabled,
            createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(reminder, at: now)
        return reminder
    }

    private func plan(_ limit: Int = 60, _ defaults: ReminderDefaults = .init(), at moment: Moment? = nil) async throws -> ReminderPlan {
        try await ReminderPlanner(store).next(limit, defaults: defaults, at: moment ?? now)
    }

    private func dates(_ limit: Int = 60, _ defaults: ReminderDefaults = .init(), at moment: Moment? = nil) async throws -> [Date] {
        try await plan(limit, defaults, at: moment).notices.map(\.date)
    }

    // MARK: What it counts from

    func testDeadlineWorkBlockAndEvent() async throws {
        let friday = try await add("Report") { $0.deadline = Deadline(due: .day(Self.day(1))) }
        let timed = try await add("Call") { $0.deadline = Deadline(due: .moment(Self.at(2, 15).date)) }
        try await remind(.deadline, friday.id, before: hour)
        try await remind(.deadline, timed.id, before: day)
        try await remind(.deadline, timed.id, before: hour)
        // Has a deadline and a work block. A reminder of the task is about the block.
        try await remind(.task, timed.id, before: 600)
        for start in [Self.at(-1, 9), Self.at(0, 18)] {
            try await actions.create(
                ScheduledWorkBlock(taskID: timed.id, title: "Call", startDate: start.date, endDate: start.date + 600, createdAt: now.date, updatedAt: now.date),
                at: now
            )
        }
        let party = try CalendarEventSnapshot(
            calendarSourceID: UUID(), provider: .appleEventKit, title: "Party", timing: .allDay(first: Self.day(3), last: Self.day(4))
        )
        try await actions.create(party, at: now)
        try await remind(.calendarEvent, party.id, before: 0)

        let notices = try await plan().notices
        XCTAssertEqual(notices.map(\.date), [Self.at(0, 17, 50), Self.at(1, 8), Self.at(1, 15), Self.at(2, 14), Self.at(3, 9)].map(\.date))
        XCTAssertEqual(notices.map(\.title), ["Call", "Report", "Call", "Call", "Party"])
        XCTAssertEqual(notices[0].about, Self.at(0, 18).date)
        XCTAssertEqual(Set(notices.map(\.id)).count, 5)
    }

    func testNothingForWhatIsDoneOrPutAway() async throws {
        let done = try await add("Done"), archived = try await add("Archived"), trashed = try await add("Trashed"), off = try await add("Off")
        for task in [done, archived, trashed] { try await remind(.task, task.id, at: Self.at(1, 9).date) }
        try await remind(.task, off.id, at: Self.at(1, 9).date, isEnabled: false)
        let before = try await dates()
        XCTAssertEqual(before.count, 3)
        _ = try await actions.complete([done.id, archived.id], at: now)
        try await actions.archive([archived.id], at: now)
        let entry = try await actions.trash([trashed.recordID], at: now)
        let after = try await dates()
        XCTAssertEqual(after, [])
        // Back again with the task.
        try await store.undo(entry.id, at: now.date)
        let restored = try await dates()
        XCTAssertEqual(restored, [Self.at(1, 9).date])
        // Exactly now or earlier is over.
        let late = try await dates(at: Self.at(1, 9))
        XCTAssertEqual(late, [])
    }

    func testOccurrencesFollowCompletionSkippingMovingAndPauses() async throws {
        let routine = try await addRoutine("Stretch", hour: 18)
        try await remind(.routine, routine.id, before: hour)
        try await actions.occurrence(.complete, of: Routine.self, routine.id, on: Self.day(0), at: now)
        try await actions.occurrence(.skip, of: Routine.self, routine.id, on: Self.day(1), at: now)
        try await actions.occurrence(.move(LocalDateTime(day: Self.day(3), hour: 7)), of: Routine.self, routine.id, on: Self.day(2), at: now)
        let moment = now
        try await actions.edit(Routine.self, [routine.id], action: "x", at: now) {
            try $0.pause(from: Self.day(4), through: Self.day(6), today: moment.today, at: moment.date)
        }
        let notices = try await plan(3).notices
        XCTAssertEqual(notices.map(\.date), [Self.at(3, 6), Self.at(3, 17), Self.at(7, 17)].map(\.date))
        XCTAssertEqual(notices.map(\.occurrenceDay), [2, 3, 7].map(Self.day))
        XCTAssertEqual(notices[0].target, routine.recordID)
    }

    // MARK: Time zones and changes of the clocks

    func testWholeDaysKeepTheTimeOnTheClock() async throws {
        // The clocks go back on 1 November 2026.
        let first = try LocalDay(year: 2026, month: 11, day: 1), start = Moment(first.adding(days: -3).start(in: Self.zone), in: Self.zone)
        func date(_ day: Int, _ hour: Int) -> Date { try! LocalDateTime(day: first.adding(days: day), hour: hour).date(in: Self.zone) }
        let task = try await add("Report") { $0.deadline = Deadline(due: .moment(date(1, 9))) }
        try await remind(.deadline, task.id, before: 2 * day)
        try await remind(.deadline, task.id, before: 33 * hour)
        let found = try await dates(at: start)
        // 33 hours are 33 hours, one of which is repeated.
        XCTAssertEqual(found, [date(-1, 9), date(1, 9) - 33 * hour])
        XCTAssertEqual(found[1], date(0, 1))
    }

    /// The night before 8 March 2026 is an hour shorter, so "a day before" is only 23 hours.
    func testADayBeforeAShortNightIsNotMissed() async throws {
        let short = try LocalDay(year: 2026, month: 3, day: 8)
        let routine = try Routine(
            title: "Stretch", recurrenceRule: RecurrenceRule(frequency: .daily), start: LocalDateTime(day: short, hour: 9),
            createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(routine, at: now)
        try await remind(.routine, routine.id, before: day)
        let eve = try LocalDateTime(day: short.adding(days: -1), hour: 9).date(in: Self.zone)
        let next = try await plan(1, at: Moment(eve - 1_800, in: Self.zone)).notices
        XCTAssertEqual(next.map(\.date), [eve])
        XCTAssertEqual(next.map(\.occurrenceDay), [short])
    }

    func testAnotherTimeZoneMovesWhatFollowsTheClock() async throws {
        let day = try await add("Day") { $0.deadline = Deadline(due: .day(Self.day(2))) }
        let exact = try await add("Exact") { $0.deadline = Deadline(due: .moment(Self.at(2, 15).date)) }
        for task in [day, exact] { try await remind(.deadline, task.id, before: 0) }
        let tokyo = Moment(now.date, in: TimeZone(identifier: "Asia/Tokyo")!)
        let notices = try await plan(at: tokyo).notices
        XCTAssertEqual(notices.first { $0.title == "Day" }?.date, try LocalDateTime(day: Self.day(2), hour: 9).date(in: tokyo.timeZone))
        XCTAssertEqual(notices.first { $0.title == "Exact" }?.date, Self.at(2, 15).date)
    }

    // MARK: Defaults, titles, limits

    func testDefaultsAreForWhatHasNoReminderOfItsOwn() async throws {
        let usual = try await add("Usual") { $0.deadline = Deadline(due: .moment(Self.at(1, 12).date)) }
        let own = try await add("Own") { $0.deadline = Deadline(due: .moment(Self.at(1, 12).date)) }
        let silent = try await add("Silent") { $0.deadline = Deadline(due: .moment(Self.at(1, 12).date)) }
        let fixed = try await add("Fixed") { $0.deadline = Deadline(due: .moment(Self.at(1, 12).date)) }
        try await remind(.deadline, own.id, before: 2 * hour)
        try await remind(.deadline, silent.id, before: 0, isEnabled: false)
        try await remind(.deadline, fixed.id, at: Self.at(1, 7).date)
        let routine = try await addRoutine("Stretch", hour: 18)
        let nothing = try await plan(1).notices
        XCTAssertEqual(nothing.map(\.title), ["Fixed"])
        let notices = try await plan(6, ReminderDefaults(deadlineOffset: -hour, remindsOfRoutines: true)).notices
        XCTAssertEqual(notices.map(\.title)[..<3], ["Stretch", "Fixed", "Own"])
        XCTAssertEqual(Set(notices[3...4].map(\.title)), ["Usual", "Fixed"])
        XCTAssertEqual(notices.map(\.date), [Self.at(0, 18), Self.at(1, 7), Self.at(1, 10), Self.at(1, 11), Self.at(1, 11), Self.at(1, 18)].map(\.date))
        XCTAssertNil(notices.first { $0.target == usual.recordID }?.reminderID)
        XCTAssertEqual(notices[0].target, routine.recordID)
    }

    func testASensitiveTitleIsLeftOut() async throws {
        let task = try await add("Secret") {
            $0.sensitivity = .sensitive
            $0.deadline = Deadline(due: .day(Self.day(1)))
        }
        try await remind(.task, task.id, at: Self.at(1, 7).date)
        let notices = try await plan(60, ReminderDefaults(deadlineOffset: 0)).notices
        XCTAssertEqual(notices.count, 2)
        XCTAssertFalse(String(describing: notices).contains("Secret"))
    }

    func testTheNearestAndHowFarTheyReach() async throws {
        let routine = try await addRoutine("Daily", hour: 18)
        try await remind(.routine, routine.id, before: 0)
        try await remind(.routine, routine.id, before: 0)
        let some = try await plan(5)
        XCTAssertEqual(some.notices.map(\.date), (0..<5).map { Self.at($0, 18).date })
        // The sixth is the first that is missing.
        XCTAssertEqual(some.coveredUntil, Self.at(5, 18).date)
        let many = try await plan(60)
        XCTAssertEqual(many.notices.count, 60)
        let all = try await plan(10_000)
        XCTAssertEqual(all.notices.count, 400)
        XCTAssertEqual(all.coveredUntil, Self.day(400).start(in: Self.zone))
    }

    func testARepetitionThatCannotBeCalculatedIsNamed() async throws {
        let routine = try Routine(
            title: "Moon", recurrenceRule: RecurrenceRule(frequency: .custom, customRuleKey: "moon"), start: LocalDateTime(day: Self.day(0), hour: 9),
            createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(routine, at: now)
        try await remind(.routine, routine.id, before: 0)
        let plan = try await plan()
        XCTAssertEqual(plan.unreadable, [routine.recordID])
        XCTAssertEqual(plan.notices, [])
    }

    // MARK: Later

    func testLaterMovesOnlyTheReminder() async throws {
        let task = try await add("Report") { $0.deadline = Deadline(due: .day(Self.day(1))) }
        try await remind(.deadline, task.id, before: 0)
        let first = try await plan().notices[0], fired = Self.at(1, 9, 1)
        try await actions.remindLater(first, until: Self.at(1, 10).date, at: fired)
        var notices = try await plan(at: fired).notices
        XCTAssertEqual(notices.map(\.date), [Self.at(1, 10).date])
        // Once more: the same reminder moves, no second one.
        try await actions.remindLater(notices[0], until: Self.at(2, 9).date, at: Self.at(1, 10, 1))
        notices = try await plan(at: Self.at(1, 10, 1)).notices
        XCTAssertEqual(notices.map(\.date), [Self.at(2, 9).date])
        let saved = try await store.find(TaskItem.self, task.id)?.value
        XCTAssertEqual(saved, task)
        let stored = try await store.all(Reminder.self, .allReminders)
        XCTAssertEqual(stored.count, 2)
        do {
            try await actions.remindLater(notices[0], until: Self.at(1, 10).date, at: fired.date < Self.at(1, 10).date ? Self.at(1, 10) : fired)
            XCTFail("in the past")
        } catch { XCTAssertEqual(error as? DomainError, .invalidReminderTime) }
    }

    func testLaterIsSilentOnceTheOccurrenceIsDone() async throws {
        for action in [PlanningActions.OccurrenceAction.complete, .skip] {
            let routine = try await addRoutine("Stretch", hour: 9), usual = ReminderDefaults(remindsOfRoutines: true)
            // It began an hour ago.
            let notice = ReminderNotice(
                id: "", date: Self.at(0, 9).date, reminderID: nil, targetType: .routine, target: routine.recordID, occurrenceDay: Self.day(0),
                about: Self.at(0, 9).date, title: "Stretch"
            )
            try await actions.remindLater(notice, until: Self.at(0, 11).date, at: now)
            var notices = try await plan(2, usual).notices
            // The usual one of tomorrow stays.
            XCTAssertEqual(notices.map(\.date), [Self.at(0, 11), Self.at(1, 9)].map(\.date))
            XCTAssertEqual(notices[0].occurrenceDay, Self.day(0))
            try await actions.occurrence(action, of: Routine.self, routine.id, on: Self.day(0), at: now)
            notices = try await plan(1, usual).notices
            XCTAssertEqual(notices.map(\.date), [Self.at(1, 9).date])
            try await actions.trash([routine.recordID], at: now)
        }
    }

    func testAReminderCanBeRemoved() async throws {
        let task = try await add("A"), reminder = try await remind(.task, task.id, at: Self.at(1, 9).date)
        try await actions.removeReminder(reminder.id, at: now)
        let after = try await dates()
        XCTAssertEqual(after, [])
    }

    // MARK: Any data

    /// As time passes without a change, a new plan is what is left of the old one. This finds every reminder that a
    /// search range cuts off.
    func testALaterPlanIsTheRestOfTheEarlierOne() async throws {
        var random = SeededRandom(state: 11)
        for zone in ["America/New_York", "Pacific/Kiritimati", "Europe/London"] {
            store = makeTestStore()
            let zone = TimeZone(identifier: zone)!
            // Shortly before the clocks change in New York and London.
            let first = try LocalDay(year: 2026, month: 10, day: 20), begin = Moment(first.start(in: zone), in: zone)
            func moment() -> LocalDateTime {
                try! LocalDateTime(day: first.adding(days: .random(in: -5...30, using: &random)), hour: .random(in: 0...23, using: &random), minute: 30)
            }
            var values: [any Storable] = []
            let offsets: [TimeInterval] = [0, -600, -3_600, -86_400, -2 * 86_400, -7 * 86_400, -100_000, 3_600, 86_400]
            func reminders(_ type: ReminderTargetType, _ id: UUID) throws {
                for _ in 0..<Int.random(in: 0...3, using: &random) {
                    let isFixed = Int.random(in: 0..<4, using: &random) == 0
                    values.append(try Reminder(
                        targetType: type, targetID: id, triggerDate: isFixed ? moment().date(in: zone) : nil,
                        relativeOffset: isFixed ? nil : offsets.randomElement(using: &random)!, isEnabled: Int.random(in: 0..<8, using: &random) > 0,
                        createdAt: begin.date, updatedAt: begin.date
                    ))
                }
            }
            for number in 0..<30 {
                let start = moment()
                var task = try TaskItem(title: "T\(number)", deadline: Deadline(due: number % 2 == 0 ? .day(moment().day) : .moment(moment().date(in: zone))))
                if number % 5 == 0 { try task.startRepeating(.init(frequency: .weekly), start: start, at: begin.date) }
                values.append(task)
                values.append(try ScheduledWorkBlock(
                    taskID: task.id, title: "B", startDate: start.date(in: zone), endDate: start.date(in: zone) + 600, createdAt: begin.date, updatedAt: begin.date
                ))
                try reminders(.task, task.id)
                try reminders(.deadline, task.id)
            }
            for number in 0..<8 {
                let start = moment()
                var routine = try Routine(title: "R\(number)", recurrenceRule: .init(frequency: .everyXDays, interval: number + 1), start: start)
                if number % 3 == 0 { try routine.moveOccurrence(on: start.day, to: moment(), today: first.adding(days: -9), at: begin.date) }
                values.append(routine)
                try reminders(.routine, routine.id)
            }
            try await store.apply(ChangeSet(action: "x", edits: values.map { Edit.create($0) }, at: begin.date))

            let usual = ReminderDefaults(deadlineOffset: -86_400, remindsOfRoutines: true)
            let whole = try await plan(1_000_000, usual, at: begin)
            XCTAssertGreaterThan(whole.notices.count, 500)
            for hours in [1, 30, 24 * 6, 24 * 12, 24 * 13, 24 * 25] {
                let later = Moment(begin.date + TimeInterval(hours) * 3_600, in: zone)
                let rest = whole.notices.filter { $0.date > later.date }
                for limit in [1, 20, 60, 300] {
                    let plan = try await plan(limit, usual, at: later)
                    XCTAssertEqual(plan.notices, Array(rest.prefix(limit)), "\(zone.identifier) \(hours) \(limit)")
                    let covered = rest.filter { $0.date < plan.coveredUntil }
                    XCTAssertTrue(covered.allSatisfy { plan.notices.contains($0) }, "\(zone.identifier) \(hours) \(limit)")
                }
            }
        }
    }
}
