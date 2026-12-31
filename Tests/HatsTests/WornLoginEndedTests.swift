import XCTest
@testable import Hats

final class WornLoginEndedTests: WornLoginCase {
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

    }

    func testTheMemoryOfTheWornLoginSurvivesARestart() throws {
        try wearA(endsIn: -60)
        try erase()
        try restart()
        land()

        XCTAssertEqual(decide().outcome.wearsHat, b.id)
        XCTAssertTrue(try carryOut(decide().outcome))
    }

    func testAnEndReadFromTokensThatAlreadyFailIsRemembered() throws {
        try wearA(endsIn: -60)
        settings.wornLogin = nil
        keychain.contents[own] = try login("live-a", endsIn: -60, accessEndsIn: -30)
        land()
        try erase()
        land()

        XCTAssertEqual(decide().outcome.wearsHat, b.id)
    }

    func testWithNowhereToGoThePersonIsToldOnceToLogInAgainAndWhy() throws {
        try wearA(endsIn: -60)
        try erase()
        let away = Date()
        try store.setVacation(b.id, on: true, at: away)
        land()

        XCTAssertNil(decide().outcome.wearsHat)
        tell()
        XCTAssertEqual(said.last?.0, "Log in to a@b.com again")
        XCTAssertEqual(said.last?.1, "a@b.com's login ended, and c@b.com has room but needs login.")
        try store.setVacation(c.id, on: true, at: away)
        XCTAssertEqual(
            decide().warning?.text(hat: "nobody", now: now, timeZone: utc).1,
            "a@b.com's login ended, and the other hats are on vacation. End a vacation in Settings → Hats."
        )
        tell()
        XCTAssertEqual(said.count, 1, "another reason is not another event")
        try restart()
        land()
        tell()
        XCTAssertEqual(said.count, 1, "a restart is not another event")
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

        guard case .loginEnded(_, .nowhereToGo(.othersAreOnVacation(let away))) = shown.warningAboutTheWornHat else {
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

        XCTAssertEqual(decide().outcome.decision, .hold)
        tell()
        XCTAssertEqual(said.last?.0, "Log in to a@b.com again")
        XCTAssertEqual(said.last?.1, "a@b.com's login ended. Auto-switch is off, so Hats put on no other hat.")
    }

    func testALogoutBeforeTheEndSwitchesNothingAndSaysNothing() throws {
        for end in [30 * day, nil] as [TimeInterval?] {
            try wearA(endsIn: end)
            try erase()
            for opensTheMenu in [false, true] {
                if opensTheMenu { openTheMenu() }
                land()
                XCTAssertEqual(decide().outcome.decision, .hold)
                XCTAssertNil(decide().warning)
            }
        }
        XCTAssertTrue(said.isEmpty)
    }

    func testTheEndIsNotProvenByASilentAnUnreadableOrAnotherSlot() throws {
        try wearA(endsIn: -60)
        try erase()
        land()
        XCTAssertNotNil(flow.findEnded())

        keychain.readFailures = [own]
        land()
        XCTAssertNil(watch.liveLogin)
        XCTAssertEqual(decide().outcome.decision, .hold)
        keychain.readFailures = []

        keychain.contents[own] = Data("not json".utf8)
        land()
        XCTAssertEqual(watch.liveLogin?.state, .unknown)
        XCTAssertEqual(decide().outcome.decision, .hold)

        keychain.contents[own] = try emptied()
        land()
        let seen = try XCTUnwrap(watch.liveLogin)
        let sight = { [a, settings] (configuration: CLIConfiguration) in
            WornLoginSight(
                seen: LiveLoginSighting(hat: nil, configuration: configuration, state: .emptied, readAt: seen.readAt),
                worn: nil,
                active: a?.id,
                remembered: settings.wornLogin
            )
        }
        let elsewhere = CLIConfiguration(variables: alt, source: .liveCLI, home: home.path)
        XCTAssertNil(EndedLogin.find(sight(elsewhere), among: store.claudeHats))
        XCTAssertNotNil(EndedLogin.find(sight(seen.configuration), among: store.claudeHats))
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
            guard case SwitchError.servicesOfNobodyKnown = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(keychain.contents[own], live)
    }

    func testServicesWithoutAStoredLoginToKeepThemStopTheSwitch() throws {
        try wearA(endsIn: -60)
        keychain.contents[Slot.parked(a.id)] = nil
        try erase(services: ["server"])
        land()

        XCTAssertThrowsError(try switchToB()) {
            guard case SwitchError.servicesHaveNoPlace = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertNil(keychain.contents[Slot.parked(a.id)])

        try erase()
        XCTAssertTrue(try switchToB())
        XCTAssertNil(keychain.contents[Slot.parked(a.id)], "without services nothing is stored for the outgoing hat")
    }

    func testALoginInTheTerminalEndsTheWarning() throws {
        settings.autoSwitch.isOn = false
        try wearA(endsIn: -60)
        try erase()
        openTheMenu()
        land()
        tell()
        XCTAssertEqual(said.count, 1)

        keychain.contents[own] = try login("fresh-a", endsIn: 30 * day)
        names.mutate { $0[own] = a.email }
        land()
        XCTAssertNil(decide().warning, "the login is back, whoever it is of")
        openTheMenu()
        land()

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertNil(decide().warning)
        let row = try XCTUnwrap(snapshot.wearing)
        XCTAssertNil(row.blocker, "the stored login of A is still the old one")

        keychain.contents[own] = try login("fresh-a", endsIn: -60)
        land()
        try erase()
        land()
        tell()
        XCTAssertEqual(said.count, 2, "the next end is another event")
    }

    func testAnEndWithinADayIsToldOnceForEachLoginAndSurvivesARestart() throws {
        park(b, try login("stored-b", endsIn: day - 60))
        park(c, try login("stored-c", endsIn: day + 60))
        try wearA(endsIn: 30 * day)
        XCTAssertEqual(said.map(\.0), ["b@b.com's login ends soon"])
        try restart()
        park(b, try login("stored-b", endsIn: day - 58))
        land()
        XCTAssertEqual(said.count, 1, "a renewal moves the date by seconds")

        now = now.addingTimeInterval(29 * day + 60)
        park(b, try login("stored-b", endsIn: 29.5 * day))
        settings.autoSwitch.notifies = false
        flow.noteAPoll()
        XCTAssertEqual(said.count, 1, "the person turned the notifications off")
        settings.autoSwitch.notifies = true
        flow.noteAPoll()
        XCTAssertEqual(said.dropFirst().map(\.0).sorted(), ["a@b.com's login ends soon", "b@b.com's login ends soon"])
    }

    func testTheEndOfTheWornHatIsReadFromItsLiveLogin() throws {
        try wearA(endsIn: 3600)
        XCTAssertEqual(said.map(\.0), ["a@b.com's login ends soon"])

        settings.toldLoginEnds = nil
        said = []
        keychain.contents[own] = try login("fresh-a", endsIn: 30 * day)
        land()
        XCTAssertTrue(said.isEmpty, "the stored login of A still ends within the hour")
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

    func testANewLoginBeforeTheNoticeSilencesIt() throws {
        settings.autoSwitch.isOn = false
        try wearA(endsIn: -60)
        try erase()
        land()
        let warning = decide().warning
        keychain.contents[own] = try login("fresh-a", endsIn: 30 * day)
        XCTAssertNil(flow.confirm(warning, isStillEnded: flow.isStillGone), "neither told nor shown in the menu")
        keychain.readFailures = [own]
        XCTAssertNil(flow.confirm(warning, isStillEnded: flow.isStillGone))

        keychain.readFailures = []
        try erase()
        XCTAssertEqual(flow.confirm(warning, isStillEnded: flow.isStillGone), warning)
        XCTAssertEqual(flow.confirm(.everyOtherHatIsSpent) { _ in false }, .everyOtherHatIsSpent)
        flow.tell(warning, notifies: false)
        XCTAssertTrue(said.isEmpty)
        flow.tell(warning, notifies: true)
        XCTAssertEqual(said.count, 1, "what was not told is told later")
    }

    func testAFailedSwitchAfterAnEndAsksToLogInAgainOnce() throws {
        try wearA(endsIn: -60)
        try erase()
        land()
        keychain.writeFailures = [own]
        for _ in 0..<2 {
            let outcome = decide().outcome
            do {
                _ = try carryOut(outcome)
                XCTFail("the keychain refused the write")
            } catch {
                flow.tellTheFailure(of: outcome, because: error) { [b] in $0 == b?.id ? "B" : $0 }
            }
        }

        XCTAssertEqual(said.map(\.0), ["Log in to a@b.com again"])
        XCTAssertTrue(said[0].1.hasPrefix("a@b.com's login ended, and Hats could not put on B: "))
    }

    func testAnEmptiedLoginWithANameKeepsTheStoredOneAtEveryDoor() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        try wearA(endsIn: 3600)
        for isSigningIn in [true, false] {
            park(a, try login("stored-a", endsIn: 3600))
            keychain.contents[own] = try emptied()

            if isSigningIn { _ = try store.beginLogin(b.id) } else { try store.capture(into: a.id) }

            XCTAssertEqual(token(in: Slot.parked(a.id)), "stored-a")
        }
    }

    func testALargeLoginAfterTheEndLeavesTheServicesWhereTheyWere() throws {
        try wearA(endsIn: day)
        park(b, credential(access: "b", expiresAt: 4e12, refresh: String(repeating: "L", count: 4100)))
        try erase(services: ["server"])
        let live = keychain.contents[own]
        keychain.writes = []

        XCTAssertThrowsError(try switchToB()) { XCTAssertTrue($0 is HatLoginTooLarge, "\($0)") }

        XCTAssertTrue(keychain.writes.isEmpty, "\(keychain.writes.map(\.service))")
        XCTAssertEqual(keychain.contents[own], live)
    }

    func testTheAppCallsTheFlow() throws {
        let claude = try source("AppDelegate+AutoSwitch")
        XCTAssertTrue(claude.contains(".after(loginEnd.findEnded())"))
        XCTAssertTrue(claude.contains("AutoSwitchWarning.whileTheEndedHatStays("))
        XCTAssertTrue(claude.contains("let warning = loginEnd.confirm(raised, isStillEnded: loginEnd.isStillGone)"))
        XCTAssertTrue(claude.contains("loginEnd.confirm(lastAutoSwitchWarning, isStillEnded: loginEnd.isStillGone) == nil"))
        XCTAssertTrue(claude.contains("switch outcome.getSwitch(from: result) {"))
        XCTAssertTrue(claude.contains("Notifier.postShownInFront("))
        XCTAssertTrue(try source("AppDelegate+LoginEnd").contains("Notifier.postShownInFront("))
        XCTAssertTrue(try source("AppDelegate+HandWear").contains("shownIn: shown.configuration"))
        XCTAssertTrue(try source("main").contains("usage.rememberedLogin = "))
        XCTAssertTrue(claude.contains("loginEnd.tell(warning, "))
        XCTAssertTrue(claude.contains("loginEnd.tellTheFailure(of: outcome, "))
        XCTAssertTrue(claude.contains("try store.hasSwitched(\n                    by: outcome,"))
        XCTAssertTrue(try source("AppDelegate+Redraw").contains("        loginEnd.noteAPoll()\n"))
        XCTAssertTrue(try source("main").contains("store.findRememberedLogin = "))
        let codex = try source("AppDelegate+CodexAutoSwitch")
        XCTAssertTrue(codex.contains("CodexAutoSwitch.findEndedLogin(in: rows, book: codex.usage.book)"))
        XCTAssertTrue(codex.contains("loginEnd.noteTheCodexLogins(codex.usage.book)"))
        XCTAssertTrue(codex.contains("loginEnd.confirm(warning, isStillEnded: isTheCodexLoginStillEnded)"))
    }
}
