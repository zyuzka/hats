import XCTest
@testable import Hats

final class LogOpeningTests: XCTestCase {
    private func getSteps(trouble: String?) -> [String] {
        var steps: [String] = []
        LogOpening.open(
            hiding: {
                steps.append("hide")
                return trouble
            },
            informing: { steps.append("\($0): \($1)") },
            opening: { steps.append("open") }
        )

        return steps
    }

    func testALogThatCouldNotBeHiddenIsOpenedAfterAWarning() {
        XCTAssertEqual(
            getSteps(trouble: "the disk is full"),
            ["hide", "\(LogOpening.title): \(LogOpening.getWarning("the disk is full"))", "open"]
        )
        XCTAssertTrue(LogOpening.getWarning("the disk is full").contains("the disk is full"))
    }

    func testAHiddenLogIsOpenedWithoutAWarning() {
        XCTAssertEqual(getSteps(trouble: nil), ["hide", "open"])
    }

    func testTheOpenLogButtonHidesTheEarlierLinesFirst() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/AppDelegate+Gateway.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        let action = try XCTUnwrap(text.components(separatedBy: "func openLog() {").dropFirst().first)

        XCTAssertTrue(action.contains("LogOpening.open("))
        XCTAssertTrue(action.contains("hiding: Journal.getTroubleOfHidingTheEarlierLines"))
    }
}
