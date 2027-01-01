import XCTest
@testable import Hats

final class CodexSwitchSeriesTests: XCTestCase {
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let home = CodexFixture.home()
    private let spare = CodexFixture.Person(user: "user-spare", account: "acct-spare", email: "spare@example.com")
    private let work = CodexFixture.ticket("hat-work", CodexFixture.work)
    private let personal = CodexFixture.ticket("hat-personal", CodexFixture.personal)
    private lazy var third = CodexFixture.ticket("hat-spare", spare)
    private lazy var desk = CodexDesk(world: server.world(home: home, keychain: keychain))
    private var newest: [String: String] = [:]

    private var hats: [CodexTicket] { [work, personal, third] }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try CodexFixture.login(CodexFixture.work, refresh: "work-1").write(to: home.auth)
        let personalLogin = CodexFixture.login(CodexFixture.personal, refresh: "personal-1")
        keychain.contents[Slot.codexParked(personal.id)] = personalLogin
        keychain.contents[Slot.codexParked(third.id)] = CodexFixture.login(spare, refresh: "spare-1")
        newest = [work.id: "work-1", personal.id: "personal-1", third.id: "spare-1"]
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home.url)
    }

    private func assertHolds(
        _ data: Data?,
        loginOf hat: CodexTicket,
        _ place: String
    ) {
        XCTAssertEqual(data.flatMap { CodexAuth(data: $0)?.owner }, hat.owner, "\(place): the owner")
        XCTAssertEqual(CodexFixture.refreshToken(in: data), newest[hat.id], "\(place): the newest login")
    }

    private func walk(_ route: [CodexTicket]) throws {
        var worn = work
        for (index, target) in route.enumerated() {
            let step = "switch \(index + 1) to \(target.id)"
            let renewed = "\(worn.id)-after-\(index + 1)"
            server.renewed(["access_token": "access-\(renewed)", "refresh_token": renewed])
            let sent = server.sentRefreshTokens + [newest[worn.id]]
            newest[worn.id] = renewed
            var result: Result<CodexWorn, Error>?
            desk.wear(target, among: hats, over: worn.owner) { outcome, _ in result = outcome }

            guard case .worn(let put, let outgoing, _) = try XCTUnwrap(result).get() else {
                return XCTFail("\(step): nothing was put on")
            }
            XCTAssertEqual([put, outgoing], [target.id, worn.id], step)
            XCTAssertEqual(server.sentRefreshTokens, sent, "\(step): one renewal, with the newest login")
            worn = target
            assertHolds(try? Data(contentsOf: home.auth), loginOf: worn, "\(step), auth.json")
            for hat in hats where hat.id != worn.id {
                assertHolds(keychain.contents[Slot.codexParked(hat.id)], loginOf: hat, "\(step), the slot of \(hat.id)")
            }
        }
    }

    private func getRoute(of count: Int) -> [CodexTicket] {
        let circle = [personal, third, work]

        return (0..<count).map { circle[$0 % circle.count] }
    }

    func testOneSwitchKeepsEveryLoginWithItsOwner() throws { try walk(getRoute(of: 1)) }

    func testThreeSwitchesKeepEveryLoginWithItsOwner() throws { try walk(getRoute(of: 3)) }

    func testFiveSwitchesKeepEveryLoginWithItsOwner() throws { try walk(getRoute(of: 5)) }

    func testTenSwitchesKeepEveryLoginWithItsOwner() throws { try walk(getRoute(of: 10)) }

    func testThereAndBackKeepsEveryLoginWithItsOwner() throws { try walk([personal, work]) }

    func testThroughTwoHatsAndBackKeepsEveryLoginWithItsOwner() throws { try walk([personal, third, work]) }
}
