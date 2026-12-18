import XCTest
@testable import Hats

final class CodexTomlArrayFormsTests: XCTestCase {
    static let rows: [CodexTomlFormRow] = [
        CodexTomlFormRow(
            form: "a multi-line array of arrays and of strings with brackets and hashes",
            lines: [
                "[projects.\"/a\"]",
                "x = [",
                "  [ \"]\", '[' ],",
                "  \"#\", # [",
                "[1, 2],",
                "]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a header string inside a multi-line array",
            lines: [
                "[projects.\"/b\"]",
                "x = [",
                "\"[projects.'/c']\",",
                "]",
                "[projects.\"/a\"]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a trust string inside a multi-line array",
            lines: [
                "[projects.\"/a\"]",
                "x = [",
                "  \"trust_level = 'trusted'\",",
                "]",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "multi-line strings closed inside an array on one line",
            lines: [
                "[projects.\"/a\"]",
                "x = [\"\"\"]\"\"\", '''[''', \"#\"] # [",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a multi-line string that spans lines inside an array",
            lines: [
                "[projects.\"/a\"]",
                "x = [\"\"\"",
                "] [projects.\"/b\"]",
                "\"\"\", 1]",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "an inline table with brackets and quotes on one line",
            lines: [
                "[projects.\"/a\"]",
                "x = { a = \"]\", b = [1, \"[\"], c = { d = '#' } }",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
        CodexTomlFormRow(
            form: "a trust key inside an inline table across lines of TOML 1.1",
            lines: [
                "[projects.\"/a\"]",
                "x = {",
                "  trust_level = \"trusted\",",
                "}",
            ],
            trusted: nil
        ),
        CodexTomlFormRow(
            form: "an array inside an inline table across lines of TOML 1.1",
            lines: [
                "[projects.\"/a\"]",
                "x = {",
                "  y = [",
                "[1],",
                "  ],",
                "}",
                "trust_level = \"trusted\"",
            ],
            trusted: "/a"
        ),
    ]

    func testEveryArrayAndTableFormIsRead() {
        assertEveryForm(Self.rows)
    }
}
