import Foundation
import Domain

/// What takes time, from every source: tasks with a time, events, routines and the iPhone's calendars.
public struct AssistantAgenda: Sendable {
    public struct Item: Equatable, Sendable {
        public let id: String
        public let title: String
        public let interval: DateInterval

        public init(id: String, title: String, interval: DateInterval) {
            self.id = id
            self.title = title
            self.interval = interval
        }
    }

    public private(set) var items: [Item]

    public init(_ items: [Item]) {
        self.items = items.filter { $0.interval.duration > 0 }.sorted { $0.interval.start < $1.interval.start }
    }

    /// Puts an item in the place of the one with the same ID.
    public mutating func set(_ item: Item) {
        self = AssistantAgenda(items.filter { $0.id != item.id } + [item])
    }

    public mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    /// Items that only touch it do not overlap.
    public func overlaps(_ interval: DateInterval, besides id: String? = nil) -> [Item] {
        items.filter { $0.id != id && $0.interval.start < interval.end && $0.interval.end > interval.start }
    }

    /// Every pair that is at the same time. The same event in two calendars is not a conflict.
    public func conflicts(in range: DateInterval) -> [(Item, Item)] {
        var found: [(Item, Item)] = []
        for (index, one) in items.enumerated() where one.interval.end > range.start && one.interval.start < range.end {
            for other in items[(index + 1)...] {
                guard other.interval.start < one.interval.end else { break }
                guard other.interval.end > range.start, other.interval.start < range.end,
                      one.title != other.title || one.interval != other.interval else { continue }
                found.append((one, other))
            }
        }
        return found
    }

    /// The nearest free times on the same day: one after `interval`, and one before it. None is in the night, unless that is
    /// what was asked for.
    public func freeStarts(near interval: DateInterval, besides id: String? = nil, at now: Moment) -> [Date] {
        let day = LocalDay(containing: interval.start, in: now.timeZone), length = interval.duration
        func hour(_ hour: Int) -> Date {
            (try? LocalDateTime(day: day, hour: hour, minute: 0).date(in: now.timeZone)) ?? day.start(in: now.timeZone)
        }
        func quarter(_ date: Date, _ rule: FloatingPointRoundingRule) -> Date {
            Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 900).rounded(rule) * 900)
        }
        let earliest = max(min(hour(7), interval.start), now.date)
        let latest = max(min(hour(22), day.adding(days: 1).start(in: now.timeZone)), interval.end)
        var result: [Date] = []
        var start = interval.start
        while start + length <= latest {
            guard let end = overlaps(DateInterval(start: start, duration: length), besides: id).map(\.interval.end).max() else {
                result.append(start)
                break
            }
            start = quarter(end, .up)
        }
        start = interval.start
        while start >= earliest {
            guard let first = overlaps(DateInterval(start: start, duration: length), besides: id).map(\.interval.start).min() else {
                result.append(start)
                break
            }
            start = quarter(first - length, .down)
        }
        return result.filter { $0 != interval.start }
    }
}

/// What to do now, by fixed rules: what is under way, what is late or due, what is planned, and then what matters most.
public enum AssistantNext {
    public enum Reason: Equatable, Sendable {
        case now, overdue, dueToday, wasPlanned(LocalDay), plannedToday, due(LocalDay), important, open
    }

    /// - Parameter rows: The open tasks. Those that wait for something, or have a later time, are left out.
    public static func order(_ rows: [TaskRow], at now: Moment) -> [(row: TaskRow, reason: Reason)] {
        let ranked = rows.enumerated().compactMap { index, row in
            reason(for: row, now).map { (row: row, reason: $0.0, score: $0.1, index: index) }
        }
        return ranked.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }.map { ($0.row, $0.reason) }
    }

    private static func reason(for row: TaskRow, _ now: Moment) -> (Reason, Int)? {
        let task = row.task
        guard task.schedule == nil, row.waitingFor.isEmpty, row.completedSubtaskCount >= row.subtaskCount else { return nil }
        let weight = task.priority.rawValue * 12
        if let block = row.nextBlock {
            return block.startDate <= now.date ? (.now, 1000) : nil
        }
        if let deadline = task.deadline {
            let isLate = if case .moment(let date) = deadline.due { date < now.date } else { deadline.day(in: now.timeZone) < now.today }
            if isLate { return (.overdue, 100 + weight) }
            if deadline.day(in: now.timeZone) == now.today { return (.dueToday, 90 + weight) }
        }
        if let day = task.plannedDay {
            if day < now.today { return (.wasPlanned(day), 60 + weight) }
            if day == now.today { return (.plannedToday, 55 + weight) }
        }
        if let day = task.deadline?.day(in: now.timeZone), day <= now.today.adding(days: 3) { return (.due(day), 40 + weight) }
        // It has a day of its own that is still to come.
        if task.plannedDay != nil { return nil }
        if let day = task.deadline?.day(in: now.timeZone) { return (.due(day), 10 + weight) }
        return (task.priority >= .high ? .important : .open, weight)
    }
}
