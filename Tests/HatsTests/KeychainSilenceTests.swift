import XCTest
@testable import Hats

final class KeychainSilenceTests: XCTestCase {
    private let live = "Claude Code-credentials"
    private let record = KeychainSilence()
    private let silent = Keychain.Result.createUnanswered(after: 60)
    private let answered = Keychain.Result.createForATest(status: 0)

    private func read(_ slot: String, answering result: @autoclosure () -> Keychain.Result) {
        let store = KeychainItemStore()
        store.items[slot] = Data("x".utf8)
        store.refused = [slot]
        _ = try? Keychain.read(
            service: slot,
            account: "me",
            items: store.createItems(),
            find: { _ in result() },
            silence: record
        )
    }

    private func write(_ slot: String, answering result: Keychain.Result) {
        try? Keychain.writeLiveItem(
            service: slot,
            account: "me",
            data: Data("x".utf8),
            runInteractive: { _ in result },
            silence: record
        )
    }

    private func delete(_ slot: String, answering result: Keychain.Result) {
        try? Keychain.deleteItem(
            service: slot,
            account: "me",
            during: .write,
            remove: { _ in result },
            silence: record
        )
    }

    private func mustWait(_ slot: String, after seconds: TimeInterval) -> Bool {
        SlotWait(silence: record, interval: 300).mustWait(
            slot,
            at: Date().addingTimeInterval(seconds),
            since: .distantPast
        )
    }

    func testEachSilentCallIsBookedOnItsOwnItemWithItsOwnTime() throws {
        let parked = Slot.parked("b")
        var asked = Date.distantPast
        func answer() -> Keychain.Result {
            asked = Date()
            Thread.sleep(forTimeInterval: 0.05)
            return silent
        }

        read(parked, answering: answer())
        write(live, answering: silent)

        let episode = try XCTUnwrap(record.getEpisodes(of: parked)[.read])
        XCTAssertLessThanOrEqual(episode.startedAt, asked, "the time is that of the start of the call")
        XCTAssertGreaterThan(episode.startedAt, asked.addingTimeInterval(-1))
        XCTAssertEqual(Array(record.getEpisodes(of: live).keys), [.write])
        XCTAssertTrue(mustWait(parked, after: 0))
        XCTAssertTrue(mustWait(live, after: 0))
        XCTAssertFalse(mustWait(Slot.parked("c"), after: 0))
    }

    func testAnAnswerClearsOnlyTheSameKindOfCallOnTheSameItem() {
        read(live, answering: silent)
        delete(live, answering: silent)

        read(Slot.parked("b"), answering: answered)
        read(live, answering: .createFailure("it did not start"))
        XCTAssertEqual(record.getEpisodes(of: live).count, 2)

        read(live, answering: answered)
        XCTAssertEqual(Array(record.getEpisodes(of: live).keys), [.write], "a read says nothing about a write")
        XCTAssertTrue(mustWait(live, after: 0))

        write(live, answering: answered)
        XCTAssertTrue(record.getEpisodes(of: live).isEmpty)
    }

    func testTheSecurityAPIAnswersForAReadToo() throws {
        let parked = Slot.parked("b")
        for answer in [Data("x".utf8), nil] {
            read(parked, answering: silent)
            let store = KeychainItemStore()
            store.items[parked] = answer
            _ = try Keychain.read(
                service: parked,
                account: "me",
                items: store.createItems(),
                silence: record
            )
            XCTAssertTrue(record.getEpisodes(of: parked).isEmpty)
        }
    }

    func testASilentWriteEndsWithItsWaitAndASilentReadDoesNot() {
        let wait = SlotWait(silence: record, interval: 300)
        let later = Date().addingTimeInterval(601)
        write(live, answering: silent)
        XCTAssertTrue(wait.isSilent(live, at: Date()))
        XCTAssertFalse(wait.isSilent(live, at: later))

        read(live, answering: silent)
        XCTAssertTrue(wait.isSilent(live, at: later), "only an answer ends it")
    }

    func testASilentCallOnTheStagedCopyMakesTheHatWait() {
        delete(Keychain.stagingName(for: Slot.parked("b")), answering: silent)

        XCTAssertTrue(mustWait(Slot.parked("b"), after: 0))
    }

    func testAnAnswerAboutEitherNameEndsTheReadSilenceOfBoth() {
        let names = [Slot.parked("b"), Keychain.stagingName(for: Slot.parked("b"))]
        for (silentName, asked) in [(names[0], names[1]), (names[1], names[0])] {
            for isAPersons in [false, true] {
                let record = KeychainSilence()
                for call in [KeychainCall.read, .write] {
                    record.noteSilence(
                        of: silentName,
                        during: call,
                        startedAt: Date()
                    )
                }

                if isAPersons {
                    record.notePersonsRead(of: asked, at: Date())
                } else {
                    record.noteAnswer(
                        of: asked,
                        to: .read,
                        at: Date()
                    )
                }

                XCTAssertEqual(Array(record.getEpisodes(of: silentName).keys), isAPersons ? [] : [.write])
            }
        }
    }

    func testASilenceBookedLateDoesNotBeatANewerAnswer() {
        let started = Date()
        for call in [KeychainCall.read, .write, .cleanUp] {
            record.noteAnswer(
                of: live,
                to: call,
                at: started.addingTimeInterval(10)
            )
            record.noteSilence(
                of: live,
                during: call,
                startedAt: started
            )
            XCTAssertNil(record.getEpisodes(of: live)[call])

            record.noteSilence(
                of: live,
                during: call,
                startedAt: started.addingTimeInterval(11)
            )
            XCTAssertNotNil(record.getEpisodes(of: live)[call])
        }
    }

    func testASilentCleanUpHoldsOnlyTheNextCleanUp() {
        let parked = Slot.parked("b")
        let wait = SlotWait(silence: record, interval: 300)
        record.noteSilence(
            of: parked,
            during: .cleanUp,
            startedAt: Date()
        )

        XCTAssertFalse(mustWait(parked, after: 0), "the login itself reads without security")
        XCTAssertTrue(wait.mustWaitToCleanUp(parked, at: Date()))
        XCTAssertFalse(wait.mustWaitToCleanUp(parked, at: Date().addingTimeInterval(601)))
    }

    func testCallsFromSeveralThreadsAreAllCounted() {
        DispatchQueue.concurrentPerform(iterations: 2000) { index in
            record.noteSilence(
                of: live,
                during: index % 2 == 0 ? .read : .write,
                startedAt: Date()
            )
        }

        XCTAssertEqual(record.getEpisodes(of: live).mapValues(\.count), [.read: 1000, .write: 1000])
    }
}
