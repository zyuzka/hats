import XCTest
@testable import Hats

final class MovedDuringTheQuestionTests: OffMainCase {
    private func assertNothingWritten(line: UInt = #line) {
        XCTAssertEqual(keychain.writes.map(\.service), [], line: line)
        XCTAssertTrue(renewals.isEmpty, "a claim is left", line: line)
    }

    private func assertRefusedAsAnothers(_ putting: Putting, line: UInt = #line) {
        XCTAssertThrowsError(try XCTUnwrap(putting.settled, line: line).get(), line: line) {
            guard case SwitchError.storedLoginIsAnothers = $0 else { return XCTFail("\($0)", line: line) }
        }
        assertNothingWritten(line: line)
        XCTAssertEqual(liveToken, "live-a", line: line)
    }

    private func putOnTheLoginOfAnother(expiresAt: Double = 2_000_000_000_000) throws -> Putting {
        store(login: "live-a", of: a)
        let shared = credential(access: "shared", expiresAt: expiresAt, refresh: "r-shared")
        store(login: "shared", of: b)
        store(login: "shared", of: c)
        keychain.contents[Slot.parked(b.id)] = shared
        keychain.contents[Slot.parked(c.id)] = shared
        owners.value = ["shared": says(b)]
        anthropic.hold()
        let putting = putOn(c)
        runTheMainLoop(until: { profilesAsked.value.last == "shared" })

        return putting
    }

    func testTheAnswerCountsAlsoWhenAPollRenewsTheLoginOfTheOtherHolderMeanwhile() throws {
        let putting = try putOnTheLoginOfAnother()

        renewals.noteExchanged("r-shared", in: Slot.parked(b.id))
        keychain.contents[Slot.parked(b.id)] = login("renewed-b")
        finish(putting)

        assertRefusedAsAnothers(putting)
    }

    func testTheAnswerCountsAlsoWhenTheTokenExpiresMeanwhile() throws {
        let expiry = Date().addingTimeInterval(1.5)
        let putting = try putOnTheLoginOfAnother(expiresAt: milliseconds(expiry))
        XCTAssertGreaterThan(expiry, Date(), "the question was asked in time")

        RunLoop.main.run(until: expiry.addingTimeInterval(0.1))
        finish(putting)

        assertRefusedAsAnothers(putting)
    }

    func testAnyHatRemovedDuringTheQuestionStopsTheChange() throws {
        claude.hold()
        let putting = putOn(b)
        waitForTheQuestion(claude)

        try store.remove(c.id)
        finish(putting)

        XCTAssertThrowsError(try XCTUnwrap(putting.settled).get()) {
            guard case SwitchError.hatsChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
        }
        assertNothingWritten()
        XCTAssertEqual(liveToken, "live-a")
    }

    func testAnAnswerThatNobodyUsedStopsTheWrite() throws {
        let operation = store.createOperation { return }
        let configuration = store.findConfigurationOfHats()
        operation.take(.name(StatedName(
            configuration: configuration,
            identity: .account(a.email),
            facts: store.getFacts(in: configuration, readingTheLogin: true)
        )))
        operation.take(.profile(says(c), accessToken: "asked-about"))
        let live = keychain.contents[own]
        let write = { [unowned self] in
            try store.requireNothingHasMoved(from: live, using: configuration)
        }

        try store.within(operation) {
            XCTAssertThrowsError(try write()) {
                guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
            }
            _ = try store.getProfileVerdict(on: login("asked-about"), expecting: b.email)
            XCTAssertNoThrow(try write())
        }
        try store.within(operation) {
            XCTAssertThrowsError(try write(), "each attempt has to use it again")
        }
    }

    func testTheSyncStoresOnlyTheLoginItHasCompared() throws {
        let d = try store.add(email: "d@b.com", browser: .safari)
        try setLive(d, token: "live-d")
        keychain.writes = []
        var isReplaced = false
        keychain.whenRead = { [unowned self] slot in
            guard Thread.isMainThread, slot == own, !isReplaced else { return }
            isReplaced = true
            keychain.contents[own] = login("live-of-another")
        }

        desk.present = { _ in }
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)

        XCTAssertTrue(isReplaced)
        XCTAssertNil(token(of: d))
        assertNothingWritten()
    }

    func testAHatRemovedDuringASyncDoesNotComeBack() throws {
        try setLive(b, token: "live-b")
        claude.hold()
        var isDone = false
        desk.syncWithTheCurrentConfiguration(reportingErrors: false) { _ in isDone = true }
        waitForTheQuestion(claude)

        try store.remove(b.id)
        claude.open()
        runTheMainLoop(until: { isDone })

        XCTAssertNil(store.accounts.first { $0.email == b.email })
        assertNothingWritten()
        XCTAssertEqual(store.activeID, a.id)
    }

    func testReadingTheNameAgainReadsNoKeychainOnTheMainThread() {
        let reads = Locked(0)
        keychain.whenRead = { _ in if Thread.isMainThread { reads.mutate { $0 += 1 } } }

        desk.readAgain()

        XCTAssertEqual(reads.value, 0)
        XCTAssertEqual(desk.shown.identity, .account(a.email))
    }

    func testASyncThatJoinsAWaitingOneKeepsTheLongerLimit() {
        claude.hold()
        desk.syncWithTheCurrentConfiguration(reportingErrors: false) { _ in return }
        waitForTheQuestion(claude)
        system.budgets = []
        var done = 0

        desk.syncWithTheCurrentConfiguration(
            reportingErrors: false,
            within: SessionDiscovery.readerBudget
        ) { _ in done += 1 }
        desk.syncWithTheCurrentConfiguration(reportingErrors: false) { _ in done += 1 }
        claude.open()
        runTheMainLoop(until: { done == 2 })

        XCTAssertEqual(Set(system.budgets), [ProcessTable.budget])
    }

    func testAMenuThatOpensDuringALookIsDrawnOnceWithoutASecondLook() {
        let reads = Locked(0)
        let gate = Gate()
        gate.hold()
        let seen = SeenSessions {
            reads.mutate { $0 += 1 }
            gate.pass()

            return []
        }
        var (answers, drawn) = (0, 0)
        seen.look { _ in answers += 1 }

        for _ in 1...3 { seen.lookAgainWhenOld { drawn += 1 } }
        gate.open()
        runTheMainLoop(until: { answers == 1 })
        _ = ticksOfTheMainThread()

        XCTAssertEqual(drawn, 1)
        XCTAssertEqual(reads.value, 1)
    }
}
