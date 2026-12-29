import XCTest
@testable import Hats

final class CodexGatewayQuietTests: XCTestCase {
    private let quiet = CodexGatewayQuiet()
    private let journaled = Locked<[[String: String]]>([])

    override func setUp() {
        super.setUp()
        quiet.afterTheWrite = 0.2
        quiet.longestWait = 5
        quiet.journaling = { [journaled] operation, line in
            guard operation == "codexGateway.quiet" else { return }
            journaled.mutate { $0.append(line) }
        }
    }

    private func hushed(_ writer: CodexQuietWriter = .wear) -> (XCTestExpectation, Locked<CodexHush?>) {
        let reached = expectation(description: "the writer may write")
        let hush = Locked<CodexHush?>(nil)
        quiet.hush(writer) { given in
            hush.value = given
            reached.fulfill()
        }

        return (reached, hush)
    }

    func testInSilenceTheWriterGoesAtOnceAndTheJournalSaysItWaitedNothing() throws {
        let (reached, hush) = hushed(.renew)

        wait(for: [reached], timeout: 1)

        let line = try XCTUnwrap(journaled.value.first)
        XCTAssertEqual(line["writer"], "renew")
        XCTAssertEqual(line["inFlight"], "0")
        XCTAssertEqual(line["outcome"], "quiet")
        XCTAssertLessThan(Int(line["waited"] ?? "") ?? .max, 200)
        XCTAssertTrue(quiet.isClosed, "the gate stays shut until the writer settles")
        hush.value?.settle()
        XCTAssertFalse(quiet.isClosed)
    }

    func testTheWriterWaitsForTheFlightInTheAirAndGoesWhenItLands() throws {
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let reached = DispatchSemaphore(value: 0)
        quiet.hush(.wear) { _ in reached.signal() }

        XCTAssertFalse(hasHappened(reached, within: 0.3), "a flight is still in the air")
        flight.land()
        XCTAssertTrue(hasHappened(reached, within: 1))

        XCTAssertEqual(journaled.value.first?["inFlight"], "1")
        XCTAssertEqual(journaled.value.first?["inFlightAtEnd"], "0")
        XCTAssertEqual(journaled.value.first?["outcome"], "quiet")
    }

    func testAFlightThatNeverLandsLetsTheWriterGoAtTheLimit() throws {
        quiet.longestWait = 0.3
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let (reached, _) = hushed(.relogin)

        wait(for: [reached], timeout: 2)

        XCTAssertEqual(journaled.value.first?["outcome"], "timeout")
        XCTAssertEqual(journaled.value.first?["inFlightAtEnd"], "1", "the line says how many streams the write cut")
        XCTAssertEqual(journaled.value.first?["writer"], "relogin")
        flight.land()
        XCTAssertEqual(journaled.value.count, 1, "the late landing does not let the writer go twice")
    }

    func testARequestWhileTheGateIsShutIsHeldAndGoesOnlyAfterThePauseThatFollowsTheWrite() throws {
        let (reached, hush) = hushed()
        wait(for: [reached], timeout: 1)
        let released = DispatchSemaphore(value: 0)
        let releasedFlight = Locked<CodexGatewayFlight?>(nil)
        let releasedAt = Locked<DispatchTime?>(nil)
        let held = quiet.findAdmittedFlight { flight in
            releasedAt.value = .now()
            releasedFlight.value = flight
            released.signal()
        }
        XCTAssertNil(held, "the gate is shut")

        let writtenAt = DispatchTime.now()
        hush.value?.noteTheDiskTouched()
        hush.value?.settle()

        XCTAssertTrue(hasHappened(released, within: 5))
        let pause = try XCTUnwrap(releasedAt.value).uptimeNanoseconds - writtenAt.uptimeNanoseconds
        XCTAssertGreaterThanOrEqual(pause, 200_000_000, "the pause after the write holds it")
        XCTAssertTrue(try XCTUnwrap(releasedFlight.value).isFirstAfterAWrite)
        XCTAssertFalse(try XCTUnwrap(quiet.findAdmittedFlight()).isFirstAfterAWrite)
    }

    func testAWriteThatDidNotHappenOpensTheGateAtOnce() {
        let (reached, hush) = hushed()
        wait(for: [reached], timeout: 1)
        let released = Locked(false)
        XCTAssertNil(quiet.findAdmittedFlight { _ in released.value = true })

        hush.value?.settle()

        XCTAssertTrue(released.value, "nothing was written, so nothing waits for Codex to reread")
        XCTAssertFalse(quiet.findAdmittedFlight()?.isFirstAfterAWrite ?? true)
    }

    func testTwoWritersInARowKeepTheGateShutUntilTheLastOneSettles() {
        let (first, firstHush) = hushed()
        let (second, secondHush) = hushed()
        wait(for: [first, second], timeout: 1)
        let released = Locked(false)
        XCTAssertNil(quiet.findAdmittedFlight { _ in released.value = true })

        firstHush.value?.settle()
        XCTAssertFalse(released.value, "the second writer still holds the gate")
        secondHush.value?.settle()

        XCTAssertTrue(released.value)
    }

    func testEveryAttemptIsEitherCountedBeforeTheWriterGoesOrHeldThereIsNoThird() {
        for _ in 0..<50 {
            let counted = Locked(0)
            let attempts = DispatchGroup()
            let reached = expectation(description: "writer")
            let seenWhenItWent = Locked(-1)
            DispatchQueue.concurrentPerform(iterations: 40) { index in
                if index == 20 {
                    quiet.hush(.wear) { [quiet] hush in
                        seenWhenItWent.value = quiet.inFlight
                        hush.settle()
                        reached.fulfill()
                    }
                    return
                }
                attempts.enter()
                if let flight = quiet.findAdmittedFlight(released: { $0.land(); attempts.leave() }) {
                    counted.mutate { $0 += 1 }
                    DispatchQueue.global().async {
                        flight.land()
                        attempts.leave()
                    }
                }
            }
            wait(for: [reached], timeout: 5)
            XCTAssertEqual(seenWhenItWent.value, 0, "the writer went while a counted attempt was still in the air")
            XCTAssertEqual(attempts.wait(timeout: .now() + 5), .success, "a held attempt was never let go")
            XCTAssertEqual(quiet.inFlight, 0)
        }
    }

    func testANewServersGateDoesNotHearTheLateLandingsOfTheOldOne() throws {
        let door = CodexQuietDoor()
        let old = CodexGatewayQuiet()
        let new = CodexGatewayQuiet()
        door.serve(old)
        let lateFlight = try XCTUnwrap(old.findAdmittedFlight())
        door.serve(new)
        door.retire(old)

        XCTAssertTrue(door.quiet === new, "retiring the old gate does not drop the new one")
        let reached = expectation(description: "the writer on the new server")
        new.hush(.wear) { hush in
            hush.settle()
            reached.fulfill()
        }
        wait(for: [reached], timeout: 1)
        lateFlight.land()
        XCTAssertEqual(new.inFlight, 0)
        XCTAssertEqual(old.inFlight, 0)
    }

    func testWritersAskingInSilenceGoInTheOrderTheyAsked() {
        let order = Locked<[String]>([])
        let both = DispatchGroup()
        both.enter()
        both.enter()

        quiet.hush(.wear) { hush in
            Thread.sleep(forTimeInterval: 0.2)
            order.mutate { $0.append("first") }
            hush.settle()
            both.leave()
        }
        quiet.hush(.wear) { hush in
            order.mutate { $0.append("second") }
            hush.settle()
            both.leave()
        }

        XCTAssertEqual(both.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(order.value, ["first", "second"], "the second writer overtook the first")
    }

    func testAWriterWokenByTheLastLandingGoesBeforeOneThatAskedAfterIt() throws {
        for _ in 0..<300 {
            let local = CodexGatewayQuiet()
            let flight = try XCTUnwrap(local.findAdmittedFlight())
            let order = Locked<[String]>([])
            let both = DispatchGroup()
            both.enter()
            both.enter()
            local.hush(.wear) { hush in
                order.mutate { $0.append("B") }
                hush.settle()
                both.leave()
            }
            let landed = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                flight.land()
                landed.signal()
            }
            while local.inFlight > 0 {}
            local.hush(.wear) { hush in
                order.mutate { $0.append("C") }
                hush.settle()
                both.leave()
            }
            XCTAssertEqual(both.wait(timeout: .now() + 5), .success)
            landed.wait()
            guard order.value == ["B", "C"] else { return XCTFail("the writer asked later went first: \(order.value)") }
        }
    }

    func testADropOfTheBytesWaitingToBeSentIsMovementAndAnUnchangedCountIsNot() {
        let progress = CodexGatewayProgress()
        progress.noteBuffered(300_000)
        Thread.sleep(forTimeInterval: 0.2)

        progress.noteBuffered(300_000)
        XCTAssertGreaterThanOrEqual(
            progress.secondsSinceTheLast,
            0.2,
            "an unchanged count of waiting bytes was taken for movement"
        )

        progress.noteBuffered(150_000)
        XCTAssertLessThan(
            progress.secondsSinceTheLast,
            0.1,
            "a drop of the waiting bytes was not taken for movement"
        )
    }
}
