import XCTest
import Domain
import Application
import InMemoryStore

final class EntryParserTests: XCTestCase {
    /// Thursday, 14 May 2026, 10:00.
    private let now = Moment(LocalDateTime(day14, 10).date(in: .gmt), in: .gmt)
    private static let day14 = try! LocalDay(year: 2026, month: 5, day: 14)
    private let parser = EntryParser()

    private func day(_ day: Int, _ month: Int = 5, _ year: Int = 2026) -> LocalDay { try! LocalDay(year: year, month: month, day: day) }

    private func check(
        _ text: String, _ title: String, _ meaning: TypedEntry.Meaning? = nil, _ day: LocalDay? = nil, _ hour: Int? = nil,
        _ minute: Int = 0, parser: EntryParser? = nil, line: UInt = #line
    ) {
        let entry = (parser ?? self.parser).parse(text, at: now)
        XCTAssertEqual(entry.title, title, line: line)
        let when = meaning.flatMap { TypedEntry.When($0, day!, hour.map { .init(hour: $0, minute: minute) }) }
        XCTAssertEqual(entry.parts.map(\.value), when.map { [.when($0)] } ?? [], text, line: line)
    }

    func testDays() {
        check("Call mum", "Call mum")
        check("Call mum tomorrow", "Call mum", .plannedDay, day(15))
        check("Tomorrow, call mum.", "call mum.", .plannedDay, day(15))
        check("Call mum today", "Call mum", .plannedDay, day(14))
        check("Report on Friday", "Report", .plannedDay, day(15))
        check("Report friday", "Report", .plannedDay, day(15))
        // It is Thursday: the next Thursday, since today would be "today".
        check("Report thursday", "Report", .plannedDay, day(21))
        check("Report next friday", "Report", .plannedDay, day(22))
        check("Report next monday", "Report", .plannedDay, day(18))
        check("Report next sunday", "Report", .plannedDay, day(24))
        check("Report next sunday", "Report", .plannedDay, day(17), parser: EntryParser(firstWeekday: .sunday))
        check("Report next week", "Report", .plannedDay, day(18))
        check("Report in 3 days", "Report", .plannedDay, day(17))
        check("Report in a week", "Report", .plannedDay, day(21))
        check("Report on sun", "Report", .plannedDay, day(17))
    }

    func testDates() {
        check("Trip 20 May", "Trip", .plannedDay, day(20))
        check("Trip May 20th", "Trip", .plannedDay, day(20))
        check("Trip 14 May", "Trip", .plannedDay, day(14))
        // Past this year, so next year.
        check("Trip 13 May", "Trip", .plannedDay, day(13, 5, 2027))
        check("Trip 3 jan 2028", "Trip", .plannedDay, day(3, 1, 2028))
        check("Trip 2027-02-28", "Trip", .plannedDay, day(28, 2, 2027))
        check("Trip 3/6", "Trip", .plannedDay, day(3, 6))
        check("Trip 3/6", "Trip", .plannedDay, day(6, 3, 2027), parser: EntryParser(dayComesFirst: false))
        check("Trip 3/6/27", "Trip", .plannedDay, day(3, 6, 2027))
    }

    func testADayWithATimeIsScheduled() {
        check("Dentist tomorrow 3pm", "Dentist", .scheduled, day(15), 15)
        check("Dentist tomorrow at 3 pm", "Dentist", .scheduled, day(15), 15)
        check("Dentist at 15:30 on friday", "Dentist", .scheduled, day(15), 15, 30)
        check("Dentist fri 9:05am", "Dentist", .scheduled, day(15), 9, 5)
        check("Lunch friday noon", "Lunch", .scheduled, day(15), 12)
        check("Party 12am tomorrow", "Party", .scheduled, day(15), 0)
        check("Party 12pm tomorrow", "Party", .scheduled, day(15), 12)
        // A time alone is the next time the clock shows it.
        check("Call 3pm", "Call", .scheduled, day(14), 15)
        check("Call 9:00", "Call", .scheduled, day(15), 9)
    }

    func testOnlyTheseWordsMakeADeadline() {
        check("Report by Friday", "Report", .deadline, day(15))
        check("Report due 20 May", "Report", .deadline, day(20))
        check("Report due by friday 5pm", "Report", .deadline, day(15), 17)
        check("Report until tomorrow", "Report", .deadline, day(15))
        check("Report deadline: friday", "Report", .deadline, day(15))
        check("Report by 5pm", "Report", .deadline, day(14), 17)
    }

    func testDoubtfulWordsStayInTheTitle() {
        for text in [
            "Meet at 3", "Buy sun cream", "I sat down", "Pay the amount due", "Stand by me", "Room 101", "Chapter 3", "Call at 25:00",
            "Trip 31 February", "Trip 31/2", "May I ask", "Read in 3 hours", "Party on friday?", "Wait for 2 days", "for ever",
            "Meeting 15:00-16:00", "Fix #3", "Write a@b.example", "Great!", "for 0 min", "13pm", "next", "by", "in", "at"
        ] { check(text, text) }
    }

    func testDurationPriorityAndSeveralAtOnce() {
        func duration(_ text: String) -> TimeInterval? {
            for case .duration(let duration) in parser.parse("Work \(text)", at: now).parts.map(\.value) { return duration / 60 }
            return nil
        }
        for (text, minutes) in [
            "for 20 min": 20, "for 20min": 20, "for 1h": 60, "for 1.5 hours": 90, "for 1,5h": 90, "for 1h30": 90, "for 1h 30m": 90,
            "for 1 hour and 15 minutes": 75, "for an hour": 60, "for half an hour": 30, "for 24 hours": 1440
        ] as [String: Double] { XCTAssertEqual(duration(text), minutes, text) }
        XCTAssertNil(duration("for 25 hours"))
        XCTAssertNil(duration("20 min"))

        let entry = parser.parse("Call the dentist tomorrow 3pm for 20 min !!", at: now)
        XCTAssertEqual(entry.title, "Call the dentist")
        XCTAssertEqual(entry.parts.map(\.value), [
            .when(.init(.scheduled, day(15), .init(hour: 15, minute: 0))!), .duration(1200), .priority(.high)
        ])
        XCTAssertEqual(entry.parts.map { String(entry.text[$0.range!]) }, ["tomorrow 3pm", "for 20 min", "!!"])
        // To do it on one day, and due on another.
        let both = parser.parse("Report tomorrow by friday 5pm", at: now)
        XCTAssertEqual(both.parts.count, 2)
        // A second day is not guessed about.
        XCTAssertEqual(parser.parse("Compare friday and saturday 3pm", at: now).title, "Compare and saturday 3pm")
    }

    func testNames() throws {
        let home = try Project(title: "Home"), renovation = try Project(title: "Home Renovation")
        let parser = EntryParser(projects: [home, renovation], categories: Domain.Category.defaultCategories)
        func values(_ text: String) -> [TypedEntry.Value] { parser.parse(text, at: now).parts.map(\.value) }
        XCTAssertEqual(values("Paint #home renovation @household"), [
            .project(.known(renovation.id)), .category(.known(Domain.Category.defaultCategories[8].id))
        ])
        XCTAssertEqual(values("Paint #HOME today").first, .project(.known(home.id)))
        XCTAssertEqual(values("Paint #homework"), [.project(.unknown("homework"))])
        XCTAssertEqual(parser.parse("Paint #home, then rest", at: now).title, "Paint then rest")
        XCTAssertEqual(parser.parse("Paint #garden", at: now).unknownNames, ["garden"])
    }

    func testTags() async throws {
        // Several tags, canonicalised, a repeat consumed once; # and @ keep their meanings beside them.
        let entry = parser.parse("Buy milk +Errands +home +errands tomorrow", at: now)
        XCTAssertEqual(entry.title, "Buy milk")
        XCTAssertEqual(entry.tags, ["errands", "home"])
        // Not tags: a number, a lone plus, plus inside a word.
        check("Fix +3 things", "Fix +3 things")
        check("Add a + b", "Add a + b")
        check("Write a+b", "Write a+b")
        // Removing one tag puts its words back; the other still counts.
        var removed = parser.parse("Buy milk +errands +home", at: now)
        let words = try XCTUnwrap(removed.remove(0))
        XCTAssertEqual(parser.parse("Buy milk +errands +home", ignoring: [words], at: now).tags, ["home"])
        // Tags from the place are added to typed ones, never replaced.
        let placed = parser.parse("Buy milk +home", from: .init(tags: ["errands", "+home"]), at: now)
        XCTAssertEqual(placed.tags, ["home", "errands"])

        // Saved, filtered and searched by tag.
        let store = InMemoryStore(), actions = PlanningActions(store)
        try await actions.add([entry, parser.parse("Call bank +errands", at: now), parser.parse("Read", at: now)], at: now)
        let both = try await store.page(TaskItem.self, .tasks(TaskFilter(tags: ["+errands", "home"]))).items.map(\.value.title)
        XCTAssertEqual(both, ["Buy milk"])
        let either = try await store.page(TaskItem.self, .tasks(TaskFilter(tags: ["errands"]))).items.map(\.value.title)
        XCTAssertEqual(Set(either), ["Buy milk", "Call bank"])
        let lists = PlanningLists(store)
        let byTypedTag = try await lists.search("+errands", at: now)
        XCTAssertEqual(Set(byTypedTag.groups.flatMap(\.hits).map(\.title)), ["Buy milk", "Call bank"])
        var filter = SearchFilter()
        filter.tags = ["home"]
        let filtered = try await lists.search("buy call read", filter, at: now)
        XCTAssertEqual(filtered.groups.flatMap(\.hits).map(\.title), [])
        let filteredHit = try await lists.search("buy", filter, at: now)
        XCTAssertEqual(filteredHit.groups.flatMap(\.hits).map(\.title), ["Buy milk"])
    }

    func testRemovingAndChangingAPart() throws {
        var entry = parser.parse("Dentist tomorrow 3pm for 20 min", at: now)
        var changed = entry
        XCTAssertTrue(changed.change(0, to: .deadline))
        XCTAssertTrue(changed.change(0, to: .plannedDay))
        // The time was not forgotten.
        XCTAssertTrue(changed.change(0, to: .scheduled))
        XCTAssertEqual(changed, entry)
        let words = try XCTUnwrap(entry.remove(0))
        XCTAssertEqual(entry.title, "Dentist tomorrow 3pm")
        let again = parser.parse("Dentist tomorrow 3pm for 20 min!", ignoring: [words], at: now)
        XCTAssertEqual(again.title, "Dentist tomorrow 3pm for 20 min!")

        var two = parser.parse("Report tomorrow by friday", at: now)
        XCTAssertFalse(two.change(0, to: .scheduled))
        XCTAssertFalse(two.change(0, to: .deadline))
    }

    func testPlaceIsOnlyADefault() {
        let id = UUID()
        let place = EntryParser.Place(projectID: id, day: day(20))
        XCTAssertEqual(parser.parse("A", from: place, at: now).parts.map(\.value), [.project(.known(id)), .when(.init(.plannedDay, day(20))!)])
        XCTAssertEqual(parser.parse("A tomorrow 3pm #other", from: place, at: now).parts.count, 2)
        XCTAssertEqual(parser.parse("A by friday", from: place, at: now).parts.count, 3)
    }

    func testATimeAloneMeansTheDayTheEntryWasOpenedOn() {
        func when(_ text: String, on opened: LocalDay) -> [TypedEntry.Value] {
            parser.parse(text, from: .init(day: opened), at: now).parts.map(\.value)
        }
        let three = TypedEntry.TimeOfDay(hour: 15, minute: 0)
        XCTAssertEqual(when("Dentist at 3pm", on: day(20)), [.when(.init(.scheduled, day(20), three)!)])
        XCTAssertEqual(when("Dentist tomorrow at 3pm", on: day(20)), [.when(.init(.scheduled, day(15), three)!)])
        // Opened on today: still the next time the clock shows it.
        XCTAssertEqual(when("Dentist at 3pm", on: day(14)), parser.parse("Dentist at 3pm", at: now).parts.map(\.value))
    }

    func testSeveralLines() {
        XCTAssertEqual(EntryParser.lines("- Milk\n\n* [ ] Eggs\n2. Bread\r\n  3 apples"), ["Milk", "Eggs", "Bread", "3 apples"])
        let entry = parser.parse("Shopping tomorrow\nMilk\nEggs", at: now)
        XCTAssertEqual(entry.title, "Shopping")
        XCTAssertEqual(entry.notes, "Milk\nEggs")
    }

    /// Any text: no crash, and every word is either in the title or in a part.
    func testNoWordIsEverLost() {
        var random = SeededRandom(state: 5)
        let pieces = [
            "by", "due", "on", "at", "for", "in", "next", "this", "a", "an", "half", "hour", "3", "3pm", "15:00", "1h30", "20", "min", "and", "may",
            "friday", "sun", "tomorrow", "week", "days", "#x", "#", "@", "@y,", "!!", "!", "3/4", "99/99", "2026-02-30", "é", "👩‍👩‍👧", "noon.", "31", "½", "٣pm"
        ]
        for _ in 0..<2_000 {
            let text = (0..<Int.random(in: 0...9, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined(separator: " ")
            let entry = parser.parse(text, at: now)
            let words = (entry.title + " " + entry.parts.map { String(entry.text[$0.range!]) }.joined(separator: " ")).split(separator: " ")
            XCTAssertEqual(words.sorted(), text.split(separator: " ").sorted(), text)
        }
    }

    // MARK: Saving

    func testWhatThePartsSayIsSavedAsOneStep() async throws {
        let store = InMemoryStore()
        let actions = PlanningActions(store)
        let project = try Project(title: "Home", createdAt: now.date, updatedAt: now.date)
        try await actions.create(project, at: now)
        let parser = EntryParser(projects: [project])
        let entries = ["Dentist tomorrow 3pm !! #home", "Paint by friday for 2h #home", "Tax by friday 5pm", "Read tomorrow"].map { parser.parse($0, at: now) }
        let saved = try await actions.add(entries, at: now)
        let tasks = try await store.page(TaskItem.self, .tasks(TaskFilter())).items.map(\.value)
        func task(_ title: String) throws -> TaskItem { try XCTUnwrap(tasks.first { $0.title == title }) }
        let dentist = try task("Dentist"), paint = try task("Paint")
        XCTAssertEqual(dentist.priority, .high)
        XCTAssertEqual([dentist.projectID, paint.projectID], [project.id, project.id])
        XCTAssertNil(dentist.plannedDay)
        XCTAssertNil(dentist.estimatedDuration)
        XCTAssertLessThan(dentist.sortOrder, paint.sortOrder)
        XCTAssertEqual(paint.deadline, Deadline(due: .day(day(15))))
        XCTAssertEqual(paint.estimatedDuration, 7200)
        let tax = try task("Tax"), read = try task("Read")
        XCTAssertEqual(tax.deadline, Deadline(due: .moment(LocalDateTime(day(15), 17).date(in: .gmt))))
        XCTAssertEqual(read.plannedDay, day(15))
        let blocks = try await store.page(ScheduledWorkBlock.self, .workBlocksOfTask(dentist.id)).items.map(\.value)
        XCTAssertEqual(blocks.map(\.startDate), [LocalDateTime(day(15), 15).date(in: .gmt)])
        XCTAssertEqual(blocks.map { $0.endDate.timeIntervalSince($0.startDate) }, [1800])
        XCTAssertEqual(blocks.map(\.projectID), [project.id])

        try await store.undo(saved.id, at: now.date)
        let left = try await store.page(TaskItem.self, .tasks(TaskFilter())).items
        XCTAssertEqual(left, [])

        do {
            try await actions.add([parser.parse("A #garden", at: now)], at: now)
            XCTFail("Created silently")
        } catch { XCTAssertEqual(error as? ActionError, .unknownNames(["garden"])) }
        do {
            try await actions.add([parser.parse("Good", at: now), parser.parse("tomorrow", at: now)], at: now)
            XCTFail("Saved without a title")
        } catch { XCTAssertEqual(error as? DomainError, .emptyTitle) }
        let none = try await store.page(TaskItem.self, .tasks(TaskFilter())).items
        XCTAssertEqual(none, [])
    }
}

private extension LocalDateTime {
    init(_ day: LocalDay, _ hour: Int) { try! self.init(day: day, hour: hour) }
}
