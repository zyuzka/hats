import XCTest
@testable import Hats

final class CodexQuestionQueueTests: XCTestCase {
    private let home = CodexFixture.home()
    private let quiet = CodexGatewayQuiet()
    private let door = CodexQuietDoor()
    private let work = CodexFixture.ticket("hat-work", CodexFixture.work)
    private let personal = CodexFixture.ticket("hat-personal", CodexFixture.personal)

    private func createDesk() -> CodexDesk {
        let queue = DispatchQueue(label: "hats.codex.test")
        var world = FakeCodexServer().world(home: home, keychain: FakeKeychain())
        world.run = { queue.async(execute: $0) }
        world.onMain = { DispatchQueue.main.async(execute: $0) }
        world.askOnMain = { Thread.isMainThread ? $0() : DispatchQueue.main.sync(execute: $0) }
        world.quietDoor = door

        return CodexDesk(world: world)
    }

    private func spin(until isTrue: () -> Bool) {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !isTrue() {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    private func createMove(isMenuShown: Bool, ask: @escaping () -> Void) -> CodexHandMove {
        CodexHandMove(
            lookAtTheLogin: {},
            worn: { [work] in work.id },
            hats: { [work, personal] in [work, personal] },
            threads: { 1 },
            allowed: { .inside(.init()) },
            settle: { work in
                PopoverSettle.runOutsideTheMainQueue(
                    isShown: isMenuShown,
                    close: {},
                    later: { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: $0) },
                    work: work
                )
            },
            ask: { _ in
                ask()
                return .cancel
            },
            allow: { _ in },
            redraw: {},
            journaling: { _, _ in }
        )
    }

    func testTheMenuIsClosedFirstAndTheQuestionOpensAfterItSettles() {
        for (isMenuShown, expected) in [(true, ["close", "later", "ask"]), (false, ["ask"])] {
            var steps: [String] = []
            var settled: (() -> Void)?

            PopoverSettle.runOutsideTheMainQueue(
                isShown: isMenuShown,
                close: { steps.append("close") },
                later: {
                    steps.append("later")
                    settled = $0
                },
                work: { steps.append("ask") }
            )
            if isMenuShown {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                XCTAssertEqual(steps, ["close", "later"], "the question waits until the menu is closed")
            }
            settled?()
            spin { steps.last == "ask" }

            XCTAssertEqual(steps, expected, "menu: \(isMenuShown)")
        }
    }

    func testAnUnfinishedSwitchEndsAndANewRequestGoesWhileTheQuestionIsOpen() throws {
        quiet.journaling = { _, _ in }
        door.serve(quiet)
        let hat = Account(id: personal.id, email: "p@example.com", tool: .codex)
        for isMenuShown in [true, false] {
            let flight = try XCTUnwrap(quiet.findAdmittedFlight())
            let desk = createDesk()
            let outcome = Locked<CodexAutoWear?>(nil)
            let hasGone = Locked(false)
            var wentWhileOpen: Bool?
            desk.wear(deciding: { nil }) { outcome.value = $0 }
            spin { quiet.isClosed }
            XCTAssertTrue(quiet.isClosed, "the switch waits for the request in the air")
            let move = createMove(isMenuShown: isMenuShown) { [quiet] in
                quiet.admit { flight in
                    { hasGone.value = true
                        flight.land()
                    }
                }
                XCTAssertFalse(hasGone.value, "the gate is closed while the switch waits")
                flight.land()
                self.spin { hasGone.value && outcome.value != nil }
                wentWhileOpen = hasGone.value && outcome.value == .notWanted
            }

            DispatchQueue.main.async {
                move.start(hat, .init(over: nil, shownIn: nil, isAnswered: false)) { _ in XCTFail("it was cancelled") }
            }
            spin { wentWhileOpen != nil }

            XCTAssertEqual(wentWhileOpen, true, "the main queue stood still while the question was open, menu: \(isMenuShown)")
            spin { !quiet.isClosed }
        }
    }
}
