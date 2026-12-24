import Foundation

/// Checks shared by the domain types' `validate()` methods. Stored properties are mutable, so callers must
/// validate again before saving an edited value.
enum Validation {
    static func title(_ text: String) throws {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw DomainError.emptyTitle }
    }

    static func duration(_ duration: TimeInterval?) throws {
        if let duration, !(duration > 0 && duration.isFinite) { throw DomainError.invalidDuration(duration) }
    }
}
