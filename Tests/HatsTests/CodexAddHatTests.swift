import XCTest
@testable import Hats

final class CodexAddHatTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let work = CodexFixture.work
    private lazy var desk = CodexDesk(world: server.world(home: home, keychain: keychain))
    private lazy var store = AccountStore(
        osAccount: "isolated",
        keychain: keychain.world(),
        index: home.url.appendingPathComponent("accounts.json"),
        fetchingTokenIdentity: OfflineProfile.fetch
    )
    private let fresh = CodexFixture.login(CodexFixture.work, refresh: "fresh")

    private var live: Data? { try? Data(contentsOf: home.auth) }

    @discardableResult
    private func add(_ data: Data) throws -> [Result<CodexWorn?, Error>] {
        var answers: [Result<CodexWorn?, Error>] = []
        let new = CodexNewHat(name: nil, email: work.email, browser: .safari)
        try desk.addHat(new, login: data, to: store) { answers.append($0) }

        return answers
    }

    func testANewLoginReplacesTheDeadOneOfTheSameAccountInTheFile() throws {
        let dead = CodexFixture.login(work, refresh: "dead", expiresAt: CodexFixture.now.addingTimeInterval(-60))
        try dead.write(to: home.auth)

        let answers = try add(fresh)

        let hat = try XCTUnwrap(store.codexHats.first)
        XCTAssertEqual(live, fresh)
        XCTAssertEqual(store.codexActiveID, hat.id)
        XCTAssertEqual(keychain.contents[Slot.codexParked(hat.id)], fresh)
        XCTAssertEqual(try answers.first?.get(), .worn(target: hat.id, outgoing: nil, parked: nil))
        XCTAssertFalse(keychain.writes.contains { $0.data == dead }, "the dead login never goes into the slot")
    }

    func testTheFileOfAnotherAccountOrNoFileIsLeftAlone() throws {
        let another = CodexFixture.login(CodexFixture.personal, refresh: "theirs")
        for before in [another, nil] {
            try before?.write(to: home.auth)

            XCTAssertEqual(try add(fresh).count, 0)

            XCTAssertEqual(live, before)
            XCTAssertNil(store.codexActiveID)
            try store.remove(try XCTUnwrap(store.codexHats.first).id)
            try? FileManager.default.removeItem(at: home.auth)
        }
    }

    func testANewLoginSurvivesAFileThatCouldNotBeWritten() throws {
        let hat = try holdANewLogin()

        XCTAssertEqual(desk.heldFromRelogin[hat.id], fresh, "the next change of hats parks this one, not the dead one")
        desk.forgetTheRemoved(hat.id)
        XCTAssertNil(desk.heldFromRelogin[hat.id])
    }

    func testARemovedHatIsForgottenAlsoWhenTheKeychainKeepsItsLogin() throws {
        let hat = try holdANewLogin()
        keychain.deleteFailures = [Slot.codexParked(hat.id)]

        XCTAssertThrowsError(try store.remove(hat.id, forgettingIn: .init()) { _ in desk.forgetTheRemoved(hat.id) })

        XCTAssertTrue(store.codexHats.isEmpty)
        XCTAssertNil(desk.heldFromRelogin[hat.id])
    }

    private func holdANewLogin() throws -> Account {
        let dead = CodexFixture.login(work, refresh: "dead")
        try dead.write(to: home.auth)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: home.url.path)
        let index = home.url.deletingLastPathComponent().appendingPathComponent("hats-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: index) }
        store = AccountStore(
            osAccount: "isolated",
            keychain: keychain.world(),
            index: index,
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        let answers = try add(fresh)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.url.path)
        guard case .failure? = answers.first else {
            XCTFail("the file was written: \(answers)")
            throw CocoaError(.fileWriteUnknown)
        }
        XCTAssertEqual(live, dead)

        return try XCTUnwrap(store.codexHats.first)
    }

    func testTheRemovalCountsALoginInMemoryAndADeadFile() throws {
        try add(CodexFixture.login(work, refresh: "stored"))
        let hat = try XCTUnwrap(store.codexHats.first)
        try CodexFixture.login(work, refresh: "stored").write(to: home.auth)
        let inMemory = CodexRemoval.of(hat, in: store, home: home, unsaved: [hat.id], at: CodexFixture.now)
        XCTAssertEqual(inMemory, CodexRemoval(losesTheLogin: true, isSignedInToIt: true))

        var root = try XCTUnwrap(CodexAuth(data: CodexFixture.login(work, refresh: "stored"))).root
        var tokens = try XCTUnwrap(root["tokens"] as? [String: Any])
        tokens["access_token"] = nil
        tokens["refresh_token"] = nil
        root["tokens"] = tokens
        try CodexAuth(root: root).data().write(to: home.auth)

        let withoutTokens = CodexRemoval.of(hat, in: store, home: home, at: CodexFixture.now)
        XCTAssertEqual(withoutTokens, CodexRemoval(losesTheLogin: true, isSignedInToIt: false))
    }

    func testAFileCodexDoesNotUseIsLeftAlone() throws {
        let dead = CodexFixture.login(work, refresh: "dead")
        try dead.write(to: home.auth)
        try "cli_auth_credentials_store = \"keyring\"\n".write(to: home.config, atomically: true, encoding: .utf8)

        XCTAssertEqual(try add(fresh).count, 0)

        XCTAssertEqual(live, dead)
        XCTAssertNil(store.codexActiveID)
    }

    func testTheRemovalSaysWhenTheOnlyCopyOfALoginGoes() throws {
        try add(CodexFixture.login(work, refresh: "stored"))
        let hat = try XCTUnwrap(store.codexHats.first)
        let earlier = CodexFixture.now.addingTimeInterval(-60)
        let later = CodexFixture.now.addingTimeInterval(60)
        let cases: [(live: Data?, loses: Bool, isSignedIn: Bool)] = [
            (nil, true, false),
            (CodexFixture.login(CodexFixture.personal, refresh: "theirs"), true, false),
            (CodexFixture.login(work, refresh: "stored"), false, true),
            (CodexFixture.login(work, refresh: "renewed-by-codex", signedInAt: later), false, true),
            (CodexFixture.login(work, refresh: "older", signedInAt: earlier), true, true),
        ]
        for (index, row) in cases.enumerated() {
            try? FileManager.default.removeItem(at: home.auth)
            try row.live?.write(to: home.auth)

            let removal = CodexRemoval.of(hat, in: store, home: home, at: CodexFixture.now)

            XCTAssertEqual(
                removal,
                CodexRemoval(losesTheLogin: row.loses, isSignedInToIt: row.isSignedIn),
                "case \(index)"
            )
            let text = HatsCopy.removing(hat, codex: removal).text
            XCTAssertEqual(text.contains("the only copy"), row.loses, text)
            XCTAssertEqual(text.contains("Codex stays signed in"), row.isSignedIn, text)
            XCTAssertEqual(live, row.live)
        }
    }

    func testTheRemovalTextOfAClaudeHatIsAsBefore() {
        let claude = Account(id: "a", email: "a@example.com")
        XCTAssertNil(CodexRemoval.of(claude, in: store, home: home, at: CodexFixture.now))
        XCTAssertEqual(
            HatsCopy.removing(claude, codex: nil).text,
            "Its stored login is deleted from this Mac. You can add the hat again later."
        )
    }

    func testTheRemoveButtonFollowsTheStore() {
        let row = { (id: String, tool: Tool, isWearing: Bool) -> HatRowState in
            var hat = Account(id: id, email: "\(id)@example.com")
            hat.tool = tool
            return HatRowState(hat: hat, isWearing: isWearing, usage: nil, usageTrouble: nil)
        }
        let worn = row("a", .claudeCode, true)
        let parked = row("b", .claudeCode, false)
        let codex = row("c", .codex, true)
        let parkedCodex = row("d", .codex, false)

        XCTAssertTrue(codex.canBeRemoved(among: [worn, codex]))
        XCTAssertFalse(codex.canBeRemoved(among: [worn, codex, parkedCodex]), "another one is put on first")
        XCTAssertTrue(parkedCodex.canBeRemoved(among: [worn, codex, parkedCodex]))
        XCTAssertTrue(parkedCodex.canBeRemoved(among: [worn, parkedCodex]))
        XCTAssertFalse(worn.canBeRemoved(among: [worn, parked, codex]))
        XCTAssertTrue(parked.canBeRemoved(among: [worn, parked, codex]))
        XCTAssertFalse(parked.canBeRemoved(among: [parked, codex]), "the last Claude hat stays")
    }
}
