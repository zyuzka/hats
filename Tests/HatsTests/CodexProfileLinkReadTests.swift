import XCTest
@testable import Hats

final class CodexProfileLinkReadTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("hats-codex-profile-link-\(UUID().uuidString.prefix(8))")

    private var codex: URL { folder.appendingPathComponent("codex") }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    func testAProfileSwappedForALinkToTextThatIsNotUTF8IsRefusedAsALinkAndLeavesNoTemporaryFile() throws {
        let fast = codex.appendingPathComponent("fast.config.toml")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try Data("model = \"x\"\n".utf8).write(to: fast)
        let other = folder.appendingPathComponent("other.toml")
        try Data([
            0xFF,
            0xFE,
            0x00,
        ]).write(to: other)
        var file = CodexCompactLimitSync.createFile(fast, isAProfile: true)
        file.beforeRename = {
            try? FileManager.default.removeItem(at: fast)
            try? FileManager.default.createSymbolicLink(at: fast, withDestinationURL: other)
        }

        XCTAssertThrowsError(
            try file.apply { text in
                CodexCompactLimit.getEdit(
                    text,
                    window: 1_000_000,
                    savePercent: 90,
                    mayCreate: false
                ).edit
            }
        ) { error in
            guard case .configWriteFailed(_, let why) = error as? CodexError else { return XCTFail("\(error)") }
            XCTAssertEqual(why, "fast.config.toml is a link Hats does not follow")
        }

        let left = try FileManager.default.contentsOfDirectory(atPath: codex.path).sorted()
        XCTAssertEqual(left, [
            "fast.config.toml",
        ], "no temporary file may be left beside the profile")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: fast.path), other.path)
    }
}
