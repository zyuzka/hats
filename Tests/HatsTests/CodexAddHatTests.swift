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
                CodexRemoval(losesTheLogin: row.loses, isSignedInToIt: row.isSignedIn, hasOtherHats: false),
                "case \(index)"
            )
            let text = HatsCopy.removing(hat, codex: removal).text
            XCTAssertEqual(text.contains("the only copy"), row.loses, text)
            XCTAssertEqual(text.contains("Codex stays signed in"), row.isSignedIn, text)
            XCTAssertFalse(text.contains("codex logout"), "there is no other Codex hat to put on")
            XCTAssertEqual(live, row.live)
        }
    }

    func testTheRemovalTextOfAClaudeHatIsAsBeforeAndOtherCodexHatsAreNamed() {
        let claude = Account(id: "a", email: "a@example.com")
        XCTAssertNil(CodexRemoval.of(claude, in: store, home: home, at: CodexFixture.now))
        XCTAssertEqual(
            HatsCopy.removing(claude, codex: nil).text,
            "Its stored login is deleted from this Mac. You can add the hat again later."
        )
        let worn = CodexRemoval(losesTheLogin: false, isSignedInToIt: true, hasOtherHats: true)
        XCTAssertTrue(HatsCopy.removing(claude, codex: worn).text.contains("codex logout"))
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

        XCTAssertTrue(codex.canBeRemoved(among: [worn, codex]))
        XCTAssertFalse(worn.canBeRemoved(among: [worn, parked, codex]))
        XCTAssertTrue(parked.canBeRemoved(among: [worn, parked, codex]))
        XCTAssertFalse(parked.canBeRemoved(among: [parked, codex]), "the last Claude hat stays")
    }
}
