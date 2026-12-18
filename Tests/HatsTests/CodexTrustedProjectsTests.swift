import XCTest
@testable import Hats

final class CodexTrustedProjectsTests: XCTestCase {
    func testOnlyTrustedProjectTablesAreFound() {
        let text = [
            "model = \"x\"",
            "[projects.\"/a\"]",
            "trust_level = \"trusted\"",
            "",
            "[projects.\"/b\"]",
            "trust_level = \"untrusted\"",
            "[projects.'/c'] # a note",
            "\"trust_level\" = 'trusted'",
            "[tui]",
            "trust_level = \"trusted\"",
            "[projects.\"relative\"]",
            "trust_level = \"trusted\"",
        ].joined(separator: "\n")

        XCTAssertEqual(CodexTrustedProjects.findPaths(in: text), [
            "/a",
            "/c",
        ])
    }

    func testABackslashAndAQuoteInAPathAreRead() {
        XCTAssertEqual(CodexTrustedProjects.findPath(header: "[projects.\"/a\\\\b\\\"c\"]"), "/a\\b\"c")
    }

    func testSpacesInAHeaderAreSkipped() {
        XCTAssertEqual(CodexTrustedProjects.findPath(header: "[ projects.\"/a\" ]"), "/a")
        XCTAssertEqual(CodexTrustedProjects.findPath(header: "[projects. \"/a\"]"), "/a")
        XCTAssertEqual(CodexTrustedProjects.findPath(header: "[projects .\"/a\"]"), "/a")
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projectsx.\"/a\"]"))
    }

    func testAnUnknownEscapeOrAnUnclosedHeaderIsNoPath() {
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a\\tb\"]"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a\"] x"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[[projects.\"/a\"]]"))
    }

    func testAKeyInsideATableOfTheProjectFileIsNotAnOverride() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("hats-codex-trusted-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = folder.appendingPathComponent("p/.codex/config.toml")
        try FileManager.default.createDirectory(at: own.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "[tui]\nmodel_context_window = 1\n".write(
            to: own,
            atomically: true,
            encoding: .utf8
        )

        let overrides = CodexTrustedProjects.findOverrides(
            mainConfig: folder.appendingPathComponent("codex/config.toml"),
            mainText: "[projects.\"\(folder.path)/p\"]\ntrust_level = \"trusted\"\n"
        )

        XCTAssertEqual(overrides, [])
    }
}
