import Foundation
import Domain

/// A task as typed, with what was understood in it. **What `parts` says is what gets saved.** Nothing is saved until
/// `PlanningActions.add`.
public struct TypedEntry: Equatable, Sendable {
    /// Three separate facts about a task. One phrase never sets two of them.
    public enum Meaning: Equatable, Sendable { case plannedDay, scheduled, deadline }

    public struct TimeOfDay: Equatable, Sendable {
        public let hour: Int
        public let minute: Int

        public init(hour: Int, minute: Int) {
            self.hour = hour
            self.minute = minute
        }
    }

    public struct When: Equatable, Sendable {
        public private(set) var meaning: Meaning
        public let day: LocalDay
        public let time: TimeOfDay?

        /// Nil for a scheduled time without a time of day.
        public init?(_ meaning: Meaning, _ day: LocalDay, _ time: TimeOfDay? = nil) {
            if meaning == .scheduled, time == nil { return nil }
            self.meaning = meaning
            self.day = day
            self.time = time
        }
    }

    /// Something of yours that was named.
    public enum Name: Equatable, Sendable {
        case known(UUID)
        /// Ask whether to create it. Never create it silently.
        case unknown(String)
    }

    public enum Value: Equatable, Sendable {
        case when(When)
        case duration(TimeInterval)
        case priority(Priority)
        case project(Name)
        case category(Name)
        /// A canonical tag, typed `+tag`. Unlike a project or area it needs no existing record and is never
        /// unknown: using it is creating it. A task may carry several.
        case tag(String)
    }

    public struct Part: Equatable, Sendable {
        public internal(set) var value: Value
        /// In `text`. Nil if it comes from the place where the entry was opened.
        public let range: Range<String.Index>?
    }

    /// The first line, as typed.
    public let text: String
    /// Further lines.
    public let notes: String
    public private(set) var parts: [Part]
    /// Tags typed again. Not parts, but their words leave the title too.
    private let repeated: [Range<String.Index>]

    init(text: String, notes: String, parts: [Part], repeated: [Range<String.Index>] = []) {
        self.text = text
        self.notes = notes
        self.parts = parts
        self.repeated = repeated
    }

    /// The text without the understood parts.
    public var title: String {
        var rest = ""
        var end = text.startIndex
        for range in (parts.compactMap(\.range) + repeated).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            rest += text[end..<range.lowerBound] + " "
            end = range.upperBound
        }
        rest += text[end...]
        return rest.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The tags this entry would save, in the order typed, each once.
    public var tags: [String] {
        var seen: Set<String> = []
        return parts.compactMap { part in
            guard case .tag(let tag) = part.value, seen.insert(tag).inserted else { return nil }
            return tag
        }
    }

    /// Adds tags that were not typed (a later capture sheet's tag picker, say) as parts with no range, so what
    /// `parts` says is still what gets saved. Invalid or already-present tags are left out; callers that must
    /// not lose one validate with `TaskItem.normalizedTags` first.
    public mutating func addTags(_ raw: [String]) {
        for value in raw {
            guard let tag = TaskItem.normalizedTag(value), !tags.contains(tag) else { continue }
            parts.append(.init(value: .tag(tag), range: nil))
        }
    }

    public var unknownNames: [String] {
        parts.compactMap { part in
            switch part.value {
            case .project(.unknown(let name)), .category(.unknown(let name)): name
            default: nil
            }
        }
    }

    /// Takes a part away. Its words return to the title. To keep it so while typing goes on, pass them to
    /// `EntryParser.parse` as `ignoring`.
    /// - Returns: The words. Nil if the part was not typed.
    @discardableResult
    public mutating func remove(_ index: Int) -> String? { parts.remove(at: index).range.map { String(text[$0]) } }

    /// Changes which of the three dates a part is. Refused if a scheduled time has no time of day, or if another part has
    /// that meaning already.
    @discardableResult
    public mutating func change(_ index: Int, to meaning: Meaning) -> Bool {
        guard case .when(let when) = parts[index].value, let changed = When(meaning, when.day, when.time) else { return false }
        let isTaken = parts.enumerated().contains { other, part in
            if other != index, case .when(let otherWhen) = part.value { otherWhen.meaning == meaning } else { false }
        }
        if isTaken { return false }
        parts[index].value = .when(changed)
        return true
    }

    /// Use after the user agreed to create a project or category, or chose an existing one.
    public mutating func resolve(_ index: Int, to id: UUID) {
        switch parts[index].value {
        case .project: parts[index].value = .project(.known(id))
        case .category: parts[index].value = .category(.known(id))
        default: break
        }
    }
}

/// Understands typed text by fixed rules, on the device and in English. When in doubt it leaves the words in the title.
///
/// | Typed | Understood as |
/// |---|---|
/// | tomorrow, on Friday, next Friday, 15 May, 3/4, 2027-05-15, in 3 days | Planned day |
/// | A day with a time, or a time alone: 3pm, 15:00, noon | Scheduled time |
/// | by, due, until or deadline before either | Deadline |
/// | for 20 min, for 1.5 hours, for 1h30 | Duration |
/// | `!`, `!!`, `!!!` | Medium, high, urgent |
/// | `#name`, `@name` | Project, category |
/// | `+tag` | Tag (several allowed; `#` and `@` were taken, and a tag must not look like either) |
public struct EntryParser: Sendable {
    /// Where the entry was opened. Typed parts of the same kind win.
    public struct Place: Equatable, Sendable {
        public var projectID: UUID?
        public var categoryID: UUID?
        public var day: LocalDay?
        /// Tags every entry opened here starts with. Typed `+tag`s are added to them, never replaced by them.
        public var tags: [String]

        public init(projectID: UUID? = nil, categoryID: UUID? = nil, day: LocalDay? = nil, tags: [String] = []) {
            self.projectID = projectID
            self.categoryID = categoryID
            self.day = day
            self.tags = tags
        }
    }

    private let dayComesFirst: Bool
    private let firstWeekday: Weekday
    private let projects: [(name: String, id: UUID)]
    private let categories: [(name: String, id: UUID)]

    /// - Parameter dayComesFirst: Whether 3/4 means 3 April. Follows the region of the device.
    public init(
        projects: [Project] = [], categories: [Domain.Category] = [], dayComesFirst: Bool = true, firstWeekday: Weekday = .monday
    ) {
        self.projects = projects.map { ($0.title, $0.id) }
        self.categories = categories.map { ($0.name, $0.id) }
        self.dayComesFirst = dayComesFirst
        self.firstWeekday = firstWeekday
    }

    /// The tasks in a pasted list, one for each line and without list signs. If there are several, ask whether to add them
    /// all, or parse the whole text as one task with notes.
    public static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            var rest = line.trimmingCharacters(in: .whitespaces)
            if let sign = rest.range(of: #"^([-*•–]|\d+[.)])\s+"#, options: .regularExpression) { rest.removeSubrange(sign) }
            if let box = rest.range(of: #"^\[[ xX]?\]\s+"#, options: .regularExpression) { rest.removeSubrange(box) }
            return rest.isEmpty ? nil : rest
        }
    }

    /// - Parameter ignoring: Phrases whose part the user removed.
    public func parse(_ text: String, from place: Place = Place(), ignoring: [String] = [], at now: Moment) -> TypedEntry {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let first = String(lines.first ?? "")
        let notes = lines.count > 1 ? lines[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let ignored = Set(ignoring.map(Self.fold))
        let words = Words(first)
        var parts: [TypedEntry.Part] = []
        var repeated: [Range<String.Index>] = []
        var index = 0
        while index < words.count {
            guard let (value, count) = value(in: words, at: index, now, place.day) else { index += 1; continue }
            let range = value.nameRange.map(words.withPunctuation) ?? words.range(index, count)
            // Only the first of a kind counts. The words of a second one stay in the title, and so do ignored ones. All of
            // them: without "tomorrow", the "3pm" behind it must not count alone. Tags are the exception: several
            // count, and a repeated one is consumed without a second part, so its words leave the title too.
            let isRepeatedTag = if case .tag(let tag) = value.value { parts.contains { $0.value == .tag(tag) } } else { false }
            if isRepeatedTag {
                repeated.append(range)
            } else if !ignored.contains(Self.fold(String(first[range]))),
                      !parts.contains(where: { $0.value.isSameKind(as: value.value) }) {
                parts.append(.init(value: value.value, range: range))
            }
            while index < words.count, words.start(index) < range.upperBound { index += 1 }
        }
        func addDefault(_ value: TypedEntry.Value) { parts.append(.init(value: value, range: nil)) }
        func has(_ matches: (TypedEntry.Value) -> Bool) -> Bool { parts.contains { matches($0.value) } }
        if let id = place.projectID, !has({ if case .project = $0 { true } else { false } }) { addDefault(.project(.known(id))) }
        if let id = place.categoryID, !has({ if case .category = $0 { true } else { false } }) { addDefault(.category(.known(id))) }
        if let day = place.day, !has({ if case .when(let when) = $0 { when.meaning != .deadline } else { false } }) {
            addDefault(.when(.init(.plannedDay, day)!))
        }
        var entry = TypedEntry(text: first, notes: notes, parts: parts, repeated: repeated)
        entry.addTags(place.tags)
        return entry
    }

    // MARK: Rules

    private struct Found {
        let value: TypedEntry.Value
        /// Set if the end is inside a word, as for a name.
        var nameRange: Range<String.Index>?
    }

    private func value(in words: Words, at index: Int, _ now: Moment, _ openedOn: LocalDay?) -> (Found, count: Int)? {
        let raw = words.raw(index)
        switch raw {
        case "!": return (Found(value: .priority(.medium)), 1)
        case "!!": return (Found(value: .priority(.high)), 1)
        case "!!!": return (Found(value: .priority(.urgent)), 1)
        default: break
        }
        if raw.hasPrefix("#"), let (name, range) = name(in: words, at: index, projects) { return (Found(value: .project(name), nameRange: range), 1) }
        if raw.hasPrefix("@"), let (name, range) = name(in: words, at: index, categories) { return (Found(value: .category(name), nameRange: range), 1) }
        if raw.hasPrefix("+"), let (tag, range) = tag(in: words, at: index) { return (Found(value: .tag(tag), nameRange: range), 1) }
        if words[index] == "for", let (duration, count) = duration(in: words, at: index + 1) { return (Found(value: .duration(duration)), count + 1) }
        return when(in: words, at: index, now, openedOn).map { (Found(value: .when($0.0)), $0.count) }
    }

    /// The longest of your names that stands here, or else one word.
    private func name(
        in words: Words, at index: Int, _ known: [(name: String, id: UUID)]
    ) -> (TypedEntry.Name, Range<String.Index>)? {
        let start = words.start(index), rest = words.text[words.text.index(after: start)...]
        for (name, id) in known.sorted(by: { $0.name.count > $1.name.count }) where !name.isEmpty {
            guard let range = rest.range(of: name, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) else { continue }
            if range.upperBound == rest.endIndex || !(rest[range.upperBound].isLetter || rest[range.upperBound].isNumber) {
                return (.known(id), start..<range.upperBound)
            }
        }
        // "#3" is more likely a number than a project.
        let word = rest.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard word.first?.isLetter ?? false else { return nil }
        return (.unknown(String(word)), start..<word.endIndex)
    }

    /// `+errands`, `+follow-up`. `+3` is more likely a number than a tag, and a lone `+` stays in the title.
    private func tag(in words: Words, at index: Int) -> (String, Range<String.Index>)? {
        let start = words.start(index), rest = words.text[words.text.index(after: start)...]
        let word = rest.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard let tag = TaskItem.normalizedTag(String(word)) else { return nil }
        return (tag, start..<word.endIndex)
    }

    private func duration(in words: Words, at start: Int) -> (TimeInterval, count: Int)? {
        func unit(_ word: String) -> Double? {
            switch word {
            case "m", "min", "mins", "minute", "minutes": 60
            case "h", "hr", "hrs", "hour", "hours": 3600
            default: nil
            }
        }
        /// "20 min", "20min", "1.5 h". Not "1h30".
        func simple(_ index: Int) -> (seconds: Double, unit: Double, count: Int)? {
            guard let word = words[index] else { return nil }
            let digits = word.prefix { $0.isASCIIDigit || $0 == "." || $0 == "," }
            guard let number = Double(digits.replacingOccurrences(of: ",", with: ".")) else { return nil }
            let rest = String(word.dropFirst(digits.count))
            if !rest.isEmpty { return unit(rest).map { (number * $0, $0, 1) } }
            return words[index + 1].flatMap(unit).map { (number * $0, $0, 2) }
        }
        var result: (seconds: Double, count: Int)?
        if words[start] == "an" || words[start] == "one", words[start + 1] == "hour" {
            result = (3600, 2)
        } else if words[start] == "half", words[start + 1] == "an", words[start + 2] == "hour" {
            result = (1800, 3)
        } else if let word = words[start], let match = word.wholeMatch(of: /(\d{1,2})h(\d{1,2})m?/), let hours = Double(match.1), let minutes = Double(match.2), minutes < 60 {
            result = (hours * 3600 + minutes * 60, 1)
        } else if let first = simple(start) {
            result = (first.seconds, first.count)
            let next = words[start + first.count] == "and" ? 1 : 0
            if first.unit == 3600, let second = simple(start + first.count + next), second.unit == 60, second.seconds < 3600 {
                result = (first.seconds + second.seconds, first.count + next + second.count)
            }
        }
        guard let result, result.seconds >= 60, result.seconds <= 86_400 else { return nil }
        return (result.seconds.rounded(), result.count)
    }

    /// - Parameter openedOn: The day the entry was opened on. A time alone means that day.
    private func when(in words: Words, at start: Int, _ now: Moment, _ openedOn: LocalDay?) -> (TypedEntry.When, count: Int)? {
        var index = start
        let isDeadline = ["by", "due", "until", "till", "deadline"].contains(words[index] ?? "")
        if isDeadline {
            index += 1
            if words[index - 1] == "due" || words[index - 1] == "deadline", words[index] == "by" { index += 1 }
        }
        func skip(_ options: Set<String>) -> Bool {
            guard let word = words[index], options.contains(word) else { return false }
            index += 1
            return true
        }
        let hasPreposition = skip(["on"]) || isDeadline
        var foundDay = day(in: words, at: index, now, allowsShort: hasPreposition)
        var foundTime: (TypedEntry.TimeOfDay, count: Int)?
        if let day = foundDay {
            index += day.count
            let beforeTime = index
            _ = skip(["at"])
            foundTime = time(in: words, at: index)
            if let time = foundTime { index += time.count } else { index = beforeTime }
        } else {
            _ = skip(["at"])
            guard let time = time(in: words, at: index) else { return nil }
            foundTime = time
            index += time.count
            let afterTime = index
            _ = skip(["on"])
            foundDay = self.day(in: words, at: index, now, allowsShort: true)
            if let day = foundDay { index += day.count } else { index = afterTime }
        }
        let time = foundTime?.0
        let day: LocalDay
        if let found = foundDay {
            day = found.0
        } else if let openedOn, openedOn != now.today {
            day = openedOn
        } else {
            // A time alone is the next time the clock shows it.
            let current = LocalDateTime(now.date, in: now.timeZone)
            let isLater = (time!.hour, time!.minute) > (current.hour, current.minute)
            day = isLater ? now.today : now.today.adding(days: 1)
        }
        let meaning: TypedEntry.Meaning = isDeadline ? .deadline : time == nil ? .plannedDay : .scheduled
        return (TypedEntry.When(meaning, day, time)!, index - start)
    }

    private func time(in words: Words, at index: Int) -> (TypedEntry.TimeOfDay, count: Int)? {
        guard let word = words[index] else { return nil }
        if word == "noon" { return (.init(hour: 12, minute: 0), 1) }
        guard let match = word.wholeMatch(of: /(\d{1,2})(?::(\d{2}))?(am|pm)?/), let hour = Int(match.1) else { return nil }
        let minute = match.2.flatMap { Int($0) } ?? 0
        var half = match.3.map(String.init)
        var count = 1
        if half == nil, let next = words[index + 1], next == "am" || next == "pm" {
            half = next
            count = 2
        }
        guard minute < 60 else { return nil }
        if let half {
            guard (1...12).contains(hour) else { return nil }
            return (.init(hour: hour % 12 + (half == "pm" ? 12 : 0), minute: minute), count)
        }
        // "at 3" could be morning or afternoon.
        guard match.2 != nil, hour < 24 else { return nil }
        return (.init(hour: hour, minute: minute), count)
    }

    /// - Parameter allowsShort: Whether "sun" may stand for Sunday. Alone it is more likely the sun.
    private func day(in words: Words, at index: Int, _ now: Moment, allowsShort: Bool) -> (LocalDay, count: Int)? {
        guard let word = words[index] else { return nil }
        let today = now.today
        switch word {
        case "today", "tonight": return (today, 1)
        case "tomorrow", "tmrw": return (today.adding(days: 1), 1)
        case "in":
            guard let amount = words[index + 1], let number = amount == "a" || amount == "one" ? 1 : Int(amount), (1...999).contains(number) else { return nil }
            switch words[index + 2] {
            case "day", "days": return (today.adding(days: number), 3)
            case "week", "weeks": return (today.adding(days: number * 7), 3)
            default: return nil
            }
        case "next":
            let daysIntoWeek = (today.weekday.rawValue - firstWeekday.rawValue + 7) % 7
            let nextWeek = today.adding(days: 7 - daysIntoWeek)
            if words[index + 1] == "week" { return (nextWeek, 2) }
            guard let weekday = words[index + 1].flatMap({ Self.weekday($0, allowsShort: true) }) else { return nil }
            return (nextWeek.adding(days: (weekday.rawValue - firstWeekday.rawValue + 7) % 7), 2)
        case "this":
            return words[index + 1].flatMap { Self.weekday($0, allowsShort: true) }.map { (Self.coming($0, after: today), 2) }
        default: break
        }
        // "Fri 3pm" is clear enough too.
        if let weekday = Self.weekday(word, allowsShort: allowsShort || time(in: words, at: words[index + 1] == "at" ? index + 2 : index + 1) != nil) {
            return (Self.coming(weekday, after: today), 1)
        }
        return date(in: words, at: index, today)
    }

    /// On a Friday, "Friday" is the next one, because today would be "today".
    private static func coming(_ weekday: Weekday, after today: LocalDay) -> LocalDay {
        today.adding(days: (weekday.rawValue - today.weekday.rawValue + 6) % 7 + 1)
    }

    private func date(in words: Words, at index: Int, _ today: LocalDay) -> (LocalDay, count: Int)? {
        /// Without a year, the next time this date comes.
        func make(_ day: Int?, _ month: Int?, _ year: Int?, _ count: Int) -> (LocalDay, count: Int)? {
            guard let day, let month else { return nil }
            if let year { return (try? LocalDay(year: year < 100 ? 2000 + year : year, month: month, day: day)).map { ($0, count) } }
            return [today.year, today.year + 1].lazy.compactMap { try? LocalDay(year: $0, month: month, day: day) }
                .first { $0 >= today }.map { ($0, count) }
        }
        func dayNumber(_ word: String?) -> Int? {
            word?.wholeMatch(of: /(\d{1,2})(?:st|nd|rd|th)?/).flatMap { Int($0.1) }
        }
        func year(_ word: String?) -> Int? { word?.wholeMatch(of: /20\d{2}/).flatMap { Int($0.0) } }

        let word = words[index]!
        if let match = word.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})/) { return make(Int(match.3), Int(match.2), Int(match.1), 1) }
        if let match = word.wholeMatch(of: /(\d{1,2})\/(\d{1,2})(?:\/(\d{4}|\d{2}))?/) {
            let first = Int(match.1), second = Int(match.2), year = match.3.flatMap { Int($0) }
            return dayComesFirst ? make(first, second, year, 1) : make(second, first, year, 1)
        }
        let next = words[index + 1]
        let following = year(words[index + 2])
        let count = following == nil ? 2 : 3
        if let month = Self.month(word) { return make(dayNumber(next), month, following, count) }
        if let month = next.flatMap(Self.month) { return make(dayNumber(word), month, following, count) }
        return nil
    }

    private static func weekday(_ word: String, allowsShort: Bool) -> Weekday? {
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        let short: [String: Int] = [
            "sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6, "sat": 7
        ]
        return (names.firstIndex(of: word).map { $0 + 1 } ?? (allowsShort ? short[word] : nil)).flatMap(Weekday.init)
    }

    private static func month(_ word: String) -> Int? {
        let names = [
            "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november",
            "december"
        ]
        return names.firstIndex { $0 == word || $0.prefix(3) == word }.map { $0 + 1 } ?? (word == "sept" ? 9 : nil)
    }

    fileprivate static func fold(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}

private extension TypedEntry.Value {
    func isSameKind(as other: Self) -> Bool {
        switch (self, other) {
        case (.when(let a), .when(let b)):
            // A task has a day to do it or a time to do it, and besides that a deadline.
            (a.meaning == .deadline) == (b.meaning == .deadline)
        case (.duration, .duration), (.priority, .priority), (.project, .project), (.category, .category): true
        // Tags accumulate; `parse` drops only an exact repeat.
        case (.tag, .tag): false
        default: false
        }
    }
}

/// The words of a line. Compared in lower case and without a comma or full stop at the end.
private struct Words {
    let text: String
    private let ranges: [Range<String.Index>]

    init(_ text: String) {
        self.text = text
        ranges = text.split(whereSeparator: \.isWhitespace).map { $0.startIndex..<$0.endIndex }
    }

    var count: Int { ranges.count }
    func start(_ index: Int) -> String.Index { ranges[index].lowerBound }
    func raw(_ index: Int) -> Substring { text[ranges[index]] }
    func range(_ index: Int, _ count: Int) -> Range<String.Index> { ranges[index].lowerBound..<ranges[index + count - 1].upperBound }

    /// A comma or full stop right behind goes along, or it would stand alone in the title.
    func withPunctuation(_ range: Range<String.Index>) -> Range<String.Index> {
        let rest = text[range.upperBound...].drop { ",.;:".contains($0) }
        return rest.first?.isWhitespace ?? true ? range.lowerBound..<rest.startIndex : range
    }

    subscript(index: Int) -> String? {
        guard ranges.indices.contains(index) else { return nil }
        var word = raw(index)
        while let last = word.last, ",.;:".contains(last) { word.removeLast() }
        return word.lowercased()
    }
}

// MARK: - Saving

extension PlanningActions {
    /// Saves typed entries as tasks, with a work block for each scheduled time, as one step to undo.
    /// - Parameter blockDuration: From Settings, for a scheduled time without a duration. Show it before saving.
    @discardableResult
    public func add(
        _ entries: [TypedEntry], under parentID: UUID? = nil, blockDuration: TimeInterval = 30 * 60, at now: Moment
    ) async throws -> HistoryEntry {
        let unknown = entries.flatMap(\.unknownNames)
        guard unknown.isEmpty else { throw ActionError.unknownNames(unknown) }
        var edits: [Edit] = []
        var lastOrder: [UUID?: Int] = [:]
        for entry in entries {
            var task = try TaskItem(title: entry.title, notes: entry.notes, parentTaskID: parentID, createdAt: now.date, updatedAt: now.date)
            var start: Date?
            for part in entry.parts {
                switch part.value {
                case .when(let when):
                    let date = try when.time.map { try LocalDateTime(day: when.day, hour: $0.hour, minute: $0.minute).date(in: now.timeZone) }
                    switch when.meaning {
                    case .plannedDay: task.plannedDay = when.day
                    case .scheduled: start = date
                    case .deadline: task.deadline = Deadline(due: date.map(Deadline.Due.moment) ?? .day(when.day))
                    }
                case .duration(let duration): task.estimatedDuration = duration
                case .priority(let priority): task.priority = priority
                case .project(.known(let id)): task.projectID = id
                case .category(.known(let id)): task.categoryID = id
                case .project(.unknown), .category(.unknown): break
                case .tag(let tag): task.tags.append(tag)
                }
            }
            task.tags = try TaskItem.normalizedTags(task.tags)
            task = try await placed(task, after: lastOrder[task.projectID])
            lastOrder[task.projectID] = task.sortOrder
            edits.append(.create(task))
            if let start {
                edits.append(.create(try ScheduledWorkBlock(
                    taskID: task.id, projectID: task.projectID, title: task.title, startDate: start,
                    endDate: start + (task.estimatedDuration ?? blockDuration), createdAt: now.date, updatedAt: now.date
                )))
            }
        }
        return try await apply("taskCreated", edits, now)
    }
}
