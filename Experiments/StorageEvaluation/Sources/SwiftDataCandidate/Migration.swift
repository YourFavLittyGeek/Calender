#if canImport(SwiftData)
import Foundation
import Domain
import EvalSupport
import SwiftData

/// Versions of the candidate that show what a choice costs. Set by `EVAL_SWIFTDATA`, a comma-separated list.
enum Variant {
    private static let chosen = Set((ProcessInfo.processInfo.environment["EVAL_SWIFTDATA"] ?? "").split(separator: ",").map(String.init))
    /// Converts old data after the schema change instead of before the old columns are removed.
    static let convertsAfterSchemaChange = chosen.contains("convert-after")
    /// Holds a file lock from reading the version to saving, which SwiftData itself does not do.
    static let usesFileLock = chosen.contains("file-lock")
    /// Finds a project's dependencies with a predicate that follows two links.
    static let usesNestedPredicate = chosen.contains("nested-predicate")
    /// Rolls back without reading the pending deletion first.
    static let rollsBackWithoutReading = chosen.contains("rollback-no-read")
    /// Never rolls back: throws the context away and starts with a new one.
    static let discardsContext = chosen.contains("discard-context")
}

enum MigrationPlan: SchemaMigrationPlan {
    /// Migration stages are static, so this cannot be passed in.
    nonisolated(unsafe) static var legacyTimeZone: TimeZone?

    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self, SchemaV3.self] }

    static var stages: [MigrationStage] {
        let after = Variant.convertsAfterSchemaChange
        return [
            // Version 2 adds the new forms next to the old ones.
            .custom(fromVersion: SchemaV1.self, toVersion: SchemaV2.self, willMigrate: nil, didMigrate: after ? convert : nil),
            // Version 3 removes the old forms. If converting them fails, the store stays at version 2 and this runs again.
            .custom(
                fromVersion: SchemaV2.self, toVersion: SchemaV3.self, willMigrate: after ? nil : convert,
                didMigrate: { _ in try Failpoint.hit("migrate-end") }
            )
        ]
    }

    /// Fills the new forms and empties the old ones in one save, so repeating it changes nothing.
    private static func convert(_ context: ModelContext) throws {
        context.autosaveEnabled = false
        for task in try context.fetch(FetchDescriptor<SchemaV2.TaskRecord>()) {
            if let json = task.deadlineJSON {
                try Failpoint.hit("migrate")
                let deadline = try Stored.decodeLegacy(Deadline.self, json, timeZone: legacyTimeZone)
                switch deadline.due {
                case .moment(let date): task.deadlineAt = date
                case .day(let day): task.deadlineDay = day.description
                }
                task.deadlineIsHard = deadline.isHard
                task.deadlineJSON = nil
            }
            guard task.exceptionsJSON != "[]" else { continue }
            for value in try Stored.decodeLegacy([RecurrenceException].self, task.exceptionsJSON, timeZone: legacyTimeZone) {
                try Failpoint.hit("migrate")
                let record = SchemaV2.OccurrenceRecord(value)
                context.insert(record)
                record.task = task
            }
            task.exceptionsJSON = "[]"
        }
        for routine in try context.fetch(FetchDescriptor<SchemaV2.RoutineRecord>()) where routine.exceptionsJSON != "[]" {
            for value in try Stored.decodeLegacy([RecurrenceException].self, routine.exceptionsJSON, timeZone: legacyTimeZone) {
                try Failpoint.hit("migrate")
                let record = SchemaV2.OccurrenceRecord(value)
                context.insert(record)
                record.routine = routine
            }
            routine.exceptionsJSON = "[]"
        }
        try context.save()
    }
}
#endif
