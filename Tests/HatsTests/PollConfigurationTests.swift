import XCTest
@testable import Hats

final class PollConfigurationTests: ShownLoginCase {
    private var polls = 0

    private func createCountedWatch(changing change: @escaping (inout UsageWorld) -> Void = { _ in }) -> AutoSwitchWatch {
        polls = 0
        let watch = createWatch()
        let makeWorld = watch.makeWorld
        watch.makeWorld = { [unowned self] account in
            polls += 1
            var world = makeWorld(account)
            change(&world)

            return world
        }
        desk.attach(to: watch)

        return watch
    }

    private func setSessions(_ sessions: [[String: String]]) {
        running.value = sessions
        forgetTheSessions()
    }

    private func percent(_ watch: AutoSwitchWatch, _ hat: Account) -> Int? {
        watch.readings[hat.id]?.session?.percent
    }

    private let one = ["CLAUDE_CONFIG_DIR": "/tmp/one", "CLAUDE_SECURESTORAGE_CONFIG_DIR": ""]
    private let two = ["CLAUDE_CONFIG_DIR": "/tmp/two", "CLAUDE_SECURESTORAGE_CONFIG_DIR": ""]

    private func setTwoFoldersOfOneItem(token: String) {
        keychain.contents[own] = credential(
            access: token,
            expiresAt: nil,
            refresh: "r-live"
        )
        system.askStatusUsing = { [one, a, b] in
            (($0.variables == one ? b : a)?.email).map { loggedIn(as: $0) }
        }
        setSessions([one])
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        XCTAssertEqual(desk.shown.identity, .account(b.email))
        setSessions([two])
    }

    func testTwoFoldersWithOneItemAreTwoConfigurations() {
        setTwoFoldersOfOneItem(token: "live-b")
        let watch = createCountedWatch()
        defer { watch.stop() }

        poll(watch)

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertEqual(polls, 2)
        XCTAssertEqual(
            percent(watch, a),
            90,
            "read with the live login, under the name of its folder"
        )
        XCTAssertEqual(
            percent(watch, b),
            10,
            "read with the stored login of B"
        )
        XCTAssertEqual(watch.lastPoll?.configuration?.variables, two)
    }

    func testARefusalForNowOfTheLiveLoginGoesOverToTheHatWornNext() {
        setTwoFoldersOfOneItem(token: "live")
        let watch = createCountedWatch { [tokens] world in
            let usage = world.usage
            world.usage = { token in
                guard token == "live" else { return usage(token) }
                tokens.mutate { $0.append(token) }

                return .errored(429)
            }
        }
        defer { watch.stop() }

        poll(watch)

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertEqual(polls, 2)
        XCTAssertEqual(
            tokens.value.filter { $0 == "live" }.count,
            1,
            "the repeat waits, as the server asked"
        )
    }

    func testASessionOpenedWhileNobodyWasLoggedInIsSeenByThePoll() {
        setTwoFolders()
        system.askStatusUsing = { [alt, a] in
            $0.variables == alt
                ? a.map { loggedIn(as: $0.email) }
                : CLI.Status(
                    loggedIn: false,
                    email: nil,
                    orgName: nil,
                    subscriptionType: nil,
                    authMethod: nil
                )
        }
        setSessions([])
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        XCTAssertEqual(desk.shown.identity, .loggedOut)
        setSessions([alt])
        let watch = createCountedWatch()
        defer { watch.stop() }

        poll(watch)

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertEqual(polls, 2)
        XCTAssertEqual(
            percent(watch, a),
            90,
            "the live login of the session"
        )
    }

    func testAFolderThatChangesDuringThePollDoesNotMoveWhatWasReadBefore() {
        setTwoFolders()
        setSessions([alt])
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        keychain.contents[Slot.parked(a.id)] = credential(
            access: "expired",
            expiresAt: 1000,
            refresh: "r-a"
        )
        let watch = createCountedWatch { [unowned self] world in
            world.renew = { [unowned self] _, _ in
                setSessions([])

                return .failed("http 500")
            }
        }
        defer { watch.stop() }

        poll(watch)

        XCTAssertEqual(
            percent(watch, b),
            90,
            "read in the folder of B, and B is still shown"
        )
        XCTAssertEqual(watch.lastPoll?.configuration?.variables, alt)
        XCTAssertEqual(polls, 1)

        poll(watch)

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertEqual(percent(watch, a), 10)
    }

    func testATerminalLoginBetweenAPollAndItsRepeatIsBookedOnNobody() throws {
        let c = try store.add(email: "c@b.com", browser: nil)
        setTwoFolders()
        owners.value = [
            "live-a": says(a),
            "live-b": says(b),
            "live-c": says(c),
        ]
        setSessions([alt])
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        setSessions([])
        let watch = createCountedWatch { [unowned self] _ in
            guard polls == 2 else { return }
            setLive(
                c,
                token: "live-c",
                in: own
            )
        }
        defer { watch.stop() }

        poll(watch)

        XCTAssertEqual(polls, 2)
        XCTAssertEqual(
            desk.shown.identity,
            .account(a.email),
            "the sync came before that login"
        )
        XCTAssertNil(percent(watch, a), "the usage of C is not that of A")

        poll(watch)

        XCTAssertEqual(desk.shown.identity, .account(c.email))
        XCTAssertEqual(percent(watch, c), 10)
        XCTAssertEqual(polls, 4)
    }

    func testASessionOfAnUnknownAccountThatQuitsDuringThePollLeavesNothing() {
        setTwoFolders()
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        names.mutate { $0[other] = "stranger@b.com" }
        setSessions([alt])
        let hats = store.accounts.map(\.email)
        let watch = createCountedWatch { [running] world in
            let usage = world.usage
            world.usage = {
                running.value = []

                return usage($0)
            }
        }
        defer { watch.stop() }
        keychain.writes = []

        poll(watch)

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertEqual(store.accounts.map(\.email), hats)
        XCTAssertTrue(keychain.writes.isEmpty)
        XCTAssertEqual(store.activeID, a.id)
    }

    func testARefusalMetInAnotherFolderIsNotThatOfTheWornHat() {
        for (answer, isScanRead) in [
            (UsageFetch.refused(401), true),
            (.errored(429), true),
            (.refused(401), false),
            (.errored(429), false),
        ] {
            setTwoFolders()
            setSessions([alt])
            desk.syncWithTheCurrentConfiguration(reportingErrors: true)
            let watch = createCountedWatch { world in
                let usage = world.usage
                world.usage = { $0 == "live-b" ? answer : usage($0) }
            }
            defer { watch.stop() }
            watch.getStanding = { _, _ in .elsewhere }
            watch.hasSyncedTheShownLogin = { isScanRead }
            var refused: Set<String> = []
            watch.onAuthObservation = { hats, _ in refused.formUnion(hats) }

            poll(watch)

            XCTAssertEqual(
                refused,
                [],
                "\(answer)"
            )
            XCTAssertNil(watch.troubles[b.id], "\(answer)")
            XCTAssertNil(watch.readings[b.id], "\(answer)")
            XCTAssertNil(watch.lastPoll?.liveSlot)
            XCTAssertEqual(polls, isScanRead ? 2 : 1)
            XCTAssertFalse(watch.backoff.allows(b.id, at: Date()), "this token waits, whoever wears it: \(answer)")
        }
    }

    func testHatsThatMoveDuringTheRepeatTooStartNoThirdPoll() {
        let rig = PollRig(["a", "b", "c"])
        for id in ["a", "b", "c"] { rig.answers["token-\(id)"] = rig.used(10) }
        var worlds = 0
        let makeWorld = rig.watch.makeWorld
        rig.watch.makeWorld = { [unowned rig] account in
            worlds += 1
            if worlds < 5 { DispatchQueue.main.async { rig.putOn(rig.worn == "a" ? "b" : "a") } }
            let world = makeWorld(account)
            Thread.sleep(forTimeInterval: 0.05)

            return world
        }

        rig.poll()

        XCTAssertEqual(worlds, 2)
        XCTAssertNil(rig.watch.readings["b"], "worn when the repeat began, and taken off since")
        XCTAssertNotNil(rig.watch.readings["c"])
    }

    func testTheScanAtALandingIsAsShortAsThatOfAReader() {
        setTwoFolders()
        setSessions([alt])
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        setSessions([])
        let watch = createCountedWatch()
        defer { watch.stop() }
        system.budgets = []

        poll(watch)

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertEqual(
            Set(system.budgets),
            [SessionDiscovery.readerBudget],
            "it runs on the main thread"
        )
    }

    private func createRig(_ ids: [String] = ["a", "b", "c"]) -> (rig: PollRig, live: Locked<String?>) {
        let rig = PollRig(ids)
        let live = Locked<String?>("a@example.com")
        for id in ids { rig.answers["token-\(id)"] = rig.used(10) }
        rig.findHats = { [unowned rig] in ClaudeDoors.hatsForUsage(rig.accounts, live: live.value) }

        return (rig, live)
    }

    func testOnlyHatsThatKeptTheirPlaceAreBookedAfterAMoveDuringTheRepeat() {
        let (rig, live) = createRig(["a", "b", "c", "d"])
        rig.store(
            "token-b",
            of: "b",
            expired: true
        )
        rig.slots.answer = .needsLogin
        rig.answers["token-d"] = .refused(401)
        let moves = ["d@example.com", "b@example.com"]
        var worlds = 0
        let makeWorld = rig.watch.makeWorld
        rig.watch.makeWorld = { account in
            if worlds < moves.count {
                let next = moves[worlds]
                DispatchQueue.main.async { live.value = next }
            }
            worlds += 1
            let world = makeWorld(account)
            Thread.sleep(forTimeInterval: 0.05)

            return world
        }

        rig.poll()

        XCTAssertEqual(worlds, 2)
        XCTAssertNil(rig.accounts.first { $0.id == "b" }?.authRefusedAt, "B was put on while its old slot was read")
        XCTAssertFalse(rig.watch.deadWhileParked.contains("b"))
        XCTAssertNil(rig.watch.troubles["b"])
        XCTAssertNil(rig.watch.readings["d"], "D was taken off")
        XCTAssertNotNil(rig.watch.readings["c"])
    }

    func testANumberProvenToBeAnothersGoesWithTheDroppedPoll() {
        let (rig, _) = createRig()
        for index in rig.accounts.indices {
            rig.accounts[index].identity = CLIIdentity(
                oauthAccount: ["accountUuid": .string("number-\(rig.accounts[index].id)")],
                userID: rig.accounts[index].id
            )
        }
        rig.answers["token-a"] = rig.used(80)
        rig.poll()
        XCTAssertEqual(rig.watch.readings["a"]?.session?.percent, 80)
        rig.slots.profiles["token-a"] = .identity(TokenIdentity(
            email: "c@example.com",
            accountUUID: "number-c",
            organizationUUID: nil,
            organizationName: nil
        ))
        rig.watch.getStanding = { _, _ in .elsewhere }
        rig.watch.hasSyncedTheShownLogin = { false }

        rig.poll()

        XCTAssertNil(rig.watch.readings["a"], "that was the usage of C")
    }

    func testAWaitSurvivesANameThatIsNotKnown() {
        let (rig, live) = createRig()
        rig.answers["token-a"] = .errored(429)
        var isElsewhere = true
        rig.watch.getStanding = { _, _ in isElsewhere ? .elsewhere : .same }
        rig.whenTheNameIsReread = { live.value = nil }
        rig.watch.onReadings = { _ in isElsewhere = false }

        rig.poll()
        isElsewhere = false
        live.value = "b@example.com"
        rig.poll(after: 1)

        XCTAssertEqual(
            rig.asks(for: "a"),
            1,
            "the same live token, one second later, under another name"
        )
        rig.poll()
        XCTAssertEqual(
            rig.asks(for: "a"),
            2,
            "and the wait ends"
        )
    }

    func testAWaitSurvivesHatsThatMovedBeforeTheLanding() {
        let (rig, live) = createRig()
        rig.answers["token-a"] = .errored(429)
        rig.whenAsked = { token in
            guard token == "token-a" else { return }
            DispatchQueue.main.sync { live.value = "b@example.com" }
        }

        rig.poll()

        XCTAssertEqual(
            rig.asks(for: "a"),
            1,
            "the repeat finds the same token under B"
        )
    }

    func testTheRepeatOfAPollFromHeadersKeepsTheWaitItMet() {
        let (rig, live) = createRig()
        rig.answers["token-a"] = .errored(429)
        var isElsewhere = true
        rig.watch.getStanding = { _, _ in isElsewhere ? .elsewhere : .same }
        rig.whenTheNameIsReread = {
            live.value = "b@example.com"
            isElsewhere = false
        }

        rig.poll(from: .usageHeaders)

        XCTAssertEqual(rig.asks(for: "a"), 1)
        rig.poll(after: 1, from: .usageHeaders)
        XCTAssertEqual(
            rig.asks(for: "a"),
            2,
            "new headers ask again, as before"
        )
    }

    func testWhatIsShownIsComparedWithThePollByItsConfiguration() throws {
        let polled = CLIConfiguration(
            variables: alt,
            source: .ourOwn,
            home: home.path
        )
        let live = CLIConfiguration(
            variables: alt,
            source: .liveCLI,
            home: home.path
        )
        let elsewhere = CLIState.getOwnConfiguration(world: system.world())
        for (shown, configuration, expected) in [
            (ShownLogin.read(.account("a@b.com"), using: live), polled, .same),
            (.read(.account("a@b.com"), using: live), elsewhere, .elsewhere),
            (.read(.account("a@b.com"), using: live), nil, .same),
            (.read(.loggedOut, using: live), polled, .same),
            (.read(.unreadable, using: live), polled, .nameUnknown),
            (.read(.unreadable, using: live), elsewhere, .elsewhere),
            (.unknown, polled, .nameUnknown),
        ] as [(ShownLogin, CLIConfiguration?, ShownLogin.Standing)] {
            XCTAssertEqual(
                shown.getStanding(of: configuration, holdingAToken: false),
                expected,
                "\(shown)"
            )
        }
    }

    func testAClaudeThatGivesNoAnswerRepeatsNoPoll() {
        keychain.contents[own] = nil
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        XCTAssertEqual(desk.shown.identity, .unreadable)
        let watch = createCountedWatch()
        defer { watch.stop() }

        poll(watch)

        XCTAssertEqual(polls, 1)
    }
}
