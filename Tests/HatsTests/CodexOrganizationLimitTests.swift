import XCTest
@testable import Hats

final class CodexOrganizationLimitTests: CodexGatewayTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let refresher = FakeCodexServer()
    private let colleague = CodexFixture.Person(user: "user-c", account: "acct-work", email: "c@example.com")
    private let work = CodexFixture.ticket("hat-a", CodexFixture.work)
    private let personal = CodexFixture.ticket("hat-b", CodexFixture.personal)
    private lazy var same = CodexFixture.ticket("hat-c", colleague)
    private lazy var sameLogin = CodexFixture.login(colleague, refresh: "c-1")
    private var real: CodexGatewayDesk!
    private let told = Locked<[CodexLimitReached]>([])
    private let refusing = Locked<Set<String>>([])

    override func setUpWithError() throws {
        try super.setUpWithError()
        gateway.stop()
        try workLogin.write(to: home.auth)
        keychain.contents[Slot.codexParked(personal.id)] = personalLogin
        keychain.contents[Slot.codexParked(same.id)] = sameLogin
        real = CodexGatewayDesk(desk: CodexDesk(world: refresher.world(home: home, keychain: keychain)), state: state)
        real.onAllAtLimit = { [told] limit in told.mutate { $0.append(limit) } }
        gateway = CodexGatewayServer(
            port: 0,
            secret: secret,
            state: state,
            broker: real,
            upstream: URL(string: "http://127.0.0.1:\(upstream.port)/backend-api/codex")!
        )
        try gateway.start()
        refusing.mutate { [unowned self] in $0 = [token(workLogin)] }
        answers = { [refusing] request in
            let sent = request.headers["authorization"]?.replacingOccurrences(of: "Bearer ", with: "") ?? "-"
            guard refusing.value.contains(sent) else { return .fixed(status: 200, headers: [:], body: "{}") }
            return .fixed(status: 429, headers: [:], body: CodexGatewayTestCase.limitBody())
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
        super.tearDown()
    }

    private func setHats(_ hats: [CodexTicket], allowed: [CodexAllowedPair?] = []) {
        var pairs = CodexAllowedPairs()
        for pair in allowed.compactMap({ $0 }) { pairs.allow(pair) }
        real.hats = CodexGatewayHats(all: hats, candidates: hats, withoutLimits: [], allowed: pairs)
        real.noticeTheLiveFile()
    }

    private func pair(_ one: CodexTicket, _ other: CodexTicket) -> CodexAllowedPair? {
        .of(CodexMember(one), CodexMember(other))
    }

    private var sentTokens: [String] {
        seen.value.compactMap { $0.headers["authorization"]?.replacingOccurrences(of: "Bearer ", with: "") }
    }

    func testTheLimitPassesOverAHatOfAnotherOrganizationAndTakesTheNextOfTheSame() {
        setHats([work, personal, same])

        XCTAssertEqual(ask().status, 200)

        XCTAssertEqual(sentTokens, [token(workLogin), token(sameLogin)])
        XCTAssertEqual(state.login?.hatID, same.id)
        XCTAssertEqual(told.value, [])
    }

    func testNoRequestGoesWithTheLoginOfAnotherOrganizationAndCodexSeesTheLimit() {
        setHats([work, personal])

        let reply = ask()
        _ = ask()

        XCTAssertEqual(reply.status, 429)
        XCTAssertEqual(reply.body, Self.limitBody())
        XCTAssertEqual(sentTokens, [token(workLogin), token(workLogin)])
        XCTAssertEqual(state.login?.hatID, work.id)
        XCTAssertEqual(try Data(contentsOf: home.auth), workLogin)
        XCTAssertEqual(told.value, [
            CodexLimitReached(worn: work.title, passedOver: [], notAllowed: [personal]),
        ], "told once in ten minutes")
    }

    func testAnAllowedPairGoesOnAsBefore() {
        setHats([work, personal], allowed: [pair(work, personal)])

        XCTAssertEqual(ask().status, 200)

        XCTAssertEqual(sentTokens, [token(workLogin), token(personalLogin)])
        XCTAssertEqual(state.login?.hatID, personal.id)
    }

    func testAPairAllowedFromTheOtherSideGoesOnToo() {
        setHats([work, personal], allowed: [pair(personal, work)])

        XCTAssertEqual(ask().status, 200)
        XCTAssertEqual(state.login?.hatID, personal.id)
    }

    func testAPairWhoseHatIsNowOfAnotherOrganizationDoesNotGoOn() {
        let before = CodexMember(hat: personal.id, organization: "acct-before")
        setHats([work, personal], allowed: [.of(CodexMember(work), before)])

        XCTAssertEqual(ask().status, 429)

        XCTAssertEqual(sentTokens, [token(workLogin)])
        XCTAssertEqual(told.value.map(\.notAllowed), [[personal]])
    }

    func testAnAllowedHatThatRefusedAndAHatThatWasNotAllowedAreToldApart() {
        refusing.mutate { [unowned self] in $0.insert(token(sameLogin)) }
        setHats([work, personal, same])

        XCTAssertEqual(ask().status, 429)

        XCTAssertEqual(sentTokens, [token(workLogin), token(sameLogin)])
        XCTAssertEqual(told.value, [
            CodexLimitReached(worn: same.title, passedOver: [], notAllowed: [personal]),
        ])
    }

    func testWhileAnAllowedHatHasNotRefusedNothingIsTold() {
        let hats = CodexGatewayHats(
            all: [work, personal, same],
            candidates: [work, personal, same],
            withoutLimits: [],
            allowed: CodexAllowedPairs()
        )

        XCTAssertFalse(hats.hasEveryoneRefused([work.id], wearing: work.id), "the hat of the same organization")
        XCTAssertTrue(hats.hasEveryoneRefused([work.id, same.id], wearing: work.id))
        XCTAssertEqual(hats.findNotAllowed([work.id], wearing: work.id), [personal])
    }

    func testTheLimitNeverAsksAPerson() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources/Hats")
        let names = try FileManager.default.contentsOfDirectory(atPath: sources.path)
        let asking = try names.filter { name in
            try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8).contains("CodexHandMove(")
        }

        XCTAssertEqual(asking, ["AppDelegate+CodexOrganization.swift"])
        for name in names where name.hasPrefix("CodexGateway") || name.hasPrefix("CodexDesk") {
            let text = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            XCTAssertFalse(text.contains("CodexMoveQuestion") || text.contains("HatDialogs"), name)
        }
    }
}
