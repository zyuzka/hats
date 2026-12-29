import AppKit
import XCTest
@testable import Hats

final class ComparedBeforeEveryPassTests: OffMainCase {
    private func assertRefused(
        _ putting: Putting,
        as expected: (SwitchError) -> Bool,
        _ what: String = "",
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try XCTUnwrap(putting.settled, line: line).get(), what, line: line) {
            guard let error = $0 as? SwitchError, expected(error) else {
                return XCTFail("\(what): \($0)", line: line)
            }
        }
        XCTAssertEqual(keychain.writes.map(\.service), [], what, line: line)
    }

    private func putOnWhileAnthropicIsAsked(_ hat: Account) throws -> Putting {
        try setLive(a, token: "live-unknown")
        owners.value = ["live-unknown": says(a)]
        keychain.writes = []
        anthropic.hold()
        let putting = putOn(hat)
        waitForTheQuestion(anthropic)

        return putting
    }

    func testANewStoredLoginOfTheHatThatIsTakenOffIsNotWrittenOver() throws {
        let putting = try putOnWhileAnthropicIsAsked(b)

        keychain.contents[Slot.parked(a.id)] = login("newer-a")
        finish(putting)

        assertRefused(putting) { if case .liveChangedDuringTheCheck = $0 { true } else { false } }
        XCTAssertEqual(token(of: a), "newer-a")
        XCTAssertTrue(renewals.isEmpty)
    }

    func testAStoredLoginThatMovesDuringTheFirstQuestionStopsTheChangeToo() throws {
        claude.hold()
        let putting = putOn(b)
        waitForTheQuestion(claude)

        keychain.contents[Slot.parked(a.id)] = login("newer-a")
        finish(putting)

        assertRefused(putting) { if case .liveChangedDuringTheCheck = $0 { true } else { false } }
        XCTAssertEqual(token(of: a), "newer-a")
    }

    func testAStoredLoginThatWasNotReadBeforeTheQuestionIsNotWrittenOver() throws {
        var reads = 0
        keychain.failsRead = { [unowned self] service in
            guard service == Slot.parked(a.id) else { return false }
            reads += 1

            return reads == 1
        }
        claude.hold()
        let putting = putOn(b)
        waitForTheQuestion(claude)

        keychain.contents[Slot.parked(a.id)] = login("newer-a")
        finish(putting)

        XCTAssertGreaterThan(reads, 1)
        assertRefused(putting) { if case .liveChangedDuringTheCheck = $0 { true } else { false } }
        XCTAssertEqual(token(of: a), "newer-a")
    }

    private func holdARenewedLogin(of hat: Account, isExchanged: Bool = true) {
        if isExchanged { renewals.noteExchanged("r-\(hat.email)", in: Slot.parked(hat.id)) }
        renewals.hold(
            HeldLogin(
                login: RenewedLogin(
                    accessToken: "minted",
                    refreshToken: "r-minted",
                    expiresAt: Date().addingTimeInterval(3600),
                    refreshExpiresAt: nil,
                    scopes: [],
                    account: nil
                ),
                sentWith: "r-\(hat.email)"
            ),
            waiting: [Slot.parked(hat.id)],
            unwritten: [Slot.parked(hat.id)],
            isStored: false
        )
    }

    func testARenewedLoginOfTheTargetIsNotWrittenWhenTheListHasMoved() throws {
        holdARenewedLogin(of: b)
        claude.hold()
        let putting = putOn(b)
        waitForTheQuestion(claude)

        try store.remove(c.id)
        finish(putting)

        assertRefused(putting) { if case .hatsChangedDuringTheCheck = $0 { true } else { false } }
        XCTAssertEqual(token(of: b), "stored-\(b.email)")
        XCTAssertEqual(renewals.findUnwrittenSlots(), [Slot.parked(b.id)], "the renewed login waits in memory")
    }

    func testAPollThatStoresARenewedLoginOfTheTargetDoesNotStopTheChange() throws {
        holdARenewedLogin(of: b)
        claude.hold()
        let putting = putOn(b)
        waitForTheQuestion(claude)

        let watch = createWatch()
        defer { watch.stop() }
        poll(watch)
        XCTAssertEqual(token(of: b), "minted", "the poll has stored it")
        finish(putting)

        XCTAssertTrue(try XCTUnwrap(putting.settled).get())
        XCTAssertEqual(liveToken, "minted")
    }

    func testAPollThatRenewsAnotherHatAVacationAndANameDoNotStopTheChange() throws {
        let changes: [(String, () throws -> Void)] = [
            ("a renewal that keeps its key", { [unowned self] in
                keychain.contents[Slot.parked(c.id)] = credential(
                    access: "renewed-c",
                    expiresAt: 2_000_000_000_000,
                    refresh: "r-stored-c"
                )
            }),
            ("a renewal", { [unowned self] in
                renewals.noteExchanged("r-stored-c", in: Slot.parked(c.id))
                keychain.contents[Slot.parked(c.id)] = login("renewed-c")
            }),
            ("a vacation", { [unowned self] in try store.setVacation(c.id, on: true, at: Date()) }),
            ("a name", { [unowned self] in
                var renamed = try XCTUnwrap(store.claudeHats.first { $0.id == c.id })
                renamed.name = "Renamed"
                try store.update(renamed)
            }),
        ]
        for (what, change) in changes {
            store(login: "stored-c", of: c)
            store(login: "stored-b", of: b)
            let putting = try putOnWhileAnthropicIsAsked(b)

            try change()
            finish(putting)

            XCTAssertNoThrow(try XCTUnwrap(putting.settled).get(), what)
            XCTAssertEqual(liveToken, "stored-b", what)
        }
    }

    func testARenewalBetweenTheComparisonAndTheWriteIsNotWrittenOver() throws {
        var reads = 0
        keychain.whenRead = { [unowned self] slot in
            guard Thread.isMainThread, slot == Slot.parked(a.id) else { return }
            reads += 1
            guard reads == 3 else { return }
            renewals.noteExchanged("r-\(a.email)", in: slot)
            keychain.contents[slot] = login("renewed-a")
        }

        let putting = putOn(b)
        finish(putting)

        XCTAssertGreaterThan(reads, 3, "read by two comparisons, after the claim, and before the write")
        assertRefused(putting) { if case .liveChangedDuringTheCheck = $0 { true } else { false } }
        XCTAssertEqual(token(of: a), "renewed-a")
    }

    func testALiveLoginThatGoesDuringASyncMakesNoHatActive() throws {
        for (moment, what) in [(1, "after the look"), (2, "after the comparison")] {
            keychain.contents[own] = keychain.contents[Slot.parked(b.id)]
            try setName(b.email)
            var reads = 0
            keychain.whenRead = { [unowned self] slot in
                guard Thread.isMainThread, slot == own else { return }
                reads += 1
                if reads == moment { keychain.contents[own] = nil }
            }

            desk.syncWithTheCurrentConfiguration(reportingErrors: false)

            XCTAssertGreaterThan(reads, moment, what)
            XCTAssertEqual(store.activeID, a.id, what)
        }
    }

    private func cancelTheQuit(of putting: Putting, whileHeld gate: Gate, isAnsweredFirst: Bool) -> Int {
        var answer: ((Bool) -> Void)?
        let quit = QuitFlow(
            turns: store.turns,
            look: { $0([]) },
            findCost: { _ in "a session" },
            confirm: { answer = $1 },
            terminate: { XCTFail("the quit was taken back") }
        )
        var askedBeforeTheWrite: Int?
        keychain.whenWritten = { [statusAsked] _ in
            if askedBeforeTheWrite == nil { askedBeforeTheWrite = statusAsked.value }
        }
        quit.quit()
        if isAnsweredFirst {
            gate.open()
            _ = ticksOfTheMainThread()
        }
        answer?(false)
        finish(putting)

        return askedBeforeTheWrite ?? 0
    }

    func testAQuitTakenBackPreparesTheWholeChangeAgain() throws {
        for isAnsweredFirst in [true, false] {
            store(login: "stored-b", of: b)
            try setLive(a, token: "live-a")
            statusAsked.value = 0
            claude.hold()
            let duringTheName = putOn(b)
            waitForTheQuestion(claude)
            XCTAssertEqual(
                cancelTheQuit(of: duringTheName, whileHeld: claude, isAnsweredFirst: isAnsweredFirst),
                2,
                "the name, answered during the quit: \(isAnsweredFirst)"
            )
            XCTAssertTrue(try XCTUnwrap(duringTheName.settled).get())

            keychain.whenWritten = { _ in }
            store(login: "stored-b", of: b)
            statusAsked.value = 0
            let duringTheProfile = try putOnWhileAnthropicIsAsked(b)
            XCTAssertEqual(
                cancelTheQuit(of: duringTheProfile, whileHeld: anthropic, isAnsweredFirst: isAnsweredFirst),
                2,
                "the profile, answered during the quit: \(isAnsweredFirst)"
            )
            XCTAssertTrue(try XCTUnwrap(duringTheProfile.settled).get())
            XCTAssertTrue(renewals.isEmpty, "a claim is left")
            keychain.whenWritten = { _ in }
        }
    }

    func testAnEditFromAnOpenWindowKeepsWhatChangedMeanwhile() throws {
        _ = NSApplication.shared
        var hasLanded = false
        var isDone = false
        RunLoop.main.perform { [unowned self] in
            guard var edited = store.claudeHats.first(where: { $0.id == b.id }) else { return XCTFail("no hat") }
            DispatchQueue.main.async { [unowned self] in
                store.noteAuthObservation(refused: [b.id], accepted: [])
                hasLanded = true
            }
            let deadline = Date().addingTimeInterval(2)
            while !hasLanded, Date() < deadline {
                RunLoop.main.run(mode: .modalPanel, before: Date().addingTimeInterval(0.01))
            }
            edited.browser = .firefox
            do { try store.update(edited) } catch { XCTFail("\(error)") }
            isDone = true
        }
        runTheMainLoop(until: { isDone })

        XCTAssertTrue(hasLanded, "an answer lands while the window is open")
        let hat = try XCTUnwrap(store.claudeHats.first { $0.id == b.id })
        XCTAssertNotNil(hat.authRefusedAt)
        XCTAssertNotEqual(hat.browser, .safari)
    }
}
