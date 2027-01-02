import XCTest
@testable import Hats

final class CodexOrganizationClickTests: XCTestCase {
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let colleague = CodexFixture.Person(user: "user-c", account: "acct-work", email: "c@example.com")
    private let work = CodexFixture.ticket("hat-work-0123", CodexFixture.work)
    private let personal = CodexFixture.ticket("hat-personal-0123", CodexFixture.personal)
    private lazy var same = CodexFixture.ticket("hat-same-0123", colleague)
    private lazy var desk: CodexDesk = {
        var world = server.world(home: home, keychain: keychain)
        world.run = { [unowned self] in if isHeld { line.append($0) } else { $0() } }
        return CodexDesk(world: world)
    }()
    private lazy var broker = CodexGatewayDesk(desk: desk, state: CodexGatewayState())
    private lazy var run = CodexGatewayRun(broker: broker, watchEvery: 3600)
    private lazy var hats = [work, personal, same] { didSet { tellTheBroker() } }
    private var threads = 1
    private lazy var countThreads: () -> Int = { [unowned self] in threads }
    private var settings = AppSettings() { didSet { tellTheBroker() } }
    private var isHeld = false
    private var line: [() -> Void] = []
    private var changing: String?
    private var answer = CodexMoveAnswer.cancel
    private var onAsk: () -> Void = {}
    private var onAllow: () -> Void = {}
    private var refused: CodexError?
    private var asked: [CodexMoveQuestion] = []
    private var lines: [(operation: String, line: [String: String])] = []
    private var vacation: Set<String> = []
    private var staleWorn: String?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try CodexFixture.login(CodexFixture.work, refresh: "work-live").write(to: home.auth)
        keychain.contents[Slot.codexParked(personal.id)] = CodexFixture.login(CodexFixture.personal, refresh: "p-1")
        keychain.contents[Slot.codexParked(same.id)] = CodexFixture.login(colleague, refresh: "c-1")
        tellTheBroker()
    }

    override func tearDown() {
        run.stop()
        try? FileManager.default.removeItem(at: home.url)
    }

    private func tellTheBroker() {
        broker.hats = CodexGatewayHats(
            all: hats,
            candidates: hats,
            allowed: settings.codexAllowedPairs,
            forThePoll: .inside(settings.codexAllowedPairs)
        )
    }

    private var liveHat: String? {
        let owner = (try? Data(contentsOf: home.auth)).flatMap { CodexAuth(data: $0)?.owner }
        return hats.first { $0.owner == owner }?.id
    }

    private func put(_ person: CodexFixture.Person) {
        XCTAssertNoThrow(try CodexFixture.login(person, refresh: "outside").write(to: home.auth))
    }

    private func account(_ id: String) -> Account? {
        hats.first { $0.id == id }.map { ticket in
            var hat = Account(id: id, email: "\(id)@example.com", tool: .codex)
            hat.hasStoredCredentials = true
            hat.codexOwner = ticket.owner
            hat.vacationSince = vacation.contains(id) ? CodexFixture.now : nil
            return hat
        }
    }

    private func createMove() -> CodexHandMove {
        CodexHandMove(
            lookAtTheLogin: {},
            worn: { [unowned self] in staleWorn ?? liveHat },
            hats: { [unowned self] in hats },
            threads: countThreads,
            allowed: { [unowned self] in .inside(settings.codexAllowedPairs) },
            settle: { $0() },
            ask: { [unowned self] question in
                asked.append(question)
                onAsk()
                return answer
            },
            allow: { [unowned self] in
                settings.codexAllowedPairs.allow($0)
                onAllow()
            },
            redraw: {},
            journaling: { [unowned self] in lines.append(($0, $1)) }
        )
    }

    private func click(on id: String, from: HandWear.From = .menu) {
        let move = createMove()
        let flow = HandWearFlow(
            hat: { [unowned self] in account($0) },
            worn: { [unowned self] _ in liveHat },
            shownIn: { nil },
            settle: { $0() },
            confirm: { _ in true },
            leave: { hat, asked, go in move.start(hat, asked, go: go) },
            put: { [unowned self] hat, asked, done in
                guard let target = hats.first(where: { $0.id == hat.id }) else { return done(false) }
                let expected = hats.first { $0.id == asked.over }?.owner
                changing = hat.id
                desk.wear(
                    target,
                    among: hats,
                    over: expected,
                    mayLeave: broker.createLeaveCheck(to: target, when: asked.createLeaveCheck(
                        expecting: expected,
                        threads: countThreads,
                        rule: broker.createPairsCheck(to: target)
                    )),
                    written: { done(HandWear.hasChanged(by: .success($0))) },
                    then: { [unowned self] result, _ in
                        changing = nil
                        if case .failure(let error) = result { refused = error as? CodexError }
                    }
                )
            },
            redraw: {},
            journaling: { [unowned self] in lines.append(($0, $1)) },
            noteTheClick: { _ in },
            keepOn: { _ in }
        )
        if from == .menu { flow.click(id) } else { flow.wear(id, from: from) }
    }

    func testAHatOfTheSameOrganizationGoesOnWithoutAQuestion() {
        click(on: same.id)

        XCTAssertEqual(asked, [])
        XCTAssertEqual(liveHat, same.id)
    }

    func testSwitchGoesOnceAndTheNextClickAsksAgain() {
        answer = .once

        click(on: personal.id)
        XCTAssertEqual(liveHat, personal.id)
        click(on: work.id)

        XCTAssertEqual(liveHat, work.id)
        XCTAssertEqual(asked, [
            CodexMoveQuestion(from: work.title, to: personal.title, canBeRemembered: true),
            CodexMoveQuestion(from: personal.title, to: work.title, canBeRemembered: true),
        ])
        XCTAssertEqual(settings.codexAllowedPairs, CodexAllowedPairs())
    }

    func testDoNotAskAgainSwitchesAndAllowsThePairBothWays() {
        answer = .always

        click(on: personal.id)
        click(on: work.id)
        click(on: personal.id)

        XCTAssertEqual(liveHat, personal.id)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(settings.codexAllowedPairs.pairs, [
            CodexAllowedPair(one: CodexMember(work), other: CodexMember(personal)),
        ])
    }

    func testAPermissionThatCannotBeSavedStillSwitchesAndGivesTheReason() {
        answer = .always
        let file = home.auth.appendingPathComponent("settings.json")
        var reason: String?
        onAllow = { [unowned self] in reason = settings.findTroubleSaving(to: file) }

        click(on: personal.id)

        XCTAssertEqual(liveHat, personal.id)
        XCTAssertEqual(reason?.isEmpty, false)
        XCTAssertTrue(HatsCopy.getCodexPairsNotSaved(reason ?? "-").hasSuffix(reason ?? "+"))
    }

    func testCancelChangesNothing() throws {
        let before = try Data(contentsOf: home.auth)

        click(on: personal.id)

        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(try Data(contentsOf: home.auth), before)
        XCTAssertEqual(settings, AppSettings())
        XCTAssertEqual(lines.map(\.operation), ["codex.move.cancelled"])
        XCTAssertEqual(server.sent.count, 0)
    }

    func testReturnEscapeAndTheCloseButtonAllMeanCancel() {
        for canBeRemembered in [true, false] {
            let question = CodexMoveQuestion(from: "Work", to: "Personal", canBeRemembered: canBeRemembered)
            let count = question.prompt.buttons.count
            let pressed = { (isIt: (Int) -> Bool) in (0..<count).filter(isIt).map(question.getAnswer) }

            XCTAssertEqual(
                pressed { PromptButtons.isDefault($0, of: count, keys: CodexMoveQuestion.keys) },
                [.cancel],
                "Return"
            )
            XCTAssertEqual(
                pressed { PromptButtons.shouldTakeEscapeBesideEnter($0, of: count, keys: CodexMoveQuestion.keys) },
                [.cancel],
                "Escape"
            )
            XCTAssertEqual(question.getAnswer(PromptButtons.dismissed(of: count)), .cancel, "the close button")
            XCTAssertEqual(question.getAnswer(0), .once)
        }
    }

    func testWithoutAConversationInTheGatewayNothingIsAsked() {
        threads = 0

        click(on: personal.id)

        XCTAssertEqual(asked, [])
        XCTAssertEqual(liveHat, personal.id)
    }

    func testAHatWhoseOrganizationIsUnknownIsAskedAboutAndCannotBeRemembered() {
        let blank = CodexFixture.Person(user: "user-blank", account: " ", email: "b@example.com")
        let unknown = CodexFixture.ticket("hat-blank", blank)
        hats.append(unknown)

        click(on: unknown.id)

        XCTAssertEqual(asked, [CodexMoveQuestion(from: work.title, to: unknown.title, canBeRemembered: false)])
    }

    func testWithNoHatOnTheQuestionIsAskedWithoutANameToLeave() throws {
        try FileManager.default.removeItem(at: home.auth)

        click(on: personal.id)
        XCTAssertNil(liveHat)
        answer = .once
        click(on: personal.id)

        XCTAssertEqual(asked, Array(
            repeating: CodexMoveQuestion(from: nil, to: personal.title, canBeRemembered: false),
            count: 2
        ))
        XCTAssertEqual(liveHat, personal.id)
    }

    func testAHatChangedDuringTheQuestionCancelsAndAllowsNothing() {
        for given in [CodexMoveAnswer.once, .always] {
            put(CodexFixture.work)
            answer = given
            onAsk = { [unowned self] in put(colleague) }

            click(on: personal.id)

            XCTAssertEqual(liveHat, same.id, "\(given)")
            XCTAssertEqual(settings.codexAllowedPairs, CodexAllowedPairs(), "\(given)")
            XCTAssertEqual(lines.last?.line["reason"], "theWornHatChanged", "\(given)")
        }
    }

    func testAHatThatHatsHasNotSeenYetIsNotLeftInSilence() {
        for (allowed, given) in [([], CodexMoveAnswer.once), ([work, personal], .cancel)] {
            settings.codexAllowedPairs = .every(among: allowed.map(CodexMember.init))
            answer = given
            staleWorn = work.id
            put(colleague)

            click(on: personal.id)

            XCTAssertEqual(liveHat, same.id, "the file moved after Hats looked at it")
        }
    }

    func testAHatRemovedDuringTheQuestionIsNotPutOn() {
        answer = .always
        onAsk = { [unowned self] in hats.removeAll { $0.id == personal.id } }

        click(on: personal.id)

        XCTAssertEqual(liveHat, work.id)
        XCTAssertEqual(settings.codexAllowedPairs, CodexAllowedPairs())
        XCTAssertEqual(lines.last?.line["reason"], "theChosenHatChanged")
    }

    private func whenTheLoginOfPersonalIsRead(_ act: @escaping () -> Void) {
        keychain.whenRead = { [unowned self] in if $0 == Slot.codexParked(personal.id) { act() } }
    }

    func testAPermissionTakenAwayBeforeTheWriteStopsTheClick() {
        settings.codexAllowedPairs = .every(among: [work, personal].map(CodexMember.init))
        whenTheLoginOfPersonalIsRead { [unowned self] in settings.codexAllowedPairs = .init() }

        click(on: personal.id)

        XCTAssertEqual(asked, [], "the pair was allowed at the click")
        XCTAssertEqual(liveHat, work.id)
        XCTAssertEqual(refused, .changedMeanwhile(personal.title))
    }

    func testALoginThatAppearsAfterTheAnswerIsNotReplaced() throws {
        try FileManager.default.removeItem(at: home.auth)
        answer = .once
        whenTheLoginOfPersonalIsRead { [unowned self] in put(CodexFixture.work) }

        click(on: personal.id)

        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(liveHat, work.id)
        XCTAssertEqual(refused, .changedMeanwhile(personal.title))
    }

    func testASignOutAfterTheAnswerStopsTheClick() {
        answer = .once
        whenTheLoginOfPersonalIsRead { [unowned self] in try? FileManager.default.removeItem(at: home.auth) }

        click(on: personal.id)

        XCTAssertNil(liveHat, "the hat that the person was asked about is not on any more")
        XCTAssertEqual(refused, .changedMeanwhile(personal.title))
    }

    func testAClickOnAStaleLineDoesNotReplaceTheLoginThatAppears() {
        put(CodexFixture.personal)
        whenTheLoginOfPersonalIsRead { [unowned self] in put(CodexFixture.work) }

        click(on: personal.id)

        XCTAssertEqual(asked, [])
        XCTAssertEqual(liveHat, work.id)
    }

    func testAFirstConversationBetweenTheClickAndTheWriteStopsTheClickAndTheNextClickAsks() {
        threads = 0
        whenTheLoginOfPersonalIsRead { [unowned self] in threads = 1 }

        click(on: personal.id)

        XCTAssertEqual(asked, [])
        XCTAssertEqual(liveHat, work.id)
        XCTAssertEqual(refused, .changedMeanwhile(personal.title))
        click(on: personal.id)
        XCTAssertEqual(asked.count, 1)
    }

    func testAFirstConversationDoesNotStopAClickInsideOneOrganization() {
        threads = 0
        keychain.whenRead = { [unowned self] _ in threads = 1 }

        click(on: same.id)

        XCTAssertEqual(liveHat, same.id)
        XCTAssertNil(refused)
    }

    func testAClaudeHatOpensNoQuestionAndCancelStopsOnlyCodex() {
        for tool in [Tool.claudeCode, .codex] {
            var went = 0
            let hat = Account(id: personal.id, email: "p@example.com", tool: tool)

            createMove().start(hat, .init(over: nil, shownIn: nil, isAnswered: false)) { _ in went += 1 }

            XCTAssertEqual(went, tool == .claudeCode ? 1 : 0, "\(tool)")
            XCTAssertEqual(asked.count, tool == .claudeCode ? 0 : 1, "\(tool)")
        }
    }

    func testTwoHatsWithOneNameAreToldApartInTheQuestion() {
        func named(_ ticket: CodexTicket) -> CodexTicket {
            CodexTicket(id: ticket.id, owner: ticket.owner, title: "me@example.com", needsSignIn: false, refusedRenewal: nil)
        }
        hats = [named(work), named(personal), same]

        click(on: personal.id)

        XCTAssertEqual(asked, [CodexMoveQuestion(
            from: "me@example.com (organization acct-wor)",
            to: "me@example.com (organization acct-per)",
            canBeRemembered: true
        )])
    }

    func testTheButtonToSwitchBackStaysAfterTheQuestionIsCancelled() {
        rememberASwitchFromPersonal()

        pressSwitchBack()

        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(liveHat, work.id)
        var snapshot = HatsSnapshot()
        snapshot.showTheBanners(of: settings, keeping: nil)
        XCTAssertEqual(snapshot.banner(on: .codex)?.record.from, personal.id, "the menu opens again with the button")
        pressSwitchBack()
        XCTAssertEqual(asked.count, 2, "the button works after Cancel")
    }

    private func rememberASwitchFromPersonal() {
        settings.codexAutoSwitchRecord = AutoSwitchRecord(
            firedAt: CodexFixture.now,
            from: personal.id,
            to: work.id,
            limit: .session,
            resetsAt: nil,
            cause: .reachedALimit,
            seenInPopover: true
        )
    }

    private func pressSwitchBack() {
        guard let record = settings.startTheCodexSwitchBack(whileChanging: changing) else { return }
        click(on: record.from, from: .switchBack)
    }

    func testTheButtonToSwitchBackDoesNothingWhileTheHatIsChanging() {
        rememberASwitchFromPersonal()
        answer = .once
        isHeld = true

        pressSwitchBack()
        pressSwitchBack()

        XCTAssertEqual(asked.count, 1, "the question is not asked twice")
        XCTAssertEqual(line.count, 1, "one write waits")
        isHeld = false
        line.removeFirst()()
        XCTAssertEqual(liveHat, personal.id)
    }

    func testAHatRemovedWhileItsLoginIsReadIsNotPutOnByAClick() {
        for (count, given) in [(0, CodexMoveAnswer.cancel), (1, .once)] {
            hats = [work, personal, same]
            (threads, answer, refused) = (count, given, nil)
            whenTheLoginOfPersonalIsRead { [unowned self] in hats.removeAll { $0.id == personal.id } }

            click(on: personal.id)

            XCTAssertEqual(liveHat, work.id, "conversations: \(count)")
            XCTAssertEqual(refused, .changedMeanwhile(personal.title), "conversations: \(count)")
        }
    }

    func testTheRealGatewayDecidesWhetherAClickAsks() throws {
        let secret = String(repeating: "7a", count: 32)
        countThreads = { [unowned self] in run.openThreads }

        XCTAssertTrue(run.start(port: 0, secret: secret).isServing)
        run.state.noteThread("thread")
        click(on: personal.id)
        XCTAssertEqual(asked.count, 1, "a conversation goes through the gateway")
        XCTAssertEqual(liveHat, work.id)

        run.stop()
        click(on: personal.id)
        XCTAssertEqual(asked.count, 1, "the gateway is off")
        XCTAssertEqual(liveHat, personal.id)
    }

    func testAGatewayThatCannotTakeItsPortAsksNothingAndStillHoldsThePollToThePairs() throws {
        let secret = String(repeating: "7a", count: 32)
        let other = CodexGatewayRun(
            broker: CodexGatewayDesk(
                desk: CodexDesk(world: server.world(home: home, keychain: keychain)),
                state: CodexGatewayState()
            ),
            watchEvery: 3600
        )
        defer { other.stop() }
        XCTAssertTrue(other.start(port: 0, secret: secret).isServing)
        countThreads = { [unowned self] in run.openThreads }

        XCTAssertFalse(run.start(port: try XCTUnwrap(other.servingPort), secret: secret).isServing)
        run.state.noteThread("thread")

        broker.hats.forThePoll = .of(
            isGatewayOn: CodexGatewayWanted.isWanted(hasCodexHats: true, enabled: nil) || run.isServing,
            pairs: settings.codexAllowedPairs
        )
        XCTAssertFalse(broker.createPollCheck(to: personal)(work.owner), "the poll keeps to the allowed pairs")
        XCTAssertTrue(broker.createPollCheck(to: same)(work.owner))
        click(on: personal.id)
        XCTAssertEqual(asked, [])
        XCTAssertEqual(liveHat, personal.id)
    }

    private func findJournalLines(during act: () -> Void) throws -> [Substring] {
        let file = home.url.appendingPathComponent("stderr.txt")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        let real = dup(STDERR_FILENO)
        dup2(handle.fileDescriptor, STDERR_FILENO)
        act()
        dup2(real, STDERR_FILENO)
        close(real)
        try handle.close()

        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    }

    func testTheJournalLineOfARefusedWearNamesNoOrganization() throws {
        put(colleague)
        threads = 0

        let lines = try findJournalLines {
            desk.wear(personal, among: hats, over: work.owner, mayLeave: { _ in true }, then: { _, _ in })
        }

        let line = try XCTUnwrap(lines.first { $0.contains("codex.wear.refused") })
        XCTAssertTrue(line.contains("reason=Codex was signed in to another account meanwhile"), String(line))
        XCTAssertFalse(line.contains(colleague.account), String(line))
    }

    func testTheButtonToSwitchBackAsksToo() {
        click(on: personal.id, from: .switchBack)

        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(liveHat, work.id)
    }

    func testAHatOnVacationIsAskedAboutTheOrganizationAfterTheVacation() {
        vacation = [personal.id]

        click(on: personal.id)

        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(liveHat, work.id)
    }

    func testTheJournalHoldsNeitherAnOrganizationNorAFullNumber() {
        click(on: personal.id)
        answer = .always
        click(on: personal.id)

        let written = lines.flatMap(\.line.values)
        XCTAssertFalse(written.isEmpty)
        for hidden in [work.id, personal.id, CodexFixture.work.account, CodexFixture.personal.account] {
            XCTAssertFalse(written.contains { $0.contains(hidden) }, hidden)
        }
    }
}
