import XCTest
@testable import Hats

final class CodexTomlTrustLineFormsTests: XCTestCase {
    static let rows: [CodexTomlFormRow] = [
        CodexTomlFormRow(
            form: "a trust line without spaces after other keys",
            lines: [
                "[projects.\"/a\"]",
                "model = \"x\"",
                "trust_level=\"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a basic quoted key and a literal value",
            lines: [
                "[projects.\"/a\"]",
                "\"trust_level\" = 'trusted'",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a literal quoted key",
            lines: [
                "[projects.\"/a\"]",
                "'trust_level' = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a multi-line basic string closed on the line of the key",
            lines: [
                "[projects.\"/a\"]",
                "trust_level = \"\"\"trusted\"\"\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a multi-line literal string closed on the line of the key",
            lines: [
                "[projects.\"/a\"]",
                "trust_level = '''trusted'''",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a multi-line string whose first newline is trimmed",
            lines: [
                "[projects.\"/a\"]",
                "trust_level = \"\"\"",
                "trusted\"\"\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a backslash at the end of a line of a multi-line string",
            lines: [
                "[projects.\"/a\"]",
                "trust_level = \"\"\"trus\\  ",
                "",
                "    ted\"\"\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a multi-line value that ends in a newline is not trusted",
            lines: [
                "[projects.\"/a\"]",
                "trust_level = '''",
                "trusted",
                "'''",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a comment with an equals sign after the value",
            lines: [
                "[projects.\"/a\"]",
                "trust_level = \"trusted\" # = \"x\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "another value",
            lines: [
                "[projects.\"/a\"]",
                "trust_level = \"untrusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a dotted key that ends in the trust key",
            lines: [
                "[projects.\"/a\"]",
                "x.trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a dotted key that starts with the trust key",
            lines: [
                "[projects.\"/a\"]",
                "trust_level.x = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "an equals sign inside a quoted key",
            lines: [
                "[projects.\"/a\"]",
                "\"trust_level=\" = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a trust line before the header",
            lines: [
                "trust_level = \"trusted\"",
                "[projects.\"/a\"]",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "lines that end in a carriage return",
            lines: [
                "[projects.\"/a\"]\r",
                "trust_level = \"trusted\"\r",
            ],
            trusted: "/a"
        ),
    ]

    func testEveryTrustLineFormIsRead() {
        assertEveryForm(Self.rows)
    }
}
