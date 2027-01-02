import XCTest
@testable import Hats

final class SwitchSeriesTests: OffMainCase {
    private var newest: [String: String] = [:]
    private var before: [String: Any] = [:]
    private var renewedCount = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        newest = [a.id: "live-a", b.id: "stored-\(b.email)", c.id: "stored-c"]
        var state: [String: Any] = [
            "oauthAccount": ["emailAddress": a.email],
            "userID": a.id,
            "numStartups": 7,
            "mcpServers": ["global": ["type": "http", "url": "https://example.com/mcp"]],
            "projects": ["/p/one": ["hasTrustDialogAccepted": true, "disabledMcpServers": ["alpha"]]],
        ]
        for key in CLIState.accountScopedCacheKeys { state[key] = "of A" }
        try JSONSerialization.data(withJSONObject: state).write(to: stateFile)
        before = state
    }

    private func getSharedSettings(_ state: [String: Any]) -> NSDictionary {
        let ofTheAccount = Set(CLIState.accountScopedCacheKeys + ["oauthAccount", "userID"])

        return state.filter { !ofTheAccount.contains($0.key) } as NSDictionary
    }

    private func renewTheLiveLogin(of hat: Account) {
        renewedCount += 1
        let token = "renewed-\(renewedCount)"
        keychain.contents[own] = login(token)
        owners.mutate { $0[token] = says(hat) }
        newest[hat.id] = token
    }

    private func assertEveryLoginIsInItsPlace(wearing worn: Account, after step: String) throws {
        XCTAssertEqual(liveToken, newest[worn.id], "\(step): the live login")
        for hat in [a, b, c].compactMap({ $0 }) where hat.id != worn.id {
            XCTAssertEqual(token(of: hat), newest[hat.id], "\(step): the slot of \(hat.email)")
        }
        XCTAssertEqual(store.activeID, worn.id, step)
        XCTAssertEqual(desk.shown.identity, .account(worn.email), step)
        let now = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any])
        XCTAssertEqual((now["oauthAccount"] as? [String: Any])?["emailAddress"] as? String, worn.email, step)
        XCTAssertEqual(now["userID"] as? String, worn.id, step)
        XCTAssertEqual(getSharedSettings(now), getSharedSettings(before), "\(step): the settings all hats share")
        XCTAssertEqual(CLIState.accountScopedCacheKeys.filter { now[$0] != nil }, [], "\(step): the cache of A")
    }

    private func walk(_ route: [Account]) throws {
        var worn: Account = a
        for (index, target) in route.enumerated() {
            renewTheLiveLogin(of: worn)
            let putting = putOn(target)
            finish(putting)
            XCTAssertTrue(try XCTUnwrap(putting.done).get())
            worn = target
            try assertEveryLoginIsInItsPlace(wearing: target, after: "switch \(index + 1) to \(target.email)")
        }
    }

    private func getRoute(of count: Int) -> [Account] {
        let circle: [Account] = [b, c, a]

        return (0..<count).map { circle[$0 % circle.count] }
    }

    func testOneSwitchKeepsEveryLoginInItsPlace() throws { try walk(getRoute(of: 1)) }

    func testThreeSwitchesKeepEveryLoginInItsPlace() throws { try walk(getRoute(of: 3)) }

    func testFiveSwitchesKeepEveryLoginInItsPlace() throws { try walk(getRoute(of: 5)) }

    func testTenSwitchesKeepEveryLoginInItsPlace() throws { try walk(getRoute(of: 10)) }

    func testThereAndBackKeepsEveryLoginInItsPlace() throws { try walk([b, a]) }

    func testThroughTwoHatsAndBackKeepsEveryLoginInItsPlace() throws { try walk([b, c, a]) }
}
