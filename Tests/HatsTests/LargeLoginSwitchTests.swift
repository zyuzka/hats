import XCTest
@testable import Hats

final class LargeLoginSwitchTests: XCTestCase {
    private let slot = CLIState.credentialService(environment: [:])
    private let mailA = "large-a@example.com"
    private let mailB = "large-b@example.com"
    private let small = credential(access: "small-access", expiresAt: 4_000_000_000_000, refresh: "small-refresh")
    private let large = credential(
        access: String(repeating: "L", count: 4100),
        expiresAt: 4_000_000_000_000,
        refresh: "large-refresh"
    )
    private var home = URL(fileURLWithPath: "/")

    private struct World {
        let store: AccountStore
        let keychain: FakeKeychain
        let a: Account
        let b: Account
    }

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty, "the store writes through StateDirectory, see ActivateSmokeTests")
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hats-large-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        CLIState.forgetTheCLIConfiguration()
    }

    override func tearDown() {
        CLIState.forgetTheCLIConfiguration()
        if home.path != "/" { try? FileManager.default.removeItem(at: home) }
    }

    private var stateFile: URL { home.appendingPathComponent(".claude.json") }

    private func nameOnDisk() -> String? { CLIState.readIdentity(at: stateFile)?.email }

    private func createKeychainWorld(over keychain: FakeKeychain) -> KeychainWorld {
        var world = keychain.world()
        let put = world.write
        world.write = { service, data in
            try Keychain.write(
                service: service,
                account: "me",
                data: data,
                own: { name, _, value in try put(name, value) },
                live: { name, account, value in
                    var failure: Error?
                    try Keychain.writeLiveItem(
                        service: name,
                        account: account,
                        data: value,
                        runInteractive: { _ in
                            do { try put(name, value) } catch { failure = error }
                            return Keychain.Result(status: 0, stdout: "", stderr: "")
                        },
                        silence: KeychainSilence()
                    )
                    if let failure { throw failure }
                }
            )
        }

        return world
    }

    private func createWorld(live: Data, storedOfB: Data) throws -> World {
        try JSONSerialization
            .data(withJSONObject: ["oauthAccount": ["emailAddress": mailA], "userID": mailA])
            .write(to: stateFile)
        let keychain = FakeKeychain([slot: live])
        let system = FakeSystem(home: home.path)
        system.status = loggedIn(as: mailA)
        let store = AccountStore(
            osAccount: "large-login",
            keychain: createKeychainWorld(over: keychain),
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        var hats: [Account] = []
        for (mail, login) in [(mailA, live), (mailB, storedOfB)] {
            let hat = try store.add(email: mail, browser: nil)
            keychain.contents[Slot.parked(hat.id)] = login
            store.noteStored(
                hat.id,
                payload: CredentialPayload(raw: login),
                identity: CLIIdentity(oauthAccount: ["emailAddress": .string(mail)], userID: mail)
            )
            hats.append(hat)
        }

        return World(store: store, keychain: keychain, a: hats[0], b: hats[1])
    }

    private func putOnB(in world: World) throws -> Bool {
        try world.store.hasSwitched(
            to: world.b.id,
            over: mailA,
            meters: .unavailable,
            targetMeters: .unavailable
        )
    }

    func testAHatWhoseLoginDoesNotFitIsNotPutOnAndNothingMoves() throws {
        let world = try createWorld(live: small, storedOfB: large)
        let hats = world.store.claudeHats.map(\.id)
        let worn = world.store.activeID

        XCTAssertThrowsError(try putOnB(in: world)) {
            XCTAssertTrue($0 is HatLoginTooLarge, "\($0)")
            let text = $0.localizedDescription
            for part in [mailB, "\(large.count) bytes", "4032", "MCP servers", "/mcp"] {
                XCTAssertTrue(text.contains(part), "\(part) in: \(text)")
            }
            XCTAssertFalse(text.contains("LLL") || text.contains("large-refresh"), "the message must not carry the login")
        }

        XCTAssertFalse(world.keychain.writes.contains { $0.service == slot }, "the live login is not even rewritten")
        XCTAssertEqual(world.keychain.contents[slot], small)
        XCTAssertEqual(world.keychain.contents[Slot.parked(world.b.id)], large)
        XCTAssertEqual(nameOnDisk(), mailA)
        XCTAssertEqual(world.store.claudeHats.map(\.id), hats)
        XCTAssertEqual(world.store.activeID, worn)
    }

    func testALargeOutgoingLoginDoesNotStopTheSwitch() throws {
        let world = try createWorld(live: large, storedOfB: small)

        XCTAssertTrue(try putOnB(in: world))

        XCTAssertEqual(world.keychain.contents[slot], small)
        XCTAssertEqual(world.keychain.contents[Slot.parked(world.a.id)], large)
        XCTAssertEqual(nameOnDisk(), mailB)
        XCTAssertEqual(world.store.activeID, world.b.id)
    }

    func testALargeOutgoingLoginThatCannotGoBackIsNamedWithItsPlace() throws {
        let world = try createWorld(live: large, storedOfB: small)
        world.keychain.whenWritten = { [unowned self] in
            if $0 == slot { try? Data("not json".utf8).write(to: stateFile) }
        }

        XCTAssertThrowsError(try putOnB(in: world)) {
            guard let error = $0 as? PreviousLoginTooLarge else { return XCTFail("\($0)") }
            XCTAssertEqual(error.owner, mailA)
            XCTAssertTrue(error.isHatLive)
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("Hats keeps it with the hat \(mailA)"), text)
            XCTAssertFalse(text.contains("LLL"), "the message must not carry the login")
        }

        XCTAssertEqual(world.keychain.contents[slot], small)
        XCTAssertEqual(world.keychain.contents[Slot.parked(world.a.id)], large)
    }

    func testARefusedWriteOverALargeLiveLoginSaysOnlyWhyItWasRefused() throws {
        let world = try createWorld(live: large, storedOfB: small)
        world.keychain.writeFailures = [slot]

        XCTAssertThrowsError(try putOnB(in: world)) { XCTAssertTrue($0 is KeychainError, "\($0)") }

        XCTAssertEqual(world.keychain.contents[slot], large)
        XCTAssertEqual(nameOnDisk(), mailA)
    }

    func testThePreviousLoginMessageSaysWhenThereIsNoCopyAndNoLiveLogin() {
        let text = PreviousLoginTooLarge(
            hat: mailB,
            isHatLive: false,
            owner: nil,
            cause: "why",
            size: LiveLoginTooLarge(loginBytes: 4200, commandBytes: 4300)
        ).localizedDescription

        XCTAssertTrue(text.contains("Hats has no copy of the previous login"), text)
        XCTAssertTrue(text.contains("No login is live now"), text)
    }
}
