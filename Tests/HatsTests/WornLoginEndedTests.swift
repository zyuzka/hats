import XCTest
@testable import Hats

final class WornLoginEndedTests: ShownLoginCase {
    private var c: Account!
    private var watch: AutoSwitchWatch!
    private var settings = AppSettings()
    private let day: TimeInterval = 24 * 3600
    private let utc = TimeZone(identifier: "UTC")!

    override func setUpWithError() throws {
        try super.setUpWithError()
        system.askStatusUsing = { [names, asked] configuration in
            let slot = configuration.credentialService
            asked.mutate { $0.append(slot) }

            return names.value[slot].map { loggedIn(as: $0) }
                ?? CLI.Status(loggedIn: false, email: nil, orgName: nil, subscriptionType: nil, authMethod: nil)
        }
        c = try store.add(email: "c@b.com", browser: .safari)
        settings.autoSwitch.isOn = true
        settings.autoSwitch.order = [b.id, c.id]
        watch = createWatch()
        desk.attach(to: watch)
    }

    override func tearDown() {
        watch?.stop()
        super.tearDown()
    }

    private func login(
        _ name: String,
        endsIn seconds: TimeInterval?,
        accessEndsIn: TimeInterval = 3600,
        services: [String] = []
    ) throws -> Data {
        let data = credential(
            access: name,
            expiresAt: milliseconds(Date().addingTimeInterval(accessEndsIn)).rounded(),
            refresh: "r-\(name)",
            refreshExpiresAt: seconds.map { milliseconds(Date().addingTimeInterval($0)).rounded() }
        )
        guard !services.isEmpty else { return data }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["mcpOAuth"] = Dictionary(uniqueKeysWithValues: services.map { ($0, ["accessToken": "s"]) })

        return try JSONSerialization.data(withJSONObject: object)
    }

    private func emptied(services: [String] = []) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "claudeAiOauth": ["accessToken": "", "refreshToken": "", "expiresAt": 0],
            "mcpOAuth": Dictionary(uniqueKeysWithValues: services.map { ($0, ["accessToken": "s"]) }),
        ])
    }

    private func park(_ hat: Account, _ login: Data) {
        keychain.contents[Slot.parked(hat.id)] = login
        store.noteStored(hat.id, payload: CredentialPayload(raw: login), identity: nil)
    }

    private func wearA(endsIn seconds: TimeInterval?) throws {
        names.mutate { $0[own] = a.email }
        keychain.contents[own] = try login("live-a", endsIn: seconds)
        park(a, try login("stored-a", endsIn: seconds, accessEndsIn: -60))
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        XCTAssertEqual(store.activeID, a.id)
        land()
    }

    private func erase(services: [String] = []) throws {
        keychain.contents[own] = try emptied(services: services)
        names.mutate { $0[own] = nil }
    }

    private func openTheMenu() {
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
    }

    private func land() {
        poll(watch)
        settings.noteTheLiveLogin(watch.liveLogin)
    }

    private var sight: WornLoginSight {
        WornLoginSight(
            seen: watch.liveLogin,
            worn: getHats().first(where: \.isWearing)?.id,
            active: store.activeID,
            remembered: settings.wornLogin
        )
    }

    private var snapshot: HatsSnapshot {
        var snapshot = HatsSnapshot(settings: settings)
        snapshot.rows = ClaudeDoors.claudeRows(store.accounts, live: desk.shown.identity.email) { hat, isWearing in
            HatRowState(
                hat: isWearing ? hat.withTheEndOfTheLiveLogin(settings.wornLogin) : hat,
                isWearing: isWearing,
                usage: watch.readings[hat.id],
                usageTrouble: watch.troubles[hat.id]
            )
        }

        return snapshot
    }

    private func getWorld() -> AutoSwitchWorld {
        AutoSwitchWorld.of(snapshot: snapshot, watch: watch, from: .aPollLanded)
            .after(EndedLogin.find(sight, among: store.claudeHats, at: Date()))
    }

    private func decide() -> (outcome: AutoSwitchOutcome, warning: AutoSwitchWarning?) {
        let world = getWorld()
        let outcome = AutoSwitchEngine.outcome(policy: settings.autoSwitch, world: world, now: Date())
        let warning = AutoSwitchWarning.of(
            decision: outcome.decision,
            holding: AutoSwitchEngine.reasonForHolding(policy: settings.autoSwitch, world: world),
            blindness: world.blindness,
            onVacation: world.onVacation
        ) ?? .whileTheSwitchIsOff(settings.autoSwitch, world: world)

        return (outcome, warning)
    }

    private func switchToB() throws -> Bool {
        try store.hasSwitched(
            to: b.id,
            afterTheEndOf: a.id,
            meters: .unavailable,
            targetMeters: .unavailable,
            using: try store.findConfiguration().get()
        )
    }

    private func wearByHand(_ hat: Account) throws -> Bool {
        try store.hasSwitched(to: hat.id, over: nil, meters: .unavailable, targetMeters: .unavailable)
    }

    private func token(in slot: String) -> String? {
        keychain.contents[slot].flatMap { CredentialPayload(raw: $0).accessToken }
    }

    private func text(_ warning: AutoSwitchWarning?) throws -> (String, String) {
        try XCTUnwrap(warning).text(hat: "nobody", now: Date(), timeZone: utc)
    }

    func testTheEndedLoginIsReplacedByTheNextHatAndItsStoredLoginStays() throws {
        try wearA(endsIn: -60)
        try erase(services: ["server"])
        land()

        let outcome = decide().outcome
        XCTAssertEqual(outcome.wearsHat, b.id)
        XCTAssertEqual(outcome.record?.from, a.id)
        XCTAssertEqual(outcome.record?.journalReason, "loginEnded")
        let notice = AutoSwitchEngine.notice(for: outcome) { [a, b] in $0 == a?.id ? "A" : b?.email ?? "" }
        XCTAssertEqual(notice?.0, "Switched to b@b.com")
        XCTAssertEqual(notice?.1, "a@b.com's login ended. Log in to a@b.com again before you wear it.")

        XCTAssertTrue(try switchToB())
        XCTAssertEqual(token(in: own), "stored-b@b.com")
        XCTAssertEqual(token(in: Slot.parked(a.id)), "stored-a")
        let kept = CredentialPayload(raw: try XCTUnwrap(keychain.contents[Slot.parked(a.id)]))
        XCTAssertEqual(kept.mcpKeys, ["server"])
        XCTAssertEqual(CredentialPayload(raw: try XCTUnwrap(keychain.contents[own])).mcpKeys, [])
        XCTAssertEqual(store.activeID, b.id)
        XCTAssertEqual(store.claudeHats.first { $0.id == a.id }?.blocker(), .loginExpired)
    }

    func testTheBannerOfTheEndedLoginDoesNotOfferToSwitchBack() throws {
        let ended = AutoSwitchRecord.afterTheEnd(of: EndedLogin(hat: a.id, title: "A"), to: b.id, at: Date())
        XCTAssertFalse(ended.offersToSwitchBack)
        XCTAssertTrue(HatsCopy.banner(ended, fromTitle: "A").hasSuffix("— A's login ended"))
        let limit = AutoSwitchRecord(firedAt: Date(), from: a.id, to: b.id, limit: .session, resetsAt: nil)
        XCTAssertTrue(limit.offersToSwitchBack)
        XCTAssertTrue(try source("HatListView+Banners").contains("if record.offersToSwitchBack {"))
    }

    func testHatsRemembersWhoseLoginEndedWhenNobodyIsShown() throws {
        try wearA(endsIn: -60)
        try erase()
        openTheMenu()
        XCTAssertEqual(desk.shown.identity, .loggedOut)
        XCTAssertNil(snapshot.wearing)

        land()

        XCTAssertNil(watch.liveLogin?.hat)
        XCTAssertEqual(decide().outcome.wearsHat, b.id)
        XCTAssertEqual(decide().outcome.record?.from, a.id)
        XCTAssertTrue(try switchToB())
        XCTAssertEqual(token(in: own), "stored-b@b.com")

        try setUpAgainAfterARestart()
        XCTAssertEqual(decide().outcome.wearsHat, b.id, "the memory of the worn login is in the settings file")
    }

    private func setUpAgainAfterARestart() throws {
        watch.stop()
        try wearAAgain()
        settings = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        store = createStore()
        desk = createDesk()
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        watch = createWatch()
        desk.attach(to: watch)
        land()
    }

    private func wearAAgain() throws {
        watch = createWatch()
        desk.attach(to: watch)
        try wearA(endsIn: -60)
        park(a, try login("stored-a", endsIn: nil))
        try store.recordCompletedChange("the hats of the test")
        try erase()
        watch.stop()
    }

    func testWithNowhereToGoThePersonIsToldOnceToLogInAgainAndWhy() throws {
        try wearA(endsIn: -60)
        try erase()
        let away = Date()
        try store.setVacation(b.id, on: true, at: away)
        land()

        let (outcome, warning) = decide()
        XCTAssertNil(outcome.wearsHat)
        let said = try text(settings.takeUntold(warning))
        XCTAssertEqual(said.0, "Log in to a@b.com again")
        XCTAssertEqual(said.1, "a@b.com's login ended, and c@b.com has room but needs login.")
        try store.setVacation(c.id, on: true, at: away)
        XCTAssertEqual(
            try text(decide().warning).1,
            "a@b.com's login ended, and the other hats are on vacation. End a vacation in Settings → Hats."
        )
        XCTAssertNil(settings.takeUntold(decide().warning), "another reason is not another event")
        settings = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertNil(settings.takeUntold(decide().warning), "a restart is not another event")
    }

    func testSpentHatsLeaveNowhereToGo() {
        let full = UsageReading(session: UsageWindow(used: 100, limit: 100, resetsAt: nil), weekly: nil)
        let world = AutoSwitchWorld(
            readings: [b.id: full],
            wearing: nil,
            eligible: [b.id],
            onVacation: [],
            keychain: .answering
        ).after(EndedLogin(hat: a.id, title: "A"))

        let decision = AutoSwitchEngine.outcome(policy: settings.autoSwitch, world: world, now: Date()).decision

        XCTAssertEqual(
            decision,
            .nowhereToGo(.loginEnded(EndedLogin(hat: a.id, title: "A"), .othersAreSpent(freesUpAt: nil)))
        )
    }

    func testTheEndedHatIsNotNamedAmongTheHatsOnVacation() throws {
        for hat in [a, b, c].compactMap({ $0 }) { try store.setVacation(hat.id, on: true, at: Date()) }
        try wearA(endsIn: -60)
        try erase()
        openTheMenu()
        land()
        var shown = snapshot
        shown.autoSwitchWarning = decide().warning

        guard case .loginEnded(_, .othersAreOnVacation(let away)) = shown.warningAboutTheWornHat else {
            return XCTFail("\(String(describing: shown.warningAboutTheWornHat))")
        }
        XCTAssertEqual(away.map(\.id), [b.id, c.id])
    }

    func testTheWarningIsShownInTheMenuWithTheLoginOfTheEndedHat() throws {
        settings.autoSwitch.isOn = false
        try wearA(endsIn: -60)
        try erase()
        openTheMenu()
        land()
        var shown = snapshot
        shown.autoSwitchWarning = decide().warning

        let banner = try XCTUnwrap(shown.deadEndBanner(now: Date(), timeZone: utc))

        XCTAssertEqual(banner.signInTo?.id, a.id)
        XCTAssertTrue(banner.line.hasPrefix("a@b.com's login ended."))
    }

    func testWithTheSwitchOffThePersonIsToldAndNothingIsSwitched() throws {
        settings.autoSwitch.isOn = false
        try wearA(endsIn: -60)
        try erase()
        land()

        let (outcome, warning) = decide()

        XCTAssertEqual(outcome.decision, .hold)
        let said = try text(settings.takeUntold(warning))
        XCTAssertEqual(said.0, "Log in to a@b.com again")
        XCTAssertEqual(said.1, "a@b.com's login ended. Auto-switch is off, so Hats put on no other hat.")
    }

    func testALogoutBeforeTheEndSwitchesNothingAndSaysNothing() throws {
        for end in [3600, nil] as [TimeInterval?] {
            try wearA(endsIn: end)
            try erase()
            for opensTheMenu in [false, true] {
                if opensTheMenu { openTheMenu() }
                land()
                XCTAssertEqual(decide().outcome.decision, .hold)
                XCTAssertNil(decide().warning)
                XCTAssertEqual(LoginEnd.findSoon(sight, among: store.claudeHats, at: Date()), [])
            }
        }
    }

    func testTheEndIsNotProvenByASilentAnUnreadableOrAnotherSlot() throws {
        try wearA(endsIn: -60)
        try erase()
        land()
        XCTAssertNotNil(EndedLogin.find(sight, among: store.claudeHats, at: Date()))

        keychain.readFailures = [own]
        land()
        XCTAssertNil(watch.liveLogin)
        XCTAssertEqual(decide().outcome.decision, .hold)
        keychain.readFailures = []

        keychain.contents[own] = Data("not json".utf8)
        land()
        XCTAssertEqual(watch.liveLogin?.state, .unknown)
        XCTAssertEqual(decide().outcome.decision, .hold)

        let elsewhere = WornLoginSight(
            seen: LiveLoginSighting(hat: nil, slot: other, state: .spent(endedAt: nil)),
            worn: nil,
            active: a.id,
            remembered: settings.wornLogin
        )
        XCTAssertNil(EndedLogin.find(elsewhere, among: store.claudeHats, at: Date()))
    }

    func testAGoodLoginThatAppearsAfterTheDecisionCancelsTheSwitch() throws {
        try wearA(endsIn: -60)
        try erase()
        land()
        XCTAssertEqual(decide().outcome.wearsHat, b.id)
        let fresh = try login("fresh-a", endsIn: 30 * day)
        for appearsAtRead in [0, 1] {
            try erase()
            keychain.writes = []
            var reads = 0
            keychain.whenRead = { [keychain, own, names, a] slot in
                guard slot == own else { return }
                reads += 1
                guard reads == appearsAtRead else { return }
                keychain.contents[own] = fresh
                names.mutate { $0[own] = a?.email }
            }
            if appearsAtRead == 0 { keychain.contents[own] = fresh }

            XCTAssertThrowsError(try switchToB()) {
                guard case SwitchError.liveMoved = $0 else { return XCTFail("\(appearsAtRead): \($0)") }
            }

            keychain.whenRead = { _ in }
            XCTAssertEqual(keychain.contents[own], fresh)
            XCTAssertTrue(keychain.writes.isEmpty)
        }
    }

    func testTheSwitchStaysAwayWhileTheAccessTokenWorks() throws {
        try wearA(endsIn: -60)
        XCTAssertEqual(decide().outcome.decision, .hold)
        XCTAssertNil(decide().warning)
        XCTAssertThrowsError(try switchToB())
        XCTAssertEqual(token(in: own), "live-a")

        keychain.contents[own] = try login("live-a", endsIn: -60, accessEndsIn: -30)
        land()
        XCTAssertEqual(decide().outcome.wearsHat, b.id, "the tokens are there, and none of them works")
        XCTAssertTrue(try switchToB())
    }

    func testAHandLeavesAnEmptiedLogin() throws {
        for end in [-60, 3600] as [TimeInterval] {
            try wearA(endsIn: end)
            let stored = keychain.contents[Slot.parked(a.id)]
            try erase()
            openTheMenu()

            XCTAssertTrue(try wearByHand(b))

            XCTAssertEqual(token(in: own), "stored-b@b.com")
            XCTAssertEqual(keychain.contents[Slot.parked(a.id)].map(CredentialPayload.init)?.accessToken,
                           stored.map(CredentialPayload.init)?.accessToken)
        }
    }

    func testAHandPutsTheStoredLoginOfTheSameHatOverItsEmptiedOne() throws {
        try wearA(endsIn: 3600)
        park(a, try login("stored-a", endsIn: day))
        try erase(services: ["server"])
        openTheMenu()

        XCTAssertTrue(try wearByHand(a))

        XCTAssertEqual(token(in: own), "stored-a")
        XCTAssertEqual(CredentialPayload(raw: try XCTUnwrap(keychain.contents[own])).mcpKeys, ["server"])
    }

    func testTheServicesOfAnUnknownAccountAreNotLost() throws {
        try wearA(endsIn: 3600)
        try erase(services: ["server"])
        openTheMenu()
        try JSONSerialization.data(withJSONObject: ["oauthAccount": ["emailAddress": "x@b.com"]])
            .write(to: home.appendingPathComponent(".claude.json"))
        let live = keychain.contents[own]

        XCTAssertThrowsError(try wearByHand(b)) {
            guard case SwitchError.outgoingUnknown("x@b.com") = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(keychain.contents[own], live)
    }

    func testAHatWithoutAStoredLoginKeepsItsServicesAndIsNotCalledStored() throws {
        try wearA(endsIn: -60)
        keychain.contents[Slot.parked(a.id)] = nil
        let before = store.claudeHats.first { $0.id == a.id }?.refreshExpiresAt
        try erase(services: ["server"])
        land()

        XCTAssertTrue(try switchToB())

        let kept = CredentialPayload(raw: try XCTUnwrap(keychain.contents[Slot.parked(a.id)]))
        XCTAssertEqual(kept.mcpKeys, ["server"])
        XCTAssertEqual(store.claudeHats.first { $0.id == a.id }?.refreshExpiresAt, before)
    }

    func testALoginInTheTerminalEndsTheWarningWithoutTheMenu() throws {
        settings.autoSwitch.isOn = false
        try wearA(endsIn: -60)
        try erase()
        openTheMenu()
        land()
        XCTAssertNotNil(settings.takeUntold(decide().warning))

        keychain.contents[own] = try login("fresh-a", endsIn: 30 * day)
        names.mutate { $0[own] = a.email }
        land()

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertNil(decide().warning)
        let row = try XCTUnwrap(snapshot.wearing)
        XCTAssertNil(row.blocker, "the stored login of A is still the old one")

        keychain.contents[own] = try login("fresh-a", endsIn: -60)
        land()
        try erase()
        land()
        XCTAssertNotNil(settings.takeUntold(decide().warning), "the next end is another event")
    }

    func testAnEndWithinADayIsToldOnceForEachLoginAndSurvivesARestart() throws {
        try wearA(endsIn: 30 * day)
        park(b, try login("stored-b", endsIn: day - 60))
        park(c, try login("stored-c", endsIn: day + 60))
        let now = Date()

        let ends = LoginEnd.findSoon(sight, among: store.claudeHats, at: now)
        XCTAssertEqual(ends.map(\.hat), [b.id])
        XCTAssertEqual(settings.takeUntold(ends).count, 1)
        settings = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(settings.takeUntold(ends), [])

        let renewed = ends.map { LoginEnd(hat: $0.hat, title: $0.title, endsAt: $0.endsAt.addingTimeInterval(2)) }
        XCTAssertEqual(settings.takeUntold(renewed), [], "a renewal moves the date by a second")
        let next = ends.map { LoginEnd(hat: $0.hat, title: $0.title, endsAt: $0.endsAt.addingTimeInterval(30 * day)) }
        XCTAssertEqual(settings.takeUntold(next), next)
    }

    func testTheEndOfTheWornHatIsReadFromItsLiveLogin() throws {
        try wearA(endsIn: 3600)
        park(a, try login("stored-a", endsIn: 30 * day))
        XCTAssertEqual(LoginEnd.findSoon(sight, among: store.claudeHats, at: Date()).map(\.hat), [a.id])

        keychain.contents[own] = try login("fresh-a", endsIn: 30 * day)
        park(a, try login("stored-a", endsIn: 3600))
        land()
        XCTAssertEqual(LoginEnd.findSoon(sight, among: store.claudeHats, at: Date()), [])
    }

    func testTheTextOfTheSoonEndNamesTheHatAndTheTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let end = LoginEnd(hat: "a", title: "Work", endsAt: now.addingTimeInterval(3600))

        let said = HatsCopy.loginEndsSoon(end, now: now, timeZone: utc)

        XCTAssertEqual(said.0, "Work's login ends soon")
        XCTAssertEqual(said.1, "It ends at 09:00. Hats cannot renew it, so log in to Work again.")
    }

    func testAnOldSettingsFileAndAnUnreadableMemoryAreRead() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"gatewayPort":9000}"#.utf8))
        XCTAssertNil(old.wornLogin)
        XCTAssertNil(old.toldLoginEnds)
        let broken = Data(#"{"gatewayPort":9000,"wornLogin":1,"toldLoginEnds":"x"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: broken).gatewayPort, 9000)
    }

    private func source(_ name: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/Hats/\(name).swift"),
            encoding: .utf8
        )
    }

    func testTheAppUsesTheEndInItsDecisionAndNotices() throws {
        let claude = try source("AppDelegate+AutoSwitch")
        XCTAssertTrue(claude.contains(".after(findTheEndedLogin(at: now))"))
        XCTAssertTrue(claude.contains("?? .whileTheSwitchIsOff(settings.autoSwitch, world: world)"))
        XCTAssertTrue(claude.contains("tellAboutTheEndedLogin(warning, notifies: settings.autoSwitch.notifies"))
        XCTAssertTrue(claude.contains("try hasSwitched(to: id, by: record, using: configuration)"))
        XCTAssertTrue(try source("AppDelegate+Redraw").contains("        noteTheWornLogin()\n"))
        let codex = try source("AppDelegate+CodexAutoSwitch")
        XCTAssertTrue(codex.contains("?? CodexAutoSwitch.findWarningWhileOff(settings.codexAutoSwitch, rows: rows)"))
        XCTAssertTrue(codex.contains("tellAboutTheEndedLogin(warning, notifies: settings.codexAutoSwitch.notifies"))
        XCTAssertTrue(codex.contains("noteTheCodexLoginsThatWork(rows)"))
        XCTAssertTrue(try source("AppDelegate+CodexAutoChoice").contains("!isTheCodexLoginStillEnded(record)"))
    }
}

final class CodexWornLoginEndedTests: XCTestCase {
    private let now = CodexFixture.now
    private let policy = AutoSwitchPolicy(isOn: true)

    private func rows(_ troubles: [String: CodexUsageTrouble], seen: [String: Int] = [:]) -> [HatRowState] {
        var book = CodexUsageBook()
        for (id, percent) in seen {
            let window = CodexUsageWindow(minutes: 300, percent: percent, resetsAt: now.addingTimeInterval(3600))
            book.note(
                CodexUsageSighting(
                    reading: CodexUsageReading(windows: [window], plan: nil),
                    at: now.addingTimeInterval(-1),
                    source: .wham
                ),
                for: id
            )
        }
        for (id, trouble) in troubles {
            book.record(.failed(trouble), for: id, sentAt: now, every: 60, isWorn: id == "a")
        }
        let hats = ["a", "b"].map { id in
            var hat = Account(id: id, email: "\(id)@example.com")
            hat.tool = .codex
            hat.hasStoredCredentials = true
            hat.codexOwner = CodexOwner(userID: "user-\(id)", accountID: "acct-\(id)")
            return hat
        }

        return ClaudeDoors.codexRows(hats, worn: "a", usage: book, now: now)
    }

    private func outcome(_ rows: [HatRowState]) -> AutoSwitchOutcome {
        CodexAutoSwitch.outcome(policy: policy, rows: rows, keychain: .answering, at: now)
    }

    func testADeadLoginOfTheWornHatPutsOnTheNextOne() {
        for trouble in [CodexUsageTrouble.needsLogin, .loginRefused] {
            let outcome = outcome(rows(["a": trouble], seen: ["b": 10]))
            XCTAssertEqual(outcome.wearsHat, "b", "\(trouble)")
            XCTAssertEqual(outcome.record?.cause, .loginEnded)
        }
        for trouble in [
            CodexUsageTrouble.unreachable, .refused(403), .loginUnreadable, .notStored, .awaitingRenewal, .busy,
        ] {
            XCTAssertEqual(outcome(rows(["a": trouble], seen: ["b": 10])).decision, .hold, "\(trouble)")
        }
    }

    func testWithTheOtherHatRefusedTooThereIsNoSwitchBackAndForth() throws {
        let shown = rows(["a": .loginRefused, "b": .loginRefused])

        let outcome = outcome(shown)

        XCTAssertNil(outcome.wearsHat)
        let warning = try XCTUnwrap(CodexAutoSwitch.warning(for: outcome, rows: shown, holding: nil))
        XCTAssertEqual(
            warning.text(hat: "nobody", now: now).1,
            "a@example.com's login ended, and b@example.com has room but login refused — needs logging in again."
        )
    }

    func testWithTheSwitchOffTheSameWarningIsGiven() {
        let shown = rows(["a": .needsLogin], seen: ["b": 10])

        XCTAssertNil(CodexAutoSwitch.findWarningWhileOff(policy, rows: shown))
        XCTAssertEqual(
            CodexAutoSwitch.findWarningWhileOff(AutoSwitchPolicy(isOn: false), rows: shown),
            .loginEnded(EndedLogin(hat: "a", title: "a@example.com"), nil)
        )
    }

    func testTheNextCodexHatGoesOnOverALoginThatIsDead() throws {
        let home = CodexFixture.home()
        defer { try? FileManager.default.removeItem(at: home.url) }
        let keychain = FakeKeychain()
        let next = CodexFixture.login(CodexFixture.personal, refresh: "next")
        let dead = CodexFixture.login(CodexFixture.work, refresh: "", expiresAt: now.addingTimeInterval(-60))
        let (work, personal) = (
            CodexFixture.ticket("a", CodexFixture.work),
            CodexFixture.ticket("b", CodexFixture.personal)
        )
        try dead.write(to: home.auth)
        keychain.contents[Slot.codexParked(personal.id)] = next
        let desk = CodexDesk(world: FakeCodexServer().world(home: home, keychain: keychain))
        desk.noteWorn(work.id)
        XCTAssertEqual(CodexUsageStep.of(dead, at: now), .trouble(.needsLogin))
        XCTAssertTrue(CodexAutoSwitch.isStillEnded(dead, seen: nil, at: now))

        var result: CodexAutoWear?
        desk.wear(
            deciding: { CodexAutoPick(target: personal, insteadOf: work.id, among: [work, personal]) },
            then: { result = $0 }
        )

        guard case .worn? = result else { return XCTFail("\(String(describing: result))") }
        XCTAssertEqual(try Data(contentsOf: home.auth), next)
    }

    func testANewLiveLoginCancelsTheSwitch() {
        let live = CodexFixture.login(CodexFixture.work, refresh: "one")
        let seen = CodexUsageStep.of(live, at: now).getLogin(isWorn: true)

        XCTAssertTrue(CodexAutoSwitch.isStillEnded(live, seen: seen, at: now))
        let fresh = CodexFixture.login(CodexFixture.work, refresh: "two")
        XCTAssertFalse(CodexAutoSwitch.isStillEnded(fresh, seen: seen, at: now))
        XCTAssertFalse(CodexAutoSwitch.isStillEnded(nil, seen: seen, at: now))
    }
}
