import Foundation
import Domain

/// One thing that a language model read out of a sentence. **It holds the user's words, not dates or IDs**, so a model
/// never decides when something is or which task is meant: `AssistantPlanner` works that out by fixed rules.
public struct AssistantRequest: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case add, event, move, finish, delete, remind
        /// Questions. `when` is the day or the week that was asked about.
        case show, overdue, plan, free, find
        case other
    }

    public var kind: Kind
    /// The title of a new task, or how an existing one was called.
    public var task: String
    /// Such as "tomorrow at 3pm" or "by Friday".
    public var when: String?
    /// The project or area that was named for a new task.
    public var place: String?
    public var minutesBefore: Int?
    /// Such as "at 5pm", for a reminder at a time of its own.
    public var remindAt: String?
    /// When an event ends, such as "5pm".
    public var until: String?
    /// How long it takes. A whole day for an event without a time.
    public var minutes: Int?
    public var priority: Priority?
    /// When it was before a correction: "at 4" keeps that day, and "Friday" that time.
    public var base: TypedEntry.When?

    public init(
        _ kind: Kind, _ task: String, when: String? = nil, place: String? = nil, minutesBefore: Int? = nil, remindAt: String? = nil,
        until: String? = nil, minutes: Int? = nil, priority: Priority? = nil
    ) {
        self.kind = kind
        self.task = task
        self.when = when
        self.place = place
        self.minutesBefore = minutesBefore
        self.remindAt = remindAt
        self.until = until
        self.minutes = minutes
        self.priority = priority
    }
}

/// A change to show to the user. Nothing is saved until `PlanningActions.carryOut`.
public struct AssistantProposal: Equatable, Sendable {
    public enum Reminder: Equatable, Sendable {
        /// Before the task's time, and moves along with it.
        case before(minutes: Int)
        case at(Date)
    }

    public enum Change: Equatable, Sendable {
        case add(TypedEntry.When?, projectID: UUID?, categoryID: UUID?, Reminder?)
        case move(UUID, TypedEntry.When)
        case finish(UUID)
        case remind(UUID, Reminder)
        /// Something with a start and an end that cannot be ticked off. All day is from midnight to midnight.
        case event(DateInterval, isAllDay: Bool, projectID: UUID?)
        case moveEvent(UUID, DateInterval, isAllDay: Bool)
        /// To the Trash.
        case delete(RecordID)
    }

    public let title: String
    public let change: Change
    /// Of a new task.
    public var minutes: Int?
    public var priority: Priority?

    init(title: String, change: Change, minutes: Int? = nil, priority: Priority? = nil) {
        self.title = title
        self.change = change
        self.minutes = minutes
        self.priority = priority
    }
}

public enum AssistantError: Error, Equatable, Sendable {
    case hasOpenSubtasks
    /// A reminder "before" needs a time to be before.
    case hasNoTime
}

/// Turns requests into proposals. Whatever is unclear becomes a sentence for the user, never a guess about which task or
/// day is meant.
public struct AssistantPlanner: Sendable {
    public struct Result: Equatable, Sendable {
        public var proposals: [AssistantProposal] = []
        /// What was left out, and why.
        public var notes: [String] = []
        public var questions: [AssistantQuestion] = []
        /// Something was asked that is neither a change nor one of these questions.
        public var hasOther = false
        /// Something is missing and was asked about. The next message may say it.
        public var pending: AssistantRequest?
    }

    private let rows: [TaskRow]
    private let events: [ScheduledWorkBlock]
    private let projects: [Project]
    private let categories: [Domain.Category]
    private let parser: EntryParser
    private let firstWeekday: Weekday

    /// - Parameters:
    ///   - rows: The open tasks.
    ///   - events: Those made in this app. Others cannot be changed.
    public init(
        rows: [TaskRow], projects: [Project] = [], categories: [Domain.Category] = [], dayComesFirst: Bool = true,
        firstWeekday: Weekday = .monday, events: [ScheduledWorkBlock] = []
    ) {
        self.rows = rows
        self.events = events.filter { $0.taskID == nil && $0.deletedAt == nil }
        self.projects = projects
        self.categories = categories
        self.firstWeekday = firstWeekday
        parser = EntryParser(dayComesFirst: dayComesFirst, firstWeekday: firstWeekday)
    }

    public func plan(_ requests: [AssistantRequest], at now: Moment) -> Result {
        var result = Result()
        for request in requests {
            let name = request.task.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\"“”")))
            guard request.kind != .other else { result.hasOther = true; continue }
            if [.show, .overdue, .plan, .free, .find].contains(request.kind) {
                do {
                    let question = try question(for: request, now)
                    if !result.questions.contains(question) { result.questions.append(question) }
                } catch let note as Note {
                    result.notes.append(note.text)
                } catch {}
                continue
            }
            guard !name.isEmpty else {
                switch request.kind {
                case .event: result.notes.append("What is the event called?")
                case .add, .remind: result.notes.append("What should I add?")
                default: result.notes.append("I could not tell which one you mean.")
                }
                if [.event, .add, .remind].contains(request.kind) { result.pending = request }
                continue
            }
            do {
                if let proposal = try proposal(for: request, name, now, &result.notes), !result.proposals.contains(proposal) {
                    result.proposals.append(proposal)
                }
            } catch let note as Note {
                result.notes.append(note.text)
                if note.asksWhen { result.pending = request }
            } catch {}
        }
        return result
    }

    // MARK: Details

    private struct Note: Error {
        let text: String
        var asksWhen = false
    }

    private func proposal(
        for request: AssistantRequest, _ name: String, _ now: Moment, _ notes: inout [String]
    ) throws -> AssistantProposal? {
        switch request.kind {
        case .other, .show, .overdue, .plan, .free, .find:
            return nil
        case .event:
            return try event(request, name, now, &notes)
        case .delete:
            switch try found(name, repeating: true) {
            case .task(let row): return AssistantProposal(title: row.task.title, change: .delete(RecordID(.task, row.id)))
            case .event(let block): return AssistantProposal(title: block.title, change: .delete(block.recordID))
            }
        case .add:
            return try new(request, name, now, &notes)
        case .finish:
            guard case .task(let row) = try found(name) else { throw Note(text: "“\(name)” is an event, so there is nothing to finish.") }
            return AssistantProposal(title: row.task.title, change: .finish(row.id))
        case .move:
            let row: TaskRow
            switch try found(name) {
            case .task(let found): row = found
            case .event(let block): return try moved(block, request, now)
            }
            guard let words = Self.words(request.when ?? request.remindAt) else {
                throw Note(text: "When should “\(row.task.title)” be?", asksWhen: true)
            }
            var when = try time(words, now, base: request.base)
            // "to 5pm" stays on the day it has.
            if Self.isTimeOnly(words), when.meaning == .scheduled, let day = day(of: row, now), day != when.day,
               let same = TypedEntry.When(.scheduled, day, when.time), Self.date(same, now) > now.date {
                when = same
            }
            try refusePast(when, now)
            return AssistantProposal(title: row.task.title, change: .move(row.id, when))
        case .remind:
            // Nothing is called that yet: "remind me to call Mom at 5pm" is a new task.
            guard let thing = try match(name) else { return try new(request, name, now, &notes) }
            guard case .task(let row) = thing else { throw Note(text: "I cannot remind you of events yet, only of tasks.") }
            let hasTime = row.nextBlock != nil || row.task.deadline != nil
            let day = day(of: row, now)
            guard let reminder = try reminder(request, words: request.remindAt ?? request.when, day: day, now) else {
                throw Note(text: "When should I remind you of “\(row.task.title)”?", asksWhen: true)
            }
            if case .before = reminder, !hasTime {
                throw Note(text: "“\(row.task.title)” has no time yet, so nothing can come before it. Say when to remind you, such as “at 5pm”.")
            }
            return AssistantProposal(title: row.task.title, change: .remind(row.id, reminder))
        }
    }

    private func new(_ request: AssistantRequest, _ name: String, _ now: Moment, _ notes: inout [String]) throws -> AssistantProposal {
        // "Remind me to call Mom at 5pm": that time is the reminder's.
        let isOnlyReminder = request.kind == .remind && request.remindAt == nil && request.minutesBefore == nil
        var when = try isOnlyReminder ? nil : Self.words(request.when).map { try time($0, now, base: request.base) }
        if let when { try refusePast(when, now) }
        let words = isOnlyReminder ? request.when : request.remindAt
        var reminder = try reminder(request, words: words, day: when?.day, now)
        if case .before = reminder, when?.time == nil {
            notes.append("A reminder before “\(name)” needs a time, so I left it out.")
            reminder = nil
        }
        // Then it shows on the day you are reminded.
        if case .at(let date) = reminder, when == nil {
            when = TypedEntry.When(.plannedDay, LocalDay(containing: date, in: now.timeZone))
        }
        let (project, category) = place(request.place, name, &notes)
        return AssistantProposal(
            title: name, change: .add(when, projectID: project, categoryID: category, reminder),
            minutes: request.minutes.flatMap { (1..<1440).contains($0) ? $0 : nil }, priority: request.priority
        )
    }

    // MARK: Events

    private func event(_ request: AssistantRequest, _ name: String, _ now: Moment, _ notes: inout [String]) throws -> AssistantProposal {
        guard let words = Self.words(request.when) else { throw Note(text: "When is “\(name)”?", asksWhen: true) }
        let when = try time(words, now, base: request.base)
        let interval = try interval(when, request, now, usual: 3600)
        if request.minutesBefore != nil || Self.words(request.remindAt) != nil {
            notes.append("I cannot remind you of events yet. Say “add a task” if you need a reminder for “\(name)”.")
        }
        if when.time == nil, request.minutes != 1440 {
            notes.append("You said no time for “\(name)”, so it is all day. You can say “at 3pm” to change that.")
        }
        let (project, category) = place(request.place, name, &notes)
        if category != nil { notes.append("An event can be in a project, but not directly in an area, so “\(name)” goes in without one.") }
        return AssistantProposal(title: name, change: .event(interval, isAllDay: when.time == nil, projectID: project))
    }

    private func moved(_ block: ScheduledWorkBlock, _ request: AssistantRequest, _ now: Moment) throws -> AssistantProposal {
        guard let words = Self.words(request.when) else { throw Note(text: "When should “\(block.title)” be?", asksWhen: true) }
        let isAllDay = Self.isAllDay(block, now)
        let start = LocalDateTime(block.startDate, in: now.timeZone)
        // "to 5pm" stays on its day, and "to Friday" at its time.
        let old = isAllDay ? TypedEntry.When(.plannedDay, start.day)
            : TypedEntry.When(.scheduled, start.day, .init(hour: start.hour, minute: start.minute))
        let when = try time(words, now, base: start.day >= now.today ? request.base ?? old : isAllDay ? nil : old, keepsDay: start.day >= now.today)
        let length = isAllDay && when.time != nil ? 3600 : block.duration
        let interval = try interval(when, request, now, usual: length)
        return AssistantProposal(title: block.title, change: .moveEvent(block.id, interval, isAllDay: when.time == nil))
    }

    static func isAllDay(_ block: ScheduledWorkBlock, _ now: Moment) -> Bool {
        let days = (block.startDate, block.endDate)
        return days.1 > days.0 && LocalDay(containing: days.0, in: now.timeZone).start(in: now.timeZone) == days.0
            && LocalDay(containing: days.1, in: now.timeZone).start(in: now.timeZone) == days.1
    }

    /// - Parameter usual: The length if none was said, in seconds.
    private func interval(_ when: TypedEntry.When, _ request: AssistantRequest, _ now: Moment, usual: TimeInterval) throws -> DateInterval {
        guard let time = when.time else {
            guard when.day >= now.today else { throw Note(text: "That day has already passed, so I left it out.") }
            var last = when.day
            if let words = Self.words(request.until), let day = try? self.time(words, now).day, day >= last { last = day }
            return DateInterval(start: when.day.start(in: now.timeZone), end: last.adding(days: 1).start(in: now.timeZone))
        }
        let start = Self.date(when, now)
        try refusePast(when, now)
        if let words = Self.words(request.until) {
            guard let minutes = AssistantWords.end(words, after: time) else { throw Note(text: "I did not understand when it ends: “\(words)”.") }
            return DateInterval(start: start, duration: TimeInterval(minutes * 60))
        }
        if let minutes = request.minutes, (1..<1440).contains(minutes) { return DateInterval(start: start, duration: TimeInterval(minutes * 60)) }
        return DateInterval(start: start, duration: usual)
    }

    private func reminder(_ request: AssistantRequest, words: String?, day: LocalDay?, _ now: Moment) throws -> AssistantProposal.Reminder? {
        if let minutes = request.minutesBefore, (0...40_320).contains(minutes) { return .before(minutes: minutes) }
        guard let words = Self.words(words) else { return nil }
        if let date = Self.fromNow(words, now) { return .at(date) }
        var when = try time(words, now)
        if Self.isTimeOnly(words), let day, let same = TypedEntry.When(when.meaning, day, when.time), Self.date(same, now) > now.date {
            when = same
        }
        try refusePast(when, now, isReminder: true)
        return .at(Self.date(when, now))
    }

    // MARK: Questions

    private func question(for request: AssistantRequest, _ now: Moment) throws -> AssistantQuestion {
        if request.kind == .overdue { return .overdue }
        if request.kind == .find {
            let name = Self.fold(request.task).joined(separator: " ")
            guard !name.isEmpty else { throw Note(text: "What should I look for?") }
            return .find(name)
        }
        let today = now.today, isPlan = request.kind == .plan
        let days: ClosedRange<LocalDay>
        let words = Self.words(request.when)?.lowercased()
        switch words {
        case nil, "week", "my week", "this week", "the week":
            days = words == nil && request.kind == .show ? today...today : today...today.adding(days: 6)
        case "today", "day", "my day":
            days = today...today
        case "next week":
            let start = today.adding(days: 7 - (today.weekday.rawValue - firstWeekday.rawValue + 7) % 7)
            days = start...start.adding(days: 6)
        case let words?:
            let day = try time(words, now).day
            guard day >= today else { throw Note(text: "I can only look at today and the days after it.") }
            days = day...day
        }
        if request.kind == .free { return .free(days, minutes: request.minutes ?? 30) }
        return isPlan ? .plan(days) : .show(days)
    }

    // MARK: When

    /// Nil also for what a model writes in place of nothing.
    private static func words(_ text: String?) -> String? {
        let text = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ["", "none", "null", "nil", "n/a", "unspecified"].contains(text.lowercased()) ? nil : text
    }

    /// - Parameters:
    ///   - base: When it was before. A time alone keeps its day, and a day alone its time.
    ///   - keepsDay: Unless that day has passed.
    private func time(_ words: String, _ now: Moment, base: TypedEntry.When?, keepsDay: Bool = true) throws -> TypedEntry.When {
        let when = try time(words, now, on: keepsDay && Self.isTimeOnly(words) ? base?.day : nil)
        guard when.time == nil, when.meaning == .plannedDay, let time = base?.time else { return when }
        return TypedEntry.When(.scheduled, when.day, time)!
    }

    private func time(_ words: String, _ now: Moment, on day: LocalDay? = nil) throws -> TypedEntry.When {
        if let date = Self.fromNow(words, now) {
            let local = LocalDateTime(date, in: now.timeZone)
            return TypedEntry.When(.scheduled, local.day, .init(hour: local.hour, minute: local.minute))!
        }
        if words.range(of: #"\b(every|each|daily|weekly|monthly|yearly)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            throw Note(text: "I cannot set up repeating things yet. Use the + button and choose Repeat.")
        }
        let entry = parser.parse(AssistantWords.plain(words), from: .init(day: day), at: now)
        let found = entry.parts.compactMap { part in if case .when(let when) = part.value { when } else { nil } }
        // Words that are left over could change the meaning, as in "every Friday" or "the day after tomorrow".
        guard found.count == 1, let when = found.first, Self.isFiller(entry.title) else {
            throw Note(text: "I did not understand the time “\(words)”. Try “tomorrow at 3pm” or “Friday”.")
        }
        return when
    }

    private static func isFiller(_ rest: String) -> Bool {
        let fillers: Set = ["to", "at", "on", "for", "the", "from", "in", "instead"]
        return rest.lowercased().split { !$0.isLetter && !$0.isNumber }.allSatisfy { fillers.contains(String($0)) }
    }

    private static func isTimeOnly(_ words: String) -> Bool {
        words.lowercased().range(
            of: #"^(to |at |by )*(\d{1,2}(:\d{2})?\s*([ap]\.?m\.?)?|noon)( instead)?$"#, options: .regularExpression
        ) != nil
    }

    /// "in 20 minutes". The parser knows days and weeks.
    private static func fromNow(_ words: String, _ now: Moment) -> Date? {
        guard let match = words.lowercased().wholeMatch(of: /in (\d{1,3}|an?|one|half an) (minutes?|mins?|hours?|hrs?)/) else { return nil }
        let unit: TimeInterval = match.2.hasPrefix("m") ? 60 : 3600
        let amount = Double(match.1) ?? (match.1 == "half an" ? 0.5 : 1)
        guard amount > 0 else { return nil }
        // Whole minutes, as on a clock.
        return Date(timeIntervalSince1970: ((now.date.timeIntervalSince1970 + amount * unit) / 60).rounded(.up) * 60)
    }

    /// A day without a time is its morning, as for every reminder.
    private static func date(_ when: TypedEntry.When, _ now: Moment) -> Date {
        let time = when.time ?? .init(hour: ReminderPlanner.dayHour, minute: 0)
        return (try? LocalDateTime(day: when.day, hour: time.hour, minute: time.minute).date(in: now.timeZone)) ?? when.day.start(in: now.timeZone)
    }

    private func refusePast(_ when: TypedEntry.When, _ now: Moment, isReminder: Bool = false) throws {
        let isPast = when.time != nil || isReminder ? Self.date(when, now) <= now.date : when.day < now.today
        if isPast { throw Note(text: "That time has already passed, so I left it out.") }
    }

    /// The day that a task is on, if that is still to come.
    private func day(of row: TaskRow, _ now: Moment) -> LocalDay? {
        let day = row.nextBlock.map { LocalDay(containing: $0.startDate, in: now.timeZone) } ?? row.task.plannedDay
        return day.flatMap { $0 >= now.today ? $0 : nil }
    }

    // MARK: Which

    private enum Thing {
        case task(TaskRow), event(ScheduledWorkBlock)

        var title: String {
            switch self {
            case .task(let row): row.task.title
            case .event(let block): block.title
            }
        }
    }

    private func found(_ name: String, repeating: Bool = false) throws -> Thing {
        guard let thing = try match(name, repeating: repeating) else { throw Note(text: "I found no open task or event called “\(name)”.") }
        return thing
    }

    /// The same title, or else the only one with all of these words, or else the only one that is spelled much like it.
    private func match(_ name: String, repeating: Bool = false) throws -> Thing? {
        let wanted = Self.fold(name)
        guard !wanted.isEmpty else { return nil }
        let things = rows.map(Thing.task) + events.map(Thing.event)
        let titles = things.map { Self.fold($0.title) }
        func all(_ isMatch: ([String]) -> Bool) -> [Thing] { zip(things, titles).filter { isMatch($0.1) }.map(\.0) }
        var matches = all { $0 == wanted }
        if matches.isEmpty { matches = all { Set($0).isSuperset(of: wanted) } }
        if matches.isEmpty { matches = all { title in wanted.allSatisfy { word in title.contains { Self.isAlike(word, $0) } } } }
        if matches.isEmpty {
            // "My dentist appointment" may just be called "Dentist".
            let short = wanted.filter { !["appointment", "meeting", "event"].contains($0) }
            if !short.isEmpty, short != wanted { return try match(short.joined(separator: " "), repeating: repeating) }
        }
        guard let thing = matches.first else { return nil }
        if matches.count > 1 {
            let titles = Set(matches.map(\.title)).sorted().prefix(3).map { "“\($0)”" }
            throw Note(text: titles.count == 1
                ? "\(matches.count) things are called \(titles[0]). Change the one you mean in its list."
                : "Which one do you mean: \(titles.joined(separator: ", "))?")
        }
        if !repeating, case .task(let row) = thing, row.task.schedule != nil {
            throw Note(text: "“\(row.task.title)” repeats. Change it on its day in Calendar, so the other days stay as they are.")
        }
        return thing
    }

    /// The start of a word, or a word with a slip of the finger in it.
    static func isAlike(_ typed: String, _ word: String) -> Bool {
        if typed == word || (typed.count >= 3 && word.hasPrefix(typed)) { return true }
        guard min(typed.count, word.count) >= 4 else { return false }
        let allowed = min(typed.count, word.count) >= 8 ? 2 : 1
        guard abs(typed.count - word.count) <= allowed else { return false }
        let one = Array(typed), other = Array(word)
        var above = Array(0...other.count), before = above
        for row in 1...one.count {
            var line = [row] + Array(repeating: 0, count: other.count)
            for column in 1...other.count {
                line[column] = min(above[column] + 1, line[column - 1] + 1, above[column - 1] + (one[row - 1] == other[column - 1] ? 0 : 1))
                if row > 1, column > 1, one[row - 1] == other[column - 2], one[row - 2] == other[column - 1] {
                    line[column] = min(line[column], before[column - 2] + 1)
                }
            }
            (before, above) = (above, line)
        }
        return above[other.count] <= allowed
    }

    static func fold(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !["the", "my", "a", "an", "task", "event"].contains($0) }
    }

    private func place(_ name: String?, _ title: String, _ notes: inout [String]) -> (project: UUID?, category: UUID?) {
        guard let name = Self.words(name) else { return (nil, nil) }
        let ignored: Set = ["project", "area"]
        func words(_ text: String) -> [String] { Self.fold(text).filter { !ignored.contains($0) } }
        let wanted = words(name)
        if wanted.isEmpty { return (nil, nil) }
        if let project = projects.first(where: { words($0.title) == wanted }) { return (project.id, nil) }
        if let category = categories.first(where: { words($0.name) == wanted }) { return (nil, category.id) }
        notes.append("There is no project or area called “\(name)”, so “\(title)” goes in without one.")
        return (nil, nil)
    }
}

// MARK: - Saving

extension PlanningActions {
    /// What the user approved, as one step to undo.
    /// - Parameters:
    ///   - blockDuration: From Settings, for a booked time without a duration.
    ///   - keepDays: From Settings, for the Trash.
    @discardableResult
    public func carryOut(_ proposal: AssistantProposal, blockDuration: TimeInterval = 30 * 60, keepDays: Int? = 30, at now: Moment) async throws -> HistoryEntry {
        switch proposal.change {
        case .event(let interval, _, let projectID):
            let block = try ScheduledWorkBlock(
                projectID: projectID, title: proposal.title, startDate: interval.start, endDate: interval.end,
                source: .suggestedApproved, createdAt: now.date, updatedAt: now.date
            )
            return try await apply("workBlockAdded", [.create(block)], now, by: .aiApproved)

        case .moveEvent(let id, let interval, _):
            guard var block = try await store.find(ScheduledWorkBlock.self, id), block.value.deletedAt == nil else {
                throw ActionError.notFound(RecordID(.workBlock, id))
            }
            (block.value.startDate, block.value.endDate) = (interval.start, interval.end)
            return try await apply("workBlockMoved", [touched(block, now)], now, by: .aiApproved)

        case .delete(let id):
            return try await trash([id], keepDays: keepDays, at: now)

        case .add(let when, let projectID, let categoryID, let reminder):
            var task = try TaskItem(
                title: proposal.title, categoryID: categoryID, projectID: projectID, createdAt: now.date, updatedAt: now.date
            )
            task.estimatedDuration = proposal.minutes.map { TimeInterval($0 * 60) }
            if let priority = proposal.priority { task.priority = priority }
            var start: Date?
            if let when {
                let date = try Self.date(when, now)
                switch when.meaning {
                case .plannedDay: task.plannedDay = when.day
                case .scheduled: start = date
                case .deadline: task.deadline = Deadline(due: date.map(Deadline.Due.moment) ?? .day(when.day))
                }
            }
            task = try await placed(task)
            var edits: [Edit] = [.create(task)]
            if let start { edits.append(.create(try Self.block(for: task, start, blockDuration, now))) }
            if let reminder { edits.append(.create(try Self.reminder(reminder, for: task, isBooked: start != nil, now))) }
            return try await apply("taskCreated", edits, now, by: .aiApproved)

        case .move(let id, let when):
            var task = try await current(id)
            let date = try Self.date(when, now)
            if when.meaning == .deadline {
                task.value.deadline = Deadline(due: date.map(Deadline.Due.moment) ?? .day(when.day))
                return try await apply("taskRescheduled", [touched(task, now)], now, by: .aiApproved)
            }
            // The next booked time moves, unless the task is planned for another day than that.
            let booked = try await store.all(ScheduledWorkBlock.self, .workBlocksOfTasks([id]))
                .filter { $0.value.endDate > now.date }.min { $0.value.startDate < $1.value.startDate }
                .flatMap { block in
                    let day = LocalDay(containing: block.value.startDate, in: now.timeZone)
                    return task.value.plannedDay == nil || task.value.plannedDay == day ? block : nil
                }
            guard let date else {
                if let booked { return try await moveBlock(booked.value.id, to: when.day, at: now) }
                task.value.plannedDay = when.day
                return try await apply("taskRescheduled", [touched(task, now)], now, by: .aiApproved)
            }
            var edits: [Edit] = []
            if var booked {
                let length = booked.value.endDate.timeIntervalSince(booked.value.startDate)
                (booked.value.startDate, booked.value.endDate) = (date, date + length)
                edits.append(try touched(booked, now))
            } else {
                edits.append(.create(try Self.block(for: task.value, date, blockDuration, now)))
            }
            if task.value.plannedDay != nil {
                task.value.plannedDay = when.day
                edits.append(try touched(task, now))
            }
            return try await apply("taskRescheduled", edits, now, by: .aiApproved)

        case .finish(let id):
            switch try await complete([id], at: now) {
            case .completed(let entry, _): return entry
            case .hasOpenSubtasks: throw AssistantError.hasOpenSubtasks
            case .alreadyCompleted: throw ActionError.notFound(RecordID(.task, id))
            }

        case .remind(let id, let reminder):
            let task = try await current(id).value
            let blocks = try await store.all(ScheduledWorkBlock.self, .workBlocksOfTasks([id]))
            let isBooked = blocks.contains { $0.value.endDate > now.date }
            return try await apply(
                "reminderCreated", [.create(try Self.reminder(reminder, for: task, isBooked: isBooked, now))], now, by: .aiApproved
            )
        }
    }

    /// Refused if it was completed or deleted while the proposal was on the screen.
    private func current(_ id: UUID) async throws -> Versioned<TaskItem> {
        guard let task = try await store.find(TaskItem.self, id), !task.value.isCompleted, task.value.deletedAt == nil else {
            throw ActionError.notFound(RecordID(.task, id))
        }
        return task
    }

    private func touched<Value: Storable>(_ value: Versioned<Value>, _ now: Moment) throws -> Edit {
        let record = value.value.record.touched(at: now.date)
        try record.validateForSaving()
        return Edit(id: record.id, record: record, basedOn: value.version)
    }

    private static func date(_ when: TypedEntry.When, _ now: Moment) throws -> Date? {
        try when.time.map { try LocalDateTime(day: when.day, hour: $0.hour, minute: $0.minute).date(in: now.timeZone) }
    }

    private static func block(for task: TaskItem, _ start: Date, _ duration: TimeInterval, _ now: Moment) throws -> ScheduledWorkBlock {
        try ScheduledWorkBlock(
            taskID: task.id, projectID: task.projectID, title: task.title, startDate: start,
            endDate: start + (task.estimatedDuration ?? duration), source: .suggestedApproved, createdAt: now.date, updatedAt: now.date
        )
    }

    private static func reminder(
        _ reminder: AssistantProposal.Reminder, for task: TaskItem, isBooked: Bool, _ now: Moment
    ) throws -> Reminder {
        switch reminder {
        case .at(let date):
            return try Reminder(targetType: .task, targetID: task.id, triggerDate: date, createdAt: now.date, updatedAt: now.date)
        case .before(let minutes):
            guard isBooked || task.deadline != nil else { throw AssistantError.hasNoTime }
            return try Reminder(
                targetType: isBooked ? .task : .deadline, targetID: task.id, relativeOffset: -TimeInterval(minutes * 60),
                createdAt: now.date, updatedAt: now.date
            )
        }
    }
}
