import XCTest
@testable import Hats

final class JournalFileTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var url: URL { folder.appendingPathComponent("operations.log") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hats-journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func write(_ data: Data) throws {
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    }

    private func getPermissions() throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func assertOnlyTheJournalIsLeft(line: UInt = #line) throws {
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["operations.log"], line: line)
    }

    private let earlier = """
        t activate.done target=anna@ex.com
        t identity.fromToken tokenAccount=11111111-2222-3333-4444-555555555555 tokenOrg=Some Org tokenSays=anna@ex.com

        t gateway.started port=8787

        """

    func testTheEarlierJournalIsHiddenAndKeepsEveryLine() throws {
        try write(Data(earlier.utf8))

        try JournalFile(url).hideWhatWasWritten()

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), """
            t activate.done target=a…@ex.com
            t identity.fromToken tokenAccount=11111111 tokenOrg=hidden tokenSays=a…@ex.com

            t gateway.started port=8787

            """)
        XCTAssertEqual(try getPermissions(), 0o600)
        try assertOnlyTheJournalIsLeft()
    }

    func testBytesThatAreNotTextDoNotStopTheHiding() throws {
        try write(Data([0xFF, 0x0A]) + Data("a anna@ex.com ".utf8) + Data([0xFE, 0x0A]))

        try JournalFile(url).hideWhatWasWritten()

        let hidden = try Data(contentsOf: url)
        XCTAssertEqual(hidden.prefix(2), Data([0xFF, 0x0A]), "a line without an address keeps its bytes")
        XCTAssertEqual(String(decoding: hidden.dropFirst(2), as: UTF8.self), "a a…@ex.com \u{FFFD}\n")
    }

    func testACopyThatReadsBackDifferentLeavesTheEarlierJournal() throws {
        try write(Data(earlier.utf8))
        var file = PrivateFile(url: url)
        file.readBack = { try Data(contentsOf: $0).dropLast() }

        XCTAssertThrowsError(try JournalFile(file).hideWhatWasWritten())

        XCTAssertEqual(try Data(contentsOf: url), Data(earlier.utf8))
        try assertOnlyTheJournalIsLeft()
        try JournalFile(url).hideWhatWasWritten()
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("anna"), "the next start tries again")
    }

    func testALineThatArrivesDuringTheHidingIsNotLost() throws {
        try write(Data(earlier.utf8))
        var file = PrivateFile(url: url)
        file.readBack = { [url] in
            try PrivateFile(url: url).append(Data("late\n".utf8))
            return try Data(contentsOf: $0)
        }

        XCTAssertThrowsError(try JournalFile(file).hideWhatWasWritten())

        XCTAssertEqual(try Data(contentsOf: url), Data((earlier + "late\n").utf8))
        try assertOnlyTheJournalIsLeft()
    }

    func testAJournalWithNothingToHideIsOnlyClosedToOthers() throws {
        try write(Data("t gateway.started port=8787\n".utf8))
        var file = PrivateFile(url: url)
        file.readBack = { _ in throw PrivateFileError.readBackDiffered }

        try JournalFile(file).hideWhatWasWritten()

        XCTAssertEqual(try getPermissions(), 0o600)
    }

    func testAMissingJournalIsNotCreatedByTheHiding() throws {
        try JournalFile(url).hideWhatWasWritten()

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testANewJournalIsOnlyForItsOwner() throws {
        JournalFile(url).append(Data("one\n".utf8))
        JournalFile(url).append(Data("two\n".utf8))

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "one\ntwo\n")
        XCTAssertEqual(try getPermissions(), 0o600)
    }

    func testALineClosesAnOpenJournalToOthers() throws {
        try write(Data("one\n".utf8))

        JournalFile(url).append(Data("two\n".utf8))

        XCTAssertEqual(try getPermissions(), 0o600)
    }

    func testAShortenedJournalKeepsItsLastLinesOnlyForItsOwner() throws {
        let lines = (0..<1000).map { "\($0) " + String(repeating: "x", count: 300) }
        try write(Data((lines.joined(separator: "\n") + "\n").utf8))

        JournalFile(url).append(Data("last\n".utf8))

        XCTAssertEqual(
            try String(contentsOf: url, encoding: .utf8),
            (lines.suffix(500) + ["last"]).joined(separator: "\n") + "\n"
        )
        XCTAssertEqual(try getPermissions(), 0o600)
        try assertOnlyTheJournalIsLeft()
    }

    func testTheAppHidesTheEarlierJournalAfterItKnowsItIsTheOnlyCopy() throws {
        let main = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/main.swift")
        let text = try String(contentsOf: main, encoding: .utf8)
        let claim = try XCTUnwrap(text.range(of: "RunningCopy.claimOrQuit()"))
        let hiding = try XCTUnwrap(text.range(of: "\nJournal.hideWhatWasWritten()"))
        let app = try XCTUnwrap(text.range(of: "= AppDelegate()"))

        XCTAssertLessThan(claim.lowerBound, hiding.lowerBound)
        XCTAssertLessThan(hiding.lowerBound, app.lowerBound)
    }
}
