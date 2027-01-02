import XCTest
@testable import Hats

final class AccountFileWriteTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var file: URL { folder.appendingPathComponent(".claude.json") }
    private let identity = CLIIdentity(oauthAccount: ["emailAddress": .string("new@example.com")], userID: "new")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("hats-account-file-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(change: 0)
    }

    override func tearDownWithError() throws {
        if folder.path != "/" { try? FileManager.default.removeItem(at: folder) }
    }

    private func write(change: Int) throws {
        try JSONSerialization.data(withJSONObject: [
            "oauthAccount": ["emailAddress": "old@example.com"],
            "change": change,
        ]).write(to: file)
    }

    private func getContents() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    private func getMode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    func testAChangeByAnotherProgramAndTheNewNameAreBothInTheFile() throws {
        for changes in 1...3 {
            var tries = 0
            try CLIState.writeIdentity(identity, to: PrivateFile(url: file) { [self] in
                tries += 1
                if tries <= changes { try write(change: tries) }
                return try Data(contentsOf: $0)
            })

            XCTAssertEqual(tries, changes + 1)
            XCTAssertEqual(try getContents()["change"] as? Int, changes)
            XCTAssertEqual(CLIState.readNames(at: file), ["new@example.com"])
        }
    }

    func testAFileThatChangesEveryTimeIsLeftToTheOtherProgram() throws {
        var tries = 0
        XCTAssertThrowsError(try CLIState.writeIdentity(identity, to: PrivateFile(url: file) { [self] in
            tries += 1
            try write(change: tries)
            return try Data(contentsOf: $0)
        })) {
            guard case CLIStateError.keepsChanging = $0 else { return XCTFail("\($0)") }
        }

        XCTAssertEqual(tries, 4, "one try and three repeats")
        XCTAssertEqual(try getContents()["change"] as? Int, 4)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [".claude.json"])
    }

    func testTheTemporaryFileIsPrivateAndItsNameIsNew() throws {
        var names: Set<String> = []
        for _ in 1...2 {
            try CLIState.writeIdentity(identity, to: PrivateFile(url: file) { [self] in
                names.insert($0.lastPathComponent)
                XCTAssertEqual(try getMode($0), 0o600)
                return try Data(contentsOf: $0)
            })
        }

        XCTAssertEqual(names.count, 2)
        XCTAssertEqual(try getMode(file), 0o600)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [".claude.json"])
    }
}
