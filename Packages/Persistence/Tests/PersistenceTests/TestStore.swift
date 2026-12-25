import Foundation
import XCTest
import Application
import Persistence

/// Tests from Core run on the real database here.
func makeTestStore() -> any PlanningRepository { try! DatabaseStore(directory: makeTestDirectory()) }

/// A new, empty folder. The system removes it some time after the tests.
func makeTestDirectory() -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("persistence-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}
