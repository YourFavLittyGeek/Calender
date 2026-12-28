import Foundation
import Domain

/// Reads everyday sentences by fixed rules, in English: "add an event dinner with Sam on Friday from 7 to 9", "move Cardio
/// to Monday", "cancel the dentist". Nil means that it is not sure, and a language model may try.
///
/// It also checks what a model returned: days, times and names that the person never said are taken out again.
public struct AssistantReader: Sendable {
    /// The one thing that was talked about last, for "make it 4pm" and "delete it".
    public struct Last: Equatable, Sendable {
        public var request: AssistantRequest
        public var when: TypedEntry.When?
        public var minutes: Int?
        /// Not approved yet: a correction replaces it.
        public var isWaiting: Bool

        public init(request: AssistantRequest, when: TypedEntry.When?, minutes: Int?, isWaiting: Bool) {
            self.request = request
            self.when = when
            self.minutes = minutes
            self.isWaiting = isWaiting
        }
    }

    private let parser: EntryParser
    private let places: [String]

    /// - Parameter places: Names of projects and areas.
    public init(places: [String] = [], dayComesFirst: Bool = true, firstWeekday: Weekday = .monday) {
        self.places = places.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        parser = EntryParser(dayComesFirst: dayComesFirst, firstWeekday: firstWeekday)
    }

    // MARK: Whole messages

    public func read(_ text: String, at now: Moment) -> [AssistantRequest]? {
        if let question = AssistantRequest.question(in: text) { return [question] }
        var requests: [AssistantRequest] = []
        for piece in Self.pieces(text) {
            // "… and remind me 10 minutes before" belongs to what was said just before it.
            if let last = requests.last, [.add, .event].contains(last.kind), let more = addition(piece, now) {
                requests[requests.count - 1].minutesBefore = more.minutesBefore
                requests[requests.count - 1].remindAt = more.remindAt
                continue
            }
            guard let request = one(piece, now) else { return nil }
            requests.append(request)
        }
        return requests.isEmpty ? nil : requests
    }

    /// What a reply to the last answer means. Nil if it stands on its own.
    /// - Parameter pending: What was asked back about, such as an event without a day.
    public func followUp(_ text: String, pending: AssistantRequest?, last: Last?, at now: Moment) -> AssistantRequest? {
        var words = Self.trimmed(text)
        if let pending {
            if Self.trimmed(pending.task).isEmpty {
                if Self.matches("^(?:\(Self.verbs))\\b", words) == nil, words.split(separator: " ").count <= 12, !Self.isQuestion(words) {
                    let found = extract(words, now)
                    guard !found.title.isEmpty else { return nil }
                    var request = pending
                    request.task = found.title
                    if let when = found.when { (request.when, request.until) = (when, found.until) }
                    request.minutes = found.minutes ?? request.minutes
                    return request
                }
            } else if let time = pureTime(words, now) {
                var request = pending
                (request.when, request.until) = (time.when, time.until)
                request.minutes = time.minutes ?? request.minutes
                return request
            }
        }
        guard let last else { return nil }
        words = Self.replace("^(?:(?:no|nope|actually|sorry|wait|oh|ok|okay|please|can you|could you)[, ]+)+", in: words, with: "")
        if Self.matches(#"^(?:delete|remove|cancel) (?:it|that|this)$"#, words) != nil {
            return AssistantRequest(.delete, last.request.task)
        }
        if let name = Self.matches(#"^(?:call|name|rename) (?:it|that|this) (?:to )?(.+)$"#, words)?[1], last.isWaiting {
            var request = last.request
            request.task = name
            return request
        }
        let change = Self.matches(#"^(?:make|change|move|set|push|put) (?:it|that|this)\s+(.+)$"#, words)?[1]
        let rest = Self.replace(#"\s*\binstead$"#, in: change ?? words, with: "")
        if change != nil, last.isWaiting, let kind = Self.matches(#"^(?:to |into )?an? (event|task)$"#, rest)?[1] {
            var request = last.request
            request.kind = kind.lowercased() == "event" ? .event : .add
            return request
        }
        guard let time = pureTime(rest, now) else { return nil }
        var request = last.isWaiting ? last.request : AssistantRequest(.move, last.request.task)
        // What was not said stays: "at 4" keeps the day, "Friday" keeps the time.
        request.base = last.when
        (request.when, request.until) = (time.when, time.until)
        request.minutes = time.minutes ?? last.minutes
        return request
    }

    // MARK: Checking a model

    /// What a model read, without anything the person did not say. Nil if nothing of it is left.
    public func checked(_ requests: [AssistantRequest], against text: String, at now: Moment) -> [AssistantRequest] {
        var result = requests.compactMap { Self.grounded($0, in: text) }
        // It may also have missed the day.
        if result.count == 1, [.add, .event, .move].contains(result[0].kind), result[0].when == nil, result[0].remindAt == nil {
            let found = extract(Self.trimmed(text), now)
            if !found.isUnclear { (result[0].when, result[0].until) = (found.when, result[0].until ?? found.until) }
            result[0].minutes = result[0].minutes ?? found.minutes
        }
        return result
    }

    private static func grounded(_ request: AssistantRequest, in text: String) -> AssistantRequest? {
        let said = Set(tokens(text))
        func has(_ pattern: String) -> Bool { matches(pattern, text) != nil }
        func kept(_ words: String?) -> String? {
            guard var words else { return nil }
            // "at 3" that came back as "at 3pm" is still "at 3".
            if !has(#"\d\s*[ap]\.?m\b"#) { words = replace(#"(?<=\d)\s*[ap]\.?m\b\.?"#, in: words, with: "") }
            let found = tokens(words).filter { !fillers.contains($0) }
            return !found.isEmpty && found.allSatisfy(said.contains) ? words : nil
        }
        var request = request
        let title = tokens(request.task).filter { !fillers.contains($0) }
        if !title.isEmpty, title.count(where: said.contains) * 2 < title.count { return nil }
        let isSaid = switch request.kind {
        case .delete: has(#"\b(delete|remove|cancel|drop|clear|get rid|scrap|forget)\w*"#)
        case .finish: has(#"\b(done|finish|complet|did|check|tick|mark|bought|sent|paid|called|over)\w*"#)
        default: true
        }
        guard isSaid else { return AssistantRequest(.other, request.task) }
        request.when = kept(request.when)
        request.until = kept(request.until)
        request.place = kept(request.place)
        request.remindAt = has(#"\b(remind|reminder|alert|notify|tell me)\b"#) ? kept(request.remindAt) : nil
        if !has(#"\b(before|earlier|ahead|prior|advance)\b"#) { request.minutesBefore = nil }
        if !has(#"\b(hours?|hrs?|minutes?|mins?|half|all day|\d+\s?[hm])\b"#) { request.minutes = nil }
        if !has(#"!|\b(important|urgent|priority|asap|critical)\b"#) { request.priority = nil }
        return request
    }

    /// Lowercase words, with "3pm" as "3" and "pm".
    private static func tokens(_ text: String) -> [String] {
        replace(#"(?<=\d)(?=[a-z])"#, in: text.lowercased().replacingOccurrences(of: "[’']", with: "", options: .regularExpression), with: " ")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static let fillers: Set = [
        "to", "at", "on", "for", "the", "from", "in", "by", "a", "an", "of", "with", "my", "and", "this", "until", "till", "am", "pm"
    ]

    // MARK: One sentence

    private static let verbs = "add|create|make|schedule|book|plan|set|insert|put|new|remind|move|reschedule|shift|postpone|push|delay|"
        + "change|finish|complete|check|tick|mark|delete|remove|cancel"

    private static func pieces(_ text: String) -> [String] {
        // "p.m." has no end of a sentence in it.
        let plain = replace(#"\b([ap])\.\s?m\b\.?"#, in: text, with: "$1m")
        let marked = replace(
            #"\n+|;\s*|(?<!\b(?:Dr|Mr|Ms|St))(?<!\b(?:Mrs))(?<!\b(?:Prof))[.!?]\s+(?=\S)|(?:,\s*)?\b(?:and then|and also|and|then)\s+(?=(?:"# + verbs + #")\b)|,\s*(?=(?:"# + verbs + #")\s)"#,
            in: plain, with: "\u{1F}"
        )
        return marked.split(separator: "\u{1F}").map { trimmed(String($0)) }.filter { !$0.isEmpty }
    }

    private static func trimmed(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".,;?")))
    }

    private static func isQuestion(_ text: String) -> Bool {
        matches(#"^(?:what|whats|what's|when|where|who|why|how|which|is|are|am|do|does|did|should|can|could|will|would|have|has|tell|show|explain|help)\b"#, text) != nil
    }

    private func one(_ piece: String, _ now: Moment) -> AssistantRequest? {
        var text = Self.trimmed(Self.replace(
            #"^(?:(?:hey|hi|hello|ok|okay|please|also|then|and|can you|could you|would you|will you|i want you to|i want to|i'd like to|i would like to|let's)[, ]+)+"#,
            in: piece, with: ""
        ))
        text = Self.replace(#"[, ]+please$"#, in: text, with: "")
        let need = Self.matches(#"^i (?:need|have|must|should|gotta|got)(?: to)? (.+)$"#, text)
        if let question = AssistantRequest.question(in: text) { return question }

        if let found = Self.matches(
            #"^(?:when am i free|am i free|when do i have (?:any )?(?:free )?time|do i have (?:any )?(?:free )?time|(?:find|show)(?: me)?(?: an?| some)? free (?:time|slots?))\b\s*(.*)$"#, text
        ) {
            // The time rules know days, not weeks.
            let week = Self.matches(#"\b(?:this|next) week\b"#, found[1])?[0]
            let rest = extract(week.map { found[1].replacingOccurrences(of: $0, with: " ") } ?? found[1], now)
            guard rest.title.isEmpty, !rest.isUnclear else { return nil }
            return AssistantRequest(.free, "", when: week ?? rest.when, minutes: rest.minutes)
        }
        if let found = Self.matches(#"^(?:when's|when is|when are|when do i have|where is|find|search(?: for)?|look for)\s+(.+)$"#, text) {
            return AssistantRequest(.find, Self.withoutArticle(found[1]))
        }
        if let found = Self.matches(#"^(?:remind me|(?:set|add|create|make)(?: me)?(?: an?)?(?: new)? reminder|reminder)\b[\s:]*(.+)$"#, text) {
            return reminder(found[1], now)
        }
        if let found = Self.matches(#"^(?:mark|set|tick|check)\s+(.+?)\s+(?:as\s+)?(?:done|complete|completed|finished|off)$"#, text)
            ?? Self.matches(#"^(?:check|tick) off\s+(.+)$"#, text)
            ?? Self.matches(#"^i(?:'ve| have)?(?: just| already)? (?:finished|completed|done|did)\s+(.+)$"#, text)
            ?? Self.matches(#"^(.+?) (?:is|are) (?:done|finished|complete|completed)$"#, text) {
            return AssistantRequest(.finish, Self.withoutArticle(found[1]))
        }
        if let found = Self.matches(#"^(?:finish|complete)\s+(.+)$"#, text) {
            // "Finish the report by Friday" is something still to do.
            let rest = extract(text, now)
            if rest.when == nil { return rest.isUnclear ? nil : AssistantRequest(.finish, Self.withoutArticle(found[1])) }
        }
        if let found = Self.matches(#"^(?:delete|remove|cancel|get rid of)\s+(.+)$"#, text) {
            let name = Self.withoutArticle(Self.replace(#"\s+from (?:my |the )?(?:calendar|list|tasks?|schedule)$"#, in: found[1], with: ""))
            let rest = extract(name, now)
            return AssistantRequest(.delete, rest.title.isEmpty || rest.isUnclear ? name : rest.title)
        }
        if let found = Self.matches(#"^(move|reschedule|shift|postpone|push|delay|change)\s+(.+)$"#, text) {
            // "from Monday to Friday": only where it goes counts.
            let rest = extract(Self.replace(#"\sfrom\s.+?\s(?=(?:to|until)\s)"#, in: found[2], with: " "), now)
            guard !rest.isUnclear, !rest.title.isEmpty else { return nil }
            if rest.when == nil, found[1].lowercased() == "change" { return nil }
            return AssistantRequest(.move, Self.withoutArticle(rest.title), when: rest.when, until: rest.until, minutes: rest.minutes)
        }
        if let found = Self.matches(#"^(add|create|make|schedule|book|plan|set up|insert|put|new|note)\b[\s:]*(.*)$"#, text) {
            return new(found[2], now)
        }
        if let need { return new(need[1], now) }
        // "Dentist tomorrow at 3pm".
        guard !Self.isQuestion(text), text.split(separator: " ").count <= 14 else { return nil }
        let rest = extract(text, now)
        return rest.when == nil || rest.isUnclear || rest.title.isEmpty ? nil : new(text, now)
    }

    private func new(_ words: String, _ now: Moment) -> AssistantRequest? {
        var words = words, isEvent = false, isTask = false
        words = Self.replace(#"^(?:me\s+)?(?:(?:an?|the|another|new|my)\s+)+"#, in: words, with: "")
        if let found = Self.matches(#"\s+(?:to|in|into|on) (?:my |the )?(calendar|schedule|list|tasks?|to-?do list|to-?dos)\b"#, words) {
            isEvent = found[1].lowercased() == "calendar"
            words = words.replacingOccurrences(of: found[0], with: "")
        }
        let link = #"\s*(?:(?:called|named|titled|for|to|about)\s+|:\s*)?"#
        if let found = Self.matches(#"^(?:calendar )?event\b"# + link + "(.*)$", words) {
            (isEvent, words) = (true, found[1])
        } else if let found = Self.matches(#"^(?:task|to-?do(?: item)?)\b"# + link + "(.*)$", words) {
            (isEvent, isTask, words) = (false, true, found[1])
        } else if Self.matches(#"^appointment\b"#, words) != nil {
            isEvent = true
        }
        let found = extract(words, now)
        guard !found.isUnclear else { return nil }
        if !isTask, !isEvent { isEvent = found.when != nil && Self.isEventName(found.title) }
        return AssistantRequest(
            isEvent ? .event : .add, found.title, when: found.when, place: found.place, minutesBefore: found.minutesBefore,
            until: found.until, minutes: found.minutes, priority: found.priority
        )
    }

    private func reminder(_ words: String, _ now: Moment) -> AssistantRequest? {
        let found = extract(words, now)
        guard !found.isUnclear else { return nil }
        return AssistantRequest(.remind, found.title, when: found.when, place: found.place, minutesBefore: found.minutesBefore)
    }

    private func addition(_ piece: String, _ now: Moment) -> (minutesBefore: Int?, remindAt: String?)? {
        guard let words = Self.matches(#"^remind me\s+(.+)$"#, piece)?[1] else { return nil }
        let found = extract(words, now)
        guard found.title.isEmpty, !found.isUnclear, found.minutesBefore != nil || found.when != nil else { return nil }
        return (found.minutesBefore, found.when)
    }

    /// "Lunch with Ana" and "Team meeting" are events; "Prepare the meeting" is a task.
    private static func isEventName(_ title: String) -> Bool {
        let noun = "(?:meeting|appointment|lunch|dinner|breakfast|brunch|party|birthday|wedding|concert|conference|interview|flight|lecture|class|exam|ceremony|webinar|festival|date|visit)"
        guard matches("^\(noun)\\b|\\b\(noun)$|\\b\(noun) with\\b", title) != nil else { return false }
        return matches(
            #"^(?:prepare|prep|buy|call|plan|book|organi[sz]e|write|review|cancel|finish|study|get|send|make|cook|pack|email|confirm|check|find|order|pay|print|read|clean)\b"#,
            title
        ) == nil
    }

    private static func withoutArticle(_ text: String) -> String {
        replace(#"^(?:the|my|an?)\s+"#, in: trimmed(text), with: "")
    }

    // MARK: Details

    private struct Details {
        var title = ""
        var when: String?
        var until: String?
        var minutes: Int?
        var minutesBefore: Int?
        var place: String?
        var priority: Priority?
        /// There is more than one time in it, or one that these rules do not know.
        var isUnclear = false
    }

    private func pureTime(_ text: String, _ now: Moment) -> Details? {
        let found = extract(text, now)
        return found.title.isEmpty && !found.isUnclear && (found.when != nil || found.minutes != nil) ? found : nil
    }

    private func extract(_ text: String, _ now: Moment) -> Details {
        var found = Details()
        var rest = text
        func take(_ pattern: String) -> [String]? {
            guard let match = Self.matches(pattern, rest) else { return nil }
            rest = rest.replacingOccurrences(of: match[0], with: " ")
            return match
        }
        if let match = take(#"(?:,?\s*(?:with )?(?:an? )?(?:reminder|alert|remind me))?\s*\b(\d{1,3}|an?|one|half an) (minutes?|mins?|hours?|hrs?|days?) (?:before|earlier|ahead|in advance)\b"#) {
            let unit = match[2].lowercased().hasPrefix("m") ? 1.0 : match[2].lowercased().hasPrefix("d") ? 1440 : 60
            found.minutesBefore = Int((Double(match[1]) ?? (match[1].lowercased() == "half an" ? 0.5 : 1)) * unit)
        }
        if let match = take(#",?\s*\b(?:with |at |as )?(?:an? )?(low|medium|high|top|urgent|highest) priority\b|\b(urgent(?:ly)?|asap)\b"#) {
            found.priority = switch (match[1] + match[2]).lowercased() {
            case "low": .low
            case "medium": .medium
            case "high", "top": .high
            default: .urgent
            }
        }
        if take(#"\ball[- ]day\b"#) != nil { found.minutes = 1440 }
        if let match = Self.matches(#"\b(?:every|each) \w+(?: \w+)?|\b(?:daily|weekly|monthly|yearly)\b"#, rest) {
            // The planner says that it cannot do this.
            rest = rest.replacingOccurrences(of: match[0], with: " ")
            found.when = match[0]
            found.title = Self.cleaned(parser.parse(AssistantWords.plain(rest), at: now).title)
            return found
        }
        if let match = take(#"\bin (\d{1,3}|an?|one|half an) (minutes?|mins?|hours?|hrs?)\b"#) { found.when = match[0] }
        let range = AssistantWords.range(in: rest)
        (rest, found.until) = (AssistantWords.plain(range.text), range.until)
        let entry = parser.parse(rest, at: now)
        for part in entry.parts {
            guard let words = part.range else { continue }
            switch part.value {
            case .when:
                if found.when != nil { found.isUnclear = true } else { found.when = Self.trimmed(String(entry.text[words])) }
            case .duration(let length): found.minutes = Int(length / 60)
            case .priority(let priority): found.priority = priority
            case .project, .category: found.place = String(entry.text[words].dropFirst())
            case .tag: break
            }
        }
        found.title = Self.cleaned(entry.title)
        // "Friday … by Monday" or "from Monday to Friday" would lose one of them.
        if !found.title.isEmpty, parser.parse(found.title, at: now).parts.contains(where: { if case .when = $0.value { true } else { false } }) {
            found.isUnclear = true
        }
        if found.place == nil {
            for place in places {
                let name = NSRegularExpression.escapedPattern(for: place)
                guard let match = Self.matches("\\s+(?:in|to|under|for)\\s+(?:the |my )?(\(name))(?: (?:project|area))?$", found.title) else { continue }
                if Self.matches("\\sfor\\s", match[0]) != nil, Self.matches("(?:project|area)$", match[0]) == nil { continue }
                found.place = match[1]
                found.title = Self.cleaned(String(found.title.dropLast(match[0].count)))
                break
            }
        }
        return found
    }

    /// Without the small words that stood around a day or a time.
    private static func cleaned(_ title: String) -> String {
        let marks = CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: ",.:;-–\"“”"))
        var text = title.trimmingCharacters(in: marks)
        text = replace(#"^(?:(?:to|about|for|on|at|from|by|that|called|named|titled|it's|its)(?:\s+|$))+"#, in: text, with: "")
        text = replace(#"(?:(?:^|\s+)(?:to|on|at|for|from|in|by|until|till|called|named|the))+$"#, in: text, with: "")
        text = text.trimmingCharacters(in: marks)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: Patterns

    /// The groups of the first match; a group that took no part is empty.
    static func matches(_ pattern: String, _ text: String) -> [String]? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    static func replace(_ pattern: String, in text: String, with new: String) -> String {
        text.replacingOccurrences(of: pattern, with: new, options: [.regularExpression, .caseInsensitive])
    }
}

/// Days and times as people say them, in the form that `EntryParser` knows. The rest keeps its letters.
enum AssistantWords {
    static func plain(_ words: String) -> String {
        func replace(_ pattern: String, _ text: String, _ new: String) -> String { AssistantReader.replace(pattern, in: text, with: new) }
        var text = replace(#"\b([ap])\.\s?m\b\.?"#, words, "$1m")
        let isEvening = AssistantReader.matches(#"\b(?:evening|tonight|afternoon|night)\b"#, text) != nil
        let isMorning = AssistantReader.matches(#"\bmorning\b"#, text) != nil
        text = replace(#"\b(?:the )?day after tomorrow\b"#, text, "in 2 days")
        text = replace(#"\b(?:this|the|on the|at the) weekend\b"#, text, "saturday")
        text = replace(#"\bmid-?day\b"#, text, "noon")
        text = replace(#"\b(\d{1,2}) o'?clock\b"#, text, "$1")
        text = replace(#"\bhalf past (\d{1,2})\b"#, text, "$1:30")
        text = replace(#"\bquarter past (\d{1,2})\b"#, text, "$1:15")
        if let match = AssistantReader.matches(#"\bquarter to (\d{1,2})\b"#, text), let hour = Int(match[1]) {
            text = text.replacingOccurrences(of: match[0], with: "\(hour == 1 ? 12 : hour - 1):45")
        }
        let parts = "(?:morning|afternoon|evening|night)"
        text = replace("\\bthis \(parts)\\b", text, "today")
        text = replace("\\b(today|tomorrow|(?:mon|tues|wednes|thurs|fri|satur|sun)day)\\s+\(parts)\\b", text, "$1")
        text = replace("\\s*\\b(?:in the|at) \(parts)\\b", text, "")
        // "at 3" is 3 in the afternoon and "at 9" is 9 in the morning. The user sees the result before it is saved.
        guard AssistantReader.matches(#"\d\s*[ap]m\b|\bnoon\b"#, text) == nil else { return text }
        guard let match = AssistantReader.matches(#"(?:\bat |^)(\d{1,2})(:\d{2})?(?![\d:/\-.])(?=$|[\s,])"#, text),
              let hour = Int(match[1]), (1...12).contains(hour) else { return text }
        // "at 07:30" and "at 15:00" are clear already.
        if !match[2].isEmpty, match[1].hasPrefix("0") { return text }
        // Alone it is a time only if nothing follows, as in "3" or "3:30 tomorrow".
        if !match[0].lowercased().hasPrefix("at"), match[2].isEmpty, match[0].count != text.count { return text }
        let half = isMorning ? "am" : isEvening || hour < 7 || hour == 12 ? "pm" : "am"
        return text.replacingOccurrences(of: match[0], with: match[0] + half)
    }

    /// Takes the end out of "from 3 to 5pm", so that a start is left.
    static func range(in text: String) -> (text: String, until: String?) {
        let clock = #"(\d{1,2})(:\d{2})?\s*([ap]\.?m\b\.?)?"#
        let pattern = #"(\bfrom |\bbetween |\bat )?\b"# + clock + #"\s*(?:-|–|—|to|until|till|and)\s*"# + clock + #"(?![\d/])"#
        guard let match = AssistantReader.matches(pattern, text) else {
            // "at 3 until 5".
            guard let match = AssistantReader.matches(#"\s(?:until|till) ("# + clock + ")$", text),
                  AssistantReader.matches(#"\bat \d|\d\s?[ap]m"#, text.replacingOccurrences(of: match[0], with: "")) != nil else { return (text, nil) }
            return (text.replacingOccurrences(of: match[0], with: ""), match[1])
        }
        let isClock = !match[1].isEmpty || !match[4].isEmpty || !match[7].isEmpty || (!match[3].isEmpty && !match[6].isEmpty)
        guard isClock, let start = Int(match[2]), let end = Int(match[5]), start < 24, end <= 24 else { return (text, nil) }
        var half = match[4].lowercased().replacingOccurrences(of: ".", with: "")
        let endHalf = match[7].lowercased().replacingOccurrences(of: ".", with: "")
        // "3 to 5pm" starts in the afternoon as well; "11 to 1pm" does not.
        if half.isEmpty, !endHalf.isEmpty, start <= 12 { half = start % 12 <= end % 12 ? endHalf : endHalf == "pm" ? "am" : "pm" }
        return (
            text.replacingOccurrences(of: match[0], with: "at \(match[2])\(match[3])\(half) "),
            "\(match[5])\(match[6])\(endHalf)"
        )
    }

    /// The end of something that starts at `start`: the next time the clock shows it.
    static func end(_ words: String, after start: TypedEntry.TimeOfDay) -> Int? {
        guard let match = AssistantReader.matches(#"^\D*(\d{1,2})(?::(\d{2}))?\s*([ap])?\.?(?:m\.?)?$"#, words.trimmingCharacters(in: .whitespaces)),
              let hour = Int(match[1]), hour <= 24 else { return nil }
        let minute = Int(match[2]) ?? 0, from = start.hour * 60 + start.minute
        var end: Int
        if !match[3].isEmpty {
            guard (1...12).contains(hour) else { return nil }
            end = (hour % 12 + (match[3].lowercased() == "p" ? 12 : 0)) * 60 + minute
        } else {
            end = hour * 60 + minute
            if hour <= 12, end <= from { end += 720 }
        }
        if end <= from { end += 1440 }
        return end - from
    }
}
