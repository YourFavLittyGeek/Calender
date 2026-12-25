import Foundation

/// Time set aside for concentrated work, with pauses. Knows nothing about a timer: everything follows from the times at
/// which something happened, so it stays right while the app is closed.
public struct FocusSession: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var taskID: UUID?
    /// How long to focus, without pauses.
    public private(set) var plannedDuration: TimeInterval
    /// The finished stretches between pauses.
    public private(set) var stretches: [DateInterval]
    /// When the present stretch began. Nil while paused, and once finished.
    public private(set) var runningSince: Date?
    public private(set) var finishedAt: Date?
    public let startedAt: Date

    public init(id: UUID = UUID(), taskID: UUID? = nil, plannedDuration: TimeInterval, startingAt date: Date) throws {
        self.id = id
        self.taskID = taskID
        self.plannedDuration = plannedDuration
        stretches = []
        runningSince = date
        startedAt = date
        try validate()
    }

    public var isPaused: Bool { runningSince == nil && finishedAt == nil }
    public var isActive: Bool { finishedAt == nil }

    /// Focused time up to `date`, without pauses.
    public func focused(at date: Date) -> TimeInterval {
        stretches.reduce(0) { $0 + $1.duration } + (runningSince.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    /// Never below zero. Working longer than planned is allowed and counted in `focused`.
    public func remaining(at date: Date) -> TimeInterval { max(0, plannedDuration - focused(at: date)) }

    /// When the planned time is over if nothing else happens. Nil while paused. For the countdown and the notification.
    public var endsAt: Date? {
        runningSince.map { $0 + (plannedDuration - stretches.reduce(0) { $0 + $1.duration }) }
    }

    public mutating func pause(at date: Date) throws {
        guard isActive, let start = runningSince else { throw DomainError.focusNotRunning(id: id) }
        try closeStretch(from: start, to: date)
    }

    public mutating func resume(at date: Date) throws {
        guard isPaused else { throw DomainError.focusNotPaused(id: id) }
        try checkOrder(date)
        runningSince = date
    }

    public mutating func extend(by duration: TimeInterval) throws {
        guard isActive else { throw DomainError.focusFinished(id: id) }
        guard duration > 0, duration.isFinite else { throw DomainError.invalidDuration(duration) }
        plannedDuration += duration
    }

    public mutating func finish(at date: Date) throws {
        guard isActive else { throw DomainError.focusFinished(id: id) }
        if let start = runningSince { try closeStretch(from: start, to: date) } else { try checkOrder(date) }
        finishedAt = date
    }

    public func validate() throws {
        guard plannedDuration > 0, plannedDuration.isFinite else { throw DomainError.invalidDuration(plannedDuration) }
        // Everything in order, and either running or finished or neither.
        let times = [startedAt] + stretches.flatMap { [$0.start, $0.end] } + [runningSince, finishedAt].compactMap { $0 }
        for (earlier, later) in zip(times, times.dropFirst()) where !(earlier <= later) {
            throw DomainError.invalidDateRange(start: earlier, end: later)
        }
        if runningSince != nil, finishedAt != nil { throw DomainError.focusFinished(id: id) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        taskID = try container.decodeIfPresent(UUID.self, forKey: .taskID)
        plannedDuration = try container.decode(TimeInterval.self, forKey: .plannedDuration)
        stretches = try container.decode([DateInterval].self, forKey: .stretches)
        runningSince = try container.decodeIfPresent(Date.self, forKey: .runningSince)
        finishedAt = try container.decodeIfPresent(Date.self, forKey: .finishedAt)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        try validate()
    }

    private mutating func closeStretch(from start: Date, to end: Date) throws {
        try checkOrder(end)
        stretches.append(DateInterval(start: start, end: end))
        runningSince = nil
    }

    private func checkOrder(_ date: Date) throws {
        let last = runningSince ?? stretches.last?.end ?? startedAt
        guard date >= last else { throw DomainError.invalidDateRange(start: last, end: date) }
    }
}
