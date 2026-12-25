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

extension TrashEntry: Codable {
    private enum CodingKeys: String, CodingKey { case id, roots, members, deletedAt, keepUntil }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        roots = try container.decode(Set<RecordID>.self, forKey: .roots)
        members = try container.decode(Set<RecordID>.self, forKey: .members)
        deletedAt = try container.decode(Date.self, forKey: .deletedAt)
        keepUntil = try container.decodeIfPresent(Date.self, forKey: .keepUntil)
    }

    /// In a fixed order, so that two exports of the same data are identical.
    public func encode(to encoder: Encoder) throws {
        func sorted(_ ids: Set<RecordID>) -> [RecordID] {
            ids.sorted { ($0.kind.rawValue, $0.id.uuidString) < ($1.kind.rawValue, $1.id.uuidString) }
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(sorted(roots), forKey: .roots)
        try container.encode(sorted(members), forKey: .members)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encodeIfPresent(keepUntil, forKey: .keepUntil)
    }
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
