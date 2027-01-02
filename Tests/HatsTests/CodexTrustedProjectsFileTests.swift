import XCTest
@testable import Hats

final class CodexTrustedProjectsFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("hats-codex-trusted-file-\(UUID().uuidString.prefix(8))")
        let projectCodex = getOwnConfig().deletingLastPathComponent()
        try FileManager.default.createDirectory(at: projectCodex, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testAFifoAtTheProjectConfigIsSkippedWithoutBlocking() throws {
        let own = getOwnConfig()
        XCTAssertEqual(mkfifo(own.path, 0o600), 0)
        defer { releaseReader(of: own) }

        XCTAssertEqual(try findOverridesWithin(seconds: 2), [])
    }

    func testASymlinkToAFifoIsSkippedWithoutBlocking() throws {
        let fifo = folder.appendingPathComponent("fifo")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        defer { releaseReader(of: fifo) }
        try FileManager.default.createSymbolicLink(at: getOwnConfig(), withDestinationURL: fifo)

        XCTAssertEqual(try findOverridesWithin(seconds: 2), [])
    }

    func testAConfigOverTheLimitIsSkipped() throws {
        let padding = String(repeating: "#", count: CodexTrustedProjects.ownConfigLimit)
        try "model_context_window = 1\n\(padding)\n".write(
            to: getOwnConfig(),
            atomically: true,
            encoding: .utf8
        )

        XCTAssertEqual(try findOverridesWithin(seconds: 5), [])
    }

    func testASymlinkToASmallRegularFileIsRead() throws {
        let real = folder.appendingPathComponent("real.toml")
        try "model_context_window = 1\n".write(
            to: real,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.createSymbolicLink(at: getOwnConfig(), withDestinationURL: real)

        let overrides = try findOverridesWithin(seconds: 5)

        XCTAssertEqual(overrides, [
            CodexCompactOverride(file: getOwnConfig().path, keys: [
                "model_context_window",
            ]),
        ])
    }

    func testAKeyAfterAMultiLineStringHoldingAHeaderIsFound() throws {
        try "developer_instructions = \"\"\"\n[example]\n\"\"\"\nmodel_context_window = 272000\n".write(
            to: getOwnConfig(),
            atomically: true,
            encoding: .utf8
        )

        XCTAssertEqual(try findOverridesWithin(seconds: 5), [
            CodexCompactOverride(file: getOwnConfig().path, keys: [
                "model_context_window",
            ]),
        ])
    }

    func testAKeyInsideAMultiLineStringIsNotASetting() throws {
        try "developer_instructions = '''\nmodel_context_window = 272000\n'''\n".write(
            to: getOwnConfig(),
            atomically: true,
            encoding: .utf8
        )

        XCTAssertEqual(try findOverridesWithin(seconds: 5), [])
    }

    func testALinkToTheLoginFileOfCodexIsNotRead() throws {
        let auth = CodexHome(url: folder.appendingPathComponent("codex")).auth
        try FileManager.default.createDirectory(at: auth.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "model_context_window = 1\n".write(
            to: auth,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.createSymbolicLink(at: getOwnConfig(), withDestinationURL: auth)

        XCTAssertEqual(
            try findOverridesWithin(seconds: 5),
            [],
            "the stand-in login file must not be read as a config"
        )
    }

    private func getOwnConfig() -> URL {
        folder.appendingPathComponent("p/.codex/config.toml")
    }

    private func findOverridesWithin(seconds: TimeInterval) throws -> [CodexCompactOverride] {
        let main = folder.appendingPathComponent("codex/config.toml")
        let text = "[projects.\"\(folder.path)/p\"]\ntrust_level = \"trusted\"\n"
        let done = expectation(description: "the scan ended")
        var found: [CodexCompactOverride]?
        DispatchQueue.global().async {
            found = CodexTrustedProjects.findOverrides(
                mainConfig: main,
                auth: CodexHome(url: main.deletingLastPathComponent()).auth,
                mainText: text
            )
            done.fulfill()
        }
        wait(for: [
            done,
        ], timeout: seconds)

        return try XCTUnwrap(found)
    }

    private func releaseReader(of fifo: URL) {
        let writer = open(fifo.path, O_WRONLY | O_NONBLOCK)
        guard writer >= 0 else { return }
        close(writer)
    }
}
