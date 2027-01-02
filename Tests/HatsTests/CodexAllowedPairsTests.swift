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

    func testARemovedHatIsForgottenWithOneSaveAlsoWhenItsLoginStaysInTheKeychain() throws {
        for (tool, staysInTheKeychain) in [(Tool.codex, false), (.codex, true), (.claudeCode, false), (.claudeCode, true)] {
            let name = "\(tool), stays: \(staysInTheKeychain)"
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
            let third = CodexFixture.Person(user: "user-c", account: "acct-third", email: "c@example.com")
            let codex = try [CodexFixture.work, CodexFixture.personal, third].map { person in
                try store.addCodexHat(
                    CodexNewHat(name: nil, email: person.email, browser: .safari),
                    login: CodexFixture.login(person, refresh: "r"),
                    isLive: false
                )
            }
            let claude = try ["a@example.com", "b@example.com"].map { try store.add(email: $0, browser: nil) }
            let gone = tool == .codex ? codex[1].id : claude[1].id
            let members = store.codexTickets.map(CodexMember.init)
            var settings = AppSettings()
            settings.codexAllowedPairs = .every(among: members)
            settings.codexAutoSwitch.order = codex.map(\.id)
            settings.autoSwitch.order = claude.map(\.id)
            try settings.save(to: file)
            if staysInTheKeychain { keychain.deleteFailures = [Slot.codexParked(gone), Slot.parked(gone)] }
            var saves = 0

            let removal = Result {
                try store.remove(gone, forgettingIn: settings) {
                    saves += 1
                    XCTAssertNil($0.findTroubleSaving(to: file), name)
                }
            }

            if case .failure = removal { XCTAssertTrue(staysInTheKeychain, name) } else { XCTAssertFalse(staysInTheKeychain, name) }
            XCTAssertEqual(saves, 1, name)
            let kept = AppSettings.loaded(from: file)
            XCTAssertEqual(kept.codexAllowedPairs, .every(among: members.filter { $0.hat != gone }), name)
            XCTAssertEqual(kept.codexAutoSwitch.order, codex.map(\.id).filter { $0 != gone }, name)
            XCTAssertEqual(kept.autoSwitch.order, claude.map(\.id).filter { $0 != gone }, name)
        }
    }

    func testAWornHatThatCannotBeRemovedKeepsItsPairs() throws {
        let store = try storeWearingTheFirstOfTwo()
        let worn = try XCTUnwrap(store.codexActiveID)

        XCTAssertThrowsError(try store.remove(worn, forgettingIn: .init()) { _ in XCTFail("the hat is still there") })
        XCTAssertTrue(store.accounts.contains { $0.id == worn })
    }

    func testRemovingTheLastWornHatForgetsItsPairs() throws {
        let store = try storeWearingTheFirstOfTwo()
        let worn = try XCTUnwrap(store.codexActiveID)
        var settings = AppSettings()
        settings.codexAllowedPairs = .every(among: store.codexTickets.map(CodexMember.init))
        XCTAssertEqual(settings.codexAllowedPairs.pairs.count, 1)
        try store.remove(try XCTUnwrap(store.codexHats.first { $0.id != worn }).id)

        var saved: [AppSettings] = []
        try store.remove(worn, forgettingIn: settings) { saved.append($0) }

        XCTAssertEqual(saved.map(\.codexAllowedPairs), [CodexAllowedPairs()])
        XCTAssertTrue(store.codexHats.isEmpty)
        XCTAssertNil(store.codexActiveID)
    }

    private func storeWearingTheFirstOfTwo() throws -> AccountStore {
        let store = AccountStore(
            osAccount: "pairs",
            keychain: FakeKeychain().world(),
            index: FileManager.default.temporaryDirectory.appendingPathComponent("hats-pairs-\(UUID().uuidString).json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        for person in [CodexFixture.work, CodexFixture.personal] {
            _ = try store.addCodexHat(
                CodexNewHat(name: nil, email: person.email, browser: .safari),
                login: CodexFixture.login(person, refresh: "r"),
                isLive: person.email == CodexFixture.work.email
            )
        }

        return store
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

    func testTwoHatsWithOneNameAndOneOrganizationAreToldApartByTheirNumbers() {
        let model = HatsModel()
        let hats = [
            ("aaaaaaaa-1", "Work", "one"), ("b", "Home", "two"), ("cccccccc-1", "Work", "one"), ("d", "Work", "three"),
        ]
        model.snapshot.codexRows = hats.map { id, name, organization in
            var hat = Account(id: id, email: "\(id)@example.com", name: name, tool: .codex)
            hat.codexOwner = CodexOwner(userID: id, accountID: organization)
            return HatRowState(hat: hat, isWearing: false, usage: nil, usageTrouble: nil)
        }
        let members = hats.map { CodexMember(hat: $0.0, organization: $0.2) }
        let pairs = allowing([0, 2, 3].map { (members[$0], members[1]) }).pairs

        XCTAssertEqual(pairs.map(model.snapshot.getTitle), [
            "Work (organization one, hat aaaaaaaa) ↔ Home",
            "Work (organization one, hat cccccccc) ↔ Home",
            "Work (organization three) ↔ Home",
        ])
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
            ("AppDelegate+Codex", "rule: broker.createPairsCheck(to: ticket)"),
            ("AppDelegate+Codex", "threads: { [run = codex.gateway] in run.openThreads }"),
            ("AppDelegate+Codex", "mayLeave: broker.createLeaveCheck(to: ticket, when: asked.createLeaveCheck("),
            ("AppDelegate+CodexAutoChoice", "mayLeave: codex.gateway.broker.createPollCheck(to: ticket)"),
            ("AppDelegate+CodexAutoSwitchToggle", "settings.startTheCodexSwitchBack(whileChanging: changingOnCodex)"),
            ("AppDelegate+Actions", "self.store.remove(id, forgettingIn: self.settings) {\n                    self.settings = $0\n                    self.saveSettings()\n"
                + "                    self.codex.desk.forgetTheRemoved(id)\n                }\n"),
            ("AppDelegate+HandWorn", "allowed: codexSwitchScope"),
            ("AppDelegate+CodexOrganization", "PromptWindow.ask(question.prompt, keys: CodexMoveQuestion.keys)"),
            ("AppDelegate+CodexGateway", "allowed: settings.codexAllowedPairs,\n            forThePoll: codexSwitchScope"),
            ("AppDelegate+CodexAutoSwitch", "allowed: codexSwitchScope"),
            ("AppDelegate+CodexAutoChoice", "allowed: codexSwitchScope"),
            ("AppDelegate+Redraw", "dropTheOutdatedCodexPairs()\n        snapshot.settings = settings\n        snapshot.codexSwitchScope = codexSwitchScope"),
            ("CodexGatewayPanel", "CodexAllowedPairsList(model: model)"),
        ] {
            XCTAssertTrue(try source(file).contains(line), "\(file): \(line)")
        }
    }
}
