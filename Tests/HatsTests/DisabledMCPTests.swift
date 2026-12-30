import XCTest
@testable import Hats

final class DisabledMCPTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private let liveSlot = CLIState.credentialService(environment: [:])
    private let keychain = FakeKeychain()
    private let mails = (a: "mcp-a@example.com", b: "mcp-b@example.com")
    private let untouched = ["projects", "mcpServers"]

    private var index: URL { StateDirectory.current.appendingPathComponent(home.lastPathComponent + ".json") }

    private var stateFile: URL { home.appendingPathComponent(".claude.json") }

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty, "the store writes through StateDirectory, see ActivateSmokeTests")
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hats-mcp-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        CLIState.forgetTheCLIConfiguration()
    }

    override func tearDownWithError() throws {
        CLIState.forgetTheCLIConfiguration()
        guard home.path != "/" else { return }
        try? setPermissions(0o700)
        try? FileManager.default.removeItem(at: home)
        try? FileManager.default.removeItem(at: index)
    }

    func testADisabledServerStaysDisabledThroughChangesAFailedOneAndARestart() throws {
        let settings = try writeState(projects: createProjects(disabledInOne: ["alpha"]))
        let (store, a, b) = try createWorld()

        for hat in [b, a] {
            XCTAssertTrue(try put(on: hat, in: store))
            try assertSettings(settings, wornBy: hat.email)
        }

        try setPermissions(0o500)
        keychain.writes = []
        XCTAssertThrowsError(try put(on: b, in: store))
        XCTAssertTrue(
            keychain.writes.contains { $0.service == liveSlot && $0.data == login("b") },
            "it got as far as the account name"
        )
        try setPermissions(0o700)
        try assertSettings(settings, wornBy: a.email)
        XCTAssertEqual(keychain.contents[liveSlot], login("a"))

        let restarted = createStore()
        XCTAssertTrue(try put(on: b, in: restarted))
        try assertSettings(settings, wornBy: b.email)
    }

    func testAServerDisabledUnderOneHatStaysDisabledUnderTheOther() throws {
        _ = try writeState(projects: createProjects(disabledInOne: []))
        let (store, a, b) = try createWorld()
        XCTAssertTrue(try put(on: b, in: store))

        var state = try readState()
        state["projects"] = createProjects(disabledInOne: ["alpha"])
        try write(state)
        XCTAssertTrue(try put(on: a, in: store))

        try assertSettings(state, wornBy: a.email)
    }

    private func createProjects(disabledInOne: [String]) -> [String: Any] {
        [
            "/p/one": [
                "mcpServers": ["alpha": ["command": "alpha"]],
                "disabledMcpServers": disabledInOne,
                "disabledMcpjsonServers": ["shared"],
                "enabledMcpjsonServers": ["other"],
            ],
            "/p/two": [
                "mcpServers": ["alpha": ["command": "alpha"]],
                "disabledMcpServers": ["beta"],
            ],
        ]
    }

    private func writeState(projects: [String: Any]) throws -> [String: Any] {
        let state: [String: Any] = [
            "oauthAccount": ["emailAddress": mails.a],
            "userID": mails.a,
            "mcpServers": ["global": ["type": "http", "url": "https://example.com/mcp"]],
            "projects": projects,
        ]
        try write(state)

        return state
    }

    private func write(_ state: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: state).write(to: stateFile)
    }

    private func readState() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any])
    }

    private func assertSettings(
        _ expected: [String: Any],
        wornBy mail: String,
        line: UInt = #line
    ) throws {
        let now = try readState()
        XCTAssertEqual((now["oauthAccount"] as? [String: Any])?["emailAddress"] as? String, mail, line: line)
        for key in untouched {
            let before = try XCTUnwrap(expected[key] as? NSDictionary, line: line)
            XCTAssertEqual(now[key] as? NSDictionary, before, key, line: line)
        }
    }

    private func setPermissions(_ mode: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: home.path)
    }

    private func login(_ name: String) -> Data {
        credential(
            access: "\(name)-access",
            expiresAt: 4_000_000_000_000,
            refresh: "\(name)-refresh"
        )
    }

    private func createStore() -> AccountStore {
        let system = FakeSystem(home: home.path)
        let file = stateFile
        system.askStatus = {
            let object = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
            let account = (object as? [String: Any])?["oauthAccount"] as? [String: Any]

            return (account?["emailAddress"] as? String).map { loggedIn(as: $0) }
        }

        return AccountStore(
            osAccount: "mcp-test",
            keychain: keychain.world(),
            system: system.world(),
            index: index,
            renewals: HeldRenewals(),
            fetchingTokenIdentity: { _ in .unreachable }
        )
    }

    private func createWorld() throws -> (store: AccountStore, a: Account, b: Account) {
        keychain.contents[liveSlot] = login("a")
        let store = createStore()
        let a = try addHat(mails.a, login("a"), to: store)
        let b = try addHat(mails.b, login("b"), to: store)

        return (store, a, b)
    }

    private func addHat(_ mail: String, _ login: Data, to store: AccountStore) throws -> Account {
        let hat = try store.add(email: mail, browser: nil)
        keychain.contents[Slot.parked(hat.id)] = login
        store.noteStored(
            hat.id,
            payload: CredentialPayload(raw: login),
            identity: CLIIdentity(oauthAccount: ["emailAddress": .string(mail)], userID: mail)
        )
        try store.recordCompletedChange("the test")

        return try XCTUnwrap(store.claudeHats.first { $0.id == hat.id })
    }

    private func put(on hat: Account, in store: AccountStore) throws -> Bool {
        try store.hasSwitched(
            to: hat.id,
            over: nil,
            meters: .unavailable,
            targetMeters: .unavailable
        )
    }
}
