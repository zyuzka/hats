import XCTest
@testable import Hats

final class OwnerQuestionTests: OffMainCase {
    private var questions: [LoginOfAnotherOwner] = []
    private var answers: [Bool] = []
    private var whenAsked: () throws -> Void = {}
    private let one = OwnerSamples.login("one", "p", "o1")
    private let two = OwnerSamples.login("two", "p", "o2")

    override func setUpWithError() throws {
        try super.setUpWithError()
        keychain.contents[Slot.parked(a.id)] = one
        store.noteStored(
            a.id,
            payload: CredentialPayload(raw: one),
            identity: OwnerSamples.identity(a, "p", "o1")
        )
        try setLive(two, "o2")
        keychain.writes = []
        desk.askAboutTheOwner = { [unowned self] found, answer in
            questions.append(found)
            RunLoop.main.perform { [unowned self] in
                do { try whenAsked() } catch { XCTFail("\(error)") }
                answer(answers.isEmpty ? false : answers.removeFirst())
            }
        }
    }

    private func setLive(_ login: Data, _ organization: String) throws {
        keychain.contents[own] = login
        try CLIState.writeIdentity(OwnerSamples.identity(a, "p", organization), to: stateFile)
    }

    private var ownerOfA: ClaudeOwner? { ClaudeOwner.of(store.claudeHats.first { $0.id == a.id }?.identity) }

    private func assertNothingWasWritten(line: UInt = #line) {
        XCTAssertEqual(token(of: a), "one", line: line)
        XCTAssertEqual(liveToken, "two", line: line)
        XCTAssertEqual(NamedOwner.of(CLIState.readIdentity(at: stateFile))?.organization, "Name of o2", line: line)
        XCTAssertTrue(keychain.writes.isEmpty, line: line)
        XCTAssertEqual(desk.shown.identity, .account(a.email), line: line)
    }

    func testAClickAsksAndReplaceFinishesTheSameChange() {
        answers = [true]

        let putting = putOn(b)
        finish(putting)

        XCTAssertEqual(try putting.done?.get(), true)
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(questions.first?.live.organization, "Name of o2")
        XCTAssertEqual(token(of: a), "two")
        XCTAssertEqual(ownerOfA?.organizationUUID, "o2")
        XCTAssertEqual(liveToken, "stored-\(b.email)")
        XCTAssertFalse(desk.isSwitching)
    }

    func testCancelLeavesEverythingAsItWas() {
        answers = [false]
        whenAsked = { [unowned self] in
            assertNothingWasWritten()
            XCTAssertTrue(desk.isSwitching, "no other change starts under the question")
        }

        let putting = putOn(b)
        finish(putting)

        XCTAssertThrowsError(try putting.done?.get()) { XCTAssertTrue($0.isAboutAnotherOwner) }
        XCTAssertNotNil(putting.settled)
        XCTAssertEqual(questions.count, 1)
        assertNothingWasWritten()
        XCTAssertFalse(desk.isSwitching)
    }

    func testALoginThatChangedUnderTheQuestionIsAskedAboutAgain() {
        answers = [true, false]
        whenAsked = { [unowned self] in
            if questions.count == 1 { try setLive(OwnerSamples.login("three", "p", "o3"), "o3") }
        }

        let putting = putOn(b)
        finish(putting)

        XCTAssertEqual(questions.map(\.live.owner.organizationUUID), ["o2", "o3"])
        XCTAssertEqual(token(of: a), "one")
        XCTAssertEqual(liveToken, "three")
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testTheSwitchOfItsOwnAsksNobodyAndWritesNothing() {
        let putting = putOn(b, isByHand: false)
        finish(putting)

        XCTAssertThrowsError(try putting.done?.get()) { XCTAssertTrue($0.isAboutAnotherOwner) }
        XCTAssertTrue(questions.isEmpty)
        assertNothingWasWritten()
        XCTAssertFalse(desk.isSwitching)
        XCTAssertNotNil(store.anotherOwners.find(of: a.id, knowing: nil, readAt: nil))
    }

    func testASyncAsksNobodyAndShowsNoWindow() {
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)

        XCTAssertTrue(questions.isEmpty)
        assertNothingWasWritten()
    }

    func testAHatWhoseStoredLoginTheListForgotIsNotAskedAboutByASync() throws {
        try store.commit { [a] accounts, _ in
            for index in accounts.indices where accounts[index].id == a?.id {
                accounts[index].hasStoredCredentials = false
            }
        }

        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        var isDone = false
        desk.syncASignIn(
            using: store.findConfigurationOfHats(),
            reportingErrors: true,
            claiming: { nil },
            then: { _ in isDone = true }
        )
        runTheMainLoop(until: { isDone })

        XCTAssertTrue(questions.isEmpty)
        assertNothingWasWritten()
    }

    func testARefusalMetByASyncIsNotPresented() throws {
        let found = try XCTUnwrap(OwnerSamples.found(("p", "o1", nil), ("p", "o2", nil)))

        XCTAssertNil(desk.findReconciled(in: .failure(SwitchError.loginOfAnotherOwner(found)), reportingErrors: true))
        XCTAssertNotNil(desk.lastTrouble)
    }

    private func takeTheSignIn() -> String? {
        let claim = CredentialClaim.confirmedByWatch(email: a.email, credential: keychain.contents[own] ?? Data())
        var isDone = false
        var reconciled: String?
        desk.syncASignIn(
            using: store.findConfigurationOfHats(),
            reportingErrors: false,
            claiming: { claim },
            then: {
                reconciled = $0
                isDone = true
            }
        )
        runTheMainLoop(until: { isDone })

        return reconciled
    }

    func testAfterASignInReplaceStoresTheNewLogin() {
        answers = [true]

        XCTAssertEqual(takeTheSignIn(), a.email)

        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(token(of: a), "two")
        XCTAssertEqual(ownerOfA?.organizationUUID, "o2")
    }

    func testAWriteThatFailsAfterReplaceIsShownAndNotAskedAboutAgain() {
        answers = [true]
        keychain.writeFailures = [Slot.parked(a.id)]
        var shown: [Error] = []
        desk.present = { shown.append($0) }

        XCTAssertEqual(takeTheSignIn(), a.email, "the watch ends")

        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(token(of: a), "one")
    }

    func testANameThatCannotBeReadAfterReplaceIsShownAndNotAskedAboutAgain() {
        answers = [true]
        whenAsked = { [unowned self] in system.askStatusUsing = { _ in nil } }
        var shown: [Error] = []
        desk.present = { shown.append($0) }

        XCTAssertEqual(takeTheSignIn(), a.email, "the watch ends")

        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(token(of: a), "one")
    }

    func testAStoredLoginThatChangedUnderTheQuestionIsAskedAboutAgain() {
        answers = [true, false]
        whenAsked = { [unowned self] in
            keychain.contents[Slot.parked(a.id)] = OwnerSamples.login("one-renewed", "p", "o1")
        }

        let putting = putOn(b)
        finish(putting)

        XCTAssertEqual(questions.count, 2)
        XCTAssertEqual(token(of: a), "one-renewed")
    }

    func testAfterASignInCancelKeepsTheStoredLoginAndEndsTheWatch() {
        answers = [false]

        XCTAssertEqual(takeTheSignIn(), a.email, "the watch has seen its login, so it does not ask every second")

        XCTAssertEqual(questions.count, 1)
        assertNothingWasWritten()
    }

    func testTheMenuNamesTheHatOfTheSignInAlsoAfterCancel() throws {
        try setLive(b, token: "live-b")
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        XCTAssertEqual(desk.shown.identity, .account(b.email))
        try setLive(two, "o2")
        answers = [false]

        XCTAssertEqual(takeTheSignIn(), a.email)

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertEqual(token(of: a), "one")
    }

    private func createFlow() throws -> LoginFlow {
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let flow = LoginFlow(store: store, window: window, processFile: nil)
        flow.journaling = { _, _ in }
        desk.attach(to: flow)

        return flow
    }

    private func end(_ flow: LoginFlow) {
        flow.generations.standDown(flow.generations.dutyHolder)
        flow.cancelTheSignIn()
        runTheMainLoop(until: { !flow.inFlight.isInFlight })
    }

    func testASignInToAnotherHatAsksBeforeItsWindow() throws {
        let flow = try createFlow()
        defer { end(flow) }
        answers = [true]
        whenAsked = { [unowned self] in
            assertNothingWasWritten()
            XCTAssertFalse(window.isOpen)
            XCTAssertFalse(flow.canStartALogin())
        }

        try flow.begin(b.id, expecting: b.email)

        XCTAssertEqual(questions.count, 1)
        XCTAssertTrue(window.isOpen)
        XCTAssertEqual(token(of: a), "two")
    }

    func testASignInDoesNotStartWhenTheLoginItAskedAboutIsGone() throws {
        let flow = try createFlow()
        answers = [true]
        whenAsked = { [unowned self] in try setLive(b, token: "not-stored-of-b") }
        var refusal: Error?

        flow.begin(b.id, expecting: b.email) { if case .failure(let error) = $0 { refusal = error } }
        runTheMainLoop(until: { refusal != nil })

        guard case SwitchError.liveMoved? = refusal else { return XCTFail("\(String(describing: refusal))") }
        XCTAssertFalse(window.isOpen)
        XCTAssertEqual(liveToken, "not-stored-of-b")
    }

    func testCancelStartsNoSignInAndSaysNothingMore() throws {
        let flow = try createFlow()
        answers = [false]

        flow.begin(b.id, expecting: b.email) { XCTFail("a second window would open: \($0)") }
        runTheMainLoop(until: { questions.count == 1 && flow.canStartALogin() })

        XCTAssertFalse(window.isOpen)
        assertNothingWasWritten()
    }

    func testASignInGivenUpUnderTheQuestionDoesNotStart() throws {
        let flow = try createFlow()
        answers = [true]
        var hasResumed = false
        whenAsked = { flow.abandonTheSignIn { hasResumed = true } }

        flow.begin(b.id, expecting: b.email) { XCTFail("\($0)") }
        runTheMainLoop(until: { hasResumed })

        XCTAssertFalse(window.isOpen)
        assertNothingWasWritten()
    }
}
