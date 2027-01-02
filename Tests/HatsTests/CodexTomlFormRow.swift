import XCTest
@testable import Hats

struct CodexTomlFormRow {
    let form: String
    let lines: [String]
    let trusted: String?

    var text: String { lines.joined(separator: "\n") }
    var expected: [String] { trusted.map { Array(CollectionOfOne($0)) } ?? [] }
}

extension XCTestCase {
    func assertEveryForm(
        _ rows: [CodexTomlFormRow],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for row in rows {
            XCTAssertEqual(
                CodexTrustedProjects.findPaths(in: row.text),
                row.expected,
                row.form,
                file: file,
                line: line
            )
        }
    }
}
