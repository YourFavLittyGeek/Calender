import XCTest
import Domain
@testable import Application

/// Repeating tasks, many at once, lists, summaries and conflicts.
final class AssistantSmartTests: XCTestCase {
    /// Friday, 15 January 2027, 08:00.
    private let now = Moment(Date(timeIntervalSince1970: 1_800_000_000), in: .gmt)
    private let reader = AssistantReader(places: ["Website relaunch", "Personal"])

    private func plan(_ text: String, _ rows: [TaskRow] = []) -> AssistantPlanner.Result? {
        reader.read(text, at: now).map { AssistantPlanner(rows: rows, projects: [], categories: []).plan($0, at: now) }
    }

    private func question(_ text: String) -> String {
        guard let result = plan(text) else { return "unsure" }
        guard result.proposals.isEmpty, let question = result.questions.first else { return "\(result.proposals.map(\.title)) \(result.notes)" }
        func span(_ days: ClosedRange<LocalDay>?) -> String {
            days.map { "\($0.lowerBound.month)/\($0.lowerBound.day)-\($0.upperBound.month)/\($0.upperBound.day)" } ?? "-"
        }
        return switch question {
        case .show(let days, let part): "show \(span(days))" + (part.map { " \($0)" } ?? "")
        case .overdue: "overdue"
        case .plan(let days): "plan \(span(days))"
        case .free(let days, let minutes, let part): "free \(span(days)) \(minutes)" + (part.map { " \($0)" } ?? "")
        case .find(let words, let days): "find \(words) \(span(days))"
        case .summary(let days): "summary \(span(days))"
        case .done(let days): "done \(span(days))"
        case .conflicts(let days): "conflicts \(span(days))"
        case .next: "next"
        case .about(let name): "about \(name)"
        case .list(let filter):
            [
                "list", filter.priority.map { "\($0)" }, filter.place.map { "in \($0)" }, filter.tag.map { "+\($0)" }, filter.isWithoutDay ? "undated" : nil,
                filter.isWaiting ? "waiting" : nil, filter.due.map { "due " + span($0) }
            ].compactMap { $0 }.joined(separator: " ")
        case .isFree(let interval): "isFree \(LocalDateTime(interval.start, in: .gmt).day.day) \(LocalDateTime(interval.start, in: .gmt).hour) \(Int(interval.duration / 60))"
        case .slot(let title, let days, let minutes, let part): "slot \(title) \(span(days)) \(minutes ?? 0)" + (part.map { " \($0)" } ?? "")
        case .upcoming: "upcoming"
        case .load(let days): "load \(span(days))"
        }
    }

    func testQuestions() {
        for (text, expected) in [
            ("Am I free tomorrow at 3?", "isFree 16 15 60"),
            ("am I free on Monday from 2 to 4", "isFree 18 14 120"),
            ("Am I free on Monday afternoon?", "free 1/18-1/18 30 afternoon"),
            ("What do I have tomorrow morning?", "show 1/16-1/16 morning"),
            ("what's on my calendar next Monday", "show 1/18-1/18"),
            ("What was I supposed to do yesterday?", "show 1/14-1/14"),
            ("find me a time for a 1 hour study session tomorrow", "slot Study session 1/16-1/16 60"),
            ("do I have time for a 2 hour workout this week", "slot Workout 1/15-1/17 120"),
            ("When is my next event?", "upcoming"),
            ("which day is the busiest next week", "load 1/18-1/24"),
            ("what did I miss?", "overdue"),
            ("prioritize my tasks", "next"),
            ("when is the report due?", "find report -"),
            ("Is the report done?", "find report -"),
            ("did I finish the report", "find report -"),
            ("summarize February", "summary 2/1-2/28"),
            ("Summarize my day", "summary 1/15-1/15"),
            ("Give me a quick summary of this week", "summary 1/11-1/17"),
            ("weekly review", "summary 1/11-1/17"),
            ("How was my week?", "summary 1/11-1/17"),
            ("Summarize last week", "summary 1/4-1/10"),
            ("Summarise next week please", "summary 1/18-1/24"),
            ("give me my morning briefing", "summary 1/15-1/15"),
            ("What did I finish yesterday?", "done 1/14-1/14"),
            ("what have I done this week", "done 1/11-1/15"),
            ("How many tasks did I complete last month?", "done 12/1-12/31"),
            ("show completed tasks", "done 1/11-1/15"),
            ("Do I have any conflicts this week?", "conflicts 1/15-1/17"),
            ("any overlapping events tomorrow", "conflicts 1/16-1/16"),
            ("am I double booked on Monday?", "conflicts 1/18-1/18"),
            ("What should I do now?", "next"),
            ("what's next?", "next"),
            ("What is the most important thing today?", "next"),
            ("Where should I start?", "next"),
            ("How is the website relaunch going?", "about Website relaunch"),
            ("summarize the website project", "about Website relaunch"),
            ("show me Personal", "about Personal"),
            ("show my high priority tasks", "list high"),
            ("which tasks are urgent", "list urgent"),
            ("Which tasks have no date?", "list undated"),
            ("tasks in Personal", "list in Personal"),
            ("show my personal tasks", "list in Personal"),
            ("list urgent tasks in the website relaunch project", "list urgent in Website relaunch"),
            ("What is due this week?", "list due 1/11-1/17"),
            ("what's due tomorrow", "list due 1/16-1/16"),
            ("show all my tasks", "list"),
            ("how many tasks do I have?", "list"),
            ("what is waiting", "list waiting"),
            ("show tasks tagged exam", "list +exam"),
            ("Do I have a dentist appointment next Monday?", "find dentist appointment 1/18-1/18"),
            ("search for tax", "find tax -"),
            ("when did I finish the report?", "find report -"),
            ("what do I have today", "show 1/15-1/15"),
            ("What is overdue?", "overdue")
        ] { XCTAssertEqual(question(text), expected, text) }
    }

    func testTasksThatOnlySoundLikeQuestions() {
        for text in ["add Review the summary", "add Resolve scheduling conflicts", "add weekly report tomorrow", "Buy next week's groceries tomorrow", "add High school reunion photos"] {
            let result = plan(text)
            XCTAssertEqual(result?.proposals.count, 1, text)
            XCTAssertEqual(result?.questions, [], text)
        }
        XCTAssertEqual(plan("add weekly report tomorrow")?.proposals.first?.title, "Weekly report")
    }

    func testRepeating() {
        func said(_ text: String) -> String {
            guard let result = plan(text) else { return "unsure" }
            guard case .addRepeating(let rule, let start, _, _)? = result.proposals.first?.change else {
                return "\(result.proposals.map(\.change)) \(result.notes)"
            }
            let days = rule.weekdays.map { " " + $0.sorted().map { "\($0)".prefix(2) }.joined(separator: "+") } ?? ""
            let end = if case .onDay(let day) = rule.end { " until \(day.month)/\(day.day)" } else { "" }
            return "\(result.proposals[0].title): \(rule.frequency)" + (rule.interval == 1 ? "" : "/\(rule.interval)") + days
                + (rule.anchorDayOfMonth.map { " \($0)." } ?? "") + (rule.monthlyPosition.map { " \($0)" } ?? "")
                + " \(start.day.month)/\(start.day.day) \(start.hour):\(start.minute)" + (result.proposals[0].minutes.map { " \($0)min" } ?? "") + end
        }
        for (text, expected) in [
            ("add water plants every Friday", "Water plants: selectedWeekdays fr 1/15 9:0"),
            ("add Gym every Monday and Thursday at 6pm", "Gym: selectedWeekdays mo+th 1/18 18:0"),
            ("Add gym on Mondays, Wednesdays and Fridays at 7am", "Gym: selectedWeekdays mo+we+fr 1/18 7:0"),
            ("Take vitamins every day at 9", "Take vitamins: daily 1/15 9:0"),
            ("Meditate every morning at 6", "Meditate: daily 1/16 6:0"),
            ("add Read every evening", "Read: daily 1/15 19:0"),
            ("add Stand-up every weekday at 9:30 for 15 minutes", "Stand-up: selectedWeekdays mo+tu+we+th+fr 1/15 9:30 15min"),
            ("add Clean the car every other week", "Clean the car: weekly/2 1/15 9:0"),
            ("add Backup every 3 days at noon", "Backup: everyXDays/3 1/15 12:0"),
            ("add Pay rent on the 1st of every month", "Pay rent: monthly 1. 2/1 9:0"),
            ("add Pay rent every month on the 31st", "Pay rent: monthly 31. 1/31 9:0"),
            ("add Team lunch on the last Friday of every month at 1pm", "Team lunch: monthly weekday(Domain.WeekdayOrdinal.last, Domain.Weekday.friday) 1/29 13:0"),
            ("add Report weekly", "Report: weekly 1/15 9:0"),
            ("add Yoga every Tuesday at 5pm starting January 26", "Yoga: selectedWeekdays tu 1/26 17:0"),
            ("add Course every Monday at 10 until March 1", "Course: selectedWeekdays mo 1/18 10:0 until 3/1"),
            ("add event Training every Saturday from 2 to 4pm", "Training: selectedWeekdays sa 1/16 14:0 120min")
        ] { XCTAssertEqual(said(text), expected, text) }
        let stretch = plan("remind me to stretch every day at 3pm")
        XCTAssertEqual(stretch?.proposals.first?.minutesBefore, 0)
        XCTAssertEqual(stretch?.notes, [])
    }

    func testCorrectionsKeepTheRepetition() {
        let request = AssistantRequest(.add, "Gym", when: "every Monday at 6pm")
        let last = AssistantReader.Last(request: request, when: nil, minutes: nil, isWaiting: true)
        XCTAssertEqual(reader.followUp("make it 7pm", pending: nil, last: last, at: now)?.when, "every Monday 7pm")
        let once = AssistantReader.Last(
            request: AssistantRequest(.add, "Gym", when: "tomorrow at 6pm"),
            when: .init(.scheduled, now.today.adding(days: 1), .init(hour: 18, minute: 0)), minutes: nil, isWaiting: true
        )
        let changed = reader.followUp("make it every Monday", pending: nil, last: once, at: now)
        guard case .addRepeating(_, let start, _, _)? = AssistantPlanner(rows: []).plan(changed.map { [$0] } ?? [], at: now).proposals.first?.change else {
            return XCTFail("\(String(describing: changed))")
        }
        XCTAssertEqual([start.day.day, start.hour], [18, 18])
    }

    func testARepeatingTaskIsSavedAndUndone() async throws {
        let store = makeTestStore(), actions = PlanningActions(store)
        let proposal = try XCTUnwrap(plan("add Gym every Monday at 6pm")?.proposals.first)
        let entry = try await actions.carryOut(proposal, at: now)
        let task = try await XCTUnwrapAsync(try await store.all(TaskItem.self, .tasks(TaskFilter())).first?.value)
        XCTAssertEqual(task.recurrenceStart?.day.day, 18)
        let week = DateInterval(start: now.date, duration: 14 * 86_400)
        XCTAssertEqual(try PlanningCoordinator().taskOccurrences(for: task, within: week).count, 2)
        try await store.undo(entry.id, at: now.date)
        let left = try await store.all(TaskItem.self, .tasks(TaskFilter()))
        XCTAssertEqual(left.count, 0)
    }

    private func XCTUnwrapAsync<T>(_ value: T?) async throws -> T { try XCTUnwrap(value) }

    private func rows(_ tasks: [TaskItem], times: [Int: Date] = [:]) async throws -> [TaskRow] {
        let store = makeTestStore()
        for (index, task) in tasks.enumerated() {
            try await PlanningActions(store).create(task, at: now)
            if let start = times[index] {
                try await PlanningActions(store).create(
                    ScheduledWorkBlock(taskID: task.id, title: task.title, startDate: start, endDate: start + 1800, createdAt: now.date, updatedAt: now.date), at: now
                )
            }
        }
        return try await PlanningLists(store).tasks(TaskListOptions(), at: now).groups.flatMap(\.rows)
    }

    private func task(_ title: String, planned: Int? = nil, due: Int? = nil, _ priority: Priority = .medium) throws -> TaskItem {
        var task = try TaskItem(title: title, createdAt: now.date, updatedAt: now.date)
        task.plannedDay = planned.map { now.today.adding(days: $0) }
        task.deadline = due.map { Deadline(due: .day(now.today.adding(days: $0))) }
        task.priority = priority
        return task
    }

    func testManyAtOnce() async throws {
        let rows = try await rows([
            task("Late", planned: -2), task("Due", due: -1), task("Today", planned: 0), task("Later", planned: 5), task("Milk"), task("Eggs"), task("Call")
        ], times: [6: now.date + 3600])
        func moved(_ text: String) -> [String] {
            plan(text, rows)?.proposals.compactMap { proposal in
                guard case .move(_, let when) = proposal.change else { return "?" }
                return "\(proposal.title) \(when.day.day)" + (when.time.map { " \($0.hour)" } ?? "")
            }.sorted() ?? ["unsure"]
        }
        XCTAssertEqual(moved("Move all overdue tasks to Monday"), ["Due 18", "Late 18"])
        XCTAssertEqual(moved("push everything from today to tomorrow"), ["Call 16 9", "Today 16"])
        XCTAssertEqual(moved("move Milk and Eggs to Monday"), ["Eggs 18", "Milk 18"])
        XCTAssertEqual(plan("finish milk and eggs", rows)?.proposals.map(\.title), ["Milk", "Eggs"])
        XCTAssertEqual(plan("add milk", rows)?.notes.count, 1, "It says that there is one already")
        XCTAssertEqual(plan("move all tasks planned for tomorrow to Monday", rows)?.notes, ["There are no tasks planned for tomorrow to move."])
    }

    func testTheSameNameTwiceIsAChoice() async throws {
        let rows = try await rows([task("Report", planned: 1), task("Report", due: 2), task("Read")])
        let result = try XCTUnwrap(plan("finish report", rows))
        XCTAssertTrue(result.isChoice)
        XCTAssertEqual(Set(result.proposals.map { "\($0.change)" }).count, 2)
        XCTAssertEqual(result.notes, [])
        XCTAssertFalse(try XCTUnwrap(plan("finish read", rows)).isChoice)
    }

    func testWhatToDoNext() async throws {
        let rows = try await rows([
            task("Someday"), task("Tomorrow", planned: 1, .urgent), task("Today", planned: 0), task("Late", due: -1), task("Due soon", due: 2), task("Important", .high), task("Has a time"),
        ], times: [6: now.date + 7200])
        XCTAssertEqual(AssistantNext.order(rows, at: now).map(\.row.task.title), ["Late", "Today", "Due soon", "Important", "Someday"])
    }

    func testConflictsAndFreeTimes() throws {
        func at(_ hour: Double, _ length: Double = 1) -> DateInterval {
            DateInterval(start: now.today.start(in: .gmt) + hour * 3600, duration: length * 3600)
        }
        let agenda = AssistantAgenda([
            .init(id: "a", title: "Lecture", interval: at(10, 2)), .init(id: "b", title: "Call", interval: at(11)),
            .init(id: "c", title: "Lunch", interval: at(12)), .init(id: "d", title: "Lunch", interval: at(12))
        ])
        XCTAssertEqual(agenda.overlaps(at(11.5)).map(\.id), ["a", "b", "c", "d"])
        XCTAssertEqual(agenda.overlaps(at(13)), [])
        XCTAssertEqual(agenda.conflicts(in: at(0, 24)).map { [$0.0.id, $0.1.id] }, [["a", "b"]])
        XCTAssertEqual(agenda.freeStarts(near: at(11), at: now), [at(13).start, at(9).start])
        XCTAssertEqual(agenda.freeStarts(near: at(10), besides: "a", at: now), [], "It is free itself")
        XCTAssertEqual(AssistantAgenda([.init(id: "x", title: "All evening", interval: at(8, 14))]).freeStarts(near: at(20), at: now), [])
        let proposal = try XCTUnwrap(plan("add event Tea tomorrow from 3 to 5pm")?.proposals.first?.at(at(17).start, in: .gmt))
        guard case .event(let interval, _, _) = proposal.change else { return XCTFail() }
        XCTAssertEqual(interval, at(17, 2))
    }
}
