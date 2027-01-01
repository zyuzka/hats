import XCTest
@testable import Hats

final class CodexRefusedRenewalTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("hats-refused-\(UUID().uuidString.prefix(8))")
    private let home = CodexFixture.home()
    private let keychain = FakeKeychain()
    private let server = FakeCodexServer()
    private let door = CodexQuietDoor()
    private let quiet = CodexGatewayQuiet()
    private let queue = DispatchQueue(label: "test.codex.refused")
    private let closings = Locked(0)
    private let told = Locked<[CodexRenewed]>([])
    private let reused = Data(#"{"error":"refresh_token_reused"}"#.utf8)
    private var clock = Date()
    private var duringPause: () -> Void = {}
    private var store: AccountStore!
    private var state: CodexGatewayState!
    private var desk: CodexDesk!
    private var broker: CodexGatewayDesk!
    private var work: Account!
    private var personal: Account!

    override func setUpWithError() throws {
        try super.setUpWithError()
        quiet.afterTheWrite = 0
        quiet.journaling = { [closings] operation, _ in
            guard operation == "codexGateway.quiet" else { return }
            closings.mutate { $0 += 1 }
        }
        launch()
        work = try add(CodexFixture.work, refresh: "work-1", isLive: true)
        personal = try add(CodexFixture.personal, refresh: "p-1", isLive: false)
        try login(CodexFixture.work, refresh: "work-1").write(to: home.auth)
        clock += 60
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: home.url)
        super.tearDown()
    }

    private func launch(behindTheGate isGated: Bool = false) {
        store = AccountStore(
            osAccount: "refused",
            keychain: keychain.world(),
            index: folder.appendingPathComponent("accounts.json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        var world = server.world(home: home, keychain: keychain)
        world.now = { [unowned self] in clock }
        world.pause = { [unowned self] _, next in
            duringPause()
            next()
        }
        world.waitForCodex = 1
        if isGated {
            world.quietDoor = door
            world.run = { [queue] in queue.async(execute: $0) }
            door.serve(quiet)
        }
        state = CodexGatewayState()
        desk = CodexDesk(world: world)
        broker = CodexGatewayDesk(desk: desk, state: state)
        broker.onLogin = { [unowned self] in store.noteCodexLogin($0, login: $1, signedIn: false) }
        broker.onNeedsSignIn = { [unowned self] id, refused in
            guard !isGated else { return told.mutate { $0.append(.needsSignIn(id, refused)) } }
            store.noteCodexRenewals([.needsSignIn(id, refused)], at: clock)
        }
    }

    private func login(_ person: CodexFixture.Person, refresh: String, endsIn seconds: TimeInterval = 3600) -> Data {
        CodexFixture.login(
            person,
            refresh: refresh,
            expiresAt: clock.addingTimeInterval(seconds),
            signedInAt: clock
        )
    }

    private func add(_ person: CodexFixture.Person, refresh: String, isLive: Bool) throws -> Account {
        try store.addCodexHat(
            CodexNewHat(name: nil, email: person.email, browser: .safari),
            login: login(person, refresh: refresh, endsIn: isLive ? 3600 : 30 * 86_400),
            isLive: isLive,
            at: clock
        )
    }

    private func hat(_ account: Account) -> Account? { store.accounts.first { $0.id == account.id } }

    private func ticket(_ account: Account) throws -> CodexTicket {
        try XCTUnwrap(store.codexTickets.first { $0.id == account.id })
    }

    private func noticeTheFile() throws {
        store.noticeCodexLive(try home.readLive())
        desk.noteWorn(store.codexActiveID)
        broker.hats = CodexGatewayHats(all: store.codexTickets, candidates: store.codexTickets)
        broker.noticeTheLiveFile()
    }

    private func poll() throws {
        clock += 300
        try noticeTheFile()
        desk.renew(store.codexTickets) { [store] in store?.noteCodexRenewals($0) }
        guard let worn = store.codexTickets.first(where: { $0.id == store.codexActiveID }) else { return }
        broker.renewTheWorn(worn)
    }

    private func refuseTheWorn() throws {
        server.answers = [(400, reused)]
        try poll()
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
    }

    private func recover() throws -> CodexGatewayRecovery? {
        try noticeTheFile()
        let answer = Locked<CodexGatewayRecovery?>(nil)
        broker.unauthorized(try XCTUnwrap(state.login)) { answer.value = $0 }

        return answer.value
    }

    func testARefusedTokenIsSentOnceADayAndShutsTheGateOnce() throws {
        launch(behindTheGate: true)
        server.answers = [(400, reused)]
        try poll()
        waitUntil("the refusal is told") { told.value.count == 1 && !quiet.isClosed }
        store.noteCodexRenewals(told.value, at: clock)
        let refusedAt = hat(work)?.authRefusedAt

        for _ in 0 ..< 288 {
            try poll()
            queue.sync {}
            store.noteCodexRenewals(told.value.suffix(1), at: clock)
        }

        XCTAssertEqual(told.value.count, 289, "a poll that found the refused login did not say so")
        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
        XCTAssertEqual(closings.value, 1, "the gate was shut for a token that is known to be refused")
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
        XCTAssertEqual(hat(work)?.authRefusedAt, refusedAt)
    }

    func testA401AfterTheRefusalNeedsASignInAtOnce() throws {
        try refuseTheWorn()
        duringPause = { XCTFail("waited for Codex again") }

        XCTAssertEqual(try recover(), .needsSignIn)

        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
    }

    func testALaterLoginOfCodexClearsTheMarkAndIsRenewedAsUsual() throws {
        try refuseTheWorn()
        try login(CodexFixture.work, refresh: "work-2").write(to: home.auth)
        server.renewed(["access_token": "access-3", "refresh_token": "work-3"])

        try poll()

        XCTAssertNil(hat(work)?.blocker())
        XCTAssertNil(hat(work)?.refusedRenewal)
        XCTAssertEqual(server.sentRefreshTokens, ["work-1", "work-2"])
        XCTAssertEqual(CodexFixture.refreshToken(in: try home.readLive()), "work-3")
    }

    private func putOn(_ account: Account) throws {
        let worn = Locked<CodexWorn?>(nil)
        desk.wear(try ticket(account), among: store.codexTickets, over: nil) { result, _ in worn.value = try? result.get() }
        try store.noteCodexWear(account.id, outcome: try XCTUnwrap(worn.value), renewed: [], at: clock)
    }

    func testALoginMadePastHatsIsGoodInTheSlotAfterAnotherHatIsPutOn() throws {
        try refuseTheWorn()
        try login(CodexFixture.work, refresh: "work-2").write(to: home.auth)

        try putOn(personal)

        XCTAssertEqual(hat(work)?.isSwitchable, true)
        server.renewed(["access_token": "access-3", "refresh_token": "work-3"])
        try poll()
        XCTAssertEqual(server.sentRefreshTokens, ["work-1", "work-2"])
        XCTAssertEqual(CodexFixture.refreshToken(in: keychain.contents[Slot.codexParked(work.id)]), "work-3")
        try putOn(work)
        XCTAssertEqual(CodexFixture.refreshToken(in: try home.readLive()), "work-3")
    }

    func testARefusedLoginPutInTheSlotKeepsItsMark() throws {
        try refuseTheWorn()

        try putOn(personal)
        try poll()

        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
    }

    func testALoginOfAnotherOwnerLeavesTheMark() throws {
        try refuseTheWorn()
        try login(CodexFixture.personal, refresh: "p-2", endsIn: 30 * 86_400).write(to: home.auth)

        try poll()
        store.noteCodexLogin(work.id, login: login(CodexFixture.personal, refresh: "p-3"), signedIn: false)

        XCTAssertEqual(store.codexActiveID, personal.id)
        XCTAssertNotNil(hat(work)?.authRefusedAt)
        XCTAssertNotNil(hat(work)?.refusedRenewal)
    }

    func testAfterARestartTheRefusedTokenIsNotSent() throws {
        try refuseTheWorn()

        launch()
        try poll()

        XCTAssertEqual(try recover(), .needsSignIn)
        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
        let index = try String(contentsOf: folder.appendingPathComponent("accounts.json"), encoding: .utf8)
        XCTAssertFalse(index.contains("work-1"), "the token itself is on the disk")
        XCTAssertTrue(index.contains(CredentialPayload.getRenewalMark(of: "work-1")))
    }

    func testANetworkFailureIsAskedAgainAfterThePauseAndMarksNothing() throws {
        var expected = RenewalBackoff()
        var asked = 0
        for _ in 0 ..< 12 {
            try poll()
            guard expected.allows(work.id, at: clock) else { continue }
            asked += 1
            expected.failed(work.id, at: clock, pollingEvery: desk.interval)
        }

        XCTAssertGreaterThan(asked, 1)
        XCTAssertEqual(server.sentRefreshTokens, Array(repeating: "work-1", count: asked))
        XCTAssertNil(hat(work)?.blocker())
    }

    private func dropTheMarkFromTheDisk() throws {
        let file = folder.appendingPathComponent("accounts.json")
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var accounts = try XCTUnwrap(root["accounts"] as? [[String: Any]])
        for index in accounts.indices { accounts[index].removeValue(forKey: "refusedRenewal") }
        root["accounts"] = accounts
        try JSONSerialization.data(withJSONObject: root).write(to: file)
        launch()
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
        XCTAssertNil(hat(work)?.refusedRenewal)
    }

    func testAnOldIndexWithoutAMarkTakesItFromTheNextRefusal() throws {
        try refuseTheWorn()
        try dropTheMarkFromTheDisk()
        server.answers = [(400, reused)]

        for _ in 0 ..< 3 { try poll() }

        XCTAssertEqual(server.sentRefreshTokens, ["work-1", "work-1"])
        XCTAssertEqual(hat(work)?.refusedRenewal, CredentialPayload.getRenewalMark(of: "work-1"))
    }

    func testAnOldIndexWithoutAMarkIsClearedByALoginIssuedAfterTheRefusal() throws {
        try refuseTheWorn()
        try dropTheMarkFromTheDisk()
        try noticeTheFile()
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused, "the login from before the refusal clears nothing")
        clock += 60
        try login(CodexFixture.work, refresh: "work-2", endsIn: 30 * 86_400).write(to: home.auth)

        try noticeTheFile()

        XCTAssertNil(hat(work)?.blocker())
    }

    func testA401DuringTheWaitForCodexWaitsTooAndSendsNothing() throws {
        try noticeTheFile()
        server.answers = [(400, reused)]
        let second = Locked<CodexGatewayRecovery?>(nil)
        let refused = try XCTUnwrap(state.login)
        var pauses = 0
        duringPause = { [unowned self] in
            pauses += 1
            if pauses == 1 { broker.unauthorized(refused) { second.value = $0 } }
            if pauses == 2 { try? login(CodexFixture.work, refresh: "work-codex").write(to: home.auth) }
        }

        let first = try recover()

        for answer in [first, second.value] {
            guard case .retry? = answer else { XCTFail("\(String(describing: answer))"); continue }
        }
        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
        XCTAssertNil(hat(work)?.blocker())
    }

    func testTwo401sInTheLineSendOneRequestAndShutTheGateOnce() throws {
        launch(behindTheGate: true)
        try noticeTheFile()
        queue.sync {}
        server.answers = [(400, reused)]
        let refused = try XCTUnwrap(state.login)
        let flight = try XCTUnwrap(quiet.findAdmittedFlight())
        let answers = Locked<[CodexGatewayRecovery]>([])
        for _ in 0 ..< 2 { broker.unauthorized(refused) { answer in answers.mutate { $0.append(answer) } } }

        queue.sync {}
        flight.land()

        waitUntil("both are answered") { answers.value.count == 2 && !quiet.isClosed }
        XCTAssertEqual(answers.value, [.needsSignIn, .needsSignIn])
        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
        XCTAssertEqual(closings.value, 1)
    }

    func testAnAnswerThatNamesAnotherAccountIsNotAskedForAgain() throws {
        server.renewed([
            "id_token": CodexFixture.idToken(user: "user-x", account: "acct-x", email: "x@example.com"),
            "refresh_token": "x-2",
        ])

        for _ in 0 ..< 3 { try poll() }

        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
    }

    func testAParkedHatRefusedOnAnOldListIsNotSentAgain() throws {
        keychain.contents[Slot.codexParked(personal.id)] = login(CodexFixture.personal, refresh: "p-1")
        let old = try ticket(personal)
        server.answers = [(400, reused)]
        var results: [CodexRenewed] = []

        desk.renew([old]) { results += $0 }
        desk.renew([old], forcing: [old.id]) { results += $0 }

        XCTAssertEqual(server.sentRefreshTokens, ["p-1"])
        let refusal = CodexRenewed.needsSignIn(personal.id, CodexFixture.refused("refresh_token_reused", "p-1"))
        XCTAssertEqual(results, [refusal, refusal])
    }

    func testATemporaryAnswerIsAskedAgainWithTheSameTokenAndMarksNothing() throws {
        let revoked = Data(#"{"error":"invalid_grant"}"#.utf8)
        server.answers = [(503, revoked), (429, nil), (500, nil)]
        for _ in 0 ..< 12 where !server.answers.isEmpty { try poll() }
        XCTAssertNil(hat(work)?.blocker())
        server.renewed(["access_token": "access-2", "refresh_token": "work-2"])

        for _ in 0 ..< 12 where !server.answers.isEmpty { try poll() }

        XCTAssertEqual(server.sentRefreshTokens, Array(repeating: "work-1", count: 4))
        XCTAssertEqual(CodexFixture.refreshToken(in: try home.readLive()), "work-2")
    }

    func testARefusalWithoutACodeIsAskedAgainAfterThePauseAndASuccessClearsTheMark() throws {
        server.answers = [(401, nil), (401, nil)]
        try poll()
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
        XCTAssertNil(hat(work)?.refusedRenewal)
        for _ in 0 ..< 2 { try poll() }
        XCTAssertEqual(server.sentRefreshTokens.count, 2, "the pause did not grow")
        server.renewed(["access_token": CodexFixture.accessToken(expiresAt: clock + 30 * 86_400, tag: "new")])

        for _ in 0 ..< 12 where !server.answers.isEmpty { try poll() }

        XCTAssertEqual(server.sentRefreshTokens, Array(repeating: "work-1", count: 3))
        XCTAssertNil(hat(work)?.blocker())
    }

    func testAnAnswerWithAnUnreadableAccountIsNotARefusal() throws {
        server.renewed(["id_token": "not-a-token", "access_token": "access-2"])

        try poll()

        XCTAssertNil(hat(work)?.blocker())
        XCTAssertEqual(CodexFixture.refreshToken(in: try home.readLive()), "work-1")
    }

    func testALateRefusalDoesNotMarkANewerLoginInTheSlot() throws {
        server.answers = [(400, reused)]
        var pauses = 0
        duringPause = { [unowned self] in
            pauses += 1
            guard pauses == 1 else { return }
            keychain.contents[Slot.codexParked(work.id)] = login(CodexFixture.work, refresh: "work-2")
            try? login(CodexFixture.personal, refresh: "p-1", endsIn: 30 * 86_400).write(to: home.auth)
        }

        try poll()

        XCTAssertGreaterThan(pauses, 0)
        XCTAssertNil(hat(work)?.blocker())
    }

    func testALateRefusalMarksTheSameLoginInTheSlot() throws {
        server.answers = [(400, reused)]
        duringPause = { [unowned self] in
            keychain.contents[Slot.codexParked(work.id)] = login(CodexFixture.work, refresh: "work-1")
            try? login(CodexFixture.personal, refresh: "p-1", endsIn: 30 * 86_400).write(to: home.auth)
        }

        try poll()

        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
    }

    func testAMarkedHatWithAnotherLoginInTheSlotIsFreed() throws {
        try refuseTheWorn()
        try putOn(personal)
        keychain.contents[Slot.codexParked(work.id)] = login(CodexFixture.work, refresh: "work-2", endsIn: 30 * 86_400)
        launch()
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)

        try poll()

        XCTAssertNil(hat(work)?.blocker())
        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
    }

    func testAnIncompleteLoginLeavesTheMark() throws {
        try refuseTheWorn()
        clock += 60
        let whole = try XCTUnwrap(CodexAuth(data: login(CodexFixture.work, refresh: "work-2")))
        var root = whole.root
        var tokens = whole.tokens
        tokens["access_token"] = ""
        root["tokens"] = tokens
        try CodexAuth(root: root).data().write(to: home.auth)

        try noticeTheFile()

        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
    }

    func testAnEarlierWaitDoesNotWipeALaterRefusal() throws {
        let ticket = try ticket(work)
        let first = try XCTUnwrap(CodexAuth(data: login(CodexFixture.work, refresh: "work-1")))
        let second = try XCTUnwrap(CodexAuth(data: login(CodexFixture.work, refresh: "work-2")))
        _ = desk.noteRefused(first, of: ticket, because: "x", isFinal: false)
        _ = desk.noteRefused(second, of: ticket, because: "y", isFinal: false)

        desk.refusals.endTheWait(
            of: CodexRefusedLogin(why: "x", mark: first.renewalMark),
            sent: try XCTUnwrap(first.renewalMark),
            of: work.id
        )

        XCTAssertEqual(desk.findRefusal(of: first, for: ticket)?.isFinal, true)
        XCTAssertEqual(desk.findRefusal(of: second, for: ticket)?.isFinal, false)
        XCTAssertEqual(desk.refusals.findUnfinished().map(\.login.mark), [second.renewalMark])
    }

    func testARefusalIsKnownToTheQuitDuringTheWait() throws {
        server.answers = [(400, reused)]
        let unfinished = Locked<[CodexRefusedLogin]>([])
        duringPause = { [unowned self] in unfinished.value = desk.refusals.findUnfinished().map(\.login) }

        try poll()

        XCTAssertEqual(unfinished.value, [CodexFixture.refused("refresh_token_reused", "work-1")])
        XCTAssertTrue(desk.refusals.findUnfinished().isEmpty)
    }

    func testALoginOfTheSameSecondDoesNotClearAMarkWithoutAFingerprint() throws {
        clock = Date(timeIntervalSince1970: clock.timeIntervalSince1970.rounded(.down) + 0.8)
        store.noteCodexRenewals([.needsSignIn(work.id, CodexRefusedLogin(why: "x", mark: nil))], at: clock)
        launch()
        clock -= 0.6
        try login(CodexFixture.work, refresh: "work-1").write(to: home.auth)

        try noticeTheFile()
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)

        clock += 1
        try login(CodexFixture.work, refresh: "work-1").write(to: home.auth)
        try noticeTheFile()
        XCTAssertNil(hat(work)?.blocker())
    }

    private func fileNumber() throws -> Int? {
        let path = folder.appendingPathComponent("accounts.json").path

        return try FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? Int
    }

    func testAKnownRefusalDoesNotRewriteTheIndex() throws {
        try refuseTheWorn()
        let before = try fileNumber()

        for _ in 0 ..< 3 { try poll() }

        XCTAssertEqual(try fileNumber(), before)
    }

    func testTheClearedMarkIsToldOnlyAfterItIsSaved() throws {
        try refuseTheWorn()
        let cleared = Locked(0)
        store.journaling = { operation, _ in
            if operation == "codex.refusalCleared" { cleared.mutate { $0 += 1 } }
        }
        let new = login(CodexFixture.work, refresh: "work-2")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        store.noteCodexLogin(work.id, login: new, signedIn: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
        XCTAssertEqual(cleared.value, 0)

        store.noteCodexLogin(work.id, login: new, signedIn: false)

        XCTAssertNil(hat(work)?.blocker())
        XCTAssertEqual(cleared.value, 1)
    }

    func testAGatewayThatCameDuringASkippedJobIsOpened() throws {
        let fresh = CodexGatewayQuiet()
        fresh.afterTheWrite = 0
        let skip = CodexLineSkip { [door] in
            door.serve(fresh)
            return {}
        }

        door.line(.renew, skipping: skip) { _ in XCTFail("the job was not skipped") }

        waitUntil("the new gateway is open") { !fresh.isClosed }
        let isNextRun = Locked(false)
        door.line(.renew, skipping: nil) { job in
            isNextRun.value = true
            job.close()
        }
        waitUntil("the next job runs") { isNextRun.value }
    }

    func testA401OfTheModelKeepsThePauseAfterARefusalWithoutACode() throws {
        server.answers = [(401, nil), (401, nil)]
        try poll()

        XCTAssertEqual(try recover(), .needsSignIn)

        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
    }

    func testAnEarlierRefusedLoginInTheSlotDoesNotFreeTheHat() throws {
        try refuseTheWorn()
        try login(CodexFixture.work, refresh: "work-2").write(to: home.auth)
        server.answers = [(400, reused)]
        try poll()
        XCTAssertEqual(server.sentRefreshTokens, ["work-1", "work-2"])
        keychain.contents[Slot.codexParked(work.id)] = login(CodexFixture.work, refresh: "work-1")
        try login(CodexFixture.personal, refresh: "p-1", endsIn: 30 * 86_400).write(to: home.auth)

        for _ in 0 ..< 2 {
            try poll()
            XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
        }

        XCTAssertEqual(server.sentRefreshTokens, ["work-1", "work-2"])
    }

    func testTheQuitKeepsALaterRefusalAndSavesAnUnfinishedOne() throws {
        let first = try XCTUnwrap(CodexAuth(data: login(CodexFixture.work, refresh: "work-1")))
        _ = desk.noteRefused(first, of: try ticket(work), because: "x", isFinal: false)
        store.noteTheQuit(of: desk, at: clock)
        XCTAssertEqual(hat(work)?.refusedRenewal, first.renewalMark)
        let later = CodexFixture.refused("y", "work-2")
        store.noteCodexRenewals([.needsSignIn(work.id, later)], at: clock)

        store.noteTheQuit(of: desk, at: clock)

        XCTAssertEqual(hat(work)?.refusedRenewal, later.mark)
    }

    func testASpentTokenOfAParkedHatIsNotSentAfterTheQuit() throws {
        keychain.contents[Slot.codexParked(personal.id)] = login(CodexFixture.personal, refresh: "p-1")
        server.renewed(["access_token": "access-2", "refresh_token": "p-2"])
        keychain.writeFailures = [Slot.codexParked(personal.id)]
        try poll()
        XCTAssertEqual(desk.heldIDs(), [personal.id])
        store.noteTheQuit(of: desk, at: clock)
        keychain.writeFailures = []

        launch()
        try poll()

        XCTAssertEqual(server.sentRefreshTokens.filter { $0 == "p-1" }.count, 1)
        XCTAssertEqual(hat(personal)?.refusedRenewal, CredentialPayload.getRenewalMark(of: "p-1"))
    }

    func testALoginOfAnotherOwnerInTheSlotIsNotRenewed() throws {
        try refuseTheWorn()
        try putOn(personal)
        keychain.contents[Slot.codexParked(work.id)] = login(CodexFixture.personal, refresh: "p-9")

        for _ in 0 ..< 2 { try poll() }

        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
        XCTAssertEqual(hat(work)?.codexOwner, CodexFixture.work.owner)
        XCTAssertEqual(hat(work)?.blocker(), .loginRefused)
    }

    func testAnUnreadableFileDoesNotHideTheRefusal() throws {
        keychain.contents[Slot.codexParked(work.id)] = login(CodexFixture.work, refresh: "work-0")
        server.answers = [(400, reused)]
        duringPause = { [home] in
            try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: home.auth.path)
        }

        try poll()

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.auth.path)
        XCTAssertEqual(hat(work)?.refusedRenewal, CredentialPayload.getRenewalMark(of: "work-1"))
    }

    func testAnUnreadableAccountWithANewTokenSpendsTheOldOne() throws {
        server.renewed(["id_token": "not-a-token", "refresh_token": "work-2"])

        for _ in 0 ..< 4 { try poll() }

        XCTAssertEqual(server.sentRefreshTokens, ["work-1"])
        XCTAssertEqual(CodexFixture.refreshToken(in: try home.readLive()), "work-1")
    }

    func testAnEarlierWaitDoesNotEndTheWaitOfANewRefusalOfTheSameToken() throws {
        let ticket = try ticket(work)
        let sent = try XCTUnwrap(CodexAuth(data: login(CodexFixture.work, refresh: "work-1")))
        _ = desk.noteRefused(sent, of: ticket, because: "named", isFinal: false)

        desk.refusals.endTheWait(
            of: CodexRefusedLogin(why: "http 401", mark: nil),
            sent: try XCTUnwrap(sent.renewalMark),
            of: work.id
        )

        XCTAssertEqual(desk.refusals.findUnfinished().count, 1)
    }

    func testTheWaitKeepsThePauseOfTheNewLogin() throws {
        server.answers = [(400, reused)]
        duringPause = { [unowned self] in
            try? login(CodexFixture.work, refresh: "work-2").write(to: home.auth)
            desk.backoff.failed(work.id, at: clock, pollingEvery: 300)
        }

        try poll()

        XCTAssertFalse(desk.backoff.allows(work.id, at: clock))
    }

    func testASilentKeychainIsNotAskedAgainAfterTheWait() throws {
        let ticket = try ticket(work)
        let sent = try XCTUnwrap(CodexAuth(data: login(CodexFixture.work, refresh: "work-1")))
        keychain.contents[Slot.codexParked(work.id)] = login(CodexFixture.work, refresh: "work-2")
        XCTAssertTrue(desk.hasAnotherLoginInTheSlot(than: sent, ticket))
        keychain.silentReads = [Slot.codexParked(work.id)]
        XCTAssertFalse(desk.hasAnotherLoginInTheSlot(than: sent, ticket))
        keychain.silentReads = []

        XCTAssertFalse(desk.hasAnotherLoginInTheSlot(than: sent, ticket), "the keychain was asked again at once")
    }

    func testAParkedHatIsAskedAgainAfterARefusalWithoutACode() throws {
        server.answers = [(401, nil)]
        try poll()
        try putOn(personal)
        XCTAssertEqual(server.sentRefreshTokens.count, 2, "the change of hats asks for the hat that is taken off")
        server.renewed(["access_token": CodexFixture.accessToken(expiresAt: clock + 30 * 86_400, tag: "new")])

        for _ in 0 ..< 12 where !server.answers.isEmpty { try poll() }

        XCTAssertEqual(server.sentRefreshTokens, ["work-1", "work-1", "work-1"])
        XCTAssertNil(hat(work)?.blocker())
    }

    func testANetworkPauseAfterASuccessIsNotARefusal() throws {
        server.answers = [(401, nil)]
        try poll()
        server.renewed(["access_token": CodexFixture.accessToken(expiresAt: clock + 3600, tag: "new")])
        for _ in 0 ..< 12 where !server.answers.isEmpty { try poll() }
        XCTAssertNil(hat(work)?.blocker())

        for _ in 0 ..< 6 {
            try poll()
            XCTAssertNil(hat(work)?.blocker())
        }
        XCTAssertGreaterThan(server.sentRefreshTokens.count, 2)
    }

    func testATokenThatWasNotReplacedIsNotSpentByALostAnswer() throws {
        keychain.contents[Slot.codexParked(personal.id)] = login(CodexFixture.personal, refresh: "p-1")
        server.renewed(["access_token": "access-2"])
        keychain.writeFailures = [Slot.codexParked(personal.id)]
        try poll()
        XCTAssertEqual(desk.heldIDs(), [personal.id])
        store.noteTheQuit(of: desk, at: clock)
        keychain.writeFailures = []
        launch()
        server.renewed(["access_token": "access-3", "refresh_token": "p-3"])

        try poll()

        XCTAssertEqual(CodexFixture.refreshToken(in: keychain.contents[Slot.codexParked(personal.id)]), "p-3")
        XCTAssertNil(hat(personal)?.blocker())
    }

    func testTheWaitEndsThePauseOfTheOldLogin() throws {
        server.answers = [(401, nil), (401, nil)]
        try poll()
        duringPause = { [unowned self] in try? login(CodexFixture.work, refresh: "work-2").write(to: home.auth) }
        try poll()
        duringPause = {}
        server.renewed(["access_token": "access-3", "refresh_token": "work-3"])

        try poll()

        XCTAssertEqual(server.sentRefreshTokens, ["work-1", "work-1", "work-2"])
    }

    func testAnUnreadableAccountWithTheSameTokenIsAFailure() throws {
        server.renewed(["id_token": "not-a-token", "refresh_token": "work-1"])

        try poll()

        XCTAssertNil(hat(work)?.blocker())
    }
}
