import XCTest
@testable import Hats

final class SignInInFlightChoiceTests: XCTestCase {
    private let running = SignInInFlightQuestion.of(isPreparing: false)

    func testTheTwoWaysOutAreTheFirstTwoButtons() {
        XCTAssertEqual(running.buttons, ["Show it", "Cancel that sign-in", "Cancel"])
        XCTAssertEqual(running.getChoice(0), .showTheWindow)
        XCTAssertEqual(running.getChoice(1), .abandonIt,
                       "a person who cannot find the window has to be able to drop that sign-in, "
                           + "or the app is a wall — which is how the second account became "
                           + "impossible to add")
    }

    func testAnythingElseLeavesTheSignInAlone() {
        XCTAssertEqual(running.getChoice(2), .leaveItAlone)
        XCTAssertEqual(running.getChoice(7), .leaveItAlone,
                       "an index nobody offered is not a way to start a second sign-in")
    }

    func testAWindowThatIsNotOpenYetIsNotOffered() {
        let question = SignInInFlightQuestion.of(isPreparing: true)

        XCTAssertEqual(question.buttons, ["Cancel that sign-in", "Cancel"])
        XCTAssertEqual((0...2).map(question.getChoice), [.abandonIt, .leaveItAlone, .leaveItAlone])
        XCTAssertFalse(question.text.contains("behind other windows"))
    }

    func testTheRefusalSaysWhereTheWindowIsRatherThanHowTheAppIsBuilt() {
        XCTAssertEqual(
            HatsCopy.signInInFlight,
            "Hats runs one sign-in at a time. Its window may be behind other windows, or on "
                + "another desktop."
        )
    }
}

final class AbandoningASignInTests: XCTestCase {
    private func flow(inFlight: Bool) -> LoginFlow {
        let world = LoginWatchWorld(
            identity: { _ in .loggedOut },
            slot: { _ in .empty },
            isDone: { false },
            signInRunning: { inFlight },
            loginInFlight: { inFlight }
        )

        let store = AccountStore(
            osAccount: "abandon-test",
            keychain: FakeKeychain().world(),
            fetchingTokenIdentity: OfflineProfile.fetch
        )

        return LoginFlow(store: store, world: world, processFile: nil)
    }

    func testWithNothingToAbandonTheWaitingActionRunsAtOnce() {
        let resumed = expectation(description: "the action the person asked for ran")

        flow(inFlight: false).abandonTheSignIn { resumed.fulfill() }

        wait(for: [resumed], timeout: 2)
    }

}
