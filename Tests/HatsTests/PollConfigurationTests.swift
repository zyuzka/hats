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
            watch.getStanding = { _ in .elsewhere }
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
                shown.getStanding(of: configuration),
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
