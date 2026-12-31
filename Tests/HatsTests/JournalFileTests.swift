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

    private func createJournal(_ file: PrivateFile? = nil, hats: [Account] = []) -> JournalFile {
        JournalFile(file: file ?? PrivateFile(url: url), getHats: { JournalHats(hats) })
    }

    private func getInode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int
    }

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

        try createJournal().hideWhatWasWritten()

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

        try createJournal().hideWhatWasWritten()

        let hidden = try Data(contentsOf: url)
        XCTAssertEqual(hidden.prefix(2), Data([0xFF, 0x0A]), "a line without an address keeps its bytes")
        XCTAssertEqual(String(decoding: hidden.dropFirst(2), as: UTF8.self), "a a…@ex.com \u{FFFD}\n")
    }

    func testACopyThatReadsBackDifferentLeavesTheEarlierJournal() throws {
        try write(Data(earlier.utf8))
        var file = PrivateFile(url: url)
        file.readBack = { try Data(contentsOf: $0).dropLast() }

        XCTAssertThrowsError(try createJournal(file).hideWhatWasWritten())

        XCTAssertEqual(try Data(contentsOf: url), Data(earlier.utf8))
        try assertOnlyTheJournalIsLeft()
        try createJournal().hideWhatWasWritten()
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("anna"), "the next start tries again")
    }

    func testALineThatArrivesDuringTheHidingIsNotLost() throws {
        try write(Data(earlier.utf8))
        var file = PrivateFile(url: url)
        file.readBack = { [url] in
            try PrivateFile(url: url).append(Data("late\n".utf8))
            return try Data(contentsOf: $0)
        }

        XCTAssertThrowsError(try createJournal(file).hideWhatWasWritten())

        XCTAssertEqual(try Data(contentsOf: url), Data((earlier + "late\n").utf8))
        try assertOnlyTheJournalIsLeft()
    }

    func testAJournalWithNothingToHideIsOnlyClosedToOthers() throws {
        try write(Data("t gateway.started port=8787\n".utf8))
        var file = PrivateFile(url: url)
        file.readBack = { _ in throw PrivateFileError.readBackDiffered }

        try createJournal(file).hideWhatWasWritten()

        XCTAssertEqual(try getPermissions(), 0o600)
    }

    func testAMissingJournalIsNotCreatedByTheHiding() throws {
        try createJournal().hideWhatWasWritten()

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testANewJournalIsOnlyForItsOwner() throws {
        createJournal().append(Data("one\n".utf8))
        createJournal().append(Data("two\n".utf8))

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "one\ntwo\n")
        XCTAssertEqual(try getPermissions(), 0o600)
    }

    func testALineClosesAnOpenJournalToOthers() throws {
        try write(Data("one\n".utf8))

        createJournal().append(Data("two\n".utf8))

        XCTAssertEqual(try getPermissions(), 0o600)
    }

    func testAShortenedJournalKeepsItsLastLinesOnlyForItsOwner() throws {
        let lines = (0..<3000).map { "\($0) " + String(repeating: "x", count: 100) }
        try write(Data((lines.joined(separator: "\n") + "\n").utf8))

        createJournal().append(Data("last\n".utf8))

        XCTAssertEqual(
            try String(contentsOf: url, encoding: .utf8),
            (lines.suffix(500) + ["last"]).joined(separator: "\n") + "\n"
        )
        XCTAssertEqual(try getPermissions(), 0o600)
        try assertOnlyTheJournalIsLeft()
    }

    func testAShortenedJournalOfLongLinesHasRoomForTheNextOnes() throws {
        let lines = (0..<400).map { "\($0) " + String(repeating: "x", count: 1000) }
        try write(Data((lines.joined(separator: "\n") + "\n").utf8))

        createJournal().append(Data("one\n".utf8))
        let shortened = try getInode(url)
        createJournal().append(Data("two\n".utf8))

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertLessThanOrEqual(text.utf8.count, JournalFile.longest / 2 + 8)
        XCTAssertTrue(text.hasSuffix(lines[399] + "\none\ntwo\n"))
        XCTAssertEqual(try getInode(url), shortened, "the second line does not shorten the journal again")
    }

    func testAShortenedJournalHidesTheLinesOfAnEarlierVersion() throws {
        let filler = Array(repeating: String(repeating: "x", count: 1000), count: 300)
        try write(Data((filler + ["t activate.done target=anna@ex.com", ""]).joined(separator: "\n").utf8))

        createJournal().append(Data("last\n".utf8))

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.hasSuffix("\nt activate.done target=a…@ex.com\nlast\n"), String(text.suffix(80)))
    }

    func testAShortenedJournalSkipsOnlyTheLineThatDoesNotFit() throws {
        let small = (0..<50).map { "\($0) " + String(repeating: "x", count: 100) }
        let huge = String(repeating: "y", count: JournalFile.longest)
        try write(Data((small + [huge, "after"]).joined(separator: "\n").utf8 + [0x0A]))

        createJournal().append(Data("last\n".utf8))

        XCTAssertEqual(
            try String(contentsOf: url, encoding: .utf8),
            (small + ["after", "last"]).joined(separator: "\n") + "\n"
        )
    }

    func testALineAfterATornOneKeepsItsOwnLine() throws {
        for torn in ["t identity.fromToken tokenOrg=Some Org", "t gateway.sta"] {
            try write(Data("t a.b\n\(torn)".utf8))

            try createJournal().hideWhatWasWritten()
            createJournal().append(Data("t gateway.started port=1\n".utf8))
            try createJournal().hideWhatWasWritten()

            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertTrue(text.hasSuffix("\nt gateway.started port=1\n"), text)
            XCTAssertEqual(text.filter { $0 == "\n" }.count, 3)
        }
    }

    func testANumberStandsOnlyBesideTheWholeAddressOfAHat() {
        let bob = Account(id: "BBBBBBBB-1", email: "bob@ex.com", browser: nil)
        let anna = Account(id: "AAAAAAAA-1", email: "anna=bob@ex.com", browser: nil)
        let both = JournalHats([bob, anna])
        for line in [
            "t a.b target=anna=bob@ex.com",
            "t a.b reason=no anna=bob@ex.com",
            "t a.b target=anna bob@ex.com",
            "t a.b heldBy=anna@ex.com, bob@ex.com",
            "t a.b reason=x:bob@ex.com",
            "t a.b reason=bob@ex.com.ua",
        ] {
            XCTAssertEqual(JournalHats([bob]).getNumbered(line), line)
        }

        XCTAssertEqual(
            both.getNumbered("t a.b reason=no anna=bob@ex.com target=anna=bob@ex.com"),
            "t a.b reason=no anna=bob@ex.com (hat AAAAAAAA) target=anna=bob@ex.com (hat AAAAAAAA)"
        )
        XCTAssertEqual(
            both.getNumbered("t a.b reason=<Bob@ex.com> is 'bob@ex.com' target=bob@ex.com z=1"),
            "t a.b reason=<Bob@ex.com (hat BBBBBBBB)> is 'bob@ex.com (hat BBBBBBBB)' target=bob@ex.com (hat BBBBBBBB) z=1"
        )
    }

    func testAnEarlierLineGetsTheNumberOfTheOnlyHatWithItsAddress() throws {
        try write(Data("""
            t a.b target=Anna@ex.com reason=joanna@ex.com is not anna@ex.com, nor anna@ex.com.ua
            t a.b target=both@ex.com wearing=gone@ex.com

            """.utf8))
        let hats = [("AAAAAAAA-1", "anna@ex.com"), ("BBBBBBBB-1", "both@ex.com"), ("CCCCCCCC-1", "both@ex.com")]
            .map { Account(id: $0.0, email: $0.1, browser: nil) }

        for _ in 0..<2 { try createJournal(hats: hats).hideWhatWasWritten() }

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), """
            t a.b target=A…@ex.com (hat AAAAAAAA) reason=j…@ex.com is not a…@ex.com (hat AAAAAAAA), nor a…@ex.com.ua
            t a.b target=b…@ex.com wearing=g…@ex.com

            """)
    }

    func testTheHatsAreReadFromTheirFile() throws {
        let index = folder.appendingPathComponent("accounts.json")
        XCTAssertEqual(JournalHats.load(from: index).getNumbered("anna@ex.com"), "anna@ex.com")
        try AccountsFile(keychain: FakeKeychain([:]).world(), location: index).save(AccountsFile.Contents(
            accounts: [Account(id: "AAAAAAAA-1", email: "anna@ex.com", browser: nil)],
            activeID: nil,
            codexActiveID: nil
        ))

        XCTAssertEqual(JournalHats.load(from: index).getNumbered("anna@ex.com"), "anna@ex.com (hat AAAAAAAA)")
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
        let closing = try XCTUnwrap(text.range(of: "\nAccountsFile.closeToOthers()"))
        let app = try XCTUnwrap(text.range(of: "= AppDelegate()"))

        XCTAssertLessThan(claim.lowerBound, hiding.lowerBound)
        XCTAssertLessThan(hiding.lowerBound, closing.lowerBound)
        XCTAssertLessThan(closing.lowerBound, app.lowerBound)
    }
}
