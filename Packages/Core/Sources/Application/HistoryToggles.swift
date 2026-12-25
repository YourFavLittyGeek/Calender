import Foundation

/// What undoing or redoing each entry of a history list would do.
///
/// An entry can be undone, that undo undone (a redo), and so on. Only the last entry of such a chain can still be
/// undone, and only the length of the chain tells whether the change is in effect.
public struct HistoryToggles: Sendable {
    public struct Toggle: Equatable, Sendable {
        /// The entry to undo: the last one of the chain.
        public let target: HistoryEntry
        /// Whether what the entry did is taken back right now.
        public let isUndone: Bool
        /// Whether undoing `target` brings the original change back, rather than taking it back.
        public let isRedo: Bool

        public init(target: HistoryEntry, isUndone: Bool, isRedo: Bool) {
            self.target = target
            self.isUndone = isUndone
            self.isRedo = isRedo
        }
    }

    private let byID: [UUID: HistoryEntry]
    private let undoing: [UUID: HistoryEntry]

    /// - Parameter entries: The newest entries, newest first, without gaps.
    public init(_ entries: [HistoryEntry]) {
        byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        undoing = Dictionary(
            entries.compactMap { entry in entry.undoes.map { ($0, entry) } }, uniquingKeysWith: { newest, _ in newest }
        )
    }

    public func toggle(for entry: HistoryEntry) -> Toggle {
        var target = entry
        var after = 0
        while let next = undoing[target.id] { (target, after) = (next, after + 1) }
        let isUndone = !after.isMultiple(of: 2)
        return Toggle(target: target, isUndone: isUndone, isRedo: isUndone != isUndo(entry))
    }

    /// Whether the entry took its original change back. False for the original and for a redo.
    public func isUndo(_ entry: HistoryEntry) -> Bool {
        var before = 0
        var undone = entry.undoes
        while let id = undone { (undone, before) = (byID[id]?.undoes, before + 1) }
        return !before.isMultiple(of: 2)
    }
}
