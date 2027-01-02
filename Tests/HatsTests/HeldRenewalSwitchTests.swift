import XCTest
@testable import Hats

final class HeldRenewalSwitchTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private let renewals = HeldRenewals()
    private let keychain = FakeKeychain()
    private let live = CLIState.credentialService(environment: [:])
    private var hats: [Account] = []
    private var system: FakeSystem!
    private var exchanges = 0
    private var areSessionsListed = true
    private var logged: [String] = []

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty, "the store writes through StateDirectory, see ActivateSmokeTests")
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hats-held-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        CLIState.forgetTheCLIConfiguration()
    }

    override func tearDownWithError() throws {
        CLIState.forgetTheCLIConfiguration()
        if home.path != "/" { try? FileManager.default.removeItem(at: home) }
    }

    private func createStore() throws -> AccountStore {
        let stateFile = home.appendingPathComponent(".claude.json")
        try JSONSerialization.data(withJSONObject: ["oauthAccount": ["emailAddress": "a@example.com"], "userID": "a"])
            .write(to: stateFile)
        system = FakeSystem(home: home.path)
        system.askStatus = { CLIState.readIdentity(at: stateFile)?.email.map { loggedIn(as: $0) } }
        let store = AccountStore(
            osAccount: "held-switch-test",
            keychain: keychain.world(),
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            renewals: renewals,
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        for name in ["a", "b"] {
            let hat = try store.add(email: "\(name)@example.com", browser: nil)
            let login = credential(access: "\(name)-1", expiresAt: name == "b" ? 1000 : 4e12, refresh: "\(name)-r1")
            keychain.contents[Slot.parked(hat.id)] = login
            if name == "a" { keychain.contents[live] = login }
            store.noteStored(
                hat.id,
                payload: CredentialPayload(raw: login),
                identity: CLIIdentity(oauthAccount: ["emailAddress": .string(hat.email)], userID: name)
            )
            hats.append(hat)
        }

        return store
    }

    private func createWorld(duringTheExchange: @escaping () -> Void = {}) -> UsageWorld {
        let system = keychain.world()
        let service = live
        var world = UsageWorld(
            configuration: { FakeSlots.findConfiguration(ofTheItem: service) },
            sessionSlots: { [service] },
            read: system.read,
            write: system.write,
            renew: { [unowned self] _, _ in
                self.exchanges += 1
                duringTheExchange()
                return .renewed(RenewedLogin(
                    accessToken: "b-2",
                    refreshToken: "b-r2",
                    expiresAt: Date(timeIntervalSince1970: 4e9),
                    refreshExpiresAt: nil,
                    scopes: [],
                    account: nil
                ))
            },
            usage: { _ in .unreachable },
            profile: { _ in .unreachable },
            now: Date.init,
            log: { [unowned self] operation, _ in self.logged.append(operation) },
            mustWait: { _ in false },
            measure: { _, _ in .fits }
        )
        world.renewals = renewals

        return world
    }

    private var bSlot: String { Slot.parked(hats[1].id) }

    private func refreshToken(in slot: String) -> String? {
        keychain.contents[slot].flatMap { CredentialPayload(raw: $0).oauth?.refreshToken }
    }

    private func hasPutOnB(_ store: AccountStore, isAutomatic: Bool = false) throws -> Bool {
        guard isAutomatic else {
            return try store.hasSwitched(to: hats[1].id, over: nil, meters: .unavailable, targetMeters: .unavailable)
        }

        return try store.hasSwitched(
            to: hats[1].id,
            insteadOf: hats[0].id,
            meters: .unavailable,
            targetMeters: .unavailable
        )
    }

    private func poll(_ world: UsageWorld, asking: [Int] = [0, 1]) {
        _ = AutoSwitchWatch.fetched(asking.map { (hats[$0].id, $0 == 0) }, world: world)
    }

    func testASwitchDuringAPollUsesTheAnswerWhoseWriteHasJustFailed() throws {
        for isAutomatic in [false, true] {
            hats = []
            exchanges = 0
            keychain.contents = [:]
            try? FileManager.default.removeItem(at: home.appendingPathComponent("accounts.json"))
            let store = try createStore()
            let third = try store.add(email: "c@example.com", browser: nil)
            keychain.contents[Slot.parked(third.id)] = credential(access: "c-1", expiresAt: nil, refresh: "c-r1")
            hats.append(third)
            keychain.writeFailures = [bSlot]
            var world = createWorld()
            var result: Bool?
            world.usage = { [unowned self] token in
                guard token == "c-1" else { return .unreachable }
                self.keychain.writeFailures = []
                result = try? self.hasPutOnB(store, isAutomatic: isAutomatic)
                return .unreachable
            }

            poll(world, asking: [0, 1, 2])

            XCTAssertEqual(result, true, "the poll was still running")
            XCTAssertEqual(
                store.claudeHats.first { $0.id == hats[1].id }?.accessExpiresAt,
                Date(timeIntervalSince1970: 4e9),
                "the account learns the new dates"
            )
            XCTAssertEqual(refreshToken(in: live), "b-r2")
            XCTAssertEqual(refreshToken(in: bSlot), "b-r2")
            XCTAssertEqual(renewals.findUnwrittenSlots(), [], "the end of the poll does not bring it back")
            XCTAssertEqual(renewals.findSlotsLostAtTheQuit(), [])
            poll(createWorld())
            XCTAssertTrue(renewals.isEmpty)
            XCTAssertEqual(exchanges, 1)
        }
    }

    func testASwitchDuringTheExchangeIsRefusedAndIsPossibleAfterwards() throws {
        let store = try createStore()
        var refusal: Error?
        let before = keychain.contents
        let world = createWorld { [unowned self] in
            do { _ = try self.hasPutOnB(store) } catch { refusal = error }
            XCTAssertEqual(self.keychain.contents, before)
            XCTAssertTrue(self.keychain.writes.isEmpty)
        }

        poll(world)

        XCTAssertTrue(refusal is LoginBeingRenewed, "\(String(describing: refusal))")
        XCTAssertEqual(store.liveEmail(), "a@example.com")
        XCTAssertTrue(try hasPutOnB(store))
        XCTAssertEqual(refreshToken(in: live), "b-r2")
        XCTAssertEqual(exchanges, 1)
    }

    func testASlotThatGotAnotherLoginDuringTheExchangeWaitsForNothing() throws {
        _ = try createStore()

        poll(createWorld { [unowned self] in
            self.keychain.contents[self.bSlot] = credential(access: "x", expiresAt: nil, refresh: "x-r")
        })

        XCTAssertTrue(renewals.isEmpty)
        XCTAssertEqual(refreshToken(in: bSlot), "x-r")
    }

    func testTheClaimEndsWithEveryOutcomeOfTheExchange() throws {
        _ = try createStore()
        for answer in [Renewal.needsLogin, .failed("http 500")] {
            var world = createWorld()
            world.renew = { _, _ in answer }
            poll(world)
            XCTAssertTrue(renewals.isEmpty, "\(answer)")
        }
        keychain.readFailures = [live]
        poll(createWorld(), asking: [1])
        XCTAssertTrue(renewals.isEmpty, "refused before the exchange")
        XCTAssertEqual(exchanges, 0)
    }

    func testAPollDoesNotExchangeALoginThatASwitchIsUsing() throws {
        _ = try createStore()
        XCTAssertTrue(renewals.hasClaimed("b-r1"))

        poll(createWorld())

        XCTAssertEqual(exchanges, 0)
        XCTAssertTrue(logged.contains("renew.notAttempted"))
        renewals.endTheClaim(of: "b-r1")
        poll(createWorld())
        XCTAssertEqual(exchanges, 1)
    }

    func testNoPollExchangesTheLoginBeforeTheSwitchHasEnded() throws {
        let store = try createStore()
        let slotOfA = Slot.parked(hats[0].id)
        var polls = 0
        keychain.whenWritten = { [unowned self] service in
            guard service == slotOfA else { return }
            polls += 1
            self.keychain.whenWritten = { _ in }
            self.poll(self.createWorld())
        }

        XCTAssertTrue(try hasPutOnB(store))

        XCTAssertEqual(polls, 1, "the old login was parked, and the new one was not live yet")
        XCTAssertEqual(exchanges, 0)
        XCTAssertEqual(refreshToken(in: live), "b-r1")
        XCTAssertTrue(try store.hasSwitched(
            to: hats[0].id,
            over: nil,
            meters: .unavailable,
            targetMeters: .unavailable
        ))
        poll(createWorld())
        XCTAssertEqual(exchanges, 1)
    }

    func testASwitchGoesOnWithTheLoginThatAPollStoredBeforeTheClaim() throws {
        let store = try createStore()
        let slot = bSlot
        keychain.whenRead = { [unowned self] service in
            guard service == slot else { return }
            self.keychain.whenRead = { _ in }
            self.poll(self.createWorld())
        }

        XCTAssertTrue(try hasPutOnB(store))

        XCTAssertEqual(exchanges, 1)
        XCTAssertEqual(refreshToken(in: live), "b-r2")
        XCTAssertTrue(renewals.isEmpty, "every claim has ended")
    }

    func testAPollThatReadTheSlotBeforeASwitchStoredTheAnswerDoesNotExchangeAgain() throws {
        let store = try createStore()
        keychain.writeFailures = [bSlot]
        poll(createWorld())
        keychain.writeFailures = []
        var world = createWorld()
        let read = world.read
        let slot = bSlot
        var isFirst = true
        world.read = { [unowned self] service in
            let value = try read(service)
            if service == slot, isFirst {
                isFirst = false
                XCTAssertTrue(try self.hasPutOnB(store))
            }
            return value
        }

        poll(world)

        XCTAssertEqual(exchanges, 1)
        XCTAssertEqual(refreshToken(in: live), "b-r2")
        XCTAssertEqual(refreshToken(in: slot), "b-r2")
        XCTAssertEqual(renewals.findUnwrittenSlots(), [])
    }

    func testAnAnswerThatCannotBeStoredRefusesTheSwitchAndFreesTheLogin() throws {
        let store = try createStore()
        keychain.writeFailures = [bSlot]
        poll(createWorld())
        let before = keychain.contents

        let locked = KeychainError(operation: "write \(bSlot)", detail: "the keychain is locked").localizedDescription
        for _ in 1...2 {
            XCTAssertThrowsError(try hasPutOnB(store)) {
                XCTAssertTrue($0 is RenewedLoginNotStored, "\($0)")
                XCTAssertEqual(
                    $0.localizedDescription,
                    "b@example.com's login was renewed, but the new one was not saved (the renewed login could not be "
                        + "stored: \(locked)). The old one may no longer work, so the switch was not made. "
                        + "Hats keeps the new login until it quits. Try again."
                )
            }
        }

        XCTAssertEqual(keychain.contents, before)
        XCTAssertEqual(store.liveEmail(), "a@example.com")
        XCTAssertEqual(renewals.findUnwrittenSlots(), [bSlot])
        XCTAssertTrue(renewals.hasClaimed("b-r1"), "the switch let go of it")
    }

    func testALiveSlotWithTheTokenSentGetsTheAnswer() throws {
        let store = try createStore()
        keychain.writeFailures = [bSlot]
        poll(createWorld())
        keychain.writeFailures = []
        keychain.contents[live] = keychain.contents[bSlot]

        XCTAssertTrue(try hasPutOnB(store))

        XCTAssertEqual(
            refreshToken(in: live),
            "b-r2",
            "Hats spent the live login itself"
        )
        XCTAssertEqual(refreshToken(in: bSlot), "b-r2")
        XCTAssertEqual(renewals.findUnwrittenSlots(), [])
    }

    private let otherSession = "Claude Code-credentials-other"

    private func createWorldOfTwoSessions(duringTheExchange: @escaping () -> Void = {}) -> UsageWorld {
        var world = createWorld(duringTheExchange: duringTheExchange)
        world.sessionSlots = { [live, otherSession] in [live, otherSession] }

        return world
    }

    func testASwitchWhileThePollReadsTheSessionsOneAfterAnotherIsRefused() throws {
        let store = try createStore()
        var world = createWorldOfTwoSessions()
        let read = world.read
        var refusal: Error?
        world.read = { [unowned self] service in
            if service == self.otherSession, refusal == nil {
                do { _ = try self.hasPutOnB(store) } catch { refusal = error }
            }

            return try read(service)
        }

        poll(world)

        XCTAssertTrue(refusal is LoginBeingRenewed, "the first session was read already: \(String(describing: refusal))")
        XCTAssertEqual(exchanges, 1)
        XCTAssertEqual(refreshToken(in: live), "a-r1")
        XCTAssertTrue(try hasPutOnB(store))
        XCTAssertEqual(
            refreshToken(in: live),
            "b-r2",
            "the spent token never goes live"
        )
        XCTAssertEqual(exchanges, 1)
    }

    func testALoginThatWentLiveBeforeTheSessionsAreReadIsNotExchanged() throws {
        let store = try createStore()
        var world = createWorldOfTwoSessions()
        let read = world.read
        let slot = bSlot
        var isFirst = true
        world.read = { [unowned self] service in
            let value = try read(service)
            if service == slot, isFirst {
                isFirst = false
                XCTAssertTrue(try self.hasPutOnB(store))
            }

            return value
        }

        poll(world)

        XCTAssertEqual(exchanges, 0)
        XCTAssertEqual(refreshToken(in: live), "b-r1")
    }

    func testAnAnswerIsKeptOrStoredWhateverTheSessionsSayAfterTheExchange() throws {
        let states: [(name: String, isStored: Bool, set: (HeldRenewalSwitchTests) -> Void)] = [
            ("locked", false, { $0.keychain.readFailures = [$0.otherSession] }),
            ("silent", true, { $0.keychain.silentReads = [$0.otherSession] }),
            ("unlisted", true, { $0.areSessionsListed = false }),
        ]
        for state in states {
            hats = []
            exchanges = 0
            keychain.contents = [:]
            try? FileManager.default.removeItem(at: home.appendingPathComponent("accounts.json"))
            _ = try createStore()
            var world = createWorldOfTwoSessions { [unowned self] in state.set(self) }
            world.sessionSlots = { [unowned self] in self.areSessionsListed ? [self.live, self.otherSession] : nil }

            poll(world)

            XCTAssertEqual(
                refreshToken(in: bSlot),
                state.isStored ? "b-r2" : "b-r1",
                state.name
            )
            XCTAssertEqual(
                renewals.findUnwrittenSlots(),
                state.isStored ? [] : [bSlot],
                state.name
            )
            keychain.readFailures = []
            keychain.silentReads = []
            areSessionsListed = true
            poll(createWorldOfTwoSessions())
            XCTAssertEqual(
                refreshToken(in: bSlot),
                "b-r2",
                state.name
            )
            XCTAssertEqual(
                exchanges,
                1,
                state.name
            )
            XCTAssertTrue(renewals.isEmpty, state.name)
        }
    }

    func testTheKnownLiveSlotGetsTheAnswerWhenTheSessionsCannotBeListed() throws {
        let store = try createStore()
        keychain.writeFailures = [bSlot]
        poll(createWorld())
        keychain.writeFailures = []
        keychain.contents[live] = keychain.contents[bSlot]
        system.table = { _ in nil }

        XCTAssertTrue(try store.hasSwitchedAtOnce(
            to: hats[1].id,
            over: nil,
            meters: .unavailable,
            targetMeters: .unavailable,
            using: store.findConfigurationOfHats()
        ))

        XCTAssertEqual(
            refreshToken(in: live),
            "b-r2",
            "the live slot carried the token that was sent"
        )
        XCTAssertEqual(renewals.findUnwrittenSlots(), [])
    }

    func testAnAnswerWhoseOldTokenIsInAnotherSessionDoesNotGoLiveSpent() throws {
        let store = try createStore()
        keychain.writeFailures = [bSlot]
        poll(createWorld())
        keychain.writeFailures = []
        let folder = home.appendingPathComponent("alt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: home.appendingPathComponent(".claude.json"),
            to: folder.appendingPathComponent(".claude.json")
        )
        let session = CLIConfiguration(
            variables: [CLIState.configDirVariable: folder.path],
            source: .liveCLI,
            home: home.path
        )
        keychain.contents[session.credentialService] = keychain.contents[live]
        keychain.contents[live] = keychain.contents[bSlot]

        XCTAssertThrowsError(try store.hasSwitchedAtOnce(
            to: hats[1].id,
            over: nil,
            meters: .unavailable,
            targetMeters: .unavailable,
            using: session
        )) { XCTAssertTrue($0 is RenewedLoginNotStored, "\($0)") }

        XCTAssertEqual(refreshToken(in: session.credentialService), "a-r1")
        XCTAssertEqual(
            renewals.findUnwrittenSlots(),
            [bSlot],
            "the new login is kept"
        )
    }

    func testParkingAnOlderLoginLeavesTheHeldAnswerOfItsHat() throws {
        let store = try createStore()
        let slot = Slot.parked(hats[0].id)
        keychain.contents[slot] = credential(
            access: "a-1",
            expiresAt: 1000,
            refresh: "a-r1"
        )
        keychain.contents[live] = credential(
            access: "a-0",
            expiresAt: 5000,
            refresh: "a-r0"
        )
        renewals.noteExchanged("a-r0", in: slot)
        renewals.hold(
            HeldLogin(
                login: RenewedLogin(
                    accessToken: "a-2",
                    refreshToken: "a-r2",
                    expiresAt: Date(timeIntervalSince1970: 4e9),
                    refreshExpiresAt: nil,
                    scopes: [],
                    account: nil
                ),
                sentWith: "a-r1"
            ),
            waiting: [slot],
            unwritten: [slot],
            isStored: false
        )

        XCTAssertTrue(try hasPutOnB(store))
        XCTAssertEqual(
            refreshToken(in: slot),
            "a-r2",
            "the answer itself goes into the slot, not the token that was sent"
        )
        _ = AutoSwitchWatch.fetched([(hats[1].id, true), (hats[0].id, false)], world: createWorld())

        XCTAssertEqual(refreshToken(in: slot), "a-r2")
        XCTAssertEqual(exchanges, 0)
        XCTAssertTrue(renewals.isEmpty)
    }

    func testTheStoreHoldsUnderConcurrentUse() {
        let store = HeldRenewals()
        let counted = NSLock()
        var claims = 0
        let login = RenewedLogin(
            accessToken: "new",
            refreshToken: "r",
            expiresAt: Date(),
            refreshExpiresAt: nil,
            scopes: [],
            account: nil
        )
        DispatchQueue.concurrentPerform(iterations: 2000) { index in
            if store.hasClaimed("one") {
                counted.lock()
                claims += 1
                counted.unlock()
            }
            let held = HeldLogin(login: login, sentWith: "sent-\(index)")
            store.hold(held, waiting: ["w-\(index)"], unwritten: ["u-\(index)"], isStored: false)
            _ = store.findUnwrittenSlots()
            if index.isMultiple(of: 2) {
                store.noteStoredByASwitch(held, in: "u-\(index)")
            } else {
                store.noteStoredByAPoll(held, in: "u-\(index)")
                _ = store.setReleased("w-\(index)")
            }
        }

        XCTAssertEqual(claims, 1)
        XCTAssertEqual(store.findUnwrittenSlots(), [])
        XCTAssertEqual(store.setKept(only: []), [], "every answer was stored once")
        store.endTheClaim(of: "one")
        XCTAssertTrue(store.isEmpty)
    }
}
