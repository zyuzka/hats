import XCTest
@testable import Hats

final class FakeSignInWindow: SignInWindowFace {
    private(set) var isOpen = false
    private(set) var model: SignInModel?
    var wasClosedByAPerson: () -> Void = {}

    func show(_ model: SignInModel) {
        isOpen = true
        self.model = model
    }

    func close() { isOpen = false }
}

final class SignInStartTests: XCTestCase {
    private var files: ClaudeCopyFiles!
    private let window = FakeSignInWindow()
    private var home = URL(fileURLWithPath: "/")
    private var lines: [(operation: String, details: [String: String])] = []

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty, "a sign-in writes accounts.json and its log through StateDirectory")
        files = try ClaudeCopyFiles()
        home = files.folder.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() {
        CLIState.forgetTheCLIConfiguration()
        files?.removeAll()
    }

    private func createFlow(_ system: FakeSystem) -> LoginFlow {
        let store = AccountStore(
            osAccount: "signin-start-test",
            keychain: FakeKeychain().world(),
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        let flow = LoginFlow(store: store, window: window, processFile: nil)
        flow.journaling = { [unowned self] in lines.append(($0, $1)) }
        flow.sayItDidNotStart = { XCTFail("said without need: \($0.localizedDescription)") }

        return flow
    }

    private func createSystem() -> FakeSystem {
        let system = FakeSystem(home: home.path)
        let copies = files.createCopies()
        system.variables = ["PATH": "/usr/bin:/bin"]
        system.copyForSignIn = { try copies.findForSignIn(after: $0) }
        system.currentCopy = { copies.current }

        return system
    }

    private func createCommand(_ path: String) -> SignInCommand {
        SignInCommand(executable: path, arguments: ["auth", "login"], environment: ["PATH": "/usr/bin:/bin"])
    }

    private func getOperations() -> [String] { lines.map(\.operation) }

    private func wait(for condition: @escaping () -> Bool) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        wait(for: [met], timeout: 15)
    }

    func testBeginningALoginTakesTheCopyThatStarts() throws {
        try files.add("homebrew", ClaudeCopyFiles.stub)
        let working = try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let store = createFlow(createSystem()).store
        let hat = try store.add(email: "a@b.com", browser: .safari)

        let command = try store.beginLogin(hat.id)

        XCTAssertEqual(command.executable, working)
        XCTAssertEqual(command.arguments, ["auth", "login", "--email", "a@b.com"])
    }

    func testACopyDeletedBeforeTheClickIsNotTheOneTheLoginStartsOn() throws {
        let deleted = try files.add("homebrew", ClaudeCopyFiles.working("2.1.355"))
        let other = try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let system = createSystem()
        XCTAssertEqual(try system.copyForSignIn([]).path, deleted)
        let store = createFlow(system).store
        let hat = try store.add(email: "a@b.com", browser: .safari)

        try FileManager.default.removeItem(atPath: deleted)

        XCTAssertEqual(try store.beginLogin(hat.id).executable, other)
    }

    func testACopyThatVanishesAtTheStartIsReplacedOnce() throws {
        let other = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let flow = createFlow(createSystem())

        try flow.openTheSignIn(createCommand("/nonexistent/claude"), after: [], expecting: "a@b.com")

        XCTAssertTrue(window.isOpen)
        XCTAssertTrue(flow.inFlight.isInFlight)
        XCTAssertEqual(getOperations(), ["signIn.startedAgain"])
        XCTAssertEqual(lines.first?.details["path"], other)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testALoginThatEndsWith127StartsOnceMoreOnTheCopyChosenAgain() throws {
        let broken = try files.add("homebrew", ClaudeCopyFiles.withoutInterpreter)
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let flow = createFlow(createSystem())

        try flow.openTheSignIn(createCommand(broken), after: [], expecting: nil)
        wait { self.getOperations() == ["signIn.startedAgain"] }

        XCTAssertTrue(flow.inFlight.isInFlight)
        XCTAssertTrue(window.isOpen)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testEachCopyIsTriedOnceAndEachIsNamedWithItsLastLine() throws {
        let logins = ["echo one; echo; exit 127", "echo two; kill -9 $$", "exit 126"]
        let paths = try logins.enumerated().map { index, login in
            try files.add("copy-\(index)", ClaudeCopyFiles.working("2.1.\(9 - index)", login: login))
        }
        let flow = createFlow(createSystem())
        var said: [String] = []
        flow.sayItDidNotStart = { said.append($0.localizedDescription) }

        try flow.openTheSignIn(createCommand(paths[0]), after: [], expecting: nil)
        wait { !said.isEmpty }

        XCTAssertEqual(said.count, 1)
        for line in [
            "\(paths[0]): exit code 127: one",
            "\(paths[1]): it was stopped by signal 9: two",
            "\(paths[2]): exit code 126",
            "Reinstall Claude Code",
        ] { XCTAssertTrue(said[0].contains(line), "\(line) in \(said[0])") }
        XCTAssertFalse(window.isOpen)
        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertEqual(getOperations(), ["signIn.startedAgain", "signIn.startedAgain", "signIn.notStarted"])
    }

    func testALoginThatReachedThePersonIsAnOrdinaryFailure() throws {
        let address = "echo \"\(SignInTranscript.offer)https://claude.ai/x\"; "
        let link = "https://claude.com/cai/oauth/authorize?code=true"
        let real = "printf 'If the browser didn%st open, visit:\\r\\n\\033]8;;\(link)\\007\(link)\\033]8;;\\007\\r\\n' \"'\"; "
        for (login, code) in [
            (address + "exit 127", nil),
            (real + "exit 127", nil),
            (real + "kill -9 $$", nil),
            ("echo '\(SignInTranscript.prompt)'; exit 127", nil),
            ("read code; exit 127", "c"),
        ] {
            files.paths = []
            let path = try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", login: login))
            try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
            let flow = createFlow(createSystem())
            _ = flow.generations.take()

            try flow.openTheSignIn(createCommand(path), after: [], expecting: nil)
            let model = try XCTUnwrap(window.model)
            if let code { model.submit(code) }
            wait { flow.inFlight.run?.ending != nil }

            XCTAssertEqual(getOperations(), [], login)
            XCTAssertNotNil(model.trouble, login)
            XCTAssertFalse(model.transcript.text.isEmpty, login)
            XCTAssertTrue(window.isOpen, login)
            XCTAssertFalse(flow.inFlight.isInFlight, login)
            XCTAssertNotEqual(flow.generations.dutyHolder, 0, "the watch goes on: \(login)")
        }
    }

    func testALineWithAnAddressNeverReachesTheReason() throws {
        let path = try files.add("local", ClaudeCopyFiles.working(
            "2.1.354",
            login: "printf 'the cause\\r\\nsee file://secret\\r\\n'; exit 127"
        ))
        let flow = createFlow(createSystem())
        var said: [String] = []
        flow.sayItDidNotStart = { said.append($0.localizedDescription) }

        try flow.openTheSignIn(createCommand(path), after: [], expecting: nil)
        wait { !said.isEmpty }

        XCTAssertTrue(said[0].contains("exit code 127: the cause\n"), said[0])
        XCTAssertFalse(said[0].contains("secret"), said[0])
    }

    func testACopyUnderAnUntidyPathIsStillTriedOnce() throws {
        let path = try files.add("homebrew", ClaudeCopyFiles.working("2.1.354", login: "exit 127"))
        let untidy = path.replacingOccurrences(of: "/homebrew/", with: "/homebrew/./")
        files.paths = [untidy]
        let flow = createFlow(createSystem())
        var said: [String] = []
        flow.sayItDidNotStart = { said.append($0.localizedDescription) }

        try flow.openTheSignIn(createCommand(untidy), after: [], expecting: nil)
        wait { !said.isEmpty }

        XCTAssertTrue(said[0].contains("\(untidy): exit code 127"), said[0])
        XCTAssertEqual(getOperations(), ["signIn.notStarted"])
    }

    func testAChooserThatRepeatsItselfIsNotFollowed() {
        let system = FakeSystem(home: home.path)
        var asked = 0
        system.copyForSignIn = { tried in
            asked += 1
            guard asked < 5 else { throw SwitchError.cliNotFound }
            return ClaudeCopy(path: "/nonexistent/claude", file: "/nonexistent/claude", version: [2, 1], choice: 1)
        }

        XCTAssertThrowsError(
            try createFlow(system).openTheSignIn(createCommand("/nonexistent/claude"), after: [], expecting: nil)
        )
        XCTAssertEqual(asked, 1)
    }

    func testACopyThatFailedItsVersionIsAskedOncePerLogin() throws {
        let count = files.folder.appendingPathComponent("count").path
        try files.add("usr", "#!/bin/sh\necho x >> '\(count)'\nexit 1\n")
        for (index, place) in ["homebrew", "local"].enumerated() {
            try files.add(place, ClaudeCopyFiles.working("2.1.\(9 - index)", login: "exit 127"))
        }
        let system = createSystem()
        system.status = loggedIn(as: "b@b.com")
        let flow = createFlow(system)
        var said: [String] = []
        flow.sayItDidNotStart = { said.append($0.localizedDescription) }
        let hat = try flow.store.add(email: "a@b.com", browser: .safari)

        try flow.begin(hat.id, expecting: hat.email)
        wait { !said.isEmpty }

        XCTAssertEqual(try String(contentsOfFile: count, encoding: .utf8), "x\n")
        XCTAssertEqual(said[0].components(separatedBy: "/claude: ").count, 4, "all three are named: \(said[0])")
    }

    func testTheLoginStartsOnTheCopyTheStatusMovedTo() throws {
        try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", status: "exit 127", login: "exec cat"))
        let other = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let copies = files.createCopies()
        let system = createSystem()
        system.copyForSignIn = { try copies.findForSignIn(after: $0) }
        system.currentCopy = { copies.current }
        system.askStatus = { CLI.findStatus(from: copies) }
        let flow = createFlow(system)
        let hat = try flow.store.add(email: "a@b.com", browser: .safari)

        try flow.begin(hat.id, expecting: hat.email)

        XCTAssertEqual(flow.inFlight.attempt?.command.executable, other)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testALoginDoesNotStartOnACopyTheStatusSearchTurnedDown() throws {
        let asked = files.folder.appendingPathComponent("asked").path
        try files.add("local", """
        #!/bin/sh
        case "$*" in
        --version) [ -e '\(asked)' ] && exit 1; echo 2.1.354 ;;
        "auth status"*) echo x > '\(asked)'; exit 127 ;;
        *) exec cat ;;
        esac

        """)
        let copies = files.createCopies()
        let system = createSystem()
        system.copyForSignIn = { try copies.findForSignIn(after: $0) }
        system.currentCopy = { copies.current }
        system.askStatus = { CLI.findStatus(from: copies) }
        let flow = createFlow(system)
        flow.sayItDidNotStart = { _ in }
        let hat = try flow.store.add(email: "a@b.com", browser: .safari)

        XCTAssertThrowsError(try flow.begin(hat.id, expecting: hat.email))

        XCTAssertTrue(FileManager.default.fileExists(atPath: asked), "the status was asked")
        XCTAssertFalse(flow.inFlight.isInFlight)
    }

    func testACopySkippedDuringARetryIsNotAskedAgain() throws {
        let count = files.folder.appendingPathComponent("count").path
        let known = try files.add(".local/bin", ClaudeCopyFiles.working("2.1.355", login: "exit 127"))
        try files.add("bad", "#!/bin/sh\necho x >> '\(count)'\nexit 1\n")
        try files.add("other", ClaudeCopyFiles.working("2.1.354", login: "exit 127"))
        let flow = createFlow(createSystem())
        var said: [String] = []
        flow.sayItDidNotStart = { said.append($0.localizedDescription) }

        try flow.openTheSignIn(createCommand(known), after: [], expecting: nil)
        wait { !said.isEmpty }

        XCTAssertEqual(try String(contentsOfFile: count, encoding: .utf8), "x\n")
        XCTAssertEqual(said[0].components(separatedBy: "/claude: ").count, 4, "all three are named: \(said[0])")
    }

    func testOnlyASuccessfulLoginIsNoted() throws {
        for (login, noted) in [("exit 0", 1), ("exit 1", 0)] {
            let path = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: login))
            let system = createSystem()
            let flow = createFlow(system)

            try flow.openTheSignIn(createCommand(path), after: [], expecting: nil)
            wait { flow.inFlight.run?.ending != nil }

            wait { flow.inFlight.isInFlight == false }
            let isTold = expectation(description: "every news before this one is told")
            flow.store.turns.tell { isTold.fulfill() }
            wait(for: [isTold], timeout: 10)

            XCTAssertEqual(system.signInsNoted.value, noted, login)
        }
    }

    func testTheMainQueueRunsWhileTheFailureIsOnScreen() throws {
        let path = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exit 127"))
        let flow = createFlow(createSystem())
        var isSaid = false
        var hasTheQueueRun = false
        flow.sayItDidNotStart = { _ in
            DispatchQueue.main.async { hasTheQueueRun = true }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            XCTAssertTrue(hasTheQueueRun, "a dialog inside a block of the main queue stops every other block")
            isSaid = true
        }

        try flow.openTheSignIn(createCommand(path), after: [], expecting: nil)

        wait { isSaid }
    }

    func testACodeNobodyTookStaysInTheWindowWithAReason() throws {
        let path = try files.add("local", ClaudeCopyFiles.working(
            "2.1.354",
            login: "exec 0<&-; echo closed; exec /bin/sleep 60"
        ))
        let flow = createFlow(createSystem())
        try flow.openTheSignIn(
            createCommand(path),
            after: [],
            expecting: nil
        )
        let model = try XCTUnwrap(window.model)
        wait { model.transcript.text.contains("closed") }
        model.code = "the-code"

        model.submit(model.code)

        XCTAssertEqual(model.code, "the-code")
        XCTAssertEqual(model.trouble, HatsCopy.signInCodeNotTaken)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testALoginWhoseCopyFailsMovesToTheOtherOneWithAFreshWindow() throws {
        for login in ["echo first-run; exit 127", "echo first-run; kill -9 $$"] {
            lines = []
            files.paths = []
            let failing = try files.add("homebrew", ClaudeCopyFiles.working("2.1.355", login: login))
            let other = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "echo second-run; exec cat"))
            let system = createSystem()
            let choose = system.copyForSignIn
            let flow = createFlow(system)
            var wasInFlight: [Bool] = []
            system.copyForSignIn = { [unowned flow] in
                wasInFlight.append(flow.world.loginInFlight())
                return try choose($0)
            }

            try flow.openTheSignIn(createCommand(failing), after: [], expecting: nil)
            let model = try XCTUnwrap(window.model)
            model.code = "typed-for-the-first"
            wait { model.transcript.text.contains("second-run") }

            XCTAssertEqual(wasInFlight, [true], "the watch must not take the gap for the end of the login")
            XCTAssertEqual(lines.map { $0.details["path"] }, [other], login)
            XCTAssertFalse(model.transcript.text.contains("first-run"), model.transcript.text)
            XCTAssertEqual(model.code, "")

            model.submit("a-pasted-code")
            wait { model.transcript.text.components(separatedBy: "a-pasted-code").count == 3 }

            flow.cancelTheSignIn()
            wait { !self.window.isOpen }
            XCTAssertEqual(flow.inFlight.run?.ending, .cancelled)
            XCTAssertEqual(getOperations(), ["signIn.startedAgain"], "a cancelled login is not moved, though a signal ended it")
        }
    }

    func testACancelledFirstRunIsNotStartedAgain() throws {
        let path = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let flow = createFlow(createSystem())
        try flow.openTheSignIn(createCommand(path), after: [], expecting: nil)

        flow.cancelTheSignIn()
        wait { !self.window.isOpen }

        XCTAssertEqual(flow.inFlight.run?.ending, .cancelled)
        XCTAssertEqual(getOperations(), [])
    }

    func testARetryThatCannotStartEndsTheWatch() throws {
        let broken = try files.add("homebrew", ClaudeCopyFiles.withoutInterpreter)
        let system = FakeSystem(home: home.path)
        var asked = 0
        system.copyForSignIn = { _ in
            asked += 1
            guard asked == 1 else { throw SwitchError.cliNotFound }
            return ClaudeCopy(path: broken, file: broken, version: [2, 1], choice: 1)
        }
        system.currentCopy = { ClaudeCopy(path: broken, file: broken, version: [2, 1], choice: 1) }
        let flow = createFlow(system)
        var said = 0
        flow.sayItDidNotStart = { _ in said += 1 }
        let hat = try flow.store.add(email: "a@b.com", browser: .safari)

        try flow.begin(hat.id, expecting: hat.email)
        XCTAssertNotEqual(flow.generations.dutyHolder, 0, "the watch has begun")
        wait { said == 1 }

        XCTAssertEqual(flow.generations.dutyHolder, 0)
        XCTAssertEqual(flow.generations.pollHolder, 0)
    }

    func testARefusedLoginIsNotStartedAgain() throws {
        let path = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exit 1"))
        let flow = createFlow(createSystem())

        try flow.openTheSignIn(createCommand(path), after: [], expecting: nil)
        wait { flow.inFlight.run?.ending == .failed(1) }

        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertEqual(getOperations(), [])
        XCTAssertEqual(window.model?.trouble, HatsCopy.signInFailed(1))
        flow.cancelTheSignIn()
    }

    func testWhenNoCopyStartsAfterA127TheWindowClosesAndTheReasonIsSaid() throws {
        let broken = try files.add("homebrew", ClaudeCopyFiles.withoutInterpreter)
        let flow = createFlow(createSystem())
        var said: [String] = []
        flow.sayItDidNotStart = { said.append($0.localizedDescription) }

        try flow.openTheSignIn(createCommand(broken), after: [], expecting: nil)
        wait { !said.isEmpty }

        XCTAssertTrue(said[0].contains(broken), said[0])
        XCTAssertFalse(window.isOpen)
        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertEqual(getOperations(), ["signIn.notStarted"])
    }

    func testALoginThatCannotStartLeavesNoWindowAndOneLine() throws {
        let stub = try files.add("homebrew", ClaudeCopyFiles.stub)
        let flow = createFlow(createSystem())
        let hat = try flow.store.add(email: "a@b.com", browser: .safari)

        XCTAssertThrowsError(try flow.begin(hat.id, expecting: hat.email)) {
            XCTAssertTrue($0.localizedDescription.contains(stub), $0.localizedDescription)
        }

        XCTAssertFalse(window.isOpen)
        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertEqual(getOperations(), ["signIn.notStarted"])
        XCTAssertNil(flow.store.accounts.first?.lastLoginAt)
    }

    func testAStartThatFailsTwiceLeavesNoWindowAndOneLine() throws {
        let system = FakeSystem(home: home.path)
        system.copyForSignIn = { tried in
            guard tried.count < 2 else { throw SwitchError.cliDoesNotStart(tried) }
            return ClaudeCopy(path: "/nonexistent/\(tried.count)/claude", file: "/nonexistent/\(tried.count)/claude", version: [2, 1], choice: 1)
        }
        let flow = createFlow(system)
        let hat = try flow.store.add(email: "a@b.com", browser: .safari)

        XCTAssertThrowsError(try flow.begin(hat.id, expecting: hat.email))

        XCTAssertFalse(window.isOpen)
        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertEqual(getOperations(), ["signIn.startedAgain", "signIn.notStarted"])
    }
}
