import XCTest
@testable import Hats

final class CodexTomlEscapeFormsTests: XCTestCase {
    static let rows: [CodexTomlFormRow] = [
        CodexTomlFormRow(
            form: "an escaped quote in the path",
            lines: [
                "[projects.\"/a\\\"b\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a\"b"
        ),
        CodexTomlFormRow(
            form: "four and eight digit escapes in the path",
            lines: [
                "[projects.\"/caf\\u00e9\\U0001F3A9\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/caf\u{e9}\u{1F3A9}"
        ),
        CodexTomlFormRow(
            form: "the escape of TOML 1.1 for escape",
            lines: [
                "[projects.\"/a\\eb\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a\u{1B}b"
        ),
        CodexTomlFormRow(
            form: "the two digit escape of TOML 1.1",
            lines: [
                "[projects.\"/a\\x41\\xe9\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/aA\u{e9}"
        ),
        CodexTomlFormRow(
            form: "the one letter escapes",
            lines: [
                "[projects.\"/a\\b\\t\\n\\f\\r\\\\\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a\u{08}\t\n\u{0C}\r\\"
        ),
        CodexTomlFormRow(
            form: "an unknown escape drops the path",
            lines: [
                "[projects.\"/a\\qb\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a two digit escape with one digit drops the path",
            lines: [
                "[projects.\"/a\\x4\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a two digit escape with a letter that is no digit drops the path",
            lines: [
                "[projects.\"/a\\xG1\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a sign in a four digit escape drops the path",
            lines: [
                "[projects.\"/a\\u+0e9\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a surrogate escape drops the path",
            lines: [
                "[projects.\"/a\\uD800\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "a literal path keeps its backslashes",
            lines: [
                "[projects.'/a\\tb']",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a\\tb"
        ),
        CodexTomlFormRow(
            form: "an escape in the trust key",
            lines: [
                "[projects.\"/a\"]",
                "\"trust\\u005Flevel\" = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "escapes in the trust value",
            lines: [
                "[projects.\"/a\"]",
                "trust_level = \"\\u0074ruste\\x64\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "an escaped backslash before the closing quote",
            lines: [
                "[projects.\"/b\"]",
                "x = \"a\\\\\"",
                "y = \"\"\"a\\\\\"\"\"",
                "[projects.\"/a\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
    ]

    func testEveryEscapeFormIsRead() {
        assertEveryForm(Self.rows)
    }
}
