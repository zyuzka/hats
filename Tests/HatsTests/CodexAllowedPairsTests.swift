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

    func testThePairsSurviveASaveAndARemovedHatTakesItsPairsWithIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hats-pairs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var settings = AppSettings()
        settings.codexAllowedPairs = allowing([(a, b), (c, b), (a, CodexMember(hat: "d", organization: "two"))])
        try settings.save(to: folder.appendingPathComponent("settings.json"))

        var loaded = AppSettings.loaded(from: folder.appendingPathComponent("settings.json"))
        XCTAssertEqual(loaded.codexAllowedPairs, settings.codexAllowedPairs)
        loaded.forgetInTheSwitches("a")

        XCTAssertEqual(loaded.codexAllowedPairs, allowing([(c, b)]))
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
            ("AppDelegate+HandWear", "self?.askBeforeAnotherCodexOrganization(hat, from: from, asked: asked, go: go)"),
            ("AppDelegate+CodexOrganization", "allowed: { [weak self] in self?.settings.codexAllowedPairs"),
            ("AppDelegate+CodexOrganization", "threads: { [weak self] in self?.codexGatewayFace.threads ?? 0 }"),
            ("AppDelegate+CodexOrganization", "PromptWindow.ask(question.prompt, keys: CodexMoveQuestion.keys)"),
            ("AppDelegate+CodexGateway", "allowed: settings.codexAllowedPairs"),
            ("AppDelegate+CodexAutoSwitch", "allowed: settings.codexAllowedPairs"),
            ("AppDelegate+CodexAutoChoice", "allowed: settings.codexAllowedPairs"),
            ("AppDelegate+Redraw", "dropTheOutdatedCodexPairs()\n        snapshot.settings = settings"),
            ("CodexGatewayPanel", "CodexAllowedPairsList(model: model)"),
        ] {
            XCTAssertTrue(try source(file).contains(line), "\(file): \(line)")
        }
    }
}
