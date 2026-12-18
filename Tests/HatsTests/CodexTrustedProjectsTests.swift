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

    func testTheEscapesOfABasicStringAreDecoded() {
        XCTAssertEqual(CodexTrustedProjects.findPath(header: "[projects.\"/caf\\u00e9\"]"), "/caf\u{e9}")
        XCTAssertEqual(CodexTrustedProjects.findPath(header: "[projects.\"/a\\U0001F3A9\"]"), "/a\u{1F3A9}")
        XCTAssertEqual(CodexTrustedProjects.findPath(header: "[projects.\"/a\\tb\"]"), "/a\tb")
        XCTAssertEqual(CodexTrustedProjects.findPath(header: "[projects.\"/a\\b\\f\\n\\r\"]"), "/a\u{08}\u{0C}\n\r")
    }

    func testALiteralStringKeepsItsBackslashes() {
        XCTAssertEqual(CodexTrustedProjects.findPath(header: "[projects.'/a\\tb']"), "/a\\tb")
    }

    func testAnUnknownEscapeOrAnUnclosedHeaderIsNoPath() {
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a\\qb\"]"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a\\u00g9\"]"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a\\u+0e9\"]"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a\\uD800\"]"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a\\u00e\"]"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[projects.\"/a\"] x"))
        XCTAssertNil(CodexTrustedProjects.findPath(header: "[[projects.\"/a\"]]"))
    }

    func testAnArrayInsideAMultiLineArrayIsNotAHeader() {
        let text = [
            "[projects.\"/a\"]",
            "x = [",
            "  [ \"a\", \"b\" ],",
            "[1, 2]",
            "]",
            "trust_level = \"trusted\"",
        ].joined(separator: "\n")

        XCTAssertEqual(CodexTrustedProjects.findPaths(in: text), [
            "/a",
        ])
    }

    func testAHeaderInsideATripleQuotedStringIsNotAHeader() {
        let text = [
            "[projects.\"/a\"]",
            "note = \"\"\"",
            "[projects.\"/b\"]",
            "\"\"\"",
            "y = '''",
            "[projects.'/c']",
            "'''",
            "trust_level = \"trusted\"",
        ].joined(separator: "\n")

        XCTAssertEqual(CodexTrustedProjects.findPaths(in: text), [
            "/a",
        ])
    }

    func testATrustLevelInsideAStringOrAnArrayIsNotTheTables() {
        let text = [
            "[projects.\"/a\"]",
            "notes = \"\"\"",
            "trust_level = \"trusted\"",
            "\"\"\"",
            "[projects.\"/b\"]",
            "x = [",
            "trust_level = \"trusted\"",
            "]",
            "[projects.\"/c\"]",
            "trust_level = \"trusted\"",
        ].joined(separator: "\n")

        XCTAssertEqual(CodexTrustedProjects.findPaths(in: text), [
            "/c",
        ])
    }

    func testAHeaderAfterAClosedArrayAndACommentIsAHeader() {
        let text = [
            "[projects.\"/a\"]",
            "x = [ \"]\", # [",
            "]",
            "[projects.\"/b\"] # a [note]",
            "trust_level = \"trusted\"",
        ].joined(separator: "\n")

        XCTAssertEqual(CodexTrustedProjects.findPaths(in: text), [
            "/b",
        ])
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
            auth: folder.appendingPathComponent("codex/auth.json"),
            mainText: "[projects.\"\(folder.path)/p\"]\ntrust_level = \"trusted\"\n"
        )

        XCTAssertEqual(overrides, [])
    }
}
