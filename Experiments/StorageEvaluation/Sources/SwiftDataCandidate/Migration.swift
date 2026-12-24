#if canImport(SwiftData)
import Foundation
import Domain
import EvalSupport
import SwiftData

enum MigrationPlan: SchemaMigrationPlan {
    /// Migration stages are static, so this cannot be passed in.
    nonisolated(unsafe) static var legacyTimeZone: TimeZone?

    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self, SchemaV3.self] }
    static var stages: [MigrationStage] { [fillNewForms, removeOldForms] }

    /// Version 2 adds the new forms next to the old ones and fills them.
    static let fillNewForms = MigrationStage.custom(
        fromVersion: SchemaV1.self, toVersion: SchemaV2.self, willMigrate: nil,
        didMigrate: { context in
            for task in try context.fetch(FetchDescriptor<SchemaV2.TaskRecord>()) {
                if let json = task.deadlineJSON {
                    try Failpoint.hit("migrate")
                    let deadline = try Stored.decodeLegacy(Deadline.self, json, timeZone: legacyTimeZone)
                    switch deadline.due {
                    case .moment(let date): task.deadlineAt = date
                    case .day(let day): task.deadlineDay = day.description
                    }
                    task.deadlineIsHard = deadline.isHard
                }
                guard task.exceptionsJSON != "[]" else { continue }
                for value in try Stored.decodeLegacy([RecurrenceException].self, task.exceptionsJSON, timeZone: legacyTimeZone) {
                    try Failpoint.hit("migrate")
                    let record = SchemaV2.OccurrenceRecord(value)
                    context.insert(record)
                    record.task = task
                }
            }
            for routine in try context.fetch(FetchDescriptor<SchemaV2.RoutineRecord>()) where routine.exceptionsJSON != "[]" {
                for value in try Stored.decodeLegacy([RecurrenceException].self, routine.exceptionsJSON, timeZone: legacyTimeZone) {
                    try Failpoint.hit("migrate")
                    let record = SchemaV2.OccurrenceRecord(value)
                    context.insert(record)
                    record.routine = routine
                }
            }
            try context.save()
        }
    )

    /// Version 3 removes the old forms.
    static let removeOldForms = MigrationStage.custom(
        fromVersion: SchemaV2.self, toVersion: SchemaV3.self, willMigrate: nil,
        didMigrate: { _ in try Failpoint.hit("migrate-end") }
    )
}
#endif
