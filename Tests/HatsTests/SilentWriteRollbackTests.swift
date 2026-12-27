import XCTest
@testable import Hats

final class SilentWriteRollbackTests: XCTestCase {
    private let slot = CLIState.credentialService(environment: [:])
    private let before = credential(access: "before", expiresAt: 1_700_000_000_000, refresh: "before-refresh")
    private let incoming = credential(access: "incoming", expiresAt: 1_800_000_000_000, refresh: "incoming-refresh")
    private var home = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try JSONSerialization
            .data(withJSONObject: ["oauthAccount": ["emailAddress": "before@example.com"], "userID": "u-before"])
            .write(to: home.appendingPathComponent(".claude.json"))
    }

    override func tearDown() {
        CLIState.forgetTheCLIConfiguration()
        try? FileManager.default.removeItem(at: home)
    }

    private func switchHat(leaving left: Data) throws -> (keychain: FakeKeychain, error: Error) {
        let keychain = FakeKeychain([slot: before])
        keychain.silentWriteLeaves = [slot: left]
        let system = FakeSystem(home: home.path)
        system.status = loggedIn(as: "before@example.com")
        let store = AccountStore(
            osAccount: "silent-write",
            keychain: keychain.world(),
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        _ = try store.add(email: "before@example.com", browser: nil)
        let arriving = try store.add(email: "incoming@example.com", browser: nil)
        keychain.contents[Slot.parked(arriving.id)] = incoming
        store.noteStored(
            arriving.id,
            payload: CredentialPayload(raw: incoming),
            identity: CLIIdentity(oauthAccount: ["emailAddress": .string("incoming@example.com")], userID: "u-in")
        )
        var thrown: Error?
        XCTAssertThrowsError(try store.hasSwitched(
            to: arriving.id,
            over: "before@example.com",
            meters: .unavailable,
            targetMeters: .unavailable
        )) { thrown = $0 }
        XCTAssertNotEqual(store.activeID, arriving.id)
        let state = try String(contentsOf: home.appendingPathComponent(".claude.json"), encoding: .utf8)
        XCTAssertTrue(state.contains("before@example.com"), "the account file keeps the login that is live")

        return (keychain, try XCTUnwrap(thrown))
    }

    private func liveWrites(_ keychain: FakeKeychain) -> [Data] {
        keychain.writes.filter { $0.service == slot }.map(\.data)
    }

    func testASwitchWhoseSilentWriteLandedPutsTheEarlierLoginBack() throws {
        let (keychain, error) = try switchHat(leaving: incoming)

        XCTAssertTrue(error is KeychainUnanswered, "got \(error)")
        XCTAssertEqual(keychain.contents[slot], before)
        XCTAssertEqual(liveWrites(keychain), [incoming, before])
    }

    func testASwitchThatFindsAnotherLoginAfterASilentWriteLeavesIt() throws {
        let stranger = credential(access: "stranger", expiresAt: 1_800_000_000_000, refresh: "stranger-refresh")
        let (keychain, error) = try switchHat(leaving: stranger)

        guard case SwitchError.liveSlotMovedDuringRollback = error else { return XCTFail("got \(error)") }
        XCTAssertEqual(keychain.contents[slot], stranger)
        XCTAssertEqual(liveWrites(keychain), [incoming])
    }

    func testParkingWhoseCleanUpIsSilentStopsNoSwitchAndIsNotTriedAgain() throws {
        let items = KeychainItemStore()
        items.items[slot] = before
        items.liveSlot = slot
        let system = FakeSystem(home: home.path)
        system.askStatus = { [home] in
            CLIState.readIdentity(at: home.appendingPathComponent(".claude.json"))?.email.map { loggedIn(as: $0) }
        }
        let store = AccountStore(
            osAccount: "silent-park",
            keychain: items.createWorld(),
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        let old = credential(access: "older", expiresAt: 1_700_000_000_000, refresh: "older-refresh")
        var hats: [Account] = []
        for (name, login) in [("before", old), ("incoming", incoming)] {
            let hat = try store.add(email: "\(name)@example.com", browser: nil)
            items.items[Slot.parked(hat.id)] = login
            store.noteStored(
                hat.id,
                payload: CredentialPayload(raw: login),
                identity: CLIIdentity(
                    oauthAccount: ["emailAddress": .string("\(name)@example.com")],
                    userID: name
                )
            )
            hats.append(hat)
        }
        let outgoing = Slot.parked(hats[0].id)
        items.silentRemoveOf = outgoing
        items.silentRemoveLands = false

        for (from, to) in [(0, 1), (1, 0), (0, 1)] {
            XCTAssertTrue(try store.hasSwitched(
                to: hats[to].id,
                insteadOf: hats[from].id,
                meters: .unavailable,
                targetMeters: .unavailable
            ))
            XCTAssertEqual(store.activeID, hats[to].id)
            XCTAssertEqual(items.items[slot], to == 1 ? incoming : before, "the login parked under a silent clean-up")
        }

        XCTAssertEqual(items.removes.filter { $0 == outgoing }.count, 1, "one minute, not one at every switch")
        XCTAssertEqual(items.items[Keychain.stagingName(for: outgoing)], before)
    }
}
