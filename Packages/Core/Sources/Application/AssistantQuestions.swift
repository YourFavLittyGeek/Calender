import Foundation
import Domain
import SchedulingEngine

/// Something to look up. The answer comes from the user's data by fixed rules, so a model can never invent a task.
public enum AssistantQuestion: Equatable, Sendable {
    case show(ClosedRange<LocalDay>, AssistantRequest.Part? = nil)
    case overdue
    /// Suggest times for the tasks of these days.
    case plan(ClosedRange<LocalDay>)
    /// Free time in the working hours, of at least this length.
    case free(ClosedRange<LocalDay>, minutes: Int, AssistantRequest.Part? = nil)
    /// Whether nothing is at that time.
    case isFree(DateInterval)
    /// A free time for something new.
    case slot(String, ClosedRange<LocalDay>, minutes: Int?, AssistantRequest.Part?)
    /// The next events.
    case upcoming
    /// How much of each day is taken.
    case load(ClosedRange<LocalDay>)
    /// Tasks and events with these words, folded as in `isFound`. With days, only what is on them.
    case find(String, on: ClosedRange<LocalDay>? = nil)
    /// What was done, what is coming, and what needs attention.
    case summary(ClosedRange<LocalDay>)
    /// What was completed.
    case done(ClosedRange<LocalDay>)
    /// What is at the same time.
    case conflicts(ClosedRange<LocalDay>)
    /// What to do now.
    case next
    /// How a project or an area is going.
    case about(String)
    /// Open tasks of one sort.
    case list(AssistantFilter)

    /// Whether a title has all the words that were looked for.
    public static func isFound(_ words: String, in title: String) -> Bool {
        let title = AssistantPlanner.fold(title)
        return words.split(separator: " ").allSatisfy { word in title.contains { AssistantPlanner.isAlike(String(word), $0) } }
    }
}

/// Which open tasks to list. Every condition that is set must hold.
public struct AssistantFilter: Equatable, Sendable {
    public var priority: Priority?
    /// The name of a project or an area.
    public var place: String?
    public var tag: String?
    /// Those without a planned day, a time or a deadline.
    public var isWithoutDay = false
    /// Those that wait for another task.
    public var isWaiting = false
    /// Those with a deadline in these days.
    public var due: ClosedRange<LocalDay>?
    /// The words for `due`.
    public var dueWords: String?

    public init() {}
}

extension AssistantRequest {
    /// The plain questions, such as "How does my day look?". They need no model. Nil if it is anything else.
    public static func question(in text: String) -> AssistantRequest? {
        let words = text.lowercased().replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        func has(_ pattern: String) -> [String]? { AssistantReader.matches(pattern, words) }
        let period = "(today|yesterday|tomorrow|(?:this|last|next|my|the) (?:week|month|day)|week|month|day|monday|tuesday|wednesday|thursday|friday|saturday|sunday)"
        let small = "(?: on| in| for| of| from| so far| already)*"
        if let found = has("^(?:what|which|how many|how much)(?: tasks| things| work)? (?:did|have) i (?:already )?(?:do|done|finish|finished|complete|completed|get done|got done|gotten done|accomplish|accomplished|achieve|achieved)\(small)(?: \(period))?(?: so far)?$")
            ?? has("^(?:(?:show|list|see)(?: me)? )?(?:what is |whats )?(?:all )?(?:my |the )?(?:completed|finished|done)(?: tasks| things)?\(small)(?: \(period))?$") {
            return AssistantRequest(.done, "", when: found[1].isEmpty ? "this week" : found[1])
        }
        if let found = has("^(?:please )?(?:(?:can you )?(?:give|show|tell|send) me )?(?:an? |my |the )*(?:quick |short )?(?:(daily|weekly|monthly|morning|evening|weeks|days) )?(?:summary|summari[sz]e|recap|review|overview|brief|briefing|report|sum up)\(small)(?: \(period))?$")
            ?? has("^(catch me up|brief me|sum it up)\(small)(?: \(period))?$")
            ?? has("^how (was|did)(?: my)? \(period)(?: go|been)?$") {
            var days = found[2]
            if days.isEmpty { days = found[1].hasPrefix("week") ? "this week" : found[1].hasPrefix("month") ? "this month" : "today" }
            return AssistantRequest(.summary, "", when: days)
        }
        if has("^(?:any|are|is|do|does|show|check|find|what|whats|have|am|look|list|tell|conflicts?|overlaps?|clash(?:es)?)\\b.*") != nil,
           let found = has("^[a-z ]*\\b(?:conflicts?|conflicting|clash(?:es)?|clashing|overlaps?|overlapping|double booked)\\b\(small)(?: (?:events|things|appointments|meetings))?\(small)(?: \(period))?$") {
            return AssistantRequest(.conflicts, "", when: found[1].isEmpty ? "this week" : found[1])
        }
        if has("^(?:so )?(?:what (?:should|can|do|must) i (?:do|work on|start with|start|focus on|tackle)|what (?:is|are|comes) (?:the |my )*(?:most important|important|next|first|priorities|top priorities)|whats (?:the |my )*(?:most important|important|next|first)|whats next|what next|what now|where (?:should|do) i start|help me (?:focus|start|decide|choose)|what are my (?:top )?priorities)(?: now| next| first| today| thing| task| tasks| things| right| up| to do| on)*$") != nil {
            return AssistantRequest(.next, "")
        }
        let days = "today|tomorrow|this week|next week|monday|tuesday|wednesday|thursday|friday|saturday|sunday"
        if words.range(of: #"^((what|which|whats|show|is|do i|am i|are|anything)\b[a-z ]*\b)?overdue( tasks?)?$"#, options: .regularExpression) != nil {
            return AssistantRequest(.overdue, "")
        }
        if let match = words.range(of: #"^(please )?plan (my |the )?(day|week|\#(days))$"#, options: .regularExpression) {
            let when = words[match].replacingOccurrences(of: "^(please )?plan (my |the )?", with: "", options: .regularExpression)
            return AssistantRequest(.plan, "", when: when)
        }
        let start = "^(how does|how is|hows|how looks|what does|what is|whats|what do i have|what have i got|do i have anything|show me|show)"
        let end = #"(my day|my week|\#(days))( look| look like| looking| looking like)?$"#
        // What stands between them must say nothing else, as "the report" would.
        guard words.range(of: start + #"( (on|for|planned|scheduled|coming up|happening|up|there|to do))* "# + end, options: .regularExpression) != nil,
              let range = words.range(of: end, options: .regularExpression) else { return nil }
        let when = words[range].replacingOccurrences(of: " look.*$", with: "", options: .regularExpression)
        return AssistantRequest(.show, "", when: when)
    }
}

extension AssistantProposal {
    /// A new task at a time that was free.
    public static func task(_ title: String, at start: Date, minutes: Int, in timeZone: TimeZone) -> AssistantProposal? {
        let local = LocalDateTime(start, in: timeZone)
        guard let when = TypedEntry.When(.scheduled, local.day, .init(hour: local.hour, minute: local.minute)) else { return nil }
        return AssistantProposal(title: title, change: .add(when, projectID: nil, categoryID: nil, nil), minutes: minutes)
    }

    /// The same for one that is there already.
    public static func time(for task: TaskItem, at start: Date, in timeZone: TimeZone) -> AssistantProposal? {
        let local = LocalDateTime(start, in: timeZone)
        return TypedEntry.When(.scheduled, local.day, .init(hour: local.hour, minute: local.minute)).map {
            AssistantProposal(title: task.title, change: .move(task.id, $0))
        }
    }
}

/// Finds times for tasks that need one. It only proposes; each time is saved when the user approves it.
public struct AssistantSchedule: Sendable {
    public struct Result: Equatable, Sendable {
        public var proposals: [AssistantProposal] = []
        /// Tasks that need a time in these days and did not fit, by title.
        public var withoutRoom: [String] = []
        /// Those beyond `maximum`.
        public var more = 0
        /// Tasks that wait for another task or for their subtasks.
        public var waiting = 0
        /// Open tasks with neither a day nor a deadline. They are left alone.
        public var withoutDay = 0
    }

    public static let maximum = 12

    private let workingHours: [WorkingHoursRule]
    private let events: [CalendarEventSnapshot]
    private let workBlocks: [ScheduledWorkBlock]
    private let busy: [DateInterval]
    private let buffer: TimeInterval
    private let duration: TimeInterval

    /// - Parameters:
    ///   - busy: What else takes time, such as routines and Apple Calendar.
    ///   - buffer: The gap to keep around everything.
    ///   - duration: For tasks without an estimate.
    public init(
        workingHours: [WorkingHoursRule], events: [CalendarEventSnapshot] = [], workBlocks: [ScheduledWorkBlock] = [],
        busy: [DateInterval] = [], buffer: TimeInterval = 0, duration: TimeInterval = 30 * 60
    ) {
        self.workingHours = workingHours
        self.events = events
        self.workBlocks = workBlocks
        self.busy = busy
        self.buffer = buffer
        self.duration = duration
    }

    /// Overdue tasks, and those planned for or due in `days`, that have no time yet. A task that is planned for a day stays
    /// on it, and none is placed after its deadline.
    /// - Parameter rows: The open tasks.
    public func plan(_ rows: [TaskRow], _ days: ClosedRange<LocalDay>, at now: Moment) throws -> Result {
        var result = Result()
        let zone = now.timeZone
        let from = max(days.lowerBound.start(in: zone), now.date), to = days.upperBound.adding(days: 1).start(in: zone)
        guard from < to else { return result }
        let range = DateInterval(start: from, end: to)

        var wanted: [(row: TaskRow, limits: DateInterval?)] = []
        for row in rows where row.nextBlock == nil && row.task.schedule == nil {
            let task = row.task
            let due = task.deadline.map { deadline in
                switch deadline.due {
                case .moment(let date): date
                case .day(let day): day.adding(days: 1).start(in: zone)
                }
            }
            guard task.plannedDay != nil || due != nil else { result.withoutDay += 1; continue }
            var start = from, end = to
            var belongs = false
            if let day = task.plannedDay {
                if day > days.upperBound { continue }
                belongs = true
                if day >= now.today {
                    if day < days.lowerBound { continue }
                    start = max(start, day.start(in: zone))
                    end = min(end, day.adding(days: 1).start(in: zone))
                }
            }
            if let due {
                if due <= to { belongs = true }
                // One that has passed cannot be kept any more.
                if due > now.date { end = min(end, due) }
            }
            guard belongs else { continue }
            guard row.waitingFor.isEmpty, row.completedSubtaskCount >= row.subtaskCount else { result.waiting += 1; continue }
            wanted.append((row, start < end ? DateInterval(start: start, end: end) : nil))
        }
        // First what has the least time left, then what matters most.
        let sorted = wanted.enumerated().sorted { one, other in
            let ends = (one.element.limits?.end ?? .distantPast, other.element.limits?.end ?? .distantPast)
            if ends.0 != ends.1 { return ends.0 < ends.1 }
            let ranks = (one.element.row.task.priority, other.element.row.task.priority)
            return ranks.0 != ranks.1 ? ranks.0 > ranks.1 : one.offset < other.offset
        }.map(\.element)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let engine = SchedulingEngine(calendar: calendar)
        let windows = engine.workingWindows(within: range, rules: workingHours)
        // Wider than the range, because of the gap to what is just outside it.
        let around = DateInterval(start: from - buffer - 1, end: to + buffer + 1)
        var taken = (try engine.busyIntervals(within: around, events: events, workBlocks: workBlocks) + busy).map(widened)
        for (row, limits) in sorted {
            guard result.proposals.count < Self.maximum else { result.more += 1; continue }
            let length = row.task.estimatedDuration ?? duration
            guard length > 0, let limits, let start = Self.first(length, in: limits, windows, taken) else {
                result.withoutRoom.append(row.task.title)
                continue
            }
            let local = LocalDateTime(start, in: zone)
            guard let when = TypedEntry.When(.scheduled, local.day, .init(hour: local.hour, minute: local.minute)) else { continue }
            taken.append(widened(DateInterval(start: start, duration: length)))
            result.proposals.append(AssistantProposal(title: row.task.title, change: .move(row.id, when)))
        }
        result.proposals.sort { Self.order($0) < Self.order($1) }
        return result
    }

    /// What is left of the working hours on one day, from now on.
    public func free(on day: LocalDay, at now: Moment) throws -> [DateInterval] {
        let zone = now.timeZone
        let start = max(day.start(in: zone), now.date), end = day.adding(days: 1).start(in: zone)
        guard start < end else { return [] }
        let range = DateInterval(start: start, end: end)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let engine = SchedulingEngine(calendar: calendar)
        let around = DateInterval(start: start - buffer - 1, end: end + buffer + 1)
        let taken = (try engine.busyIntervals(within: around, events: events, workBlocks: workBlocks) + busy).map(widened).sorted { $0.start < $1.start }
        var free: [DateInterval] = []
        for window in engine.workingWindows(within: range, rules: workingHours).compactMap({ $0.intersection(with: range) }) {
            var from = Self.nextQuarter(window.start)
            for interval in taken where interval.end > from && interval.start < window.end {
                if interval.start.timeIntervalSince(from) >= duration { free.append(DateInterval(start: from, end: interval.start)) }
                from = max(from, Self.nextQuarter(interval.end))
            }
            if window.end.timeIntervalSince(from) >= duration { free.append(DateInterval(start: from, end: window.end)) }
        }
        return free
    }

    private func widened(_ interval: DateInterval) -> DateInterval {
        DateInterval(start: interval.start - buffer, end: interval.end + buffer)
    }

    private static func first(_ length: TimeInterval, in limits: DateInterval, _ windows: [DateInterval], _ taken: [DateInterval]) -> Date? {
        for window in windows {
            guard let window = window.intersection(with: limits) else { continue }
            var start = nextQuarter(window.start)
            while start + length <= window.end {
                let hit = taken.filter { $0.start < start + length && $0.end > start }.map(\.end).max()
                guard let hit else { return start }
                start = nextQuarter(hit)
            }
        }
        return nil
    }

    private static func nextQuarter(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 900).rounded(.up) * 900)
    }

    private static func order(_ proposal: AssistantProposal) -> Int {
        guard case .move(_, let when) = proposal.change else { return 0 }
        return when.day.daysSinceEpoch * 1440 + (when.time.map { $0.hour * 60 + $0.minute } ?? 0)
    }
}
