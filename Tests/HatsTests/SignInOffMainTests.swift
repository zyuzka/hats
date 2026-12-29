import XCTest
@testable import Hats

final class SignInOffMainTests: OffMainCase {
    private var flow: LoginFlow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        flow = LoginFlow(store: store, window: window)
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
}
