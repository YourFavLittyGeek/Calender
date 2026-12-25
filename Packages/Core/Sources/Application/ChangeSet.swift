import Foundation
import Domain

/// Grows with every change in the store, so no two states of a record ever share a number, even after it was removed and
/// created again.
public struct Version: Hashable, Comparable, Codable, Sendable {
    public let number: Int

    public init(_ number: Int) { self.number = number }

    public static func < (lhs: Version, rhs: Version) -> Bool { lhs.number < rhs.number }
}

/// A value together with the version it was read at. Pass the version back when changing it.
public struct Versioned<Value: Equatable & Sendable>: Equatable, Sendable {
    public var value: Value
    public let version: Version

    public init(_ value: Value, _ version: Version) {
        self.value = value
        self.version = version
    }
}

/// One record in a `ChangeSet`.
public struct Edit: Equatable, Sendable {
    public let id: RecordID
    /// Nil removes the record.
    public let record: Record?
    /// The version the change is based on. Nil means that the record must not exist yet.
    public let basedOn: Version?

    public init(id: RecordID, record: Record?, basedOn: Version?) {
        self.id = id
        self.record = record
        self.basedOn = basedOn
    }

    public static func create(_ value: some Storable) -> Edit {
        Edit(id: value.recordID, record: value.record, basedOn: nil)
    }

    public static func update<Value: Storable>(_ value: Versioned<Value>) -> Edit {
        Edit(id: value.value.recordID, record: value.value.record, basedOn: value.version)
    }

    /// Takes the record out of the store. Things with a Trash get `deletedAt` instead, with `update`.
    public static func remove<Value: Storable>(_ value: Versioned<Value>) -> Edit {
        Edit(id: value.value.recordID, record: nil, basedOn: value.version)
    }
}

/// Changes that happen together or not at all. The only way to write, for the user, rules and the assistant alike.
public struct ChangeSet: Identifiable, Equatable, Sendable {
    /// Applying the same change set twice is refused, so a double tap does nothing.
    public let id: UUID
    /// Machine-readable, such as "taskCompleted". The interface turns it into text.
    public let action: String
    /// Details that the values before and after do not show, such as the effect of a correction on a streak.
    public let summary: String?
    public let edits: [Edit]
    public let actor: ActivityActor
    public let date: Date

    public init(
        id: UUID = UUID(), action: String, summary: String? = nil, edits: [Edit],
        by actor: ActivityActor = .user, at date: Date
    ) {
        self.id = id
        self.action = action
        self.summary = summary
        self.edits = edits
        self.actor = actor
        self.date = date
    }

    /// Saves an item together with the entry that describes its correction.
    public init(_ entry: ActivityLogEntry, edits: [Edit]) {
        self.init(
            id: entry.id, action: entry.action, summary: entry.summary, edits: edits, by: entry.actor, at: entry.timestamp
        )
    }
}

// MARK: - History

/// What a change set did to one record.
public struct RecordChange: Equatable, Sendable {
    public let id: RecordID
    /// Nil if the record was created, or if `isErased`.
    public internal(set) var before: Record?
    /// Nil if the record was removed, or if `isErased`.
    public internal(set) var after: Record?
    /// True once the record was deleted permanently. Its values are then gone from the history as well.
    public internal(set) var isErased = false
    /// Which state the record was in, and is in now. A state is named after the change set that first led to it, and nil
    /// means that the record did not exist yet. Undoing returns to the earlier state, so several steps can be undone.
    public let stateBefore: UUID?
    public let stateAfter: UUID?

    public init(
        id: RecordID, before: Record?, after: Record?, stateBefore: UUID?, stateAfter: UUID?, isErased: Bool = false
    ) {
        self.id = id
        self.before = before
        self.after = after
        self.stateBefore = stateBefore
        self.stateAfter = stateAfter
        self.isErased = isErased
    }
}

/// One row of the activity history. Undoing adds a row and never removes one.
public struct HistoryEntry: Identifiable, Equatable, Sendable {
    /// The ID of the change set.
    public let id: UUID
    public let version: Version
    public let action: String
    public private(set) var summary: String?
    public private(set) var changes: [RecordChange]
    public let actor: ActivityActor
    public let date: Date
    /// The entry that this one undid.
    public let undoes: UUID?

    public init(_ changeSet: ChangeSet, version: Version, changes: [RecordChange], undoes: UUID? = nil) {
        id = changeSet.id
        self.version = version
        action = changeSet.action
        summary = changeSet.summary
        self.changes = changes
        actor = changeSet.actor
        date = changeSet.date
        self.undoes = undoes
    }

    /// Forgets the values of permanently deleted records, and the summary, which may name them.
    public func erasing(_ ids: Set<RecordID>) -> HistoryEntry {
        guard changes.contains(where: { ids.contains($0.id) }) else { return self }
        var entry = self
        entry.summary = nil
        for index in entry.changes.indices where ids.contains(entry.changes[index].id) {
            entry.changes[index].before = nil
            entry.changes[index].after = nil
            entry.changes[index].isErased = true
        }
        return entry
    }
}

public enum UndoState: Equatable, Sendable {
    case available
    /// Something in it is no longer as this entry left it: it was changed later, or the entry was undone.
    case changedSince
    /// Something in it was deleted permanently.
    case erased
}

// MARK: - Proposals

/// A change that waits for the user's approval. Nothing in it has happened.
public struct Proposal: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case waiting
        case approved(historyEntry: UUID)
        case declined
    }

    public let id: UUID
    public let action: String
    public let edits: [Edit]
    /// Shown to the user.
    public let reason: String
    /// Who proposes it: a rule or the assistant.
    public let origin: ActivityActor
    public let createdAt: Date
    public let expiresAt: Date?
    public var state: State

    public init(
        id: UUID = UUID(), action: String, edits: [Edit], reason: String, origin: ActivityActor,
        createdAt: Date, expiresAt: Date? = nil
    ) {
        self.id = id
        self.action = action
        self.edits = edits
        self.reason = reason
        self.origin = origin
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        state = .waiting
    }

    /// The part of the proposal that the user approved.
    public func approvedChanges(_ ids: Set<RecordID>, at date: Date) throws -> ChangeSet {
        guard state == .waiting else { throw StoreError.proposalAlreadyDecided(id) }
        if let expiresAt, date >= expiresAt { throw StoreError.proposalExpired(id) }
        if let unknown = ids.first(where: { id in !edits.contains { $0.id == id } }) { throw StoreError.notInProposal(unknown) }
        // The proposal's ID, so that it cannot be applied twice.
        return ChangeSet(
            id: id, action: action, summary: reason, edits: edits.filter { ids.contains($0.id) },
            by: origin == .automation ? .automation : .aiApproved, at: date
        )
    }
}
