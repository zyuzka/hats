import XCTest
@testable import Hats

final class SignInSettledTests: XCTestCase {
    private func world() -> LoginWatchWorld {
        LoginWatchWorld(
            identity: { _ in .account("a@b.com") },
            slot: { _ in .holding(Data("the new credential".utf8)) },
            isDone: { true },
            signInRunning: { false },
            loginInFlight: { false }
        )
    }

    private let configuration = CLIConfiguration(
        variables: [CLIState.configDirVariable: "/tmp/of-the-sign-in"],
        source: .liveCLI,
        home: "/fake-home"
    )

    private func run(_ world: LoginWatchWorld, until deadline: Date = Date().addingTimeInterval(60)) -> LoginWatchRun {
        LoginWatchRun(
            reader: .of(world: world),
            world: world,
            duty: WatchDutyControl(
                isOnDuty: { _ in true },
                isTheCurrent: { _ in true },
                standDown: { _ in },
                stopPolling: { _ in }
            ),
            generation: 1,
            watch: LoginWatch(expecting: "a@b.com", identityBefore: .loggedOut),
            deadline: deadline,
            expecting: "a@b.com",
            using: configuration,
            credentialBefore: .empty
        )
    }

    func testASettledSignInIsAnnouncedSoFreshLimitsCanBeRead() {
        let announced = expectation(description: "the settled sign-in was announced")
        let watch = run(world())
        watch.syncWithWorld = { _, _, _ in "a@b.com" }
        watch.signInSettled = { announced.fulfill() }

        watch.start()

        wait(for: [announced], timeout: 10)
    }

    func testTheFolderOfASettledSignInIsLeftBeforeTheLimitsAreRead() {
        let announced = expectation(description: "the settled sign-in was announced")
        let watch = run(world())
        var steps: [String] = []
        watch.syncWithWorld = { [configuration] _, _, used in
            XCTAssertEqual(used, configuration)
            steps.append("sync")
            return "a@b.com"
        }
        watch.configurationLeft = { [configuration] in
            XCTAssertEqual($0, configuration)
            steps.append("left")
        }
        watch.signInSettled = {
            steps.append("settled")
            announced.fulfill()
        }

        watch.start()
        wait(for: [announced], timeout: 10)

        XCTAssertEqual(
            steps,
            ["sync", "left", "settled"],
            "the poll must not book another folder's usage on this hat"
        )
    }

    func testTheLastSyncOfAnUnnoticedSignInUsesItsConfiguration() {
        let left = expectation(description: "the folder of the sign-in was left")
        let nothingArrived = LoginWatchWorld(
            identity: { _ in .loggedOut },
            slot: { _ in .empty },
            isDone: { false },
            signInRunning: { true },
            loginInFlight: { true }
        )
        let watch = run(nothingArrived, until: Date())
        var used: [CLIConfiguration] = []
        watch.syncWithWorld = { _, claim, configuration in
            XCTAssertNil(claim)
            used.append(configuration)
            return nil
        }
        watch.configurationLeft = { _ in left.fulfill() }

        watch.start()
        wait(for: [left], timeout: 10)

        XCTAssertEqual(used, [configuration])
    }

    func testASignInThatSettlesForSomeoneElseIsNotAnnounced() {
        let announced = expectation(description: "announced")
        announced.isInverted = true
        let watch = run(world())
        watch.syncWithWorld = { _, _, _ in "someone.else@b.com" }
        watch.signInSettled = { announced.fulfill() }

        watch.start()

        wait(for: [announced], timeout: 4)
    }
}
