import Foundation
import XCTest
@testable import Persistence

final class FolderContentsTests: XCTestCase {
    private func folder(with names: [String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in names { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
        return folder
    }

    func testEverythingIsRemovedAndTheFolderStays() throws {
        let folder = try folder(with: ["a", "b", ".hidden"])
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertTrue(FolderContents.remove(in: folder))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testAFileThatCannotBeRemovedIsReportedAndTheOthersStillGo() throws {
        let folder = try folder(with: ["a", "stuck", "z"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let removed = FolderContents.remove(in: folder) { file in
            if file.lastPathComponent == "stuck" { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at: file)
        }
        XCTAssertFalse(removed)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["stuck"])
    }

    func testAMissingFolderHasNothingLeft() {
        XCTAssertTrue(FolderContents.remove(in: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
    }
}
