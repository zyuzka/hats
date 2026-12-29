import XCTest
@testable import Hats

final class GatewayCommandsTests: XCTestCase {
    private var landings: [([Session]?) -> Void] = []
    private var acts: [String] = []
    private var asked = 0
    private var answers: [(Bool) -> Void] = []

    private func run(_ name: String, of commands: GatewayCommands, decision: GatewayStopDecision = .proceed) {
        commands.run(
            deciding: { _ in decision },
            asking: { [unowned self] _, answer in
                asked += 1
                answers.append(answer)
            },
            then: { [unowned self] in acts.append("\(name) \($0)") }
        )
    }

    private func create() -> GatewayCommands { GatewayCommands { [unowned self] in landings.append($0) } }

    func testTwoPressesActOnce() {
        let commands = create()
        run("restart", of: commands, decision: .ask("a session"))
        run("restart", of: commands, decision: .ask("a session"))

        landings.forEach { $0([]) }
        XCTAssertEqual(asked, 1)
        answers.forEach { $0(true) }

        XCTAssertEqual(acts, ["restart true"])
    }

    func testTurningTheGatewayOnDropsAnEarlierTurningOff() {
        let commands = create()
        run("off", of: commands)
        commands.dropTheEarlier()
        landings.forEach { $0([]) }
        XCTAssertEqual(acts, [])

        run("off", of: commands, decision: .ask("a session"))
        landings.last?([])
        commands.dropTheEarlier()
        answers.last?(true)
        XCTAssertEqual(acts, [], "the answer to a question of the past turns nothing off")
    }

    func testAnAnswerAboutOnePortDoesNotCloseAnother() {
        var retired: RetiredListener? = RetiredListener(port: 8787, change: 1)
        var closed = 0
        let release = RetiredListenerRelease(
            find: { retired },
            look: { [unowned self] in landings.append($0) },
            close: { closed += 1 }
        )
        release.start()
        for other in [RetiredListener(port: 8788, change: 2), RetiredListener(port: 8787, change: 3)] {
            retired = other
            landings.last?([])
            XCTAssertEqual(closed, 0)
        }
        landings.removeAll()
        release.start()
        landings.last?([])
        XCTAssertEqual(closed, 1)

        retired = nil
        landings.removeAll()
        release.start()
        XCTAssertTrue(landings.isEmpty, "nothing is retired, so nobody looks")
    }
}
