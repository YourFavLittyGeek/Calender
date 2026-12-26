import Foundation
import Domain

public struct SearchFilter: Equatable, Sendable {
    /// Of tasks, projects, routines and events.
    public var kinds: Set<Record.Kind> = SearchFilter.searchableKinds
    /// These keep only what can have such a value. Nil means any.
    public var projects: Set<UUID>?
    public var categories: Set<UUID>?
    public var priorities: Set<Priority>?
    /// Canonical tags a task must all carry. Nil means any; set, it keeps only tasks (the rest have no tags).
    public var tags: Set<String>?
    /// The planned day or deadline of a task, or a day of an event.
    public var days: ClosedRange<LocalDay>?

    public static let searchableKinds: Set<Record.Kind> = [.task, .project, .routine, .event]

    public init() {}
}

public struct SearchResults: Equatable, Sendable {
    public struct Hit: Identifiable, Equatable, Sendable {
        public let record: Record
        public let title: String
        /// Where the words are in `title`, to highlight them. Empty if they are only in the notes.
        public let matches: [Range<String.Index>]

        public var id: RecordID { record.id }
    }

    public struct Group: Equatable, Sendable {
        public let kind: Record.Kind
        /// Best first, up to the limit.
        public let hits: [Hit]
        public let total: Int
    }

    /// Tasks, projects, routines, events. Without empty ones.
    public let groups: [Group]
    /// Further matches, which are not listed.
    public let inArchive: Int
    public let inTrash: Int
}

extension PlanningLists {
    /// Finds what contains every word, in title or notes. Case and accents do not matter, and a word may be incomplete.
    /// - Parameter place: `.archive` or `.trash` to look there instead.
    public func search(
        _ text: String, _ filter: SearchFilter = SearchFilter(), in place: Place = .current, limit: Int = 20, at now: Moment
    ) async throws -> SearchResults {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return SearchResults(groups: [], inArchive: 0, inTrash: 0) }
        var found: [Place: [Record.Kind: [(rank: Int, hit: SearchResults.Hit)]]] = [:]
        func check(_ record: Record, _ place: Place, title: String, notes: String = "") {
            guard filter.matches(record, now), let match = Self.match(words, title, notes) else { return }
            found[place, default: [:]][record.id.kind, default: []].append((match.rank, .init(record: record, title: title, matches: match.ranges)))
        }
        for place in Place.allCases {
            for item in try await store.all(TaskItem.self, .tasks(TaskFilter(place: place))) {
                // Tags are searchable as typed (`+errands`) and bare (`errands`), but never highlighted in the title.
                let tagText = item.value.tags.map { "+\($0) \($0)" }.joined(separator: " ")
                check(item.value.record, place, title: item.value.title, notes: item.value.notes + " " + tagText)
            }
            for item in try await store.all(Project.self, .projects(place)) {
                check(item.value.record, place, title: item.value.title, notes: item.value.summary)
            }
            for item in try await store.all(Routine.self, .routines(place)) {
                check(item.value.record, place, title: item.value.title, notes: item.value.notes)
            }
        }
        let always = DateInterval(start: .distantPast, end: .distantFuture)
        for item in try await store.all(CalendarEventSnapshot.self, .events(always, now.timeZone)) {
            check(item.value.record, .current, title: item.value.title)
        }

        let groups = [Record.Kind.task, .project, .routine, .event].compactMap { kind -> SearchResults.Group? in
            guard let hits = found[place]?[kind] else { return nil }
            let best = hits.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            return .init(kind: kind, hits: best.prefix(max(0, limit)).map(\.element.hit), total: hits.count)
        }
        func count(_ other: Place) -> Int { other == place ? 0 : found[other]?.values.reduce(0) { $0 + $1.count } ?? 0 }
        return SearchResults(groups: groups, inArchive: count(.archive), inTrash: count(.trash))
    }

    /// Rank 0: the title begins with the text. 1: every word begins a word of the title. 2: every word is somewhere in the
    /// title. 3: the notes are needed.
    private static func match(_ words: [String], _ title: String, _ notes: String) -> (rank: Int, ranges: [Range<String.Index>])? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var rank = 1
        var ranges: [Range<String.Index>] = []
        for word in words {
            var inTitle: [Range<String.Index>] = []
            var start = title.startIndex
            while start < title.endIndex, let range = title.range(of: word, options: options, range: start..<title.endIndex), !range.isEmpty {
                inTitle.append(range)
                start = range.upperBound
            }
            if inTitle.isEmpty {
                guard notes.range(of: word, options: options) != nil else { return nil }
                rank = 3
            } else if !inTitle.contains(where: { $0.lowerBound == title.startIndex || !title[title.index(before: $0.lowerBound)].isWordCharacter }) {
                rank = max(rank, 2)
            }
            ranges += inTitle
        }
        if rank == 1, title.range(of: words.joined(separator: " "), options: options.union(.anchored)) != nil { rank = 0 }
        // Two words can share letters. Highlight each place once.
        var merged: [Range<String.Index>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        return (rank, merged)
    }
}

private extension Character {
    var isWordCharacter: Bool { isLetter || isNumber }
}

private extension SearchFilter {
    func matches(_ record: Record, _ now: Moment) -> Bool {
        guard kinds.contains(record.id.kind) else { return false }
        func allows<Value: Hashable>(_ wanted: Set<Value>?, _ value: Value?) -> Bool {
            wanted.map { wanted in value.map(wanted.contains) ?? false } ?? true
        }
        switch record {
        case .task(let task):
            var taskDays = [task.plannedDay].compactMap { $0 }
            switch task.deadline?.due {
            case .day(let day)?: taskDays.append(day)
            case .moment(let date)?: taskDays.append(LocalDay(containing: date, in: now.timeZone))
            case nil: break
            }
            let wantedTags = tags.map { Set($0.map { TaskItem.normalizedTag($0) ?? $0.lowercased() }) }
            return allows(projects, task.projectID) && allows(categories, task.categoryID) && allows(priorities, task.priority)
                && (wantedTags.map { $0.isSubset(of: Set(task.tags)) } ?? true)
                && (days.map { taskDays.contains(where: $0.contains) } ?? true)
        case .project(let project):
            return allows(projects, project.id) && allows(categories, project.categoryID) && priorities == nil && tags == nil && days == nil
        case .routine(let routine):
            return projects == nil && allows(categories, routine.categoryID) && priorities == nil && tags == nil && days == nil
        case .event(let event):
            guard projects == nil, categories == nil, priorities == nil, tags == nil else { return false }
            guard let days else { return true }
            switch event.timing {
            case .allDay(let first, let last): return first <= days.upperBound && last >= days.lowerBound
            case .timed(let start, let end):
                // Ending at midnight does not touch the next day.
                let last = LocalDay(containing: max(start, end - 1), in: now.timeZone)
                return LocalDay(containing: start, in: now.timeZone) <= days.upperBound && last >= days.lowerBound
            }
        default: return false
        }
    }
}
