import XCTest
import Domain
@testable import Application

/// Changes to what is there, replies, and reminders of events.
final class AssistantTalkTests: XCTestCase {
    /// Friday, 15 January 2027, 08:00.
    private let now = Moment(Date(timeIntervalSince1970: 1_800_000_000), in: .gmt)
    private let reader = AssistantReader(places: ["Website relaunch", "Personal"])

    private func at(_ day: Int, _ hour: Double) -> Date { now.today.adding(days: day - 15).start(in: .gmt) + hour * 3600 }

    private func block(_ title: String, _ start: Date, hours: Double = 1) throws -> ScheduledWorkBlock {
        try ScheduledWorkBlock(title: title, startDate: start, endDate: start + hours * 3600, createdAt: now.date, updatedAt: now.date)
    }

    func testReplies() {
        for (text, expected) in [
            ("yes", AssistantReply.yes), ("Yes please!", .yes), ("ok, do it", .yes), ("approve all", .yes), ("no", .no), ("never mind", .no),
            ("the second one", .choose(1)), ("2", .choose(1)), ("the last one", .choose(.max)), ("undo that", .undo), ("Hi!", .hello), ("thank you so much", .thanks),
            ("What can you do?", .help)
        ] { XCTAssertEqual(AssistantReply(text), expected, text) }
        for text in ["add milk", "yes add milk", "no meetings tomorrow", "good idea: call Mia", "the second report", "help Mia move"] {
            XCTAssertNil(AssistantReply(text), text)
        }
    }

    func testEventsAreChanged() throws {
        let events = [try block("Dentist", at(16, 11)), try block("Trip", at(18, 0), hours: 48)]
        func changed(_ text: String) -> String {
            guard let requests = reader.read(text, at: now) else { return "unsure" }
            let result = AssistantPlanner(rows: [], events: events).plan(requests, at: now)
            guard let proposal = result.proposals.first else { return result.notes.joined() }
            switch proposal.change {
            case .moveEvent(_, let interval, _):
                let start = LocalDateTime(interval.start, in: .gmt)
                return "\(start.day.day) \(start.hour):\(start.minute) \(Int(interval.duration / 60))"
            case .edit(_, let edit): return "\(edit)"
            case .remindOfEvent(_, let minutes): return "remind \(minutes)"
            case .delete: return "delete \(result.proposals.count)"
            default: return "\(proposal.change)"
            }
        }
        for (text, expected) in [
            ("push the dentist by an hour", "16 12:0 60"), ("move dentist 30 minutes earlier", "16 10:30 60"), ("bring the dentist forward by 2 hours", "16 9:0 60"),
            ("postpone dentist by 2 days", "18 11:0 60"), ("push the trip by a week", "25 0:0 2880"), ("push the trip by an hour", "“Trip” is all day. Say a time for it, such as “move it to 3pm”."),
            ("make the dentist 2 hours long", "16 11:0 120"), ("extend dentist by 15 min", "16 11:0 75"), ("shorten dentist by 30 minutes", "16 11:0 30"),
            ("rename dentist to Dr. Lee", "title(\"Dr. Lee\")"), ("remind me about the dentist 1 hour before", "remind 60"), ("clear my saturday", "delete 1"),
            ("cancel all events tomorrow", "delete 1"), ("make dentist urgent", "“Dentist” is an event, and events have no priority."),
            ("move dentist from 11am to 2pm", "16 14:0 60"), ("move dentist to Monday from 3 to 5", "18 15:0 120"),
            ("reschedule dentist to Monday same time", "18 11:0 60")
        ] { XCTAssertEqual(changed(text), expected, text) }
    }

    func testNewThingsSaidInOtherWays() {
        func added(_ text: String) -> [String] {
            guard let requests = reader.read(text, at: now) else { return ["unsure"] }
            return AssistantPlanner(rows: []).plan(requests, at: now).proposals.map { proposal in
                switch proposal.change {
                case .event(let interval, let isAllDay, _):
                    let start = LocalDateTime(interval.start, in: .gmt)
                    return "event \(proposal.title) \(start.day.day) " + (isAllDay ? "\(Int(interval.duration / 86_400)) days" : "\(start.hour):\(start.minute) \(Int(interval.duration / 60))")
                case .add(let when, _, _, _): return "add \(proposal.title)" + (when.map { " \($0.day.day)" } ?? "") + (proposal.minutes.map { " \($0)min" } ?? "")
                default: return "\(proposal.change)"
                }
            }
        }
        for (text, expected) in [
            ("vacation from January 20 to January 25", ["event Vacation 20 6 days"]), ("Fair from Saturday to Tuesday", ["event Fair 16 4 days"]),
            ("block tomorrow 9 to 11 for deep work", ["event Deep work 16 9:0 120"]), ("I'm meeting Lina tomorrow at 5", ["event Meeting Lina 16 17:0 60"]),
            ("dentist appt tmrw 3pm", ["event Dentist appointment 16 15:0 60"]), ("Add 3 tasks: shoes, bread and eggs", ["add Shoes", "add Bread", "add Eggs"]),
            ("To do: call the bank, pay rent tomorrow", ["add Call the bank", "add Pay rent 16"]), ("buy bread, eggs and cheese", ["add Buy bread, eggs and cheese"]),
            ("Make dinner tomorrow at 7", ["add Make dinner 16"]), ("Dinner with Mia tomorrow at 7", ["event Dinner with Mia 16 19:0 60"]),
            ("Set up the new laptop", ["add Set up the new laptop"]), ("make a meeting with Ana tomorrow at 2", ["event Meeting with Ana 16 14:0 60"]),
            ("put 2 hours of study on Monday", ["add Study 18 120min"])
        ] { XCTAssertEqual(added(text), expected, text) }
    }

    func testCorrectionsBuildOnEachOther() throws {
        let events = [try block("Dentist", at(16, 11))]
        let planner = AssistantPlanner(rows: [], events: events)
        var request = try XCTUnwrap(reader.read("push the dentist by an hour", at: now)?.first)
        func last() throws -> AssistantReader.Last {
            guard case .moveEvent(_, let interval, _)? = planner.plan([request], at: now).proposals.first?.change else { throw XCTSkip() }
            let start = LocalDateTime(interval.start, in: .gmt)
            return .init(
                request: request, when: .init(.scheduled, start.day, .init(hour: start.hour, minute: start.minute)), minutes: Int(interval.duration / 60), isWaiting: true
            )
        }
        for (text, day, hour, minutes) in [("make it 30 minutes longer", 16, 12, 90), ("push it by 2 hours", 16, 14, 90), ("make it Monday", 18, 14, 90)] {
            request = try XCTUnwrap(reader.followUp(text, pending: nil, last: last(), at: now), text)
            guard case .moveEvent(_, let interval, _)? = planner.plan([request], at: now).proposals.first?.change else { return XCTFail(text) }
            XCTAssertEqual([interval.start.timeIntervalSince(at(day, Double(hour))), interval.duration], [0, Double(minutes * 60)], text)
        }
    }

    func testQuestionsAreAskedAgainForOtherDays() throws {
        let show = AssistantRequest(.show, "", when: "today")
        XCTAssertEqual(reader.again("and tomorrow?", after: show, at: now)?.when, "tomorrow")
        XCTAssertEqual(reader.again("What about next week", after: show, at: now)?.when, "next week")
        XCTAssertNil(reader.again("and tomorrow?", after: AssistantRequest(.add, "Milk"), at: now))
    }

    func testRemindersOfEventsAndOfWhatRepeats() async throws {
        let store = makeTestStore(), actions = PlanningActions(store)
        func save(_ text: String) async throws -> HistoryEntry {
            let events = try await store.all(ScheduledWorkBlock.self, .workBlocks(DateInterval(start: now.date, duration: 30 * 86_400))).map(\.value)
            let result = AssistantPlanner(rows: [], events: events).plan(try XCTUnwrap(reader.read(text, at: now)), at: now)
            return try await actions.carryOut(try XCTUnwrap(result.proposals.first), at: now)
        }
        func notices() async throws -> [String] {
            try await ReminderPlanner(store).next(3, at: now).notices.map { notice in
                let date = LocalDateTime(notice.date, in: .gmt)
                return "\(notice.title ?? "") \(date.day.day) \(date.hour):\(date.minute)"
            }
        }
        _ = try await save("add event Concert tomorrow at 8pm and remind me 30 minutes before")
        var found = try await notices()
        XCTAssertEqual(found, ["Concert 16 19:30"])
        _ = try await save("push the concert by an hour")
        found = try await notices()
        XCTAssertEqual(found, ["Concert 16 20:30"], "The reminder moves along")
        let deleted = try await save("delete the concert")
        found = try await notices()
        XCTAssertEqual(found, [])
        try await store.undo(deleted.id, at: now.date)
        found = try await notices()
        XCTAssertEqual(found, ["Concert 16 20:30"])
        _ = try await save("remind me every day at 9am to take my vitamins")
        found = try await notices()
        XCTAssertEqual(found, ["Take my vitamins 15 9:0", "Take my vitamins 16 9:0", "Concert 16 20:30"])
    }

    func testTasksAreEdited() async throws {
        let store = makeTestStore(), actions = PlanningActions(store)
        let task = try TaskItem(title: "Report", createdAt: now.date, updatedAt: now.date)
        try await actions.create(task, at: now)
        try await actions.create(ScheduledWorkBlock(taskID: task.id, title: "Report", startDate: at(16, 10), endDate: at(16, 11), createdAt: now.date, updatedAt: now.date), at: now)
        for text in ["make report urgent", "add a note to report: use the template", "report takes 90 minutes", "rename report to Final report"] {
            let rows = try await PlanningLists(store).tasks(TaskListOptions(), at: now).groups.flatMap(\.rows)
            let result = AssistantPlanner(rows: rows).plan(try XCTUnwrap(reader.read(text, at: now)), at: now)
            try await actions.carryOut(try XCTUnwrap(result.proposals.first, text), at: now)
        }
        let row = try await PlanningLists(store).tasks(TaskListOptions(), at: now).groups.flatMap(\.rows)[0]
        XCTAssertEqual([row.task.title, row.task.notes, "\(row.task.priority)"], ["Final report", "use the template", "urgent"])
        XCTAssertEqual([row.task.estimatedDuration, row.nextBlock?.duration], [5400, 5400])
        XCTAssertEqual(row.nextBlock?.title, "Final report")
    }
}
