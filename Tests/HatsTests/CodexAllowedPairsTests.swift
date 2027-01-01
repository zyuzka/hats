import XCTest
@testable import Hats

final class CodexAllowedPairsTests: XCTestCase {
    private let a = CodexMember(hat: "a", organization: "one")
    private let b = CodexMember(hat: "b", organization: "two")
    private let c = CodexMember(hat: "c", organization: "one")

    private func allowing(_ pairs: [(CodexMember, CodexMember)]) -> CodexAllowedPairs {
        var allowed = CodexAllowedPairs()
        for (one, other) in pairs { CodexAllowedPair.of(one, other).map { allowed.allow($0) } }

        return allowed
    }

    func testTheSameOrganizationNeedsNoPermissionAndAnotherOneDoes() {
        XCTAssertTrue(CodexAllowedPairs().allowsGoing(from: a, to: c))
        XCTAssertFalse(CodexAllowedPairs().allowsGoing(from: a, to: b))
    }

    func testAnUnknownOrganizationIsAnotherOneAndCannotBeAllowed() {
        for organization in [nil, "", " "] {
            let unknown = CodexMember(hat: "u", organization: organization)
            let twin = CodexMember(hat: "v", organization: organization)

            XCTAssertFalse(CodexAllowedPairs().allowsGoing(from: unknown, to: twin))
            XCTAssertFalse(CodexAllowedPairs().allowsGoing(from: a, to: unknown))
            XCTAssertFalse(CodexAllowedPairs().allowsGoing(from: nil, to: a))
            XCTAssertNil(CodexAllowedPair.of(a, unknown))
        }
    }

    func testAPairIsAllowedBothWaysAndOnlyThatPair() {
        let allowed = allowing([(a, b)])

        XCTAssertTrue(allowed.allowsGoing(from: a, to: b))
        XCTAssertTrue(allowed.allowsGoing(from: b, to: a))
        XCTAssertFalse(allowed.allowsGoing(from: c, to: b), "the other hat of the same organization was not asked about")
    }

    func testAPairOfAHatWhoseOrganizationChangedDoesNotCountAndIsDropped() {
        var allowed = allowing([(a, b), (c, b)])
        let moved = CodexMember(hat: "a", organization: "three")

        XCTAssertFalse(allowed.allowsGoing(from: moved, to: b))
        XCTAssertFalse(allowed.allowsGoing(from: b, to: moved))
        allowed.dropOutdated(among: [moved, b, c])

        XCTAssertEqual(allowed, allowing([(c, b)]))
    }

    func testAPairStaysWhileTheOrganizationOfItsHatCannotBeRead() {
        var allowed = allowing([(a, b)])

        allowed.dropOutdated(among: [CodexMember(hat: "a", organization: nil)])

        XCTAssertEqual(allowed, allowing([(a, b)]))
    }

    func testTheRuleHoldsOnlyWhileTheGatewayIsOn() {
        let pairs = allowing([(a, b)])
        let off = CodexSwitchScope.of(isGatewayOn: false, pairs: pairs)
        let on = CodexSwitchScope.of(isGatewayOn: true, pairs: pairs)

        XCTAssertTrue(off.allowsGoing(from: c, to: b))
        XCTAssertTrue(off.allowsGoing(from: nil, to: CodexMember(hat: "u", organization: nil)))
        XCTAssertFalse(on.allowsGoing(from: c, to: b))
        XCTAssertTrue(on.allowsGoing(from: a, to: b))
        XCTAssertFalse(CodexSwitchScope.of(isGatewayOn: true, pairs: .init()).allowsGoing(from: a, to: b), "no pairs yet")
    }

    func testThePairsSurviveASave() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hats-pairs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var settings = AppSettings()
        settings.codexAllowedPairs = allowing([(a, b), (c, b), (a, CodexMember(hat: "d", organization: "two"))])
        try settings.save(to: folder.appendingPathComponent("settings.json"))

        let loaded = AppSettings.loaded(from: folder.appendingPathComponent("settings.json"))
        XCTAssertEqual(loaded.codexAllowedPairs, settings.codexAllowedPairs)
    }

    func testARemovedHatTakesItsPairsWithItAlsoWhenItsLoginStaysInTheKeychain() throws {
        for staysInTheKeychain in [false, true] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hats-pairs-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("settings.json")
            let keychain = FakeKeychain()
            let store = AccountStore(
                osAccount: "pairs",
                keychain: keychain.world(),
                index: folder.appendingPathComponent("accounts.json"),
                fetchingTokenIdentity: OfflineProfile.fetch
            )
            let hats = try [CodexFixture.work, CodexFixture.personal].map { person in
                try store.addCodexHat(
                    CodexNewHat(name: nil, email: person.email, browser: .safari),
                    login: CodexFixture.login(person, refresh: "r"),
                    isLive: false
                )
            }
            var settings = AppSettings()
            settings.codexAllowedPairs = .every(among: store.codexTickets.map(CodexMember.init))
            try settings.save(to: file)
            if staysInTheKeychain { keychain.deleteFailures = [Slot.codexParked(hats[1].id)] }

            let removal = Result {
                try store.remove(hats[1].id) {
                    settings.codexAllowedPairs.forget(hats[1].id)
                    XCTAssertNil(settings.findTroubleSaving(to: file))
                }
            }

            if case .failure = removal { XCTAssertTrue(staysInTheKeychain) } else { XCTAssertFalse(staysInTheKeychain) }
            XCTAssertEqual(AppSettings.loaded(from: file).codexAllowedPairs, .init(), "stays: \(staysInTheKeychain)")
        }
    }

    func testAHatThatCouldNotBeRemovedKeepsItsPairs() throws {
        let store = AccountStore(
            osAccount: "pairs",
            keychain: FakeKeychain().world(),
            index: FileManager.default.temporaryDirectory.appendingPathComponent("hats-pairs-\(UUID().uuidString).json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        let only = try store.addCodexHat(
            CodexNewHat(name: nil, email: CodexFixture.work.email, browser: .safari),
            login: CodexFixture.login(CodexFixture.work, refresh: "r"),
            isLive: false
        )

        XCTAssertThrowsError(try store.remove(only.id) { XCTFail("the hat is still there") })
    }

    func testSettingsFromBeforeAllowNothing() throws {
        for text in ["{}", #"{"codexAllowedPairs":7}"#] {
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(text.utf8))

            XCTAssertEqual(settings.codexAllowedPairs, CodexAllowedPairs(), text)
        }
    }

    func testAPairIsKeptOnce() {
        XCTAssertEqual(allowing([(a, b), (b, a)]).pairs.count, 1)
    }

    func testTheListNamesBothHatsAndAnyPairCanBeRemoved() throws {
        let model = HatsModel()
        let actions = RecordingActions(model: model, isPortMoved: true)
        model.actions = actions
        model.snapshot.settings.codexAllowedPairs = allowing([(a, b), (c, b)])
        model.snapshot.codexRows = [("a", "Work"), ("b", "Personal")].map { id, name in
            HatRowState(
                hat: Account(id: id, email: "\(id)@example.com", name: name, tool: .codex),
                isWearing: false,
                usage: nil,
                usageTrouble: nil
            )
        }
        let pairs = model.snapshot.settings.codexAllowedPairs.pairs

        XCTAssertEqual(pairs.map(model.snapshot.getTitle), ["Work ↔ Personal", "a hat that is gone ↔ Personal"])
        model.actions?.removeCodexPair(pairs[0])

        XCTAssertEqual(model.snapshot.settings.codexAllowedPairs, allowing([(c, b)]))
    }

    func testTwoHatsWithOneNameAreToldApartInTheListAndTheRightPairIsRemoved() {
        let model = HatsModel()
        let actions = RecordingActions(model: model, isPortMoved: true)
        model.actions = actions
        let hats = [("a", "Work", "11111111-2222"), ("b", "Home", "two"), ("c", "Work", "33333333-4444")]
        model.snapshot.codexRows = hats.map { id, name, organization in
            var hat = Account(id: id, email: "\(id)@example.com", name: name, tool: .codex)
            hat.codexOwner = CodexOwner(userID: id, accountID: organization)
            return HatRowState(hat: hat, isWearing: false, usage: nil, usageTrouble: nil)
        }
        let members = hats.map { CodexMember(hat: $0.0, organization: $0.2) }
        model.snapshot.settings.codexAllowedPairs = allowing([(members[0], members[1]), (members[2], members[1])])
        let pairs = model.snapshot.settings.codexAllowedPairs.pairs

        XCTAssertEqual(pairs.map(model.snapshot.getTitle), [
            "Work (organization 11111111) ↔ Home",
            "Work (organization 33333333) ↔ Home",
        ])
        model.actions?.removeCodexPair(pairs[1])

        XCTAssertEqual(model.snapshot.settings.codexAllowedPairs, allowing([(members[0], members[1])]))
    }

    func testTheWindowNamesBothHatsAndSaysThatTheWholeConversationsGo() {
        let prompt = CodexMoveQuestion(from: "Work", to: "Personal", canBeRemembered: true).prompt

        XCTAssertEqual(prompt.title, "Switch Codex from Work to Personal?")
        XCTAssertEqual(prompt.text, "Work and Personal are accounts of different organizations. The open Codex "
            + "conversations go on under Personal, and Codex sends each of them whole, from its first message, to "
            + "that account.")
        XCTAssertEqual(prompt.buttons, ["Switch", "Switch and don't ask again for these two hats", "Cancel"])
    }

    private func source(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/Hats/\(name).swift"), encoding: .utf8)
    }

    func testTheAppGivesItsStoredPairsToEveryDoor() throws {
        for (file, line) in [
            ("AppDelegate+HandWear", "leave: { [weak self] hat, asked, go in self?.codexHandMove.start(hat, asked, go: go) }"),
            ("AppDelegate+CodexOrganization", "allowed: { [weak self] in self?.codexSwitchScope"),
            ("AppDelegate+CodexOrganization", "threads: { [weak self] in self?.codex.gateway.openThreads ?? 0 }"),
            ("AppDelegate+CodexOrganization", "PopoverSettle.runOutsideTheMainQueue("),
            ("AppDelegate+CodexOrganization", "isGatewayOn: isTheCodexGatewayWanted || codex.gateway.isServing"),
            ("AppDelegate+CodexOrganization", "limit.withoutGoneHats(in: codexRows(chromeNames: [:]))"),
            ("AppDelegate+Codex", "threads: { [run = codex.gateway] in run.openThreads }"),
            ("AppDelegate+Codex", "rule: codex.gateway.broker.createLeaveCheck(to: ticket)"),
            ("AppDelegate+CodexAutoChoice", "mayLeave: codex.gateway.broker.createLeaveCheck(to: ticket)"),
            ("AppDelegate+CodexAutoSwitchToggle", "settings.showTheCodexSwitchBackAgain()"),
            ("AppDelegate+Actions", "self.settings.codexAllowedPairs.forget(id)"),
            ("AppDelegate+HandWorn", "allowed: codexSwitchScope"),
            ("AppDelegate+CodexOrganization", "PromptWindow.ask(question.prompt, keys: CodexMoveQuestion.keys)"),
            ("AppDelegate+CodexGateway", "allowed: codexSwitchScope"),
            ("AppDelegate+CodexAutoSwitch", "allowed: codexSwitchScope"),
            ("AppDelegate+CodexAutoChoice", "allowed: codexSwitchScope"),
            ("AppDelegate+Redraw", "dropTheOutdatedCodexPairs()\n        snapshot.settings = settings\n        snapshot.codexSwitchScope = codexSwitchScope"),
            ("CodexGatewayPanel", "CodexAllowedPairsList(model: model)"),
        ] {
            XCTAssertTrue(try source(file).contains(line), "\(file): \(line)")
        }
    }
}
