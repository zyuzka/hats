import XCTest
@testable import Hats

final class PrivateFileTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var url: URL { folder.appendingPathComponent("operations.log") }
    private let files = FileManager.default

    override func setUpWithError() throws {
        folder = files.temporaryDirectory.appendingPathComponent("hats-private-file-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? files.removeItem(at: folder) }

    private func getPermissions(_ url: URL) throws -> Int? {
        try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func create(_ name: String, _ text: String = "x", age: TimeInterval = 0) throws -> URL {
        let made = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: made)
        try files.setAttributes(
            [.posixPermissions: 0o644, .modificationDate: Date().addingTimeInterval(-age)],
            ofItemAtPath: made.path
        )

        return made
    }

    func testAnotherUnfinishedCopyIsNeitherUsedNorRemoved() throws {
        let theirs = [
            try create("operations.log.new"),
            try create("operations.log.\(UUID().uuidString).new"),
        ]
        var file = PrivateFile(url: url)
        var ours: Set<String> = []
        file.readBack = {
            ours.insert($0.lastPathComponent)
            return try Data(contentsOf: $0)
        }

        try file.replace(with: Data("one".utf8), onlyOver: nil)
        try file.replace(with: Data("two".utf8), onlyOver: nil)

        XCTAssertEqual(ours.count, 2, "every replacement has a name of its own")
        for other in theirs { XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "x") }
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path).count, 3)
    }

    func testOnlyOurUnfinishedCopyOlderThanADayIsRemoved() throws {
        let day: TimeInterval = 24 * 3600
        let old = try create("operations.log.\(UUID().uuidString).new", age: day + 60)
        let kept = [
            try create("operations.log.\(UUID().uuidString).new", age: day - 600),
            try create("operations.log.mine.new", age: day + 60),
            try create("accounts.json.\(UUID().uuidString).new", age: day + 60),
        ]

        try PrivateFile(url: url).replace(with: Data("one".utf8), onlyOver: nil)

        XCTAssertFalse(files.fileExists(atPath: old.path))
        for other in kept { XCTAssertTrue(files.fileExists(atPath: other.path), other.lastPathComponent) }
    }

    func testALinkStaysAndItsRealFileIsReplaced() throws {
        let elsewhere = folder.appendingPathComponent("elsewhere")
        try files.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let real = try create("elsewhere/real.log", "earlier")
        let middle = folder.appendingPathComponent("middle")
        try files.createSymbolicLink(atPath: middle.path, withDestinationPath: "elsewhere/real.log")
        try files.createSymbolicLink(atPath: url.path, withDestinationPath: middle.path)
        let file = PrivateFile(url: url)

        XCTAssertEqual(try file.read(), Data("earlier".utf8))
        XCTAssertEqual(file.size, 7)
        try file.replace(with: Data("new".utf8), onlyOver: Data("earlier".utf8))
        try file.append(Data("er".utf8))

        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: url.path), middle.path)
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "newer")
        XCTAssertEqual(try getPermissions(real), 0o600)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: elsewhere.path), ["real.log"])
    }

    func testALinkToNoFileYetCreatesTheRealFile() throws {
        let real = folder.appendingPathComponent("real.log")
        try files.createSymbolicLink(at: url, withDestinationURL: real)

        try PrivateFile(url: url).append(Data("one".utf8))

        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "one")
        XCTAssertNoThrow(try files.destinationOfSymbolicLink(atPath: url.path))
    }

    func testALinkToItselfIsAnError() throws {
        try files.createSymbolicLink(atPath: url.path, withDestinationPath: url.path)

        XCTAssertThrowsError(try PrivateFile(url: url).read()) {
            XCTAssertEqual($0 as? PrivateFileError, .tooManyLinks("operations.log"))
        }
    }

    func testAFolderIsAnErrorAndKeepsItsPermissions() throws {
        try files.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let file = PrivateFile(url: url)

        for act in [
            { try file.closeToOthers() },
            { _ = try file.read() },
            { try file.append(Data("x".utf8)) },
            { try file.replace(with: Data("x".utf8), onlyOver: nil) },
        ] {
            XCTAssertThrowsError(try act()) {
                XCTAssertEqual($0 as? PrivateFileError, .notAPlainFile("operations.log"))
            }
        }
        XCTAssertEqual(try getPermissions(url), 0o755)
    }

    func testARefusedReplacementNamesTheFile() throws {
        var file = PrivateFile(url: url)
        file.readBack = { [files, url] in
            let written = try Data(contentsOf: $0)
            try files.createDirectory(at: url, withIntermediateDirectories: true)
            return written
        }

        XCTAssertThrowsError(try file.replace(with: Data("x".utf8), onlyOver: nil)) {
            XCTAssertEqual($0.localizedDescription, "operations.log could not be replaced: Is a directory")
        }
    }

    func testTheListOfHatsIsOnlyForItsOwner() throws {
        let index = folder.appendingPathComponent("accounts.json")
        AccountsFile.closeToOthers(at: index)
        XCTAssertFalse(files.fileExists(atPath: index.path))
        let accounts = AccountsFile(keychain: FakeKeychain([:]).world(), location: index)
        let contents = AccountsFile.Contents(
            accounts: [Account(id: "a", email: "anna@ex.com", browser: nil)],
            activeID: "a",
            codexActiveID: nil
        )

        try accounts.save(contents)
        XCTAssertEqual(try getPermissions(index), 0o600)
        let written = try Data(contentsOf: index)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: index.path)
        AccountsFile.closeToOthers(at: index)

        XCTAssertEqual(try getPermissions(index), 0o600)
        XCTAssertEqual(try Data(contentsOf: index), written)
        guard case .contents(let read) = accounts.load() else { return XCTFail("the file does not load") }
        XCTAssertEqual(read.accounts.map(\.email), ["anna@ex.com"])
        XCTAssertEqual(read.activeID, "a")
    }
}
