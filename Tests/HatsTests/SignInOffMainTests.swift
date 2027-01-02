import XCTest
@testable import Hats

final class SignInOffMainTests: OffMainCase {
    private var flow: LoginFlow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        flow = LoginFlow(store: store, window: window, processFile: nil)
        flow.journaling = { _, _ in }
        flow.sayItDidNotStart = { XCTFail("said without need: \($0)") }
        desk.attach(to: flow)
    }

    override func tearDown() {
        claude.open()
        if let flow {
            flow.generations.standDown(flow.generations.dutyHolder)
            flow.cancelTheSignIn()
            runTheMainLoop(until: { !flow.inFlight.isInFlight })
        }
        super.tearDown()
    }

    func testTheWindowOfASignInOpensAfterTheAnswerAndNoSecondOneBegins() throws {
        claude.hold()
        var first: Result<Void, Error>?
        flow.begin(b.id, expecting: b.email) { first = $0 }
        waitForTheQuestion(claude)

        assertTheWindowAnswers()
        XCTAssertFalse(window.isOpen)
        XCTAssertFalse(flow.canStartALogin())
        var second: Result<Void, Error>?
        flow.begin(c.id, expecting: c.email) { second = $0 }
        XCTAssertThrowsError(try second?.get()) { XCTAssertTrue($0 is SignInStarting) }
        XCTAssertFalse(window.isOpen)

        claude.open()
        runTheMainLoop(until: { first != nil })
        XCTAssertNoThrow(try first?.get())
        XCTAssertTrue(window.isOpen)
        XCTAssertEqual(flow.inFlight.attempt?.command.arguments.last, b.email)
        XCTAssertEqual(token(of: a), "live-a", "stored before the sign-in")
    }

    func testALoginThatMovesDuringTheQuestionIsNotStoredAndTheWindowStaysClosed() throws {
        claude.hold()
        var answer: Result<Void, Error>?
        flow.begin(b.id, expecting: b.email) { answer = $0 }
        waitForTheQuestion(claude)

        try setLive(c, token: "live-c")
        claude.open()
        runTheMainLoop(until: { answer != nil })

        XCTAssertThrowsError(try answer?.get()) {
            guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertTrue(keychain.writes.isEmpty)
        XCTAssertFalse(window.isOpen)
        XCTAssertTrue(flow.canStartALogin())
    }

    func testASignInGivenUpBeforeItsWindowNeverOpens() {
        claude.hold()
        var isAnswered = false
        flow.begin(b.id, expecting: b.email) { _ in isAnswered = true }
        waitForTheQuestion(claude)
        var hasResumed = false

        flow.abandonTheSignIn { hasResumed = true }
        XCTAssertFalse(hasResumed, "the next one waits until this one is gone")
        claude.open()
        runTheMainLoop(until: { hasResumed })

        XCTAssertFalse(isAnswered)
        XCTAssertFalse(window.isOpen)
        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertTrue(flow.canStartALogin())
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testASignInCancelledWhileAnotherCopyIsLookedForDoesNotStartAgain() throws {
        files.paths = []
        let failing = try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", login: "exit 127"))
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let copies = Gate()
        copies.hold()
        defer { copies.open() }
        let choose = system.copyForSignIn
        system.copyForSignIn = {
            copies.pass()
            return try choose($0)
        }
        let command = SignInCommand(
            executable: failing,
            arguments: ["auth", "login"],
            environment: ["PATH": "/usr/bin:/bin"]
        )
        try flow.openTheSignIn(command, after: [], expecting: nil)
        waitForTheQuestion(copies)
        XCTAssertTrue(flow.inFlight.isInFlight, "the watch must not take the gap for the end")
        assertTheWindowAnswers()

        flow.cancelTheSignIn()
        XCTAssertFalse(window.isOpen)
        copies.open()
        _ = ticksOfTheMainThread(for: 0.5)

        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertFalse(window.isOpen)
        XCTAssertEqual(flow.inFlight.attempt?.command.executable, failing, "no other copy was started")
    }

    private func add(_ email: String) -> () -> Result<HatAddition.Ending, Error>? {
        let answer = Locked<Result<HatAddition.Ending, Error>?>(nil)
        HatAddition(store: store, login: flow).add(NewHat(name: "New", email: email, browser: .safari)) {
            answer.value = $0
        }

        return { answer.value }
    }

    func testAHatIsAddedAfterTheAnswerAndTakesTheLiveLogin() throws {
        keychain.contents[own] = login("live-d")
        try setName("d@b.com")
        claude.hold()
        let answer = add("d@b.com")
        waitForTheQuestion(claude)

        assertTheWindowAnswers()
        XCTAssertNil(store.accounts.first { $0.email == "d@b.com" })
        XCTAssertFalse(flow.canStartALogin(), "no sign-in begins meanwhile")
        XCTAssertThrowsError(try add("e@b.com")()?.get()) { XCTAssertTrue($0 is SignInStarting) }

        claude.open()
        runTheMainLoop(until: { answer() != nil })
        guard case .tookTheLiveLogin(let hat)? = try answer()?.get() else { return XCTFail("a login is asked for") }
        XCTAssertEqual(hat.name, "New")
        XCTAssertEqual(token(of: hat), "live-d")
        XCTAssertTrue(flow.canStartALogin())
    }

    func testAHatIsNotAddedWithALoginThatMovedDuringTheQuestion() throws {
        keychain.contents[own] = login("live-d")
        try setName("d@b.com")
        claude.hold()
        let answer = add("d@b.com")
        waitForTheQuestion(claude)

        try setLive(c, token: "live-c")
        claude.open()
        runTheMainLoop(until: { answer() != nil })

        XCTAssertThrowsError(try answer()?.get()) {
            guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertNil(store.accounts.first { $0.email == "d@b.com" })
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testAHatOfAnotherAccountNeedsALogin() throws {
        let answer = add("d@b.com")
        runTheMainLoop(until: { answer() != nil })

        guard case .needsALogin(let hat)? = try answer()?.get() else { return XCTFail("nobody is logged in as D") }
        XCTAssertNotNil(store.accounts.first { $0.id == hat.id })
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    private func assertTheSignInStops(
        _ meanwhile: () throws -> Void,
        at gate: Gate,
        _ what: String,
        line: UInt = #line
    ) throws {
        keychain.writes = []
        gate.hold()
        var answer: Result<Void, Error>?
        flow.begin(b.id, expecting: b.email) { answer = $0 }
        waitForTheQuestion(gate, line: line)

        try meanwhile()
        gate.open()
        runTheMainLoop(until: { answer != nil })

        XCTAssertThrowsError(try answer?.get(), what, line: line) {
            guard case SwitchError.liveChangedDuringTheCheck = $0 else {
                return XCTFail("\(what): \($0)", line: line)
            }
        }
        XCTAssertTrue(keychain.writes.isEmpty, what, line: line)
        XCTAssertFalse(window.isOpen, what, line: line)
        XCTAssertFalse(flow.inFlight.isInFlight, what, line: line)
    }

    func testANewLoginThatArrivesDuringTheQuestionIsNeverWrittenOver() throws {
        keychain.contents[own] = nil
        try setNobody()
        try assertTheSignInStops({ try setLive(c, token: "live-c") }, at: claude, "nobody was logged in")

        try setLive(b, token: "live-b")
        try assertTheSignInStops({ try setLive(c, token: "live-c") }, at: claude, "a sign-in to the worn hat")
    }

    func testASignInStopsWhenTheLiveLoginIsGoneAfterTheQuestion() throws {
        try setLive(a, token: "live-unknown")
        owners.value = ["live-unknown": says(a)]

        try assertTheSignInStops({ keychain.contents[own] = nil }, at: anthropic, "the live slot was emptied")
    }

    func testTheLastSyncOfAnEarlierSignInMayNotStoreTheLoginOfTheNextOne() throws {
        claude.hold()
        var hasBegun = false
        flow.begin(b.id, expecting: b.email) { [unowned self] _ in
            hasBegun = true
            claude.hold()
        }
        waitForTheQuestion(claude)
        var isDone = false
        flow.syncWithWorld(false, { nil }, store.findConfigurationOfHats()) { _ in isDone = true }
        claude.open()
        runTheMainLoop(until: { hasBegun })
        XCTAssertTrue(flow.duty().isOnDuty)

        keychain.contents[own] = login("live-d")
        try setName("d@b.com")
        claude.open()
        runTheMainLoop(until: { isDone })

        XCTAssertNil(store.accounts.first { $0.email == "d@b.com" })
    }

    func testAConfirmedLoginOfAnEarlierSignInIsNotStoredOnceTheNextOneRuns() throws {
        keychain.contents[own] = login("live-d")
        try setName("d@b.com")
        let confirmed = CredentialClaim.confirmedByWatch(email: "d@b.com", credential: login("live-d"))
        var claims: [CredentialClaim?] = [confirmed, nil]
        _ = flow.generations.take()
        var isDone = false

        flow.syncWithWorld(false, { claims.removeFirst() }, store.findConfigurationOfHats()) { _ in isDone = true }
        runTheMainLoop(until: { isDone })

        XCTAssertNil(store.accounts.first { $0.email == "d@b.com" })
    }

    func testAHatIsNotAddedWhenTheLiveNameMovedToItOrIsGone() throws {
        let moves: [(String, () throws -> Void, () throws -> Void)] = [
            ("the login moved to the added hat", { [unowned self] in try setLive(a, token: "live-a") }, { [unowned self] in
                keychain.contents[own] = login("live-d")
                try setName("d@b.com")
            }),
            ("the name is gone", { [unowned self] in
                keychain.contents[own] = login("live-d")
                try setName("d@b.com")
            }, { [unowned self] in try setNobody() }),
        ]
        for (what, before, meanwhile) in moves {
            try before()
            claude.hold()
            let answer = add("d@b.com")
            waitForTheQuestion(claude)

            try meanwhile()
            claude.open()
            runTheMainLoop(until: { answer() != nil })

            XCTAssertThrowsError(try answer()?.get(), what) {
                guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\(what): \($0)") }
            }
            XCTAssertNil(store.accounts.first { $0.email == "d@b.com" }, what)
            XCTAssertTrue(keychain.writes.isEmpty, what)
        }
    }

    func testAnAdditionGivenUpShowsNoErrorOfItsLook() {
        let tables = Gate()
        tables.hold()
        defer { tables.open() }
        system.table = { _ in
            tables.pass()
            return nil
        }
        let answer = add("d@b.com")
        waitForTheQuestion(tables)

        flow.abandonTheSignIn {}
        tables.open()
        runTheMainLoop(until: { answer() != nil })

        XCTAssertThrowsError(try answer()?.get()) { XCTAssertTrue($0 is SignInNoLongerWanted, "\($0)") }
    }

    private func assertNoOtherCopyStarts(after meanwhile: () throws -> Void, _ what: String) throws {
        files.paths = []
        let failing = try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", login: "exit 127"))
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let copies = Gate()
        defer { copies.open() }
        let choose = system.copyForSignIn
        defer { system.copyForSignIn = choose }
        system.copyForSignIn = {
            if !$0.isEmpty { copies.pass() }
            return try choose($0)
        }
        copies.hold()
        var said: [Error] = []
        flow.sayItDidNotStart = { said.append($0) }
        try flow.begin(b.id, expecting: b.email)
        waitForTheQuestion(copies)

        try meanwhile()
        copies.open()
        runTheMainLoop(until: { !said.isEmpty || flow.inFlight.attempt?.command.executable != failing })

        XCTAssertEqual(flow.inFlight.attempt?.command.executable, failing, "\(what): no other copy was started")
        XCTAssertEqual(said.count, 1, what)
        XCTAssertFalse(window.isOpen, what)
        XCTAssertTrue(flow.canStartALogin(), what)
    }

    func testAnotherCopyIsNotStartedForARemovedHatOrOverANewLogin() throws {
        try assertNoOtherCopyStarts(after: { try setLive(c, token: "live-c") }, "a login in the terminal")
        try setLive(a, token: "live-a")
        try assertNoOtherCopyStarts(after: { try store.remove(b.id) }, "the hat was removed")
    }

    func testAnotherCopyIsNotStartedForAHatThatGotAnotherBrowser() throws {
        try assertNoOtherCopyStarts(after: {
            var edited = try XCTUnwrap(store.claudeHats.first { $0.id == b.id })
            edited.browser = .chromeProfile("Profile 1")
            try store.update(edited)
        }, "another browser")
    }

    func testAnotherCopyIsStartedAfterHatsItselfHasStoredTheLiveLogin() throws {
        files.paths = []
        let failing = try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", login: "exit 127"))
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))

        try flow.begin(b.id, expecting: b.email)
        runTheMainLoop(until: { flow.inFlight.attempt?.command.executable != failing })

        XCTAssertEqual(token(of: a), "live-a")
        XCTAssertTrue(window.isOpen)
    }

    func testASignInWhoseLiveLoginCannotBeReadAfterTheComparisonDoesNotStart() throws {
        keychain.whenRead = { [unowned self] slot in
            guard Thread.isMainThread, slot == own else { return }
            keychain.readFailures = [own]
        }

        XCTAssertThrowsError(try flow.begin(b.id, expecting: b.email))

        XCTAssertFalse(window.isOpen, "A was compared and not stored")
        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testASignInStopsWhenTheOwnerOfTheLiveLoginIsRemovedMeanwhile() throws {
        try setLive(c, token: "live-unknown")
        owners.value = ["live-unknown": says(c)]
        anthropic.hold()
        var answer: Result<Void, Error>?
        flow.begin(b.id, expecting: b.email) { answer = $0 }
        waitForTheQuestion(anthropic)

        try store.remove(c.id)
        anthropic.open()
        runTheMainLoop(until: { answer != nil })

        XCTAssertThrowsError(try answer?.get()) {
            guard case SwitchError.hatsChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertFalse(window.isOpen)
    }

    func testAHatIsNotAddedToAListThatHasMoved() throws {
        for (what, isLive) in [("it takes the live login", true), ("it needs a login", false)] {
            let extra = try store.add(email: "extra@b.com", browser: .safari)
            keychain.contents[own] = login("live-d")
            try setName(isLive ? "d@b.com" : a.email)
            claude.hold()
            let answer = add("d@b.com")
            waitForTheQuestion(claude)

            try store.remove(extra.id)
            claude.open()
            runTheMainLoop(until: { answer() != nil })

            XCTAssertThrowsError(try answer()?.get(), what) {
                guard case SwitchError.hatsChangedDuringTheCheck = $0 else { return XCTFail("\(what): \($0)") }
            }
            XCTAssertNil(store.accounts.first { $0.email == "d@b.com" }, what)
            XCTAssertNil(createStore().accounts.first { $0.email == "d@b.com" }, "\(what), on the disk")
            XCTAssertTrue(keychain.writes.isEmpty, what)
        }
    }

    func testALoginThatWasNotStoredMakesItsHatNeitherActiveNorShown() throws {
        claude.hold()
        var hasBegun = false
        flow.begin(b.id, expecting: b.email) { [unowned self] _ in
            hasBegun = true
            claude.hold()
        }
        waitForTheQuestion(claude)
        let configuration = store.findConfigurationOfHats()
        var isLeft = false
        flow.syncWithWorld(false, { nil }, configuration) { [unowned self] _ in
            flow.configurationLeft(configuration) { isLeft = true }
        }
        claude.open()
        runTheMainLoop(until: { hasBegun })

        try setLive(b, token: "live-b")
        claude.open()
        runTheMainLoop(until: { isLeft })

        XCTAssertEqual(token(of: b), "stored-\(b.email)")
        XCTAssertEqual(store.activeID, a.id)
        XCTAssertEqual(desk.shown.identity, .account(a.email))
    }

    func testALoginInTheTerminalAfterASignInDoesNotLeaveTheSignedInHatActive() throws {
        try setLive(b, token: "live-b")
        let configuration = store.findConfigurationOfHats()
        let confirmed = CredentialClaim.confirmedByWatch(email: b.email, credential: login("live-b"))
        var stored: String?
        flow.syncWithWorld(false, { confirmed }, configuration) { stored = $0 ?? "-" }
        runTheMainLoop(until: { stored != nil })
        XCTAssertEqual(stored, b.email)
        XCTAssertEqual(store.activeID, a.id)
        let tables = Gate()
        defer { tables.open() }
        let table = system.table
        system.table = {
            tables.pass()
            return table($0)
        }
        tables.hold()
        var isLeft = false
        flow.configurationLeft(configuration) { isLeft = true }
        waitForTheQuestion(tables)

        try setLive(c, token: "stored-c")
        tables.open()
        runTheMainLoop(until: { isLeft })

        XCTAssertEqual(store.activeID, c.id)
        XCTAssertEqual(desk.shown.identity, .account(c.email))
    }
}
