import XCTest
@testable import Hats

final class ChangesOfAPersonOffMainTests: OffMainCase {
    private func click(_ hat: Account) throws -> Putting {
        let clicked = HatClicked(try XCTUnwrap(store.claudeHats.first { $0.id == hat.id }))

        return putOn(hat) { [unowned self] in try clicked.requireStillReady(among: store.claudeHats) }
    }

    func testAHatPutAwayOrRefusedDuringTheQuestionIsNotPutOn() throws {
        let changes: [(String, () throws -> Void)] = [
            ("vacation", { [unowned self] in try store.setVacation(b.id, on: true, at: Date()) }),
            ("refused", { [unowned self] in store.noteAuthObservation(refused: [b.id], accepted: []) }),
        ]
        for (what, change) in changes {
            claude.hold()
            let putting = try click(b)
            waitForTheQuestion(claude)

            try change()
            finish(putting)

            XCTAssertThrowsError(try XCTUnwrap(putting.settled).get(), what) {
                XCTAssertTrue($0 is HatChangedMeanwhile, "\(what): \($0)")
            }
            XCTAssertTrue(keychain.writes.isEmpty, what)
            XCTAssertEqual(liveToken, "live-a", what)
            try store.setVacation(b.id, on: false, at: Date())
        }
    }

    func testAHatThatWasOnVacationAtTheClickIsPutOn() throws {
        try store.setVacation(b.id, on: true, at: Date())

        let putting = try click(b)
        finish(putting)

        XCTAssertTrue(try XCTUnwrap(putting.settled).get())
    }

    private var landing: (([Session]?) -> Void)?
    private var answer: ((Bool) -> Void)?
    private var terminated = 0

    private func createQuit(cost: String?) -> QuitFlow {
        QuitFlow(
            turns: store.turns,
            look: { [unowned self] in landing = $0 },
            findCost: { _ in cost },
            confirm: { [unowned self] in answer = $1 },
            terminate: { [unowned self] in terminated += 1 }
        )
    }

    func testNothingIsWrittenAfterTheQuitUntilThePersonTakesItBack() throws {
        claude.hold()
        let putting = putOn(b)
        waitForTheQuestion(claude)
        let quit = createQuit(cost: "a session")

        quit.quit()
        claude.open()
        _ = ticksOfTheMainThread()
        XCTAssertNil(putting.settled)
        XCTAssertTrue(keychain.writes.isEmpty)
        landing?([])
        XCTAssertNil(putting.settled, "the question is on the screen")

        answer?(false)
        finish(putting)
        XCTAssertTrue(try XCTUnwrap(putting.settled).get())
        XCTAssertEqual(liveToken, "stored-\(b.email)")
        XCTAssertEqual(terminated, 0)
        XCTAssertGreaterThanOrEqual(statusAsked.value, 2, "the answer from before the quit is asked again")
    }

    func testAClickAfterTheQuitStartsNothing() {
        let quit = createQuit(cost: nil)
        quit.quit()
        quit.quit()
        let putting = putOn(b)
        _ = ticksOfTheMainThread()

        landing?([])
        _ = ticksOfTheMainThread()

        XCTAssertEqual(terminated, 1)
        XCTAssertEqual(statusAsked.value, 0)
        XCTAssertNil(putting.settled)
    }

    func testTheNoticeOfAChangeStaysWhileTheMenuIsOpen() {
        var settings = AppSettings()
        var record = AutoSwitchRecord(firedAt: Date(), from: "a", to: "b", limit: .session, resetsAt: nil)
        settings.autoSwitchRecord = record
        var open = HatsSnapshot()
        open.showTheBanners(of: settings, keeping: nil)
        XCTAssertNotNil(open.banner)

        record.seenInPopover = true
        settings.autoSwitchRecord = record
        for _ in 1...2 {
            var next = HatsSnapshot()
            next.showTheBanners(of: settings, keeping: open)
            open = next
            XCTAssertNotNil(open.banner, "the menu is still open")
        }
        var closed = open
        closed.showTheBanners(of: settings, keeping: nil)
        XCTAssertNil(closed.banner)
        settings.autoSwitchRecord = nil
        open.showTheBanners(of: settings, keeping: open)
        XCTAssertNil(open.banner, "the switch back is done")
    }

    func testAHatThatIsOnWithoutASavedListCountsAsWorn() {
        let results: [(Result<Bool, Error>, Bool)] = [
            (.success(true), true),
            (.success(false), true),
            (.failure(WornButNotSaved(cause: SwitchError.identityUnknown)), true),
            (.failure(SwitchError.liveChangedDuringTheCheck), false),
        ]
        for (result, isWorn) in results {
            XCTAssertEqual(HandWear.isWorn(after: result), isWorn, "\(result)")
        }
    }
}
