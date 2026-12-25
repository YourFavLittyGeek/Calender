import Foundation
import Application

public enum StorageError: Error, Equatable, Sendable {
    /// A newer version of the app wrote this database, backup or export. It is left as it is.
    case newerVersion
    /// The file is there but is damaged or not one of this app. It is left as it is.
    case damagedDatabase
    /// Another part of the app kept the database busy while it was being opened.
    case openingTimedOut
    case unreadableRecord(RecordID)
    /// Not an export of this app, or the record with this number in it, counted from 1, cannot be read. Nothing was
    /// imported.
    case unreadableExport(record: Int?)
    /// Something with this ID is already here, with other content. Nothing was imported.
    case alreadyExists(RecordID)
}
