import XCTest
@testable import Hats

final class SignInRenewalTests: OffMainCase {
    private var flow: LoginFlow!
    private let lines = Locked<[(operation: String, details: [String: String])]>([])

    private var slotOfA: String { Slot.parked(a.id) }
    private var writesOfA: [String?] {
        keychain.writes.filter { $0.service == slotOfA }.map { CredentialPayload(raw: $0.data).accessToken }
    }
    private var refusals: [[String: String]] {
        lines.value.filter { $0.operation == "signIn.renewalNotKept" }.map(\.details)
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        flow = LoginFlow(store: store, window: window, processFile: nil)
        flow.journaling = { [lines] operation, details in lines.mutate { $0.append((operation, details)) } }
        flow.sayItDidNotStart = { XCTFail("said without need: \($0)") }
        desk.attach(to: flow)
        for (hat, account) in [(a, "p"), (b, "q")] {
            let hat = try XCTUnwrap(hat)
            let stored = try XCTUnwrap(keychain.contents[Slot.parked(hat.id)])
            store.noteStored(
                hat.id,
                payload: CredentialPayload(raw: stored),
                identity: OwnerSamples.identity(hat, account, "o1")
            )
        }
        try setName(a, "p", "o1")
    }

    override func tearDown() {
        claude.open()
        anthropic.open()
        if let flow {
            flow.generations.standDown(flow.generations.dutyHolder)
            flow.cancelTheSignIn()
            runTheMainLoop(until: { !flow.inFlight.isInFlight })
        }
        super.tearDown()
    }

    private func setName(_ hat: Account, _ account: String, _ organization: String) throws {
        try CLIState.writeIdentity(OwnerSamples.identity(hat, account, organization), to: stateFile)
    }

    private func beginSigningIn(to hat: Account) throws {
        try flow.begin(hat.id, expecting: hat.email)
        keychain.writes = []
        profilesAsked.value = []
    }

    private func waitForReadings(_ count: Int = 3) {
        let before = statusAsked.value
        runTheMainLoop(until: { statusAsked.value >= before + count })
        _ = ticksOfTheMainThread()
    }

    private func assertTheSignInGoesOn(line: UInt = #line) {
        XCTAssertTrue(flow.inFlight.isInFlight, line: line)
        XCTAssertTrue(window.isOpen, line: line)
    }

    private var outcomes: [String?] {
        lines.value.filter { $0.operation == "signIn.renewalSettled" }.map { $0.details["outcome"] }
    }

    private func finishSigningInToB(with login: Data = OwnerSamples.login("live-b", "q", "o1")) throws {
        keychain.contents[own] = login
        try setName(b, "q", "o1")
        runTheMainLoop(until: { store.activeID == b.id })
        XCTAssertEqual(token(of: b), "live-b")
    }

    func testASignInWithNoRenewalStoresNothingMoreInTheEarlierHat() throws {
        try beginSigningIn(to: b)
        waitForReadings()
        XCTAssertEqual(profilesAsked.value, [], "the login has not changed")
        try finishSigningInToB(with: OwnerSamples.login("live-b"))
        waitForReadings()

        XCTAssertEqual(writesOfA, [])
        XCTAssertNil(refusals.first)
        XCTAssertEqual(token(of: a), "live-a")
    }

    func testARenewedLoginIsStoredOnceAndItsHatCanBePutOnAfterTheSignIn() throws {
        try beginSigningIn(to: b)
        let state = try Data(contentsOf: stateFile)
        keychain.contents[own] = OwnerSamples.login("renewed-a", "p", "o1")
        runTheMainLoop(until: { token(of: a) == "renewed-a" })
        waitForReadings()

        XCTAssertEqual(writesOfA, ["renewed-a"], "one renewal is stored once")
        XCTAssertEqual(outcomes, ["kept"])
        XCTAssertEqual(Set(keychain.writes.map(\.service)), [slotOfA], "the live slot is left alone")
        XCTAssertEqual(try Data(contentsOf: stateFile), state)
        XCTAssertEqual(profilesAsked.value, [], "the numbers in the login are the proof")
        XCTAssertEqual(createStore().accounts.first { $0.id == a.id }?.accessExpiresAt,
                       CredentialPayload(raw: OwnerSamples.login("renewed-a")).accessExpires, "on the disk")
        assertTheSignInGoesOn()

        try finishSigningInToB()
        XCTAssertEqual(token(of: a), "renewed-a")
        let putting = putOn(a)
        finish(putting)
        XCTAssertNoThrow(try putting.done?.get())
        XCTAssertEqual(liveToken, "renewed-a")
    }

    func testTheHatWhoseLoginWasStoredIsWatchedAndNotTheOneThatTheFileNames() throws {
        try setName(c.email)
        for slot in [own, slotOfA] { keychain.contents[slot] = OwnerSamples.login("live-a", "p", "o1") }
        owners.value = ["live-a": .identity(OwnerSamples.says(a, "p", "o1"))]
        try beginSigningIn(to: b)
        keychain.contents[own] = OwnerSamples.login("renewed-a", "p", "o1")

        runTheMainLoop(until: { token(of: a) == "renewed-a" })
        XCTAssertNotEqual(token(of: c), "renewed-a")
    }

    func testARenewalIsSeenAlsoWhenTheLoginCouldNotBeReadAtTheStart() throws {
        keychain.readFailures = [own]
        try beginSigningIn(to: b)
        keychain.readFailures = []
        keychain.contents[own] = OwnerSamples.login("renewed-a", "p", "o1")

        runTheMainLoop(until: { token(of: a) == "renewed-a" })
    }

    func testNumbersThatTwoHatsMayShareProveNothingWithoutTheAddress() throws {
        try assertOnlyTheAddressProves(knowing: OwnerSamples.identity(b, "p", "o1"))
    }

    func testAHatThatNobodySignedInToMayBeOfTheSameAccount() throws {
        try assertOnlyTheAddressProves(
            knowing: CLIIdentity(oauthAccount: ["emailAddress": .string(b.email)], userID: nil)
        )
    }

    private func assertOnlyTheAddressProves(knowing identityOfB: CLIIdentity) throws {
        store.noteStored(b.id, payload: CredentialPayload(raw: login("stored-b")), identity: identityOfB)
        try beginSigningIn(to: b)
        keychain.contents[own] = OwnerSamples.login("new-b", "p", "o1")
        waitForReadings()
        XCTAssertEqual(writesOfA, [], "nobody has named the owner")
        XCTAssertEqual(outcomes, [], "and nothing is settled")

        let newer = OwnerSamples.login("newer-b", "p", "o1")
        keychain.contents[own] = newer
        owners.value = [
            "newer-b": .identity(OwnerSamples.says(b, "p", "o1")),
            "renewed-a": .identity(OwnerSamples.says(a, "p", "o1")),
        ]
        runTheMainLoop(until: { outcomes == ["ofAnotherOwner"] })
        XCTAssertEqual(lines.value.last { $0.operation == "signIn.renewalSettled" }?.details["live"], Journal.fingerprint(newer))
        XCTAssertEqual(writesOfA, [])

        keychain.contents[own] = OwnerSamples.login("renewed-a", "p", "o1")
        runTheMainLoop(until: { token(of: a) == "renewed-a" })
    }

    func testALoginRenewedInTheFolderOfASessionIsStored() throws {
        let other = home.appendingPathComponent("other")
        let session = [CLIState.configDirVariable: other.path]
        let slot = CLIState.credentialService(environment: session)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: stateFile, to: other.appendingPathComponent(".claude.json"))
        keychain.contents[slot] = OwnerSamples.login("live-a", "p", "o1")
        running.value = [session]
        forgetTheSessions()
        try beginSigningIn(to: b)
        keychain.contents[slot] = OwnerSamples.login("renewed-a", "p", "o1")

        runTheMainLoop(until: { token(of: a) == "renewed-a" })
    }

    func testAListThatCannotBeSavedDoesNotRepeatTheWriteOfTheLogin() throws {
        try beginSigningIn(to: b)
        let index = home.appendingPathComponent("accounts.json")
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
        keychain.contents[own] = OwnerSamples.login("renewed-a", "p", "o1")
        runTheMainLoop(until: { token(of: a) == "renewed-a" })
        waitForReadings()

        XCTAssertEqual(writesOfA, ["renewed-a"])
        XCTAssertNil(refusals.first)
        XCTAssertTrue(store.hasUnsavedChanges)
    }

    func testThePauseAfterAFailureGrowsAndANewLoginDoesNotWait() {
        var now = Date()
        var asked: [String?] = []
        var failure: Error = OwnerNotTold(reading: "silent")
        let watched = EarlierHatLogin(of: a, now: { now }, journaling: { _, _ in }) { login, _, done in
            asked.append(CredentialPayload(raw: login).accessToken)
            done(.failure(failure))
        }
        func see(_ token: String, after seconds: TimeInterval) -> Int {
            now += seconds
            asked = []
            watched.see(LoginWatchReading(
                identity: .account(a.email),
                slot: .holding(OwnerSamples.login(token)),
                isDone: false,
                signInRunning: true,
                loginInFlight: true
            ))

            return asked.count
        }
        XCTAssertEqual(see("one", after: 0), 1)
        XCTAssertEqual(see("one", after: 0.9), 0)
        XCTAssertEqual(see("one", after: 0.1), 1)
        XCTAssertEqual(see("one", after: 1.9), 0)
        XCTAssertEqual(see("one", after: 0.1), 1)
        XCTAssertEqual(see("two", after: 0), 1, "another login is asked about at once")
        failure = CocoaError(.fileWriteUnknown)
        XCTAssertEqual([see("three", after: 0), see("three", after: 0)], [1, 1], "only a silent server is waited for")
        XCTAssertEqual((1...8).map { EarlierHatLogin.getPause(after: $0) }, [1, 2, 4, 8, 16, 30, 30, 30])
    }

    func testARenewedLoginIsStoredWhenTheSignInIsCancelled() throws {
        try beginSigningIn(to: b)
        keychain.contents[own] = OwnerSamples.login("renewed-a", "p", "o1")
        flow.cancelTheSignIn()
        runTheMainLoop(until: { token(of: a) == "renewed-a" })

        XCTAssertTrue(flow.duty().isOnDuty, "stored by the watch and not by the sync after it")
        XCTAssertEqual(store.activeID, a.id)
        XCTAssertEqual(liveToken, "renewed-a")
    }

    func testOfTwoRenewalsTheLastOneStays() throws {
        try beginSigningIn(to: b)
        for token in ["renewed-1", "renewed-2"] {
            keychain.contents[own] = OwnerSamples.login(token, "p", "o1")
            runTheMainLoop(until: { self.token(of: a) == token })
        }
        waitForReadings()

        XCTAssertEqual(writesOfA, ["renewed-1", "renewed-2"])
    }

    func testALoginOfAnotherOwnerUnderTheEarlierNameIsNotStored() throws {
        try beginSigningIn(to: b)
        for (account, organization) in [("q", "o1"), ("p", "o2")] {
            keychain.contents[own] = OwnerSamples.login("other-\(account)", account, organization)
            waitForReadings()

            XCTAssertEqual(writesOfA, [], "\(account) \(organization)")
        }
        XCTAssertEqual(profilesAsked.value, [])
        XCTAssertEqual(token(of: a), "live-a")
        XCTAssertNil(refusals.first)
    }

    func testTheStoreItselfRefusesALoginWithTheNumbersOfAnotherOwner() throws {
        try beginSigningIn(to: b)
        let other = OwnerSamples.login("other", "q", "o1")
        owners.value = ["other": .identity(OwnerSamples.says(a, "p", "o1"))]
        keychain.contents[own] = other
        var answer: Result<RenewalOutcome, Error>?
        store.keepRenewedLogin(
            RenewalToKeep(
                login: other,
                hat: a.id,
                target: b.id,
                identity: .account(a.email),
                configuration: store.findConfigurationOfHats()
            ),
            requiring: {},
            then: { answer = $0 }
        )
        runTheMainLoop(until: { answer != nil })

        XCTAssertEqual(try answer?.get(), .ofAnotherOwner)
        XCTAssertEqual(writesOfA, [])
    }

    func testALoginWithNoNumbersIsStoredOnlyForTheOwnerThatTheServerNames() throws {
        try beginSigningIn(to: b)
        owners.value = [
            "of-b": .identity(OwnerSamples.says(b, "q", "o1")),
            "of-a-elsewhere": .identity(OwnerSamples.says(a, "p", "o2")),
            "of-a": .identity(OwnerSamples.says(a, "p", "o1")),
        ]
        for token in ["of-b", "of-a-elsewhere"] {
            keychain.contents[own] = OwnerSamples.login(token)
            waitForReadings()

            XCTAssertEqual(writesOfA, [], token)
            XCTAssertEqual(profilesAsked.value.filter { $0 == token }.count, 1, "\(token): asked once")
        }

        keychain.contents[own] = OwnerSamples.login("of-a")
        runTheMainLoop(until: { token(of: a) == "of-a" })
        XCTAssertEqual(writesOfA, ["of-a"])
    }

    func testAHatWithNoNumbersTakesTheLoginOnlyOfTheAccountThatTheServerNames() throws {
        try setName(a.email)
        store.noteStored(
            a.id,
            payload: CredentialPayload(raw: login("live-a")),
            identity: CLIIdentity(oauthAccount: ["emailAddress": .string(a.email)], userID: a.id)
        )
        try beginSigningIn(to: b)
        XCTAssertNil(ClaudeOwner.of(store.claudeHats.first { $0.id == a.id }?.identity))
        let stranger = TokenIdentity(
            email: "stranger@b.com",
            accountUUID: "z",
            organizationUUID: nil,
            organizationName: nil
        )
        owners.value = ["of-b": says(b), "of-a": says(a), "of-a-stranger": .identity(stranger)]
        for token in ["of-b", "of-a-stranger"] {
            keychain.contents[own] = OwnerSamples.login(token)
            waitForReadings()
            XCTAssertEqual(writesOfA, [], token)
            XCTAssertNil(refusals.first, token)
        }

        keychain.contents[own] = OwnerSamples.login("of-a", "p", "o1")
        runTheMainLoop(until: { token(of: a) == "of-a" })
    }

    func testASilentServerLeavesTheStoredLoginAndIsAskedAgain() throws {
        try beginSigningIn(to: b)
        keychain.contents[own] = OwnerSamples.login("renewed-a")
        runTheMainLoop(until: { profilesAsked.value.count >= 3 })
        _ = ticksOfTheMainThread()

        XCTAssertEqual(writesOfA, [])
        XCTAssertEqual(refusals.count, 1, "one line for one reason")
        XCTAssertEqual(refusals.first?["hat"], a.shortNumber)
        assertTheSignInGoesOn()

        owners.value = ["renewed-a": .identity(OwnerSamples.says(a, "p", "o1"))]
        runTheMainLoop(until: { token(of: a) == "renewed-a" })
    }

    func testARefusedWriteDoesNotStopTheSignInAndIsTriedAgain() throws {
        try beginSigningIn(to: b)
        keychain.writeFailures = [slotOfA]
        keychain.contents[own] = OwnerSamples.login("renewed-a", "p", "o1")
        runTheMainLoop(until: { writesOfA.count >= 2 })
        _ = ticksOfTheMainThread()

        XCTAssertEqual(token(of: a), "live-a")
        XCTAssertEqual(refusals.count, 1)
        assertTheSignInGoesOn()

        keychain.writeFailures = []
        runTheMainLoop(until: { token(of: a) == "renewed-a" })
        try finishSigningInToB()
    }

    func testARemovedHatTakesNothing() throws {
        try beginSigningIn(to: b)
        try store.commit { [a] hats, _ in hats.removeAll { $0.id == a?.id } }
        keychain.contents[own] = OwnerSamples.login("renewed-a", "p", "o1")
        waitForReadings()

        XCTAssertEqual(writesOfA, [])
        XCTAssertNil(refusals.first)
        XCTAssertEqual(outcomes, ["hatIsGone"])
        assertTheSignInGoesOn()
    }

    func testALoginOfAHatRemovedDuringItsSignInIsNotStoredByTheNumbersAlone() throws {
        store.noteStored(
            b.id,
            payload: CredentialPayload(raw: login("stored-b")),
            identity: OwnerSamples.identity(b, "p", "o1")
        )
        try beginSigningIn(to: b)
        try store.commit { [b] hats, _ in hats.removeAll { $0.id == b?.id } }
        owners.value = ["new-b": .identity(OwnerSamples.says(b, "p", "o1"))]
        keychain.contents[own] = OwnerSamples.login("new-b", "p", "o1")
        runTheMainLoop(until: { outcomes == ["ofAnotherOwner"] })

        XCTAssertEqual(writesOfA, [])
    }

    func testTheNumberOfTheTargetOutweighsTheAddressOfAHatWithNoNumber() throws {
        store.noteStored(
            a.id,
            payload: CredentialPayload(raw: login("live-a")),
            identity: CLIIdentity(oauthAccount: ["emailAddress": .string(a.email)], userID: a.id)
        )
        try setName(a.email)
        try beginSigningIn(to: b)
        owners.value = ["new-b": .identity(OwnerSamples.says(a, "q", "o1"))]
        keychain.contents[own] = OwnerSamples.login("new-b", "q", "o1")
        runTheMainLoop(until: { outcomes == ["ofAnotherOwner"] })

        XCTAssertEqual(writesOfA, [])
    }

    func testAStoredLoginThatStaysIsNotReportedAsKept() throws {
        try beginSigningIn(to: b)
        let spent = OwnerSamples.login("spent", "p", "o1")
        store.noteExchanged([a.id: [try XCTUnwrap(CredentialPayload(raw: spent).renewalMark)]])
        keychain.contents[own] = spent
        runTheMainLoop(until: { !outcomes.isEmpty })

        XCTAssertEqual(outcomes, ["storedLoginStays"])
        XCTAssertEqual(token(of: a), "live-a")
    }

    func testTheWindowAnswersWhileTheServerIsAsked() throws {
        try beginSigningIn(to: b)
        owners.value = ["renewed-a": .identity(OwnerSamples.says(a, "p", "o1"))]
        anthropic.hold()
        keychain.contents[own] = OwnerSamples.login("renewed-a")
        waitForTheQuestion(anthropic)

        assertTheWindowAnswers()
        waitForReadings()
        XCTAssertEqual(profilesAsked.value, ["renewed-a"], "one question at a time")
        assertTheSignInGoesOn()
        anthropic.open()
        runTheMainLoop(until: { token(of: a) == "renewed-a" })
        waitForReadings()
        XCTAssertEqual(profilesAsked.value, ["renewed-a"], "the readings of the meantime asked nothing more")
    }

    func testALoginThatMovesDuringTheQuestionIsNotStored() throws {
        try beginSigningIn(to: b)
        owners.value = ["renewed-a": .identity(OwnerSamples.says(a, "p", "o1"))]
        anthropic.hold()
        keychain.contents[own] = OwnerSamples.login("renewed-a")
        waitForTheQuestion(anthropic)

        keychain.contents[own] = OwnerSamples.login("live-b", "q", "o1")
        anthropic.open()
        waitForReadings()

        XCTAssertEqual(writesOfA, [])
    }

    func testALoginThatIsGoneBeforeItsTurnIsNotAskedAbout() throws {
        try beginSigningIn(to: b)
        var endTheTurn: (() -> Void)?
        store.turns.take { endTheTurn = $0 }
        keychain.contents[own] = OwnerSamples.login("renewed-a")
        waitForReadings()
        keychain.contents[own] = OwnerSamples.login("live-b", "q", "o1")
        endTheTurn?()
        waitForReadings()

        XCTAssertEqual(profilesAsked.value, [])
        XCTAssertEqual(writesOfA, [])
    }

    func testAWatchThatIsOverStoresNothing() throws {
        try beginSigningIn(to: b)
        owners.value = ["renewed-a": .identity(OwnerSamples.says(a, "p", "o1"))]
        anthropic.hold()
        keychain.contents[own] = OwnerSamples.login("renewed-a")
        waitForTheQuestion(anthropic)

        flow.generations.standDown(flow.generations.dutyHolder)
        anthropic.open()
        _ = ticksOfTheMainThread(for: 1)

        XCTAssertEqual(writesOfA, [])
        XCTAssertNil(refusals.first)
    }

    func testAnEmptiedLoginIsNeitherStoredNorAskedAbout() throws {
        try beginSigningIn(to: b)
        keychain.contents[own] = Data(#"{"claudeAiOauth":{"accessToken":"","refreshToken":""}}"#.utf8)
        waitForReadings()

        XCTAssertEqual(writesOfA, [])
        XCTAssertNil(refusals.first)
    }

    func testASignInToTheWornHatIsLeftToItsOwnSync() throws {
        try beginSigningIn(to: a)
        try setNobody()
        keychain.contents[own] = OwnerSamples.login("new-a", "p", "o1")
        waitForReadings()

        XCTAssertEqual(writesOfA, [], "the name has not come yet, so this sign-in is not complete")
    }
}
