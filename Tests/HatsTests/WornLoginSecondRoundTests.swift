import XCTest
@testable import Hats

final class WornLoginSecondRoundTests: WornLoginCase {
    private func askTheRealScript() throws {
        try files.add("local", ClaudeCopyFiles.working(
            "2.1.358",
            status: "echo '{\"loggedIn\": false, \"authMethod\": \"none\"}'; exit 1"
        ))
        let copies = files.createCopies()
        system.askStatusUsing = { CLI.findStatus(from: copies, using: $0) }
    }

    private func with(_ blocks: [String: Any], in data: Data) throws -> Data {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        return try JSONSerialization.data(withJSONObject: object.merging(blocks) { $1 })
    }

    private func services(in slot: String) throws -> [String: String] {
        let object = try JSONSerialization.jsonObject(with: XCTUnwrap(keychain.contents[slot])) as? [String: Any]
        let services = object?["mcpOAuth"] as? [String: [String: String]] ?? [:]

        return services.compactMapValues { $0["accessToken"] }
    }

    func testBothSwitchesLeaveALoginThatClaudeAnswersWithCode1About() throws {
        for isByHand in [true, false] {
            system.askStatusUsing = { [names] in names.value[$0.credentialService].map { loggedIn(as: $0) } }
            try wearA(endsIn: -60)
            try erase()
            try askTheRealScript()
            land()
            openTheMenu()
            XCTAssertEqual(desk.shown.identity, .loggedOut)
            XCTAssertEqual(desk.lastTrouble, "nobody is logged in")

            XCTAssertTrue(isByHand ? try wearByHand(b) : try carryOut(decide().outcome))
            XCTAssertEqual(token(in: own), "stored-b@b.com")
        }
    }

    func testASignInOverALoginThatIsGoneStoresNothing() throws {
        try wearA(endsIn: -60)
        let stored = keychain.contents[Slot.parked(a.id)]
        try erase()
        try askTheRealScript()

        _ = try store.beginLogin(b.id)

        XCTAssertEqual(keychain.contents[Slot.parked(a.id)], stored)
    }

    func testTheItemIsReadForTheRememberedHatOnly() throws {
        try wearA(endsIn: -60)
        try erase()
        openTheMenu()
        land()
        XCTAssertEqual(watch.lastPoll?.liveSlot, own, "the slot that was read is the one polled")

        let world = watch.makeWorld("")
        keychain.reads = []
        _ = AutoSwitchWatch.fetched([], world: world)
        _ = AutoSwitchWatch.fetched(getHats(), world: world)
        XCTAssertFalse(keychain.reads.contains(own), "no Claude hats, and nothing remembered")
    }

    private func countTheScans() -> Locked<Int> {
        let scans = Locked(0)
        let table = system.table
        system.table = {
            scans.mutate { $0 += 1 }
            return table($0)
        }

        return scans
    }

    func testThePollShowsTheHatWhoseLoginCameBackAndTheSwitchWorks() throws {
        try wearA(endsIn: 30 * day)
        try erase()
        openTheMenu()
        land()
        XCTAssertEqual(desk.shown.identity, .loggedOut)
        keychain.contents[own] = try login("live-b", endsIn: 30 * day)
        names.mutate { $0[own] = a.email }

        land()

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertEqual(watch.liveLogin?.hat, a.id)
        XCTAssertEqual(watch.readings[a.id]?.session?.percent, 90)
        XCTAssertEqual(decide().outcome.wearsHat, b.id)
    }

    func testALoginAfterAStartWithNobodyLoggedInIsSeenByThePoll() throws {
        for hasHats in [true, false] {
            if !hasHats {
                watch.stop()
                keychain.contents = [:]
                try FileManager.default.removeItem(at: home.appendingPathComponent("accounts.json"))
                store = createStore()
                desk = createDesk()
                startTheWatch()
            }
            names.value = [:]
            keychain.contents[own] = try emptied()
            openTheMenu()
            keychain.reads = []
            land()
            XCTAssertNil(settings.wornLogin)
            XCTAssertEqual(store.claudeHats.isEmpty, !hasHats)
            XCTAssertFalse(keychain.reads.contains(own), "nothing is remembered, so the poll does not read the item")
            XCTAssertEqual(desk.shown.identity, .loggedOut)

            keychain.contents[own] = try login("fresh-a", endsIn: 30 * day)
            names.mutate { $0[own] = a.email }
            land()

            XCTAssertEqual(desk.shown.identity, .account(a.email), "hats: \(hasHats)")
            settings.wornLogin = nil
        }
    }

    func testNothingIsRunWhileTheItemStaysEmptied() throws {
        try wearA(endsIn: 30 * day)
        try erase()
        openTheMenu()
        land()
        let scans = countTheScans()
        asked.value = []

        for _ in 0..<3 { land() }

        XCTAssertEqual(asked.value, [])
        XCTAssertEqual(scans.value, 0)
    }

    func testATokenWithoutANameIsAskedAboutAgain() throws {
        try wearA(endsIn: 30 * day)
        try erase()
        openTheMenu()
        land()
        keychain.contents[own] = try login("fresh-a", endsIn: 20 * day)
        asked.value = []
        land()
        XCTAssertEqual(asked.value, [own])
        XCTAssertEqual(desk.shown.identity, .loggedOut)

        names.mutate { $0[own] = a.email }
        land()

        XCTAssertEqual(desk.shown.identity, .account(a.email))
    }

    func testAHandDoesNotSwitchInAnotherConfigurationThanTheMenuShowed() throws {
        try wearA(endsIn: -60)
        try erase()
        openTheMenu()
        let folder = home.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(".claude.json"))
        let session = ["CLAUDE_CONFIG_DIR": folder.path]
        keychain.contents[CLIState.credentialService(environment: session)] = try emptied()
        running.value = [session]
        forgetTheSessions()
        keychain.writes = []

        XCTAssertThrowsError(try wearByHand(b)) {
            guard case SwitchError.liveMoved = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testTheServicesOfBothItemsAreJoined() throws {
        for isByHand in [true, false] {
            try Data("{}".utf8).write(to: home.appendingPathComponent(".claude.json"))
            try wearA(endsIn: -60)
            keychain.contents[Slot.parked(a.id)] = try with(
                ["mcpOAuth": ["gitlab": ["accessToken": "stored"], "jira": ["accessToken": "stored"]]],
                in: login("stored-a", endsIn: -60)
            )
            keychain.contents[own] = try with(["mcpOAuth": ["jira": ["accessToken": "live"]]], in: emptied())
            names.mutate { $0[own] = nil }
            openTheMenu()
            land()

            XCTAssertTrue(isByHand ? try wearByHand(b) : try switchToB())

            XCTAssertEqual(try services(in: Slot.parked(a.id)), ["gitlab": "stored", "jira": "live"])
        }
    }

    func testTheOtherBlocksStayWithoutServicesToo() throws {
        try wearA(endsIn: -60)
        keychain.contents[own] = try with(["ofTheLive": "l"], in: emptied())
        names.mutate { $0[own] = nil }
        land()

        XCTAssertTrue(try switchToB())

        let kept = try JSONSerialization.jsonObject(with: XCTUnwrap(keychain.contents[Slot.parked(a.id)]))
        XCTAssertEqual((kept as? [String: Any])?["ofTheLive"] as? String, "l")
        XCTAssertEqual(token(in: Slot.parked(a.id)), "stored-a")
    }

    func testOtherBlocksWithoutAProvenOwnerDoNotStopTheHand() throws {
        keychain.contents[own] = try with(["ofTheLive": "l"], in: emptied())
        openTheMenu()

        XCTAssertTrue(try wearByHand(b))
    }

    func testTheDateIsComparedWithTheTimeTheItemWasRead() throws {
        try wearA(endsIn: 60)
        try erase()
        keychain.whenRead = { [clock, b] slot in
            guard let b, slot == Slot.parked(b.id) else { return }
            clock.mutate { $0 = $0.addingTimeInterval(120) }
        }

        land()

        XCTAssertGreaterThan(now, try XCTUnwrap(settings.wornLogin?.endsAt))
        XCTAssertEqual(settings.wornLogin?.hasLoggedOut, true)
        XCTAssertEqual(decide().outcome.decision, .hold)
    }

    func testALogoutBeforeTheDateIsJournalledOnce() throws {
        try wearA(endsIn: 30 * day)
        try erase()
        land()
        land()

        XCTAssertEqual(journal.map(\.0), ["loginEnd.loggedOutBefore"])
        XCTAssertEqual(journal.first?.1["hat"], String(a.id.prefix(8)))
        XCTAssertNotNil(journal.first?.1["endsAt"])
    }

    func testANewLoginDuringThePollIsNotSaidToEndSoon() throws {
        let fresh = try login("fresh-a", endsIn: 30 * day)
        keychain.whenRead = { [keychain, own, b] slot in
            guard let b, slot == Slot.parked(b.id) else { return }
            keychain.contents[own] = fresh
        }

        try wearA(endsIn: 3600)

        XCTAssertTrue(said.isEmpty)
        XCTAssertNil(settings.toldLoginEnds)
    }

    func testAHatWhoseStoredLoginIsGoneOrAnothersIsNotSaidToEndSoon() throws {
        try wearA(endsIn: 30 * day)
        park(b, try login("stored-b", endsIn: 3600))
        keychain.contents[Slot.parked(b.id)] = nil
        park(c, try login("of-a", endsIn: 3600))
        owners.value = ["of-a": says(a)]

        land()

        XCTAssertTrue(watch.parkedHatsWithAnothersLogin.contains(c.id))
        XCTAssertTrue(said.isEmpty)
    }

    func testTheEndIsToldWhileTheNextHatWaitsForTheKeychain() throws {
        keychain.silentReads = [Slot.parked(b.id)]
        try wearA(endsIn: -60)
        try erase()
        for _ in 0..<3 {
            land()
            tell()
        }

        XCTAssertEqual(said.map(\.0), ["Log in to a@b.com again"])
        XCTAssertEqual(
            said.first?.1,
            "a@b.com's login ended. The keychain did not answer, so Hats can't put on another hat yet. "
                + "It will as soon as the keychain answers."
        )
    }

    func testTheEndIsToldWhileARenewedLoginIsNotSaved() {
        let world = AutoSwitchWorld(
            eligible: [b.id],
            onVacation: [],
            blindness: UsageBlindness(landedAPoll: true),
            keychain: KeychainStanding(isLiveSlotSilent: false, waitingHats: [], hatsWithAnUnstoredLogin: [b.id])
        ).after(EndedLogin(hat: a.id, title: "A"))
        let holding = AutoSwitchEngine.reasonForHolding(policy: settings.autoSwitch, world: world, at: now)

        let warning = AutoSwitchWarning.whileTheEndedHatStays(settings.autoSwitch, world: world, holding: holding)

        XCTAssertEqual(
            warning?.text(hat: "nobody", now: now).1,
            "A's login ended. The renewed login of another hat is not saved yet. "
                + "Hats puts that hat on as soon as it is saved."
        )
    }

    func testASwitchThatWasNotSavedIsASwitchAfterAnEnd() throws {
        let notSaved = Result<Bool, Error>.failure(WornButNotSaved(cause: SwitchError.identityUnknown))
        XCTAssertEqual(try? ended.getSwitch(from: notSaved).get(), true)
        XCTAssertNil(try? ended.getSwitch(from: .failure(SwitchError.identityUnknown)).get())
        XCTAssertNil(try? AutoSwitchOutcome.hold.getSwitch(from: notSaved).get())
    }

    func testTheOrdinaryNoticeDoesNotRepeatTheOneAboutTheEnd() {
        let change = AutoSwitchWarningChange.of(
            .loginEnded(EndedLogin(hat: a.id, title: "A"), .codex),
            held: nil,
            announced: nil,
            notifies: true
        )

        XCTAssertFalse(change.announces)
        XCTAssertTrue(change.redraws)
        XCTAssertTrue(
            AutoSwitchWarningChange.of(
                .everyOtherHatIsSpent,
                held: nil,
                announced: nil,
                notifies: true
            ).announces
        )
    }

    func testTheLoginOfAnotherAccountIsNotRememberedForTheShownHat() throws {
        owners.value = ["live-a": says(b)]

        try wearA(endsIn: 3600)

        XCTAssertEqual(watch.liveLogin?.state.isHolding, true)
        XCTAssertNil(watch.liveLogin?.hat)
        XCTAssertNil(settings.wornLogin)
    }

    func testARemovedHatIsForgotten() throws {
        try wearA(endsIn: 3600)
        XCTAssertEqual(said.count, 1)
        var told = try XCTUnwrap(settings.toldLoginEnds)
        told.noteTheToldEnd(of: a.id)
        settings.toldLoginEnds = told

        settings.forgetInTheSwitches(a.id)

        XCTAssertNil(settings.wornLogin)
        XCTAssertEqual(settings.toldLoginEnds, ToldLoginEnds())
    }
}
