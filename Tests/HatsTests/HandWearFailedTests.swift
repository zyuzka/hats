import XCTest
@testable import Hats

final class HandWearFailedTests: OffMainCase {
    private let lines = Locked<[[String: String]]>([])

    override func setUpWithError() throws {
        try super.setUpWithError()
        store.journaling = { [lines] operation, details in
            guard operation == "wear.failed" else { return }
            lines.mutate { $0.append(details) }
        }
    }

    private func fail(with error: Error, isByHand: Bool = true) {
        let putting = putOn(b, isByHand: isByHand, requiring: { throw error })
        finish(putting)
        guard case .failure? = putting.done else { return XCTFail("the change was not refused") }
    }

    func testARefusedChangeByHandWritesOneLineWithoutTheWholeAddress() {
        fail(with: SwitchError.storedLoginIsAnothers("b@b.com", owner: "someone.long@c.com"))

        XCTAssertEqual(lines.value.count, 1)
        XCTAssertEqual(lines.value.first?["hat"], String(b.id.prefix(8)))
        XCTAssertEqual(lines.value.first?["tool"], "claude")
        let reason = lines.value.first?["reason"] ?? ""
        XCTAssertTrue(reason.contains("stored login is really"), reason)
        XCTAssertFalse(reason.contains("someone.long"), reason)
        XCTAssertEqual(lines.value.first?.keys.sorted(), ["hat", "reason", "tool"])
    }

    func testALoginThatMovedIsWrittenToo() {
        fail(with: SwitchError.liveMoved("another login"))

        XCTAssertEqual(lines.value.count, 1)
    }

    func testAnAutomaticChangeAndAGoodOneWriteNoSuchLine() {
        fail(with: SwitchError.claudeCodeIsRenewing, isByHand: false)
        let putting = putOn(b)
        finish(putting)

        XCTAssertEqual(try? putting.done?.get(), true)
        XCTAssertEqual(lines.value, [])
    }

    func testARefusalWithALineOfItsOwnIsNotWrittenTwice() {
        let withTheirOwnLine: [Error] = [
            WornButNotSaved(cause: SwitchError.nothingToCapture),
            HatLoginTooLarge(hat: "b", size: LiveLoginTooLarge(loginBytes: 1, commandBytes: 2)),
            PreviousLoginTooLarge(
                hat: "b",
                isHatLive: false,
                owner: nil,
                stateFile: "f",
                cause: "x",
                size: LiveLoginTooLarge(loginBytes: 1, commandBytes: 2)
            ),
            SwitchError.rollbackFailed("b", cause: "x", rollback: "y"),
            SwitchError.liveSlotMovedDuringRollback("b", cause: "x"),
            SwitchError.liveSlotUnreadableDuringRollback("b", cause: "x"),
        ]

        for error in withTheirOwnLine { fail(with: error) }

        XCTAssertEqual(lines.value, [])
    }

    func testAnAnswerNotToReplaceTheLoginOfAnotherOwnerIsWritten() throws {
        let one = try XCTUnwrap(ClaudeOwner(account: "a", organization: "o"))
        let owner = NamedOwner(owner: one, organization: nil)
        let found = LoginOfAnotherOwner(
            consent: LoginConsent(hat: b.id, login: "l", stored: "s", owners: []),
            token: "t",
            address: "b@b.com",
            stored: owner,
            live: owner
        )
        desk.askAboutTheOwner = { _, answer in answer(false) }

        fail(with: SwitchError.loginOfAnotherOwner(found))

        XCTAssertEqual(lines.value.count, 1)
    }
}
