import Foundation
import Domain

/// What is said about the last answer, without naming anything.
public enum AssistantReply: Equatable, Sendable {
    /// Approve what waits, or leave it out.
    case yes, no
    /// One of several cards, counted from 0.
    case choose(Int)
    case undo
    case hello, thanks, help

    public init?(_ text: String) {
        let words = text.lowercased().replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        func has(_ pattern: String) -> [String]? { AssistantReader.matches("^(?:\(pattern))$", words) }
        if has(#"(?:(?:yes|yep|yeah|yup|sure|ok|okay|perfect|great|good|correct|right|please|go ahead|do it|do that|do them|save it|save them|save|approve|approved|approve it|approve all|approve them|add it|add them|confirm|sounds good|looks good|all of them|both|fine)(?: |$))+"#) != nil {
            self = .yes
        } else if has(#"no|nope|nah|no thanks|cancel|cancel that|never ?mind|forget it|forget that|dont|dont do it|leave it|leave it out|leave them out|none|neither|skip|skip it|stop"#) != nil {
            self = .no
        } else if let found = has(#"(?:the )?(first|second|third|fourth|last|1|2|3|4|1st|2nd|3rd|4th)(?: one)?"#) {
            self = switch found[1] {
            case "first", "1", "1st": .choose(0)
            case "second", "2", "2nd": .choose(1)
            case "third", "3", "3rd": .choose(2)
            case "fourth", "4", "4th": .choose(3)
            default: .choose(.max)
            }
        } else if has(#"undo(?: it| that| this| the last (?:one|change)| last)?|take (?:it|that) back|revert(?: it| that)?|go back"#) != nil {
            self = .undo
        } else if has(#"(?:hi|hello|hey|good morning|good afternoon|good evening|yo|salam|hola)(?: there| claude| calender)?|how are you(?: doing)?(?: today)?"#) != nil {
            self = .hello
        } else if has(#"(?:ok |okay )?(?:thanks|thank you|thx|ty|cheers|awesome|nice|cool|well done|good job)(?: (?:a lot|so much|very much|you))*"#) != nil {
            self = .thanks
        } else if has(#"help(?: me)?|what can (?:you|i) (?:do|ask|say)(?: here| for me)?|how (?:do|does) (?:you|this|it) work|how do i use (?:you|this|it)|what do you do|who are you|commands|examples"#) != nil {
            self = .help
        } else {
            return nil
        }
    }
}

extension AssistantReader {
    static let amount = #"(\d{1,3}(?:\.\d)?|an?|one|two|three|half an|a couple(?: of)?|a few)\s*(minutes?|mins?|hours?|hrs?|h|days?|weeks?)"#

    /// "Half an" "hour" is 30.
    static func minutes(_ number: String, _ unit: String) -> Int {
        let count: Double = switch number.lowercased() {
        case "a", "an", "one": 1
        case "two", "a couple", "a couple of": 2
        case "three", "a few": 3
        case "half an": 0.5
        default: Double(number) ?? 1
        }
        let unit = unit.lowercased()
        let length = unit.hasPrefix("m") ? 1.0 : unit.hasPrefix("h") ? 60 : unit.hasPrefix("d") ? 1440 : 10_080
        return Int((count * length).rounded())
    }

    /// Typing shortcuts, in full. Everything else stays as it is.
    static func spelledOut(_ text: String) -> String {
        var text = text
        for (short, long) in [
            ("tmrw|tmrow|tmr|tomorow|tommorow|tommorrow|tomorro|2moro|2morrow", "tomorrow"), ("nxt", "next"), ("appt|appointement|apointment", "appointment"),
            ("mtg", "meeting"), ("wk", "week"), ("tdy|2day", "today"), ("tonite", "tonight"), ("wensday|wendsday|wednesaday", "Wednesday"),
            ("thrusday|thurday", "Thursday"), ("saterday", "Saturday"), ("tusday|teusday", "Tuesday"), ("pls|plz", "please")
        ] { text = replace("\\b(?:\(short))\\b", in: text, with: long) }
        // "Dinner at 7" is in the evening.
        if matches(#"\b(?:dinner|supper|drinks|movies?|cinema|party|concert)\b"#, text) != nil, matches(#"\d\s*[ap]\.?m\b|\bmorning\b"#, text) == nil {
            text = replace(#"\bat ((?:7|8|9|10|11)(?::\d{2})?)(?![\d:])"#, in: text, with: "at $1pm")
        }
        return text
    }

    // MARK: Changes to one thing

    /// Its name, length, priority, project or note, or its time by some amount.
    func change(_ text: String, _ now: Moment) -> AssistantRequest? {
        func has(_ pattern: String) -> [String]? { Self.matches("^(?:\(pattern))$", text) }
        func edit(_ name: String, _ edit: AssistantRequest.Edit) -> AssistantRequest {
            var request = AssistantRequest(.edit, Self.withoutArticle(name))
            request.edit = edit
            return request
        }
        let move = "push|move|shift|delay|postpone|bring|reschedule|make|start"
        if let found = has("(\(move)) (.+?)(?: (back|forward|up|ahead))? (?:by )?\(Self.amount)(?: (later|earlier|sooner|back|forward|up|ahead))?"),
           !found[3].isEmpty || !found[6].isEmpty || Self.matches(#"\sby\s"#, text) != nil {
            let isEarlier = ["earlier", "sooner", "up", "ahead"].contains((found[3] + found[6]).lowercased()) || found[1].lowercased() == "bring"
            if !["make", "start"].contains(found[1].lowercased()) || !found[6].isEmpty {
                return edit(found[2], .shift(minutes: Self.minutes(found[4], found[5]) * (isEarlier ? -1 : 1)))
            }
        }
        if let found = has("(extend|lengthen|prolong|shorten|cut) (.+?) by \(Self.amount)") {
            let isShorter = ["shorten", "cut"].contains(found[1].lowercased())
            return edit(found[2], .longer(minutes: Self.minutes(found[3], found[4]) * (isShorter ? -1 : 1)))
        }
        if let found = has("make (.+?) (?:by )?\(Self.amount) (longer|shorter)") {
            return edit(found[1], .longer(minutes: Self.minutes(found[2], found[3]) * (found[4].lowercased() == "shorter" ? -1 : 1)))
        }
        if let found = has("(?:make|set) (.+?) (?:to )?(?:last |take )?\(Self.amount)(?: long)")
            ?? has("(?:set|change) the (?:length|duration) of (.+?) to \(Self.amount)")
            ?? has("(.+?) (?:should|will|would) (?:take|last)(?: me)? (?:about |around )?\(Self.amount)")
            ?? has("(.+?) (?:takes|lasts) (?:about |around )?\(Self.amount)") {
            return edit(found[1], .length(minutes: Self.minutes(found[2], found[3])))
        }
        if let found = has("(?:rename|change the (?:name|title) of) (.+?) (?:to|as|into) (.+)") { return edit(found[1], .title(found[2])) }
        let levels = "(low|medium|normal|high|top|highest|urgent|important)"
        if let found = has("(?:change|set|make) (?:the )?priority (?:of|for) (.+?) (?:to |as )?\(levels)")
            ?? has("(?:make|set|mark|change) (.+?) (?:to |as |a )?\(levels)(?:[- ]priority)?")
            ?? has("(.+?) (?:is|are|became) (?:now |very |really )?(urgent|important)") {
            let level: Priority = switch found[2].lowercased() {
            case "low": .low
            case "medium", "normal": .medium
            case "urgent": .urgent
            default: .high
            }
            return edit(found[1], .priority(level))
        }
        if let found = has(#"(?:add|write|put|leave) (?:a |the |this )?(?:note|comment) (?:to|on|in|for) (.+?)\s*(?::|,|\bsaying\b|\bthat says\b)\s*(.+)"#) {
            return edit(found[1], .note(found[2]))
        }
        if let found = has("(?:move|put|assign|add) (.+?) (?:to|in|into|under) (?:the |my )?(.+?)(?: (project|area))?"),
           // "Add Report to Personal" is something new.
           Self.matches("^(?:move|assign)", text) != nil, let place = place(found[2]) ?? (found[3].isEmpty ? nil : found[2]) {
            return edit(found[1], .place(place))
        }
        if let found = has("(?:add|set|give) (?:a |the )?(?:deadline|due date) (?:to|for|of|on) (.+)") ?? has("(?:change|move) the (?:deadline|due date) (?:of|for) (.+)")
            ?? has("(.+? is due .+)") {
            let words = Self.replace(#"\bis due\b"#, in: found[1], with: " ")
            let rest = extract(words, now)
            if let when = rest.when, !rest.title.isEmpty, !rest.isUnclear {
                return AssistantRequest(.move, Self.withoutArticle(rest.title), when: "by " + Self.replace(#"^(?:by|on|due|at|to)\s+"#, in: when, with: ""))
            }
        }
        // "Cancel all my meetings on Friday", "clear my Friday".
        if let found = has("(?:cancel|delete|remove|clear) (?:all|every|all of)?(?: of)?(?: my| the)*\\s*(?:events?|meetings?|appointments?|everything) (?:on |for |from )?(.+)")
            ?? has("(?:clear|empty|free up) (?:my |the )?(?:day |calendar |schedule )?(?:on |for )?(.+)") {
            if let time = pureTime(found[1], now), let when = time.when {
                var request = AssistantRequest(.delete, "", when: when)
                request.group = .events
                return request
            }
        }
        return nil
    }

    /// What a change to "it" does to a card that still waits.
    func corrected(_ last: Last, _ edit: AssistantRequest.Edit, _ now: Moment) -> AssistantRequest? {
        var request = last.request
        switch edit {
        case .title(let title): request.task = title
        case .priority(let priority): request.priority = priority
        case .length(let minutes): (request.minutes, request.until) = (minutes, nil)
        case .longer(let minutes):
            guard let old = last.minutes, old + minutes > 0 else { return nil }
            (request.minutes, request.until) = (old + minutes, nil)
        case .shift(let minutes):
            guard let when = last.when, let time = when.time else { return nil }
            let total = time.hour * 60 + time.minute + minutes
            let days = Int((Double(total) / 1440).rounded(.down)), rest = total - days * 1440
            if request.kind == .edit { (request.kind, request.edit) = (.move, nil) }
            request.base = TypedEntry.When(when.meaning, when.day.adding(days: days), .init(hour: rest / 60, minute: rest % 60))
            request.when = "at \(rest / 60 < 10 ? "0" : "")\(rest / 60):" + (rest % 60 < 10 ? "0" : "") + "\(rest % 60)"
            (request.minutes, request.until) = (last.minutes, nil)
            return request
        case .place(let place): request.place = place
        case .note: return nil
        }
        // The time stays as it was understood.
        request.base = last.when
        if request.kind == .edit, request.minutes != nil { return moving(request, to: last.when) }
        return request
    }

    /// "Push it by an hour" and then "make it longer": both, as one move.
    private func moving(_ request: AssistantRequest, to when: TypedEntry.When?) -> AssistantRequest? {
        guard let when, let time = when.time else { return nil }
        var request = request
        (request.kind, request.edit, request.base) = (.move, nil, when)
        request.when = "at \(time.hour < 10 ? "0" : "")\(time.hour):" + (time.minute < 10 ? "0" : "") + "\(time.minute)"
        return request
    }

    // MARK: More questions

    func lookup(_ text: String, _ now: Moment) -> AssistantRequest? {
        func has(_ pattern: String) -> [String]? { Self.matches("^(?:\(pattern))$", text) }
        let part = #"(?:\s*,?\s*(?:in the |this |at )?(morning|afternoon|evening|night|tonight))?"#
        func partOf(_ word: String) -> AssistantRequest.Part? {
            switch word.lowercased() {
            case "morning": .morning
            case "afternoon": .afternoon
            case "evening", "night", "tonight": .evening
            default: nil
            }
        }
        /// "next Monday", "this week", "January 10". Nil if it is anything else.
        func days(_ words: String) -> String? {
            let words = Self.trimmed(Self.replace(#"^(?:on|for|in|during)\s+"#, in: words, with: ""))
            if words.isEmpty { return "today" }
            if Self.matches(#"^(?:today|tomorrow|yesterday|(?:this|next|last|the|my) (?:week|month|day)|day|week|month)$"#, words) != nil { return words.lowercased() }
            if Self.matches("^(?:in )?(?:\(Self.months.joined(separator: "|")))$", words) != nil { return words.lowercased() }
            guard let found = pureTime(words, now), let when = found.when, found.until == nil, AssistantRepetition(when) == nil else { return nil }
            return when
        }

        if has(#"(?:when(?:'s| is)|what(?:'s| is)) (?:my |the )?next (?:event|meeting|appointment|thing|class|lecture|one)|(?:my )?next (?:event|meeting|appointment)|what(?:'s| is) coming up(?: next)?|(?:show )?(?:my )?upcoming (?:events|meetings|appointments)"#) != nil {
            return AssistantRequest(.upcoming, "")
        }
        if let found = has(#"(?:how (?:busy|full|booked) (?:am i|is my (?:schedule|calendar))|how many hours (?:am i (?:busy|booked)|do i have (?:booked|planned))|(?:what|which)(?:'s| is)? (?:the |my )?(?:day is (?:the )?)?(?:most |least )?(?:busiest|busy|freest|free|quietest|lightest|emptiest|best) ?day|which day (?:is|am i)(?: the)? (?:most |least )?(?:busiest|busy|freest|free|quietest|lightest|emptiest))(.*)"#),
           let when = days(found[1].isEmpty ? "this week" : found[1]) {
            return AssistantRequest(.load, "", when: when)
        }
        if let found = has("how much (?:free )?time do i have(?: left)?(.*?)\(part)"), let when = days(found[1]) {
            var request = AssistantRequest(.free, "", when: when)
            request.part = partOf(found[2])
            return request
        }
        if let found = has("(?:when )?am i (?:free|available|busy)(.*?)\(part)"), let when = days(found[1]) {
            // At a certain time it is yes or no.
            let time = extract(found[1], now)
            if time.when != nil, let clock = Self.matches(#"\bat \d|\d\s*[ap]m|\d:\d|\bnoon\b|\bfrom \d"#, found[1]), !clock.isEmpty {
                return AssistantRequest(.isFree, "", when: time.when, until: time.until, minutes: time.minutes)
            }
            if Self.matches("busy", text) != nil { return AssistantRequest(.show, "", when: when) }
            var request = AssistantRequest(.free, "", when: when)
            request.part = partOf(found[2])
            return request
        }
        if let found = has(#"am i (?:free|available|busy) ((?:from|between) .+)"#) ?? has(#"am i (?:free|available|busy) (.+? (?:from|between) .+)"#) {
            let time = extract(found[1], now)
            if time.title.isEmpty, !time.isUnclear, let when = time.when, time.until != nil {
                return AssistantRequest(.isFree, "", when: when, until: time.until)
            }
        }
        // "Find a time for a 1 hour study session this week".
        if let found = has("(?:find|get|give|suggest|look for)(?: me)? (?:a |an |some |the best |a good )?(?:free )?(?:time|slot|gap|moment|spot)s? (?:for|to) (.+)")
            ?? has("(?:do i have|is there|have i got) (?:any |enough |a )?(?:free )?(?:time|slot|room) (?:for|to) (.+)")
            ?? has("when (?:can|could|should) i (?:fit in |fit |do |have )?(.+)")
            ?? has("(?:fit|squeeze)(?: in)? (.+)") {
            return slot(found[1], now)
        }
        if let found = has("did i (?:already |ever )?(?:finish|do|complete|send|buy|pay|call) (.+)") { return find(found[1], now) }
        if let found = has("is (.+?) (?:done|finished|completed?|ready)(?: yet| already)?") { return find(found[1], now) }
        if let found = has("when(?:'s| is| are) (.+?) due") { return find(found[1], now) }
        if has("(?:prioriti[sz]e|sort|rank)(?: (?:my|the|all))* (?:tasks|day|list|to-?dos?)") != nil { return AssistantRequest(.next, "") }
        if has("what (?:did|have) i miss(?:ed)?|what(?:'s| is| am i)(?: running)? (?:late|behind)(?: on)?") != nil { return AssistantRequest(.overdue, "") }
        if let found = has("(?:please )?(?:organi[sz]e|arrange|schedule|sort out|plan)(?: out)? (?:my |the )?(.+)"), let when = days(found[1]),
           Self.matches("^(?:today|tomorrow|day|week|this week|next week|(?:next |this )?(?:mon|tues|wednes|thurs|fri|satur|sun)day)$", Self.replace("^on ", in: found[1], with: "")) != nil {
            return AssistantRequest(.plan, "", when: when)
        }
        if let found = has("(?:how productive (?:was|am|have) i(?: been)?|how much (?:did|have) i (?:do|done|get done|got done|accomplish(?:ed)?)|what did i (?:do|get done|finish|complete|accomplish))(.*)"),
           let when = days(found[1].isEmpty ? "this week" : found[1]) {
            return AssistantRequest(.done, "", when: when)
        }
        if let found = has("(?:please )?(?:(?:can you )?(?:give|show|tell) me )?(?:an? |the |my )*(?:summari[sz]e|summary|recap|review|overview|brief|report)(?: of| for| on)?(?: my)? (.+)"),
           let when = days(found[1]) {
            return AssistantRequest(.summary, "", when: when)
        }
        let opening = #"(?:what(?:'s| is| do i have| have i got| did i (?:have|plan)| was i supposed to do| am i doing| should i do| do i need to do)|show(?: me)?|anything|is there anything|do i have (?:anything|something|plans)|have i got anything|how(?:'s| is| does|'s my| is my)|tell me)"#
        let middle = #"(?:\s+(?:on|for|in|at|my|the|planned|scheduled|happening|going on|calendar|schedule|agenda|plans?|about|to do|day|look(?:ing)?(?: like)?|coming up|events|everything))*"#
        if let found = has("\(opening)\(middle)(?:\\s+(.+?))?\(part)") {
            let hasMiddle = Self.matches("calendar|schedule|agenda|plan|happening|going on|coming up|have", text) != nil
            guard !found[1].isEmpty || !found[2].isEmpty || hasMiddle, let when = days(found[1]) else { return nil }
            var request = AssistantRequest(.show, "", when: when)
            request.part = partOf(found[2])
            return request
        }
        return nil
    }

    /// "And tomorrow?", "what about next week": the last question again, for other days.
    public func again(_ text: String, after last: AssistantRequest?, at now: Moment) -> AssistantRequest? {
        guard var request = last, request.kind.isQuestion, ![.overdue, .next, .about, .upcoming, .isFree].contains(request.kind),
              let found = Self.matches(#"^(?:(?:ok |okay )?(?:and|what about|how about|and what about|then)\s+)(?:on |for |in )?(.+)$"#, Self.trimmed(Self.spelledOut(text)))
        else { return nil }
        let words = found[1].lowercased()
        let isPeriod = Self.matches("^(?:(?:this|next|last) (?:week|month)|today|tomorrow|yesterday|\(Self.months.joined(separator: "|")))$", words) != nil
        guard let when = isPeriod ? words : pureTime(found[1], now)?.when else { return nil }
        request.when = when
        request.filter?.dueWords = when
        return request
    }

    private func slot(_ words: String, _ now: Moment) -> AssistantRequest? {
        var words = words, minutes: Int?
        if let found = Self.matches("\\b(?:an? |my )?(\\d{1,3}(?:\\.\\d)?|an?|one|two|three|half an)[- ](minutes?|mins?|hours?|hrs?)(?: long)?(?: of)?\\b", words) {
            minutes = Self.minutes(found[1], found[2])
            words = words.replacingOccurrences(of: found[0], with: " ")
        }
        let week = Self.matches(#"\b(?:this|next) week\b"#, words)?[0]
        if let week { words = words.replacingOccurrences(of: week, with: " ") }
        var partOfDay: AssistantRequest.Part?
        if let found = Self.matches(#"\b(?:in the |this )?(morning|afternoon|evening)s?\b"#, words) {
            partOfDay = AssistantRequest.Part(rawValue: found[1].lowercased())
            words = words.replacingOccurrences(of: found[0], with: " ")
        }
        let found = extract(words, now)
        guard !found.isUnclear, !found.title.isEmpty else { return nil }
        let title = Self.withoutArticle(found.title)
        var request = AssistantRequest(.slot, title.prefix(1).uppercased() + title.dropFirst(), when: week ?? found.when, minutes: minutes ?? found.minutes)
        request.part = partOfDay
        return request
    }

    static let months = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"
    ]

    // MARK: More to add

    /// "Add 3 tasks: shoes, bread and eggs", "to do: call the bank, pay rent".
    func several(_ text: String, _ now: Moment) -> [AssistantRequest]? {
        guard let found = Self.matches(
            #"^(?:(?:please )?(?:add|create|make|new)\s+)?(?:(?:\d+|two|three|four|five|these|the following|some)\s+)?(?:new\s+)?(?:tasks|to[- ]?dos?(?: list)?|things|tasks? list)(?: (?:for )?(today|tomorrow))?\s*:\s*(.+)$"#,
            text.replacingOccurrences(of: "\n", with: ", ")
        ) else { return nil }
        let items = Self.replace(#",\s*and\s+|\s+and\s+|\s*;\s*"#, in: found[2], with: ", ").split(separator: ",").map { Self.trimmed(String($0)) }.filter { !$0.isEmpty }
        guard (2...12).contains(items.count) else { return nil }
        return items.map { item in
            let one = extract(item, now)
            if one.isUnclear || one.title.isEmpty { return AssistantRequest(.add, item, when: found[1].isEmpty ? nil : found[1]) }
            return AssistantRequest(
                .add, one.title, when: one.when ?? (found[1].isEmpty ? nil : found[1]), place: one.place, minutesBefore: one.minutesBefore,
                until: one.until, minutes: one.minutes, priority: one.priority
            )
        }
    }

    /// Sentences that begin in another way than "add".
    func otherNew(_ text: String, _ now: Moment) -> AssistantRequest? {
        // "Block tomorrow 9 to 11 for deep work".
        if let found = Self.matches(#"^(?:block|reserve|keep)(?: off| out)?(?: time)? (.+?) for (.+)$"#, text) {
            let time = extract(Self.replace(#"(?<!from )\b(\d{1,2}(?::\d{2})?) (to|-|until) (\d)"#, in: found[1], with: "from $1 $2 $3"), now)
            if time.title.isEmpty, !time.isUnclear, let when = time.when {
                return AssistantRequest(.event, found[2].prefix(1).uppercased() + found[2].dropFirst(), when: when, until: time.until, minutes: time.minutes)
            }
        }
        if let found = Self.matches(#"^i(?:'m| am| will be|'ll be) (meeting|seeing|visiting|having|attending|going to|flying to)\s+(.+)$"#, text) {
            let rest = extract(found[2], now)
            guard rest.when != nil, !rest.title.isEmpty, !rest.isUnclear else { return nil }
            let verb = found[1].lowercased(), title = Self.withoutArticle(rest.title)
            let name = switch verb {
            case "meeting", "visiting": verb.capitalized + " " + title
            case "seeing": "Seeing " + title
            case "flying to": "Flight to " + title
            default: title.prefix(1).uppercased() + title.dropFirst()
            }
            return AssistantRequest(.event, name, when: rest.when, place: rest.place, minutesBefore: rest.minutesBefore, until: rest.until, minutes: rest.minutes)
        }
        // "Vacation from January 10 to January 15".
        if let found = Self.matches(#"^(?:(?:add|create|new|schedule|plan)\s+(?:an? )?(?:event )?)?(.+?)\s+from\s+(.+?)\s+(?:to|until|till|through)\s+(.+)$"#, text),
           Self.matches(#"\d\s*[ap]m|^\d{1,2}(?::\d\d)?$|:"#, found[2]) == nil, Self.matches("^(?:move|push|reschedule|shift|postpone|change)", text) == nil,
           let first = pureTime(found[2], now)?.when, let last = pureTime(found[3], now)?.when {
            return AssistantRequest(.event, found[1].prefix(1).uppercased() + found[1].dropFirst(), when: first, until: last, minutes: 1440)
        }
        if let found = Self.matches(#"^i(?:'m| am)? (?:done|finished|through) with\s+(.+)$"#, text)
            ?? Self.matches(#"^i(?:'ve| have)?(?: just| already)? (?:bought|paid|sent|called|emailed|submitted|cleaned|written|wrote|read)\s+(.+)$"#, text) {
            return AssistantRequest(.finish, Self.withoutArticle(found[1]))
        }
        // "Buy bread, eggs and cheese" can only be something to do.
        if Self.matches(#"^(?:buy|get|call|email|text|pay|send|write|read|study|clean|wash|fix|book|order|pick up|return|submit|print|review|prepare|cook|visit|ask|check|learn|practi[sc]e|update|renew|sign|fill|water|feed|walk|pack|organi[sz]e)\b\s+\S"#, text) != nil,
           text.split(separator: " ").count <= 14 {
            let found = extract(text, now)
            guard !found.isUnclear, !found.title.isEmpty else { return nil }
            return AssistantRequest(
                .add, found.title, when: found.when, place: found.place, minutesBefore: found.minutesBefore, until: found.until,
                minutes: found.minutes, priority: found.priority
            )
        }
        return nil
    }
}
