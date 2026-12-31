import XCTest

final class FoldersOfTheRunTests: XCTestCase {
    func testTheEndOfTheRunRemovesAFolderWithItsFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hats-run-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("auth.json"))
        let folders = FoldersOfTheRun()
        folders.removeAtTheEnd(folder)

        folders.removeAll()

        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}
