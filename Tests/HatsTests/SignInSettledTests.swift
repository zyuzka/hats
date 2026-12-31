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

    private func run(
        _ world: LoginWatchWorld,
        until deadline: Date = Date().addingTimeInterval(60),
        isOnDuty: @escaping (Int) -> Bool = { _ in true }
    ) -> LoginWatchRun {
        LoginWatchRun(
            reader: .of(world: world),
            world: world,
            duty: WatchDutyControl(
                isOnDuty: isOnDuty,
                isTheCurrent: { _ in true },
                standDown: { _ in },
                stopPolling: { _ in }
            ),
            generation: 1,
            watch: LoginWatch(expecting: "a@b.com", identityBefore: .loggedOut),
            deadline: deadline,
            expecting: "a@b.com",
            hat: "AAAAAAAA-1111",
            using: configuration,
            credentialBefore: .empty
        )
    }

    func testTheLinesOfTheWatchNameTheExpectedHat() {
        for (isOnDuty, expected) in [(true, ["login.notObserved", "login.timedOut"]), (false, ["login.watchSuperseded"])] {
            let ended = expectation(description: "the watch ended")
            var lines: [(String, [String: String])] = []
            var still = world()
            still.isDone = { false }
            let watch = run(still, until: .distantPast, isOnDuty: { _ in isOnDuty })
            watch.journaling = {
                lines.append(($0, $1))
                if $0 == expected.last { ended.fulfill() }
            }

            watch.start()

            wait(for: [ended], timeout: 10)
            XCTAssertEqual(lines.map(\.0), expected)
            for (operation, details) in lines {
                XCTAssertEqual(details["expecting"], "a@b.com", operation)
                XCTAssertEqual(details["hat"], "AAAAAAAA", operation)
            }
        }
    }

    func testASettledSignInIsAnnouncedSoFreshLimitsCanBeRead() {
        let announced = expectation(description: "the settled sign-in was announced")
        let watch = run(world())
        watch.syncWithWorld = { $3("a@b.com") }
        watch.signInSettled = { announced.fulfill() }

        watch.start()

        wait(for: [announced], timeout: 10)
    }

    func testAWatchThatIsOverHasNoClaimAnyMore() {
        let asked = expectation(description: "the sync was asked")
        var isOnDuty = true
        let watch = run(world(), isOnDuty: { _ in isOnDuty })
        watch.syncWithWorld = { _, claim, _, _ in
            XCTAssertEqual(claim()?.isConfirmed, true)
            isOnDuty = false
            XCTAssertNil(claim(), "the next sign-in is on duty when the sync lands")
            asked.fulfill()
        }

        watch.start()

        wait(for: [asked], timeout: 10)
    }

    func testTheFolderOfASettledSignInIsLeftBeforeTheLimitsAreRead() {
        let announced = expectation(description: "the settled sign-in was announced")
        let watch = run(world())
        var steps: [String] = []
        watch.syncWithWorld = { [configuration] _, _, used, done in
            XCTAssertEqual(used, configuration)
            steps.append("sync")
            done("a@b.com")
        }
        watch.configurationLeft = { [configuration] left, done in
            XCTAssertEqual(left, configuration)
            steps.append("left")
            done()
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
        watch.syncWithWorld = { _, claim, configuration, done in
            XCTAssertNil(claim())
            used.append(configuration)
            done(nil)
        }
        watch.configurationLeft = { _, done in
            left.fulfill()
            done()
        }

        watch.start()
        wait(for: [left], timeout: 10)

        XCTAssertEqual(used, [configuration])
    }

    func testASignInThatSettlesForSomeoneElseIsNotAnnounced() {
        let announced = expectation(description: "announced")
        announced.isInverted = true
        let watch = run(world())
        watch.syncWithWorld = { $3("someone.else@b.com") }
        watch.signInSettled = { announced.fulfill() }

        watch.start()

        wait(for: [announced], timeout: 4)
    }
}
