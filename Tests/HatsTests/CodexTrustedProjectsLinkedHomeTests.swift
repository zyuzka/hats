import XCTest
@testable import Hats

final class CodexTrustedProjectsLinkedHomeTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("hats-codex-linked-home-\(UUID().uuidString.prefix(8))")

    private var codex: URL { folder.appendingPathComponent("codex") }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    func testALinkToTheLoginFileIsNotReadWhenTheMainConfigIsALinkToAnotherFolder() throws {
        let elsewhere = folder.appendingPathComponent("dotfiles/config.toml")
        let projects = [
            "p",
            "q",
        ]
        let trusted = projects
            .map { "[projects.\"\(folder.path)/\($0)\"]\ntrust_level = \"trusted\"\n" }
            .joined()
        try write(trusted, to: elsewhere)
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: codex.appendingPathComponent("config.toml"), withDestinationURL: elsewhere)
        let auth = CodexHome(url: codex).auth
        try write("model_context_window = 1\n", to: auth)
        let linked = folder.appendingPathComponent("p/.codex/config.toml")
        try FileManager.default.createDirectory(at: linked.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: auth)
        let speaker = folder.appendingPathComponent("q/.codex/config.toml")
        try write("model_context_window = 2\n", to: speaker)
        let sync = CodexCompactLimitSync(
            config: codex.appendingPathComponent("config.toml"),
            log: { _, _ in },
            inTheBackground: { $0() },
            onMain: { $0() },
            whenOverridesChange: {}
        )

        sync.sync(savePercent: 90, window: 1_000_000)

        XCTAssertEqual(sync.overrides, [
            CodexCompactOverride(file: speaker.path, keys: [
                "model_context_window",
            ]),
        ], "the stand-in login file in the configured Codex home must not be read as a project config")
    }

    private func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(
            to: file,
            atomically: true,
            encoding: .utf8
        )
    }
}
