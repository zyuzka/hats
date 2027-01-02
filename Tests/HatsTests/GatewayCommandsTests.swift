import XCTest
@testable import Hats

final class GatewayCommandsTests: XCTestCase {
    private var landings: [([Session]?) -> Void] = []
    private var acts: [String] = []
    private var asked = 0
    private var windows: [() -> Void] = []

    private func run(_ name: String, of commands: GatewayCommands, decision: GatewayStopDecision = .proceed) {
        commands.run(
            deciding: { _ in decision },
            beforeAsking: { [unowned self] in windows.append($0) },
            hasConfirmed: { [unowned self] _ in
                asked += 1

                return true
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
        windows.forEach { $0() }

        XCTAssertEqual(asked, 1)
        XCTAssertEqual(acts, ["restart true"])
    }

    func testAPressBeforeTheWindowOpensLeavesOneWindow() {
        let commands = create()
        run("restart", of: commands, decision: .ask("a session"))
        landings.last?([])

        run("restart", of: commands, decision: .ask("a session"))
        landings.last?([])
        windows.forEach { $0() }

        XCTAssertEqual(windows.count, 2, "both were on their way")
        XCTAssertEqual(asked, 1)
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
        windows.last?()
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
