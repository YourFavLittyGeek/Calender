import Foundation
import Domain

/// What the four swipes of a card do, worked out from the thing on the card and not from the screen it is on.
///
/// Left gets it done, right says when. In each direction the short swipe is what is wanted most often, and the long one
/// goes further. Where nothing sensible is left for the long swipe, it does the same as the short one.
public struct SwipePlan: Equatable, Sendable {
    public enum Action: Hashable, Sendable {
        case complete, reopen, focus, archive, delete, skip, edit
        /// To this day; a booked time comes along.
        case move(LocalDay)
        case chooseDay
        /// Choose its project.
        case file
    }

    public var leftShort: Action?
    public var leftLong: Action?
    public var rightShort: Action?
    public var rightLong: Action?

    public init(left: Action?, _ leftLong: Action? = nil, right: Action?, _ rightLong: Action? = nil) {
        leftShort = left
        self.leftLong = leftLong ?? left
        rightShort = right
        self.rightLong = rightLong ?? right
    }

    /// - Parameter booking: The booked time the card stands for, if it has one.
    public static func task(_ task: TaskItem, booking: ScheduledWorkBlock?, isWaiting: Bool, at now: Moment) -> SwipePlan {
        if task.isCompleted {
            return SwipePlan(left: .reopen, right: task.isArchived ? .delete : .archive, .delete)
        }
        // What waits for something else cannot be started yet.
        let work: Action? = isWaiting ? nil : .focus
        if task.schedule != nil { return SwipePlan(left: work ?? .edit, right: .edit) }
        let day = booking.map { LocalDay(containing: $0.startDate, in: now.timeZone) } ?? task.plannedDay
        if day == nil, task.deadline == nil, task.projectID == nil, task.categoryID == nil, task.parentTaskID == nil {
            return SwipePlan(left: .complete, work, right: .move(now.today), .file)
        }
        return SwipePlan(left: .complete, work, right: .move(nextDay(from: day, startingAt: booking?.startDate, now)), .chooseDay)
    }

    /// One day of a routine or of a repeating task.
    public static func occurrence(on date: Date, isCompleted: Bool, isPaused: Bool, isTask: Bool, at now: Moment) -> SwipePlan {
        if isCompleted { return SwipePlan(left: .reopen, right: nil) }
        if isPaused { return SwipePlan(left: nil, right: nil) }
        return SwipePlan(left: .complete, isTask ? .focus : nil, right: .move(dayAfter(date, now)), .skip)
    }

    /// An event of this app. There is nothing to complete: it is changed or moved.
    public static func event(_ block: ScheduledWorkBlock, at now: Moment) -> SwipePlan {
        SwipePlan(left: .edit, .delete, right: .move(dayAfter(block.startDate, now)), .chooseDay)
    }

    /// Today for what is not on today, and tomorrow for what is, or whose time today has passed.
    private static func nextDay(from day: LocalDay?, startingAt start: Date?, _ now: Moment) -> LocalDay {
        let isPast = start.map { start in
            let time = LocalDateTime(start, in: now.timeZone)
            // Midnight: it is there all day.
            return time.date(in: now.timeZone) != time.day.start(in: now.timeZone)
                && time.on(now.today).date(in: now.timeZone) <= now.date
        } ?? false
        return day == now.today || isPast ? now.today.adding(days: 1) : now.today
    }

    /// The day after it, or after today if that has passed.
    private static func dayAfter(_ date: Date, _ now: Moment) -> LocalDay {
        max(LocalDay(containing: date, in: now.timeZone), now.today).adding(days: 1)
    }
}
