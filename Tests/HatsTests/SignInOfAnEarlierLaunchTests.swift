import XCTest
@testable import Hats

final class SignInOfAnEarlierLaunchTests: OffMainCase {
    private var earlier: LoginFlow!
    private var processFile: URL { home.appendingPathComponent(SignInProcess.name) }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        earlier = LoginFlow(store: store, window: window, processFile: processFile)
        desk.attach(to: earlier)
    }

    override func tearDown() {
        claude.open()
        anthropic.open()
        if let earlier {
            earlier.generations.standDown(earlier.generations.dutyHolder)
            earlier.cancelTheSignIn()
            runTheMainLoop(until: { !earlier.inFlight.isInFlight })
        }
        super.tearDown()
    }

    private func showTheSignInInTheProcessTable(_ command: SignInCommand) {
        let table = system.table
        let row = ([command.executable] + command.arguments).joined(separator: " ")
        system.table = { arguments in
            table(arguments).map {
                $0 + (arguments.contains("pid=,comm=") ? "200 \(command.executable)\n" : "200 00:10 \(row)\n")
            }
        }
        system.argumentsOf = { $0 == 200 ? [command.executable] + command.arguments : nil }
    }

    func testASignInThatAnEarlierLaunchStartedIsNoticedAfterARestart() throws {
        try earlier.begin(b.id, expecting: b.email)
        let attempt = try XCTUnwrap(earlier.inFlight.attempt)
        showTheSignInInTheProcessTable(attempt.command)
        XCTAssertTrue(earlier.duty().isOnDuty, "the launch that started it knows")
        XCTAssertFalse(earlier.canStartALogin())

        let afterTheRestart = LoginFlow(store: createStore(), window: FakeSignInWindow(), processFile: processFile)

        XCTAssertTrue(attempt.run.isRunning, "claude auth login of the earlier launch still waits for the browser")
        XCTAssertTrue(
            afterTheRestart.duty().isOnDuty,
            "the new launch does not know of it and takes any login that appears as settled"
        )
        XCTAssertFalse(afterTheRestart.canStartALogin(), "a second sign-in would start beside it")
    }
}
