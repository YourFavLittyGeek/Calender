import Foundation

/// Checks shared by the domain types' `validate()` methods. Stored properties are mutable, so callers must
/// validate again before saving an edited value.
///
/// `validate()` holds the rules that all data obeys, so initializers and decoding use it. `validateForSaving()` adds rules
/// that data written by earlier versions may break. That data still loads, and must be corrected before it is saved.
enum Validation {
    static func title(_ text: String) throws {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw DomainError.emptyTitle }
    }

    /// Only checked before saving, because older data may hold anything.
    static func color(_ hex: String) throws {
        let digits = hex.utf8.dropFirst()
        guard hex.hasPrefix("#"), digits.count == 6, digits.allSatisfy({ Character(UnicodeScalar($0)).isHexDigit }) else {
            throw DomainError.invalidColor(hex)
        }
    }

    /// Tags are stored canonical, so equality, filtering and the tag index never disagree about case or spelling.
    static func tags(_ tags: [String]) throws {
        guard tags.count <= TaskItem.maximumTags else { throw DomainError.invalidTag(tags[TaskItem.maximumTags]) }
        for tag in tags where TaskItem.normalizedTag(tag) != tag { throw DomainError.invalidTag(tag) }
        if Set(tags).count != tags.count { throw DomainError.invalidTag(tags.first { tag in tags.filter { $0 == tag }.count > 1 } ?? "") }
    }

    static func duration(_ duration: TimeInterval?) throws {
        if let duration, !(duration > 0 && duration.isFinite) { throw DomainError.invalidDuration(duration) }
    }
}
