import XCTest
@testable import Hats

final class CodexTomlStringFormsTests: XCTestCase {
    static let rows: [CodexTomlFormRow] = [
        CodexTomlFormRow(
            form: "a closing run of four quotes ends a multi-line basic string",
            lines: [
                "[projects.\"/a\"]",
                "note = [\"\"\"a\"\"\"\", 1]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a closing run of five quotes ends a multi-line basic string",
            lines: [
                "[projects.\"/a\"]",
                "note = [\"\"\"a\"\"\"\"\", 1]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a closing run of four quotes ends a multi-line literal string",
            lines: [
                "[projects.\"/a\"]",
                "note = ['''a'''', 1]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a closing run of five quotes ends a multi-line literal string",
            lines: [
                "[projects.\"/a\"]",
                "note = ['''a''''', 1]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "an escaped quote keeps a multi-line basic string open",
            lines: [
                "[projects.\"/a\"]",
                "note = \"\"\"a\\\"\"\"",
                "[projects.\"/b\"]",
                "trust_level = \"trusted\"",
                "\"\"\"",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a header and a trust line inside a multi-line basic string",
            lines: [
                "[projects.\"/a\"]",
                "note = \"\"\"",
                "[projects.\"/b\"]",
                "trust_level = \"trusted\"",
                "\"\"\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a header and a trust line inside a multi-line literal string",
            lines: [
                "[projects.\"/a\"]",
                "note = '''",
                "[projects.'/b']",
                "trust_level = \"trusted\"",
                "'''",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "the other quote inside each kind of string",
            lines: [
                "[projects.\"/b\"]",
                "w = \"it's [\"",
                "x = 'say \"['",
                "y = \"\"\" ''' [ \"\"\"",
                "z = ''' \"\"\" [ '''",
                "[projects.\"/a\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "empty strings of every kind",
            lines: [
                "[projects.\"/b\"]",
                "w = \"\"",
                "x = ''",
                "y = \"\"\"\"\"\"",
                "z = ''''''",
                "[projects.\"/a\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a string that starts with a combining mark",
            lines: [
                "[projects.\"/b\"]",
                "x = \"\u{0301}[\"",
                "[projects.\"/a\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "triple quotes in a comment open no string",
            lines: [
                "[projects.\"/b\"]",
                "x = 1 # \"\"\" [",
                "[projects.\"/a\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
    ]

    func testEveryStringFormIsRead() {
        assertEveryForm(Self.rows)
    }
}
