import XCTest
@testable import Hats

final class OrphanedLoginsTests: XCTestCase {
    private let keychain = FakeKeychain()
    private var index = URL(fileURLWithPath: "/")
    private let login = credential(
        access: "orphan-access",
        expiresAt: 4_000_000_000_000,
        refresh: "orphan-refresh"
    )

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty, "the store writes through StateDirectory, see ActivateSmokeTests")
        index = FileManager.default.temporaryDirectory.appendingPathComponent("hats-orphans-\(UUID().uuidString).json")
    }

    override func tearDown() {
        if index.path != "/" { try? FileManager.default.removeItem(at: index) }
    }

    func testAHatAddedByAnotherCopyKeepsItsLogin() throws {
        let first = createStore()
        _ = try addClaudeHat("orphan-a@example.com", to: first)
        let second = createStore()
        let added = try addClaudeHat("orphan-b@example.com", to: first)
        let codex = try addCodexHat(CodexFixture.work, to: first)
        keychain.contents[Slot.parked("nobody")] = login

        XCTAssertEqual(second.pruneOrphanedCredentials(), 1)

        XCTAssertNotNil(keychain.contents[Slot.parked(added.id)])
        XCTAssertNotNil(keychain.contents[Slot.codexParked(codex.id)])
        XCTAssertNil(keychain.contents[Slot.parked("nobody")])
    }

    func testADamagedListDeletesNothing() throws {
        let store = createStore()
        _ = try addClaudeHat("orphan-a@example.com", to: store)
        keychain.contents[Slot.parked("nobody")] = login
        try Data("{".utf8).write(to: index)

        XCTAssertEqual(store.pruneOrphanedCredentials(), 0)
        XCTAssertNotNil(keychain.contents[Slot.parked("nobody")])
    }

    func testAMissingListDeletesNothing() throws {
        let store = createStore()
        _ = try addClaudeHat("orphan-a@example.com", to: store)
        keychain.contents[Slot.parked("nobody")] = login
        try FileManager.default.removeItem(at: index)

        XCTAssertEqual(store.pruneOrphanedCredentials(), 0)
        XCTAssertNotNil(keychain.contents[Slot.parked("nobody")])
    }

    func testTheLoginOfARemovedCodexHatIsDeletedAfterARefusal() throws {
        let store = createStore()
        let kept = try addCodexHat(CodexFixture.work, to: store)
        let removed = try addCodexHat(CodexFixture.personal, to: store)
        store.pruneOrphanedCredentials()
        let slot = Slot.codexParked(removed.id)
        keychain.deleteFailures = [slot]
        XCTAssertThrowsError(try store.remove(removed.id))
        store.pruneOrphanedCredentials()
        XCTAssertNotNil(keychain.contents[slot])

        keychain.deleteFailures = []
        store.pruneOrphanedCredentials()

        XCTAssertNil(keychain.contents[slot])
        XCTAssertNotNil(keychain.contents[Slot.codexParked(kept.id)])
    }

    func testTheLoginOfACodexHatThatCouldNotBeListedIsDeletedLater() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hats-orphans-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        index = folder.appendingPathComponent("accounts.json")
        let store = createStore()
        let kept = try addCodexHat(CodexFixture.work, to: store)
        store.pruneOrphanedCredentials()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        keychain.failsDelete = { $0.hasPrefix(Slot.codexParked("")) }
        XCTAssertThrowsError(try addCodexHat(CodexFixture.personal, to: store))
        XCTAssertEqual(codexSlots.count, 2)

        keychain.failsDelete = { _ in false }
        store.pruneOrphanedCredentials()

        XCTAssertEqual(codexSlots, [Slot.codexParked(kept.id)])
    }

    func testTheLoginOfARemovedCodexHatIsDeletedAtTheNextStart() throws {
        let store = createStore()
        let kept = try addCodexHat(CodexFixture.work, to: store)
        keychain.contents[Slot.codexParked("nobody")] = login

        createStore().pruneOrphanedCredentials()

        XCTAssertNil(keychain.contents[Slot.codexParked("nobody")])
        XCTAssertNotNil(keychain.contents[Slot.codexParked(kept.id)])
    }

    private var codexSlots: [String] { keychain.contents.keys.filter { $0.hasPrefix(Slot.codexParked("")) } }

    private func createStore() -> AccountStore {
        AccountStore(
            osAccount: "orphans-test",
            keychain: keychain.world(),
            index: index,
            renewals: HeldRenewals(),
            fetchingTokenIdentity: { _ in .unreachable }
        )
    }

    private func addClaudeHat(_ mail: String, to store: AccountStore) throws -> Account {
        let hat = try store.add(email: mail, browser: nil)
        keychain.contents[Slot.parked(hat.id)] = login

        return hat
    }

    private func addCodexHat(_ person: CodexFixture.Person, to store: AccountStore) throws -> Account {
        try store.addCodexHat(
            CodexNewHat(name: nil, email: person.email, browser: .safari),
            login: CodexFixture.login(person, refresh: person.user),
            isLive: false
        )
    }
}
