import XCTest
@testable import Hats

extension CodexTurnItem: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) {
        self.init(type: value, phase: nil)
    }
}

final class CodexCompactionAfterTheAnswerTests: XCTestCase {
    private let finalAnswer = CodexTurnItem(type: CodexTurnItem.agentMessage, phase: CodexTurnItem.finalAnswer)
    private let commentary = CodexTurnItem(type: CodexTurnItem.agentMessage, phase: "commentary")

    func testACompactionAfterTheFinalAnswerCountsWhenABackgroundCommandEndsAfterIt() {
        let link = FakeServiceLink()
        link.lastTurn = .success([
            "userMessage",
            finalAnswer,
            "contextCompaction",
            "commandExecution",
        ])

        let (outcome, compacted) = CodexContinueSteps.run("t", on: link) { _ in nil }

        XCTAssertEqual(outcome, .done(compactedBy: .codex))
        XCTAssertTrue(compacted)
        XCTAssertEqual(
            link.steps.filter { $0 == "compact" }.count,
            0,
            "Codex compacted after the answer: Hats must not compact again"
        )
        XCTAssertEqual(link.steps.filter { $0 == "turn" }.count, 1)
    }

    func testACompactionBeforeTheFinalAnswerDoesNotCount() {
        let link = FakeServiceLink()
        link.lastTurn = .success([
            "userMessage",
            "contextCompaction",
            "commandExecution",
            finalAnswer,
        ])

        let (outcome, _) = CodexContinueSteps.run("t", on: link) { _ in nil }

        XCTAssertEqual(outcome, .done(compactedBy: .hats))
        XCTAssertEqual(link.steps.filter { $0 == "compact" }.count, 1)
    }

    func testAnInterruptedTurnWithOnlyCommentaryAndACompactionDoesNotCount() {
        XCTAssertFalse(CodexContinueSteps.isEndedByCompaction([
            "userMessage",
            commentary,
            "contextCompaction",
        ]))
        XCTAssertFalse(CodexContinueSteps.isEndedByCompaction([
            "userMessage",
            commentary,
            "contextCompaction",
            commentary,
            "contextCompaction",
        ]))
    }

    func testAFailedReadAfterTheFailedTurnsKeepsBothInTheDetail() {
        let link = FakeServiceLink()
        link.lastTurn = .failure(.refused(code: -32601, message: "no such method"))
        link.reads = [
            .success(FakeServiceLink.idle),
            .success(FakeServiceLink.idle),
            .failure(.timedOut("thread/read")),
        ]

        let (outcome, compacted) = CodexContinueSteps.run("t", on: link) { _ in nil }

        XCTAssertEqual(outcome, .failed("readFailed", detail: "turnsFailed refused: -32601 no such method; timedOut: thread/read"))
        XCTAssertFalse(compacted)
    }

    func testAFailedReadAfterTheCompactionByHatsKeepsTheFailedTurnsInTheDetail() {
        let link = FakeServiceLink()
        link.lastTurn = .failure(.refused(code: -32601, message: "no such method"))
        link.reads = [
            .success(FakeServiceLink.idle),
            .success(FakeServiceLink.idle),
            .success(FakeServiceLink.idle),
            .failure(.timedOut("thread/read")),
        ]

        let (outcome, compacted) = CodexContinueSteps.run("t", on: link) { _ in nil }

        XCTAssertEqual(outcome, .failed("readFailed", detail: "turnsFailed refused: -32601 no such method; timedOut: thread/read"))
        XCTAssertTrue(compacted)
        XCTAssertEqual(link.steps.filter { $0 == "turn" }.count, 0)
    }
}
