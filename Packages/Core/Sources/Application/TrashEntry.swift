import Foundation
import Domain

/// One deletion. What was deleted together is shown, restored and finally removed together.
public struct TrashEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    /// What the user deleted. `members` also holds what went with it.
    public internal(set) var roots: Set<RecordID>
    public internal(set) var members: Set<RecordID>
    public let deletedAt: Date
    /// Nil keeps it until the user restores it.
    public internal(set) var keepUntil: Date?

    init(roots: Set<RecordID>, members: Set<RecordID>, deletedAt: Date, keepDays: Int?) {
        id = UUID()
        self.roots = roots
        self.members = members
        self.deletedAt = deletedAt
        keepUntil = Self.end(deletedAt, keepDays)
    }

    static func end(_ date: Date, _ days: Int?) -> Date? { days.map { date + Double(max(0, $0)) * 86_400 } }
}

extension TrashEntry: Storable {
    public static let kind = Record.Kind.trashEntry
    public var record: Record { .trashEntry(self) }
    public init?(_ record: Record) { guard case .trashEntry(let value) = record else { return nil }; self = value }
}

extension FocusSession: Storable {
    public static let kind = Record.Kind.focusSession
    public var record: Record { .focusSession(self) }
    public init?(_ record: Record) { guard case .focusSession(let value) = record else { return nil }; self = value }
}
