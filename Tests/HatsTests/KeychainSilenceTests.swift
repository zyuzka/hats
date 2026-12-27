import XCTest
@testable import Hats

final class KeychainSilenceTests: XCTestCase {
    private let live = "Claude Code-credentials"
    private let record = KeychainSilence()
    private let silent = Keychain.Result.createUnanswered(after: 60)
    private let answered = Keychain.Result.createForATest(status: 0)

    private func read(_ slot: String, answering result: @autoclosure () -> Keychain.Result) {
        _ = try? Keychain.read(
            service: slot,
            account: "me",
            readOwn: { _, _ in .refused(errSecAuthFailed) },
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
        for answer in [Keychain.OwnRead.found(Data("x".utf8)), .missing] {
            read(parked, answering: silent)
            _ = try Keychain.read(
                service: parked,
                account: "me",
                readOwn: { name, _ in name == parked ? answer : .missing },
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
