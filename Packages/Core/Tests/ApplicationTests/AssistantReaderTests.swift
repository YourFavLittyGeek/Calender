import XCTest
import Domain
import Application

/// From a typed sentence to what would be saved, without a language model.
final class AssistantReaderTests: XCTestCase {
    /// Friday, 15 January 2027, 08:00.
    private let now = Moment(Date(timeIntervalSince1970: 1_800_000_000), in: .gmt)
    private let reader = AssistantReader(places: ["Website relaunch", "Personal"])

    /// "event Dinner 22 19:00-21:00", "add Report 18", "add Milk -".
    private func said(_ text: String, _ rows: [TaskRow] = [], _ events: [ScheduledWorkBlock] = []) -> [String] {
        guard let requests = reader.read(text, at: now) else { return ["unsure"] }
        let result = AssistantPlanner(rows: rows, events: events).plan(requests, at: now)
        return result.proposals.map(describe) + result.questions.map { "\($0)" } + result.notes.map { "note: \($0)" }
    }

    private func describe(_ proposal: AssistantProposal) -> String {
        func clock(_ date: Date) -> String {
            let time = LocalDateTime(date, in: .gmt)
            return "\(time.hour):" + (time.minute < 10 ? "0" : "") + "\(time.minute)"
        }
        func text(_ interval: DateInterval, _ isAllDay: Bool) -> String {
            let day = "\(LocalDay(containing: interval.start, in: .gmt).day)"
            return isAllDay ? "\(day) all day" : "\(day) \(clock(interval.start))-\(clock(interval.end))"
        }
        func text(_ when: TypedEntry.When?) -> String {
            guard let when else { return "-" }
            let time = when.time.map { " \($0.hour):" + ($0.minute < 10 ? "0" : "") + "\($0.minute)" } ?? ""
            return (when.meaning == .deadline ? "due " : "") + "\(when.day.day)" + time
        }
        switch proposal.change {
        case .event(let interval, let isAllDay, _): return "event \(proposal.title) \(text(interval, isAllDay))"
        case .moveEvent(_, let interval, let isAllDay): return "move event \(proposal.title) \(text(interval, isAllDay))"
        case .add(let when, _, _, let reminder):
            let extra = switch reminder {
            case nil: ""
            case .at(let date): " remind \(clock(date))"
            case .before(let minutes): " remind -\(minutes)"
            }
            return "add \(proposal.title) \(text(when))" + (proposal.minutes.map { " \($0)min" } ?? "") + (proposal.priority.map { " \($0)" } ?? "") + extra
        case .move(_, let when): return "move \(proposal.title) \(text(when))"
        case .addRepeating(let rule, let start, _, _): return "add \(proposal.title) \(rule.frequency) from \(start.day.day) \(start.hour):00"
        case .finish: return "finish \(proposal.title)"
        case .delete: return "delete \(proposal.title)"
        case .remind(_, .at(let date)): return "remind \(proposal.title) \(clock(date))"
        case .remind(_, .before(let minutes)): return "remind \(proposal.title) -\(minutes)"
        case .remindOfEvent(_, let minutes): return "remind event \(proposal.title) -\(minutes)"
        case .edit(_, let edit): return "edit \(proposal.title) \(edit)"
        }
    }

    func testEvents() {
        for (text, expected) in [
            ("Add an event dinner with Sam on Friday from 7 to 9pm", "event Dinner with Sam 22 19:00-21:00"),
            ("add event team meeting tomorrow at 3", "event Team meeting 16 15:00-16:00"),
            ("Create a new event called Pharmacology lecture on Monday from 11 to 1pm", "event Pharmacology lecture 18 11:00-13:00"),
            ("can you please add an event for tomorrow at 10 called Gym?", "event Gym 16 10:00-11:00"),
            ("schedule a meeting with Ana on Tuesday 2-3pm", "event Meeting with Ana 19 14:00-15:00"),
            ("book an appointment with Dr. Lee tomorrow at 9:30 for 20 minutes", "event Appointment with Dr. Lee 16 9:30-9:50"),
            ("Lunch with Mia tomorrow at 12", "event Lunch with Mia 16 12:00-13:00"),
            ("Add dentist to my calendar on January 20 at 4 p.m.", "event Dentist 20 16:00-17:00"),
            ("add event Night shift tomorrow from 10pm to 6am", "event Night shift 16 22:00-6:00"),
            ("event: Concert tonight at 8", "event Concert 15 20:00-21:00"),
            ("add an event exam the day after tomorrow at half past 9", "event Exam 17 9:30-10:30"),
            ("add event Conference on Monday all day", "event Conference 18 all day")
        ] { XCTAssertEqual(said(text), [expected], text) }
        XCTAssertEqual(said("Add an event Birthday party on Saturday").first, "event Birthday party 16 all day")
        XCTAssertEqual(said("Add an event Birthday party on Saturday").count, 2, "It says that no time was given")
    }

    func testNothingThatWasNotSaidIsAdded() {
        XCTAssertEqual(said("Add buy milk"), ["add Buy milk -"])
        XCTAssertEqual(said("add task Call the bank"), ["add Call the bank -"])
        XCTAssertEqual(said("I need to renew my passport"), ["add Renew my passport -"])
        XCTAssertEqual(said("Add an event team dinner"), ["note: When is “Team dinner”?"])
        XCTAssertEqual(said("add an event"), ["note: What is the event called?"])
        XCTAssertEqual(said("add Read chapters 3 to 5"), ["add Read chapters 3 to 5 -"])
    }

    func testTasks() {
        for (text, expected) in [
            ("Call the dentist tomorrow at 3pm", ["add Call the dentist 16 15:00"]),
            ("add Report by Monday high priority", ["add Report due 18 high"]),
            ("Prepare the meeting tomorrow", ["add Prepare the meeting 16"]),
            ("Study cardio tomorrow at 5 for 2 hours", ["add Study cardio 16 17:00 120min"]),
            ("Finish the report by Friday", ["add Finish the report due 22"]),
            ("Morning run tomorrow at 7am", ["add Morning run 16 7:00"]),
            ("add Milk and add Eggs tomorrow", ["add Milk -", "add Eggs 16"]),
            ("Call Mia tomorrow at 3 and remind me 10 minutes before", ["add Call Mia 16 15:00 remind -10"]),
            ("Remind me to drink water in 20 minutes", ["add Drink water 15 remind 8:20"]),
            ("remind me tomorrow at 5 to call mom", ["add Call mom 16 remind 17:00"])
        ] { XCTAssertEqual(said(text), expected, text) }
        XCTAssertEqual(said("add water plants every Friday"), ["add Water plants selectedWeekdays from 15 9:00"])
        let place = reader.read("Add draft tomorrow to the Website relaunch project", at: now)?.first
        XCTAssertEqual([place?.task, place?.place], ["Draft", "Website relaunch"])
    }

    func testChangesToWhatIsThere() async throws {
        let task = try TaskItem(title: "Review cardiology notes", createdAt: now.date, updatedAt: now.date)
        let store = makeTestStore()
        try await PlanningActions(store).create(task, at: now)
        let rows = try await PlanningLists(store).tasks(TaskListOptions(), at: now).groups.flatMap(\.rows)
        let events = [try ScheduledWorkBlock(title: "Dentist", startDate: now.date + 86_400 + 7200, endDate: now.date + 86_400 + 9000)]
        for (text, expected) in [
            ("move the dentist to Monday", "move event Dentist 18 10:00-10:30"),
            ("Move dentist to 4pm", "move event Dentist 16 16:00-16:30"),
            ("reschedule cardiology notes from today to tomorrow", "move Review cardiology notes 16"),
            ("Cancel my dentist appointment", "delete Dentist"),
            ("cancel the dentist", "delete Dentist"),
            ("delete dentst from my calendar", "delete Dentist"),
            ("I finished the cardiolgy notes", "finish Review cardiology notes"),
            ("mark review cardiology notes as done", "finish Review cardiology notes"),
            ("mark dentist as done", "note: “dentist” is an event, so there is nothing to finish.")
        ] { XCTAssertEqual(said(text, rows, events), [expected], text) }
    }

    func testQuestions() throws {
        let today = now.today
        func question(_ text: String) -> AssistantQuestion? {
            AssistantPlanner(rows: []).plan(reader.read(text, at: now) ?? [], at: now).questions.first
        }
        XCTAssertEqual(question("When am I free tomorrow?"), .free(today.adding(days: 1)...today.adding(days: 1), minutes: 30))
        XCTAssertEqual(question("find me a free slot this week for 2 hours"), .free(today...today.adding(days: 6), minutes: 120))
        XCTAssertEqual(question("When is my dentist?"), .find("dentist"))
        XCTAssertTrue(AssistantQuestion.isFound("dentist", in: "Call the dentist"))
        for text in ["What should I do about my thesis?", "How are you", "Tell me a joke", "Hello", "change the title of the report"] {
            XCTAssertNil(reader.read(text, at: now), text)
        }
    }

    func testRepliesFillInOrCorrect() throws {
        let planner = AssistantPlanner(rows: [])
        let asked = planner.plan(try XCTUnwrap(reader.read("add an event team dinner", at: now)), at: now)
        var request = try XCTUnwrap(reader.followUp("Tomorrow at 7", pending: asked.pending, last: nil, at: now))
        XCTAssertEqual(planner.plan([request], at: now).proposals.map(describe), ["event Team dinner 16 7:00-8:00"])
        let nameless = planner.plan(try XCTUnwrap(reader.read("add an event", at: now)), at: now)
        request = try XCTUnwrap(reader.followUp("Gym tomorrow at 6pm", pending: nameless.pending, last: nil, at: now))
        XCTAssertEqual(planner.plan([request], at: now).proposals.map(describe), ["event Gym 16 18:00-19:00"])

        let when = TypedEntry.When(.scheduled, now.today.adding(days: 1), .init(hour: 18, minute: 0))
        let last = AssistantReader.Last(request: request, when: when, minutes: 60, isWaiting: true)
        for (text, expected) in [
            ("make it 4pm", "event Gym 16 16:00-17:00"), ("no, Monday", "event Gym 18 18:00-19:00"),
            ("Make it a task", "add Gym 16 18:00"), ("call it Climbing", "event Climbing 16 18:00-19:00"), ("actually from 5 to 7pm", "event Gym 16 17:00-19:00")
        ] {
            let changed = try XCTUnwrap(reader.followUp(text, pending: nil, last: last, at: now), text)
            XCTAssertEqual(planner.plan([changed], at: now).proposals.map(describe), [expected], text)
        }
        XCTAssertEqual(reader.followUp("delete it", pending: nil, last: last, at: now), .init(.delete, "Gym"))
        XCTAssertNil(reader.followUp("add milk", pending: nil, last: last, at: now))
    }

    func testAModelCannotInvent() {
        func checked(_ request: AssistantRequest, _ text: String) -> AssistantRequest? { reader.checked([request], against: text, at: now).first }
        XCTAssertEqual(
            checked(.init(.add, "Read thesis", when: "tomorrow at 9am", place: "Work", minutesBefore: 10, remindAt: "5pm", minutes: 60, priority: .high), "I should really read my thesis"),
            .init(.add, "Read thesis")
        )
        XCTAssertEqual(checked(.init(.event, "Gym", when: "Friday at 5pm"), "gym friday at 5"), .init(.event, "Gym", when: "Friday at 5"))
        XCTAssertNil(checked(.init(.add, "Buy a red car"), "what do you think of life"))
        XCTAssertEqual(checked(.init(.delete, "Gym"), "gym is boring")?.kind, .other)
        XCTAssertEqual(checked(.init(.event, "Gym"), "stick gym in on Friday at 5pm")?.when, "on Friday at 5pm")
    }

    func testEventsAreSavedMovedDeletedAndUndone() async throws {
        let store = makeTestStore()
        let actions = PlanningActions(store)
        func plan(_ text: String, _ events: [ScheduledWorkBlock] = []) throws -> AssistantProposal {
            try XCTUnwrap(AssistantPlanner(rows: [], events: events).plan(try XCTUnwrap(reader.read(text, at: now)), at: now).proposals.first)
        }
        func all() async throws -> [ScheduledWorkBlock] {
            try await store.page(ScheduledWorkBlock.self, .workBlocks(DateInterval(start: now.date, duration: 30 * 86_400))).items.map(\.value)
        }
        try await actions.carryOut(try plan("add event Dentist tomorrow at 3pm"), at: now)
        var events = try await all()
        XCTAssertEqual(events.map(\.title), ["Dentist"])
        XCTAssertNil(events.first?.taskID)
        try await actions.carryOut(try plan("move dentist to Monday", events), at: now)
        events = try await all()
        XCTAssertEqual(events.map { LocalDateTime($0.startDate, in: .gmt).day.day }, [18])
        let entry = try await actions.carryOut(try plan("cancel dentist", events), at: now)
        events = try await all()
        XCTAssertEqual(events, [])
        try await store.undo(entry.id, at: now.date)
        events = try await all()
        XCTAssertEqual(events.count, 1)
    }

    func testFreeTime() throws {
        let day = now.today
        let busy = [DateInterval(start: now.date + 7200, duration: 3600)] // 10 to 11.
        let schedule = AssistantSchedule(workingHours: WorkingHoursRule.defaultMondayToFriday, busy: busy, duration: 5400)
        let free = try schedule.free(on: day, at: now).map { LocalDateTime($0.start, in: .gmt).hour }
        XCTAssertEqual(free, [11], "9 to 10 is too short")
    }
}
