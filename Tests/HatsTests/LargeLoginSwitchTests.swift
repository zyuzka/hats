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
    private var stateFileName = ".claude.json"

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

    private var stateFile: URL { home.appendingPathComponent(stateFileName) }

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

    private func createWorld(
        live: Data,
        storedOfA: Data? = nil,
        storedOfB: Data,
        measures: Bool = true
    ) throws -> World {
        try JSONSerialization
            .data(withJSONObject: ["oauthAccount": ["emailAddress": mailA], "userID": mailA])
            .write(to: stateFile)
        let keychain = FakeKeychain([slot: live])
        var limited = createKeychainWorld(over: keychain)
        if !measures { limited.measure = { _, _ in .fits } }
        let system = FakeSystem(home: home.path)
        system.status = loggedIn(as: mailA)
        let store = AccountStore(
            osAccount: "large-login",
            keychain: limited,
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        var hats: [Account] = []
        for (mail, login) in [(mailA, storedOfA ?? live), (mailB, storedOfB)] {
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
        let older = credential(
            access: "older-access",
            expiresAt: 3_000_000_000_000,
            refresh: "older-refresh",
            refreshExpiresAt: 3_500_000_000_000
        )
        let live = credential(
            access: "small-access",
            expiresAt: 4_000_000_000_000,
            refresh: "small-refresh",
            refreshExpiresAt: 4_500_000_000_000
        )
        let world = try createWorld(live: live, storedOfA: older, storedOfB: large)
        let hats = world.store.claudeHats
        XCTAssertEqual(hats.first?.accessExpiresAt, Date(timeIntervalSince1970: 3_000_000_000))
        XCTAssertEqual(hats.first?.refreshExpiresAt, Date(timeIntervalSince1970: 3_500_000_000))
        let worn = world.store.activeID

        XCTAssertThrowsError(try putOnB(in: world)) {
            XCTAssertTrue($0 is HatLoginTooLarge, "\($0)")
            let text = $0.localizedDescription
            for part in [mailB, "\(large.count) bytes", "4032", "MCP servers", "/mcp"] {
                XCTAssertTrue(text.contains(part), "\(part) in: \(text)")
            }
            XCTAssertFalse(text.contains("LLL") || text.contains("large-refresh"), "the message must not carry the login")
        }

        XCTAssertTrue(world.keychain.writes.isEmpty, "\(world.keychain.writes.map(\.service))")
        XCTAssertEqual(world.keychain.contents[Slot.parked(world.a.id)], older)
        XCTAssertEqual(world.keychain.contents[slot], live)
        XCTAssertEqual(world.keychain.contents[Slot.parked(world.b.id)], large)
        XCTAssertEqual(nameOnDisk(), mailA)
        XCTAssertEqual(world.store.claudeHats, hats)
        XCTAssertEqual(world.store.claudeHats.map(\.accessExpiresAt), hats.map(\.accessExpiresAt))
        XCTAssertEqual(world.store.claudeHats.map(\.refreshExpiresAt), hats.map(\.refreshExpiresAt))
        XCTAssertEqual(world.store.activeID, worn)
    }

    func testARefusalAtTheWriteItselfDoesNotRewriteTheLiveLogin() throws {
        let world = try createWorld(live: small, storedOfB: large, measures: false)

        XCTAssertThrowsError(try putOnB(in: world)) { XCTAssertTrue($0 is HatLoginTooLarge, "\($0)") }

        XCTAssertFalse(world.keychain.writes.contains { $0.service == slot })
        XCTAssertEqual(world.keychain.contents[slot], small)
        XCTAssertEqual(nameOnDisk(), mailA)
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
            let order = ["did not write its account name to .claude.json", "The reason: ", "Then put on \(mailB) again", "log in to it in Claude Code"]
                .map { text.range(of: $0)?.lowerBound }
            XCTAssertFalse(order.contains(nil) || text.contains(".."), text)
            XCTAssertEqual(order.compactMap { $0 }, order.compactMap { $0 }.sorted(), "the cause comes first: \(text)")
        }

        XCTAssertEqual(world.keychain.contents[slot], small)
        XCTAssertEqual(world.keychain.contents[Slot.parked(world.a.id)], large)

        world.keychain.whenWritten = { _ in }
        XCTAssertThrowsError(try putOnB(in: world), "the file is still damaged")
        XCTAssertNil(nameOnDisk())

        try JSONSerialization
            .data(withJSONObject: ["oauthAccount": ["emailAddress": mailA], "userID": mailA])
            .write(to: stateFile)
        XCTAssertTrue(try putOnB(in: world))
        XCTAssertEqual(nameOnDisk(), mailB)
        XCTAssertEqual(world.keychain.contents[slot], small)
        XCTAssertEqual(world.store.activeID, world.b.id)
    }

    func testTheErrorNamesTheStateFileThatWasChosen() throws {
        let other = stateFile
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent(".claude"),
            withIntermediateDirectories: true
        )
        stateFileName = ".claude/.config.json"
        let world = try createWorld(live: large, storedOfB: small)
        try Data(contentsOf: stateFile).write(to: other)
        world.keychain.whenWritten = { [unowned self] in
            if $0 == slot { try? Data("not json".utf8).write(to: stateFile) }
        }

        XCTAssertThrowsError(try putOnB(in: world)) {
            let text = $0.localizedDescription
            XCTAssertTrue($0 is PreviousLoginTooLarge, text)
            XCTAssertTrue(text.contains("did not write its account name to .config.json,"), text)
            XCTAssertFalse(text.contains(".claude.json"), text)
        }
        XCTAssertEqual(CLIState.readIdentity(at: other)?.email, mailA)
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
            stateFile: ".claude.json",
            cause: "why",
            size: LiveLoginTooLarge(loginBytes: 4200, commandBytes: 4300)
        ).localizedDescription

        XCTAssertTrue(text.contains("Hats has no copy of the previous login"), text)
        XCTAssertTrue(text.contains("No login is live now"), text)
    }
}
