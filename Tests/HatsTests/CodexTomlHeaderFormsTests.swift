import XCTest
@testable import Hats

final class CodexTomlHeaderFormsTests: XCTestCase {
    static let rows: [CodexTomlFormRow] = [
        CodexTomlFormRow(
            form: "a plain header",
            lines: [
                "[projects.\"/a\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "an indented header and an indented key",
            lines: [
                "  [projects.\"/a\"]",
                "\ttrust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "spaces and tabs inside the header",
            lines: [
                "[ projects . \t\"/a\" ]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a literal path",
            lines: [
                "[projects.'/a']",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a basic quoted table name",
            lines: [
                "[\"projects\".\"/a\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a literal quoted table name",
            lines: [
                "['projects'.'/a']",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a closing bracket in the path",
            lines: [
                "[projects.\"/a]b\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a]b"
        ),
        CodexTomlFormRow(
            form: "a hash in the path and a comment after the header",
            lines: [
                "[projects.\"/a#b\"] # c",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a#b"
        ),
        CodexTomlFormRow(
            form: "an opening bracket and a dot in the path",
            lines: [
                "[projects.'/a[.b']",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a[.b"
        ),
        CodexTomlFormRow(
            form: "brackets and triple quotes in a comment after the header",
            lines: [
                "[projects.\"/a\"] # ] [x] \"\"\" '''",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "an array of tables",
            lines: [
                "[[projects.\"/a\"]]",
                "trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a table under a project",
            lines: [
                "[projects.\"/a\".tools]",
                "trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a relative path",
            lines: [
                "[projects.\"a\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "another table ends the project",
            lines: [
                "[projects.\"/a\"]",
                "[tui]",
                "trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
    ]

    func testEveryHeaderFormIsRead() {
        assertEveryForm(Self.rows)
    }
}
