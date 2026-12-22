import XCTest
@testable import Hats

private final class FakeSignInWindow: SignInWindowFace {
    private(set) var isOpen = false
    var wasClosedByAPerson: () -> Void = {}

    func show(_ model: SignInModel) { isOpen = true }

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
        let flow = LoginFlow(store: store, window: window)
        flow.journaling = { [unowned self] in lines.append(($0, $1)) }

        return flow
    }

    private func createSystem() -> FakeSystem {
        let system = FakeSystem(home: home.path)
        let copies = files.createCopies()
        system.copyForSignIn = { try copies.findForSignIn() }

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
        XCTAssertEqual(try system.copyForSignIn().path, deleted)
        let store = createFlow(system).store
        let hat = try store.add(email: "a@b.com", browser: .safari)

        try FileManager.default.removeItem(atPath: deleted)

        XCTAssertEqual(try store.beginLogin(hat.id).executable, other)
    }

    func testACopyThatVanishesAtTheStartIsReplacedOnce() throws {
        let other = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let flow = createFlow(createSystem())

        try flow.openTheSignIn(createCommand("/nonexistent/claude"), expecting: "a@b.com")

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

        try flow.openTheSignIn(createCommand(broken), expecting: nil)
        wait { self.getOperations() == ["signIn.startedAgain"] }

        XCTAssertTrue(flow.inFlight.isInFlight)
        XCTAssertTrue(window.isOpen)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testALoginThatEndsWith127TwiceStops() throws {
        let path = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exit 127"))
        let flow = createFlow(createSystem())

        try flow.openTheSignIn(createCommand(path), expecting: nil)
        wait { self.getOperations() == ["signIn.startedAgain"] && !flow.inFlight.isInFlight }

        XCTAssertEqual(files.searches, 1, "one second try, not a loop")
        flow.cancelTheSignIn()
        XCTAssertFalse(window.isOpen)
    }

    func testARefusedLoginIsNotStartedAgain() throws {
        let path = try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exit 1"))
        let flow = createFlow(createSystem())

        try flow.openTheSignIn(createCommand(path), expecting: nil)
        wait { flow.inFlight.run?.ending == .failed(1) }

        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertEqual(getOperations(), [])
        flow.cancelTheSignIn()
    }

    func testWhenNoCopyStartsAfterA127TheWindowClosesAndTheReasonIsSaid() throws {
        let broken = try files.add("homebrew", ClaudeCopyFiles.withoutInterpreter)
        let flow = createFlow(createSystem())
        var said: [String] = []
        flow.sayItDidNotStart = { said.append($0.localizedDescription) }

        try flow.openTheSignIn(createCommand(broken), expecting: nil)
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
        system.copyForSignIn = { ClaudeCopy(path: "/nonexistent/claude", version: [2, 1], choice: 1) }
        let flow = createFlow(system)
        let hat = try flow.store.add(email: "a@b.com", browser: .safari)

        XCTAssertThrowsError(try flow.begin(hat.id, expecting: hat.email))

        XCTAssertFalse(window.isOpen)
        XCTAssertFalse(flow.inFlight.isInFlight)
        XCTAssertEqual(getOperations(), ["signIn.startedAgain", "signIn.notStarted"])
    }
}
