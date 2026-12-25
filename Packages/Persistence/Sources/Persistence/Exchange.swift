import Foundation
import Application
import GRDB

/// Export and import as readable JSON. Holds every record, also from the archive and Trash, but not the history and not
/// the proposals. Those are in `Backups`.
public extension DatabaseStore {
    /// The same data always gives the same bytes.
    nonisolated func export() async throws -> Data {
        let lines = try await pool.read { db in
            try Row.fetchAll(db, sql: "SELECT kind, id, body FROM record ORDER BY kind, id").map { row in
                // Written anew, because the stored text may have an older form.
                let id = try RecordID(row), body = try RecordBody.encode(RecordBody.decode(row["body"], id))
                return "{\"kind\":\"\(id.kind.rawValue)\",\"content\":\(body)}"
            }
        }
        return Data("""
            {"format":"\(Export.format)","version":\(Export.version),"records":[
            \(lines.joined(separator: ",\n"))
            ]}

            """.utf8)
    }

    /// Adds everything in an export, all or nothing, as one change that can be undone. Skips what is already here with
    /// the same content.
    /// - Returns: Nil if there was nothing new.
    @discardableResult
    func importRecords(from data: Data, at date: Date) async throws -> HistoryEntry? {
        let records: [Application.Record]
        do {
            records = try JSONDecoder().decode(Export.self, from: data).records
        } catch let error as StorageError {
            throw error
        } catch {
            throw StorageError.unreadableExport(record: nil)
        }
        var edits: [Edit] = []
        for record in records {
            if let present = try await self.record(record.id) {
                guard present.value == record else { throw StorageError.alreadyExists(record.id) }
            } else {
                edits.append(Edit(id: record.id, record: record, basedOn: nil))
            }
        }
        return edits.isEmpty ? nil : try apply(ChangeSet(action: "imported", edits: edits, at: date))
    }
}

private struct Export: Decodable {
    static let format = "calender-export", version = 1
    var records: [Application.Record] = []

    private enum CodingKeys: String, CodingKey { case format, version, records }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(String.self, forKey: .format) == Self.format else {
            throw StorageError.unreadableExport(record: nil)
        }
        guard try container.decode(Int.self, forKey: .version) <= Self.version else { throw StorageError.newerVersion }
        var list = try container.nestedUnkeyedContainer(forKey: .records)
        while !list.isAtEnd {
            do {
                records.append(try list.decode(Item.self).record)
            } catch {
                throw StorageError.unreadableExport(record: list.currentIndex + 1)
            }
        }
    }

    private struct Item: Decodable {
        let record: Application.Record
        private enum CodingKeys: String, CodingKey { case kind, content }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let type = try container.decode(Application.Record.Kind.self, forKey: .kind).type
            record = try container.decode(type, forKey: .content).record
        }
    }
}
