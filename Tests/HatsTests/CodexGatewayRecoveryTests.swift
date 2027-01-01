import XCTest
@testable import Hats

final class CodexGatewayRecoveryTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let state = CodexGatewayState()
    private let work = CodexFixture.ticket("hat-work", CodexFixture.work)
    private var needsSignIn: [String] = []
    private var isMainBusy = false
    private var waitingForMain: [() -> Void] = []
    private lazy var broker: CodexGatewayDesk = {
        var world = server.world(home: home, keychain: keychain)
        world.pause = { _, next in next() }
        world.waitForCodex = 1
        world.onMain = { [unowned self] work in
            if isMainBusy { waitingForMain.append(work) } else { work() }
        }
        let broker = CodexGatewayDesk(desk: CodexDesk(world: world), state: state)
        broker.hats = CodexGatewayHats(all: [work], candidates: [work])
        broker.onNeedsSignIn = { [unowned self] id, _ in needsSignIn.append(id) }
        return broker
    }()

    override func setUpWithError() throws {
        try super.setUpWithError()
        try CodexFixture.login(CodexFixture.work, refresh: "work-1").write(to: home.auth)
        broker.noticeTheLiveFile()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
    }

    private func recover() throws -> CodexGatewayRecovery? {
        let refused = try XCTUnwrap(state.login)
        var recovery: CodexGatewayRecovery?
        broker.unauthorized(refused) { recovery = $0 }
        return recovery
    }

    private func refuseAgain(_ login: CodexGatewayLogin) -> CodexGatewayRecovery? {
        var recovery: CodexGatewayRecovery?
        broker.refusedAgain(login) { recovery = $0 }
        return recovery
    }

    func testTheSameTokenRefusedIsRenewedOnceByForceAndTheRequestRetriesOnTheNewOne() throws {
        server.renewed(["access_token": "work-access-2", "refresh_token": "work-2"])

        guard case .retry(let login) = try recover() else { return XCTFail("no retry") }

        XCTAssertEqual(server.sentRefreshTokens, ["work-1"], "the token was not due, the 401 forced it")
        XCTAssertEqual(login.accessToken, "work-access-2")
        XCTAssertEqual(state.login?.accessToken, "work-access-2")
        XCTAssertEqual(needsSignIn, [])
    }

    func testANetworkFailureWhileRenewingIsNotASignIn() throws {
        XCTAssertEqual(try recover(), .unreachable)
        XCTAssertEqual(needsSignIn, [], "the hat is not marked for a failure of the network")
    }

    func testA401ForAHatNoLongerWornRetriesOnTheWornOneWithoutRenewing() throws {
        let refused = try XCTUnwrap(state.login)
        state.wear(hatID: "hat-personal", auth: CodexFixture.login(CodexFixture.personal, refresh: "p-1"))
        var recovery: CodexGatewayRecovery?

        broker.unauthorized(refused) { recovery = $0 }

        XCTAssertEqual(recovery, state.login.map(CodexGatewayRecovery.retry))
        XCTAssertEqual(server.sent.count, 0)
    }

    func testALiveLoginOfAKnownHatWithoutATokenTakesTheGatewaysLoginOff() throws {
        let login = CodexFixture.login(CodexFixture.work, refresh: "work-1")
        var root = try XCTUnwrap(CodexAuth(data: login)?.root)
        var tokens = try XCTUnwrap(root["tokens"] as? [String: Any])
        tokens["access_token"] = ""
        root["tokens"] = tokens
        try CodexAuth(root: root).data().write(to: home.auth)

        broker.noticeTheLiveFile()

        XCTAssertNil(state.login, "the previous login is not sent under a file that no longer carries it")
    }

    func testARealRefusalOfTheLoginMarksTheHat() throws {
        server.answers = [(400, Data(#"{"error":"refresh_token_reused"}"#.utf8))]

        XCTAssertEqual(try recover(), .needsSignIn)
        XCTAssertEqual(needsSignIn, [work.id])
    }

    func testASecondRefusalOfTheLoginInTheFileMarksTheHat() throws {
        XCTAssertEqual(refuseAgain(try XCTUnwrap(state.login)), .needsSignIn)

        XCTAssertEqual(needsSignIn, [work.id])
    }

    func testASecondRefusalOfALoginThatTheFileNoLongerHoldsMarksNothing() throws {
        let refused = try XCTUnwrap(state.login)
        try CodexFixture.login(CodexFixture.work, refresh: "work-fresh").write(to: home.auth)
        XCTAssertEqual(state.login, refused, "the copy of the gateway is still the earlier login")

        let recovery = refuseAgain(refused)

        XCTAssertEqual(needsSignIn, [], "the person has just signed in")
        let current = try XCTUnwrap(state.login)
        XCTAssertNotEqual(current.accessToken, refused.accessToken, "the gateway took the new login at once")
        XCTAssertEqual(recovery, .retry(current))
    }

    func testALoginThatIsReplacedBeforeTheMarkIsWrittenIsNotMarked() throws {
        server.answers = [(400, Data(#"{"error":"refresh_token_reused"}"#.utf8))]
        let refused = try XCTUnwrap(state.login)
        let refusals: [(String, (CodexGatewayLogin) -> CodexGatewayRecovery?)] = [
            ("a second 401", { [unowned self] in refuseAgain($0) }),
            ("a refused renewal", { [unowned self] in
                var recovery: CodexGatewayRecovery?
                broker.unauthorized($0) { recovery = $0 }
                return recovery
            }),
        ]
        for (name, refuse) in refusals {
            try CodexFixture.login(CodexFixture.work, refresh: "work-1").write(to: home.auth)
            broker.noticeTheLiveFile()
            isMainBusy = true
            XCTAssertEqual(refuse(refused), .needsSignIn, name)
            XCTAssertEqual(waitingForMain.count, 1, name)
            try CodexFixture.login(CodexFixture.work, refresh: "work-fresh").write(to: home.auth)
            broker.noticeTheLiveFile()

            isMainBusy = false
            waitingForMain.forEach { $0() }
            waitingForMain = []

            XCTAssertEqual(needsSignIn, [], name)
        }
    }

    func testASecondRefusalIsJudgedByTheCellWhenAnotherHatIsInTheFile() throws {
        let refused = try XCTUnwrap(state.login)
        try CodexFixture.login(CodexFixture.personal, refresh: "p-1").write(to: home.auth)
        keychain.contents[Slot.codexParked(work.id)] = CodexFixture.login(CodexFixture.work, refresh: "work-fresh")
        XCTAssertEqual(refuseAgain(refused), .unreachable, "the file holds no login of a hat that Hats knows")
        XCTAssertEqual(needsSignIn, [])

        keychain.contents[Slot.codexParked(work.id)] = CodexFixture.login(CodexFixture.work, refresh: "work-1")
        XCTAssertEqual(refuseAgain(refused), .needsSignIn)
        XCTAssertEqual(needsSignIn, [work.id])
    }

    func testASecondRefusalMarksNothingWhenNoLoginCanBeRead() throws {
        let refused = try XCTUnwrap(state.login)
        try FileManager.default.removeItem(at: home.auth)

        XCTAssertEqual(refuseAgain(refused), .needsSignIn)
        XCTAssertEqual(needsSignIn, [])
    }

    func testASecondRefusalDoesNotMarkAHatWhoseNewLoginWaitsForTheFile() throws {
        let refused = try XCTUnwrap(state.login)
        broker.desk.heldFromRelogin[work.id] = CodexFixture.login(CodexFixture.work, refresh: "work-fresh")

        XCTAssertEqual(refuseAgain(refused), .unreachable, "try again, no sign-in is asked for")
        XCTAssertEqual(needsSignIn, [], "the file still holds the earlier login, the new one is on its way")
    }
}

final class CodexGatewayRenewedTests: CodexGatewayTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let refresher = FakeCodexServer()
    private let work = CodexFixture.ticket("hat-work", CodexFixture.work)
    private var real: CodexGatewayDesk!

    override func setUpWithError() throws {
        try super.setUpWithError()
        gateway.stop()
        let due = CodexFixture.login(CodexFixture.work, refresh: "work-1", expiresAt: CodexFixture.now.addingTimeInterval(60))
        try due.write(to: home.auth)
        real = CodexGatewayDesk(desk: CodexDesk(world: refresher.world(home: home, keychain: keychain)), state: state)
        real.hats = CodexGatewayHats(all: [work], candidates: [work])
        gateway = CodexGatewayServer(port: 0, secret: secret, state: state, broker: real,
                                     upstream: URL(string: "http://127.0.0.1:\(upstream.port)/backend-api/codex")!)
        try gateway.start()
        real.noticeTheLiveFile()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
        super.tearDown()
    }

    private func answerWith401(replacingTheLoginAtTheSecond next: Data) {
        let home = self.home
        answers = { [unowned self] request in
            if request.headers["authorization"] == "Bearer " + token(next) {
                return .fixed(status: 200, headers: [:], body: "{}")
            }
            if seen.value.count == 2 { try? next.write(to: home.auth) }
            return .fixed(status: 401, headers: [:], body: "{}")
        }
    }

    func testALoginReplacedBeforeTheSecondRefusalServesTheSameRequest() {
        let marked = Locked<[String]>([])
        real.onNeedsSignIn = { id, _ in marked.mutate { $0.append(id) } }
        refresher.renewed(["access_token": "work-access-2", "refresh_token": "work-2"])
        let next = CodexFixture.login(CodexFixture.work, refresh: "work-3")
        answerWith401(replacingTheLoginAtTheSecond: next)

        let reply = ask()

        XCTAssertEqual(reply.status, 200, reply.body)
        XCTAssertEqual(seen.value.count, 3)
        XCTAssertEqual(marked.value, [])
    }

    func testAReplacedLoginThatIsRefusedTooEndsTheRequestWithASignIn() {
        let marked = Locked<[String]>([])
        real.onNeedsSignIn = { id, _ in marked.mutate { $0.append(id) } }
        refresher.renewed(["access_token": "work-access-2", "refresh_token": "work-2"])
        let next = CodexFixture.login(CodexFixture.work, refresh: "work-3")
        let home = self.home
        answers = { [unowned self] _ in
            if seen.value.count == 2 { try? next.write(to: home.auth) }
            return .fixed(status: 401, headers: [:], body: "{}")
        }

        let reply = ask()

        XCTAssertEqual(reply.status, 400)
        XCTAssertTrue(reply.body.contains("needs a sign-in"), reply.body)
        XCTAssertEqual(seen.value.count, 3)
        XCTAssertEqual(marked.value, [work.id])
    }

    func testAfterHatsRenewedTheWornHatTheNextTurnsGoWithTheNewLogin() {
        _ = ask()
        XCTAssertNotEqual(lastSeen?.headers["authorization"], "Bearer work-access-2")
        refresher.renewed(["access_token": "work-access-2", "refresh_token": "work-2"])

        real.renewTheWorn(work)

        _ = ask()
        XCTAssertEqual(lastSeen?.headers["authorization"], "Bearer work-access-2")
        _ = ask()
        XCTAssertEqual(lastSeen?.headers["authorization"], "Bearer work-access-2", "and the turn after it too")
        XCTAssertEqual(lastSeen?.headers["chatgpt-account-id"], CodexFixture.work.account)
    }
}
