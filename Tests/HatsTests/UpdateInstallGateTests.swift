import XCTest
@testable import Hats

final class UpdateInstallGateTests: XCTestCase {
    private var decision: GatewayStopDecision? = .proceed
    private var landings: [(GatewayStopDecision) -> Void] = []
    private var answers: [Bool] = []
    private var asked: [String] = []
    private var notices: [String] = []
    private var installs = 0
    private var changes = 0
    private var gate: UpdateInstallGate?
    private var abortWhileAsking = false
    private var abortBeforeAsking = false

    private func createGate() -> UpdateInstallGate {
        UpdateInstallGate(
            decideTheRestart: { [unowned self] in decision },
            decideAfterALook: { [unowned self] in landings.append($0) },
            confirm: { [unowned self] cost in
                asked.append(cost)
                if abortWhileAsking { gate?.forgetTheWaitingInstall() }
                return answers.isEmpty ? false : answers.removeFirst()
            },
            notify: { [unowned self] title, _ in notices.append(title) },
            beforeAsking: { [unowned self] ask in
                if abortBeforeAsking { gate?.forgetTheWaitingInstall() }
                ask()
            },
            waitingChanged: { [unowned self] in changes += 1 }
        )
    }

    private func install() {
        installs += 1
    }

    func testWithNobodyThroughTheGatewaySparkleRestartsWithoutAQuestion() {
        let gate = createGate()
        let postponed = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)
        XCTAssertFalse(postponed, "not postponing is what lets Sparkle install and relaunch on its own")
        XCTAssertTrue(asked.isEmpty, "nothing is lost, so nobody is asked")
        XCTAssertEqual(
            installs,
            0,
            "Sparkle carries on by itself; the gate does not call the handler as well"
        )
        XCTAssertFalse(gate.hasAnInstallWaiting)
    }

    func testLaterKeepsTheInstallWithoutRunningIt() {
        decision = .ask("1 live session")
        answers = [
            false,
        ]
        let gate = createGate()
        let postponed = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)
        XCTAssertTrue(postponed)
        XCTAssertEqual(
            asked,
            [
                "1 live session",
            ]
        )
        XCTAssertEqual(
            installs,
            0,
            "Later must not restart Hats"
        )
        XCTAssertTrue(gate.hasAnInstallWaiting, "Sparkle installs the waiting update when Hats quits")
    }

    func testTheNextCheckAsksAgainAndInstallRunsTheKeptInstall() {
        decision = .ask("1 live session")
        answers = [
            false,
            true,
        ]
        let gate = createGate()
        _ = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)
        gate.askAboutTheWaitingInstall()
        XCTAssertEqual(
            asked.count,
            2,
            "Check for Updates while an update waits asks the same question again"
        )
        XCTAssertEqual(installs, 1)
        XCTAssertFalse(gate.hasAnInstallWaiting)
    }

    func testAskingAgainWithNobodyLeftNamesTheWaitingUpdate() {
        decision = .ask("1 live session")
        let gate = createGate()
        _ = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)
        decision = .proceed
        gate.askAboutTheWaitingInstall()
        XCTAssertEqual(
            asked.last,
            HatsCopy.updateWaitsForQuit,
            "with no session at risk the question still asks before quitting Hats"
        )
        XCTAssertEqual(installs, 0)
    }

    func testAnAbortedSessionForgetsTheWaitingInstall() {
        decision = .ask("1 live session")
        let gate = createGate()
        _ = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)
        gate.forgetTheWaitingInstall()
        gate.askAboutTheWaitingInstall()
        XCTAssertFalse(gate.hasAnInstallWaiting)
        XCTAssertEqual(
            asked.count,
            1,
            "a handler from an ended session installs nothing, so it is not offered"
        )
    }

    func testASessionThatEndedWhileTheQuestionWasOpenIsNotKeptByLater() {
        decision = .ask("1 live session")
        abortWhileAsking = true
        let gate = createGate()
        self.gate = gate

        _ = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)

        XCTAssertFalse(gate.hasAnInstallWaiting,
                       "Sparkle ended the session while Hats asked; keeping its handler would offer a dead "
                           + "install on every Check for Updates until Hats restarts")
        XCTAssertEqual(asked.count, 1)
    }

    func testAnInstallAnsweredAfterTheSessionEndedRunsNothing() {
        decision = .ask("1 live session")
        abortWhileAsking = true
        answers = [
            true,
        ]
        let gate = createGate()
        self.gate = gate

        _ = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)

        XCTAssertEqual(installs, 0, "the handler belongs to a session that is gone")
    }

    func testLaterAndForgettingBothSayTheWaitingStateChanged() {
        decision = .ask("1 live session")
        let gate = createGate()
        _ = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)
        XCTAssertEqual(changes, 1, "Later leaves an update waiting, so the button has to change its title")

        gate.forgetTheWaitingInstall()
        XCTAssertEqual(changes, 2)

        gate.forgetTheWaitingInstall()

        XCTAssertEqual(changes, 2, "forgetting when nothing waits changes nothing, so nothing is redrawn")
    }

    func testASessionThatEndedBeforeTheQuestionOpenedAsksNothing() {
        decision = .ask("1 live session")
        abortBeforeAsking = true
        let gate = createGate()
        self.gate = gate

        let postponed = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)

        XCTAssertTrue(postponed)
        XCTAssertTrue(asked.isEmpty,
                      "Sparkle ended the session in the hop before the question; asking about a restart "
                          + "for it would offer an install that cannot happen")
        XCTAssertFalse(gate.hasAnInstallWaiting)
        XCTAssertEqual(installs, 0)
    }

    func testWithoutAFreshAnswerTheInstallWaitsForTheLookAndThenRuns() {
        decision = nil
        let gate = createGate()

        XCTAssertTrue(gate.shouldPostponeTheRestart(version: "0.4.1", install: install))
        XCTAssertEqual(installs, 0, "nobody has looked at the sessions yet")
        landings.first?(.proceed)

        XCTAssertEqual(landings.count, 1)
        XCTAssertEqual(installs, 1, "nothing is at risk, so the install goes on by itself")
        XCTAssertTrue(asked.isEmpty)
    }

    func testALookThatFindsASessionAsksBeforeTheInstall() {
        decision = nil
        let gate = createGate()

        _ = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)
        landings.first?(.ask("1 live session"))

        XCTAssertEqual(asked, ["1 live session"])
        XCTAssertEqual(installs, 0)
        XCTAssertTrue(gate.hasAnInstallWaiting)
    }

    func testALookThatLandsAfterTheSessionEndedInstallsNothing() {
        decision = nil
        let gate = createGate()

        _ = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)
        gate.forgetTheWaitingInstall()
        landings.first?(.proceed)

        XCTAssertEqual(installs, 0)
    }

    func testTheWaitingInstallAsksOnceAfterItsLook() {
        decision = .ask("1 live session")
        let gate = createGate()
        _ = gate.shouldPostponeTheRestart(version: "0.4.1", install: install)
        decision = nil

        gate.askAboutTheWaitingInstall()
        gate.askAboutTheWaitingInstall()
        XCTAssertEqual(landings.count, 1, "a second press starts no second look")
        XCTAssertEqual(asked.count, 1)
        landings.first?(.proceed)

        XCTAssertEqual(asked, ["1 live session", HatsCopy.updateWaitsForQuit])
    }

    func testTheSameVersionIsAnnouncedOnce() {
        let gate = createGate()
        gate.announceOnce(version: "0.4.1")
        gate.announceOnce(version: "0.4.1")
        gate.announceOnce(version: "0.4.2")
        XCTAssertEqual(
            notices,
            [
                "Hats 0.4.1 is out",
                "Hats 0.4.2 is out",
            ],
            "Remind Me Later brings the same window back every six hours, the notification only once"
        )
    }
}
