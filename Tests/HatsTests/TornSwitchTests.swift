import XCTest
@testable import Hats

final class TornSwitchTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private var lines: [(operation: String, details: [String: String])] = []
    private var questionsOnMainDuringTheSwitch: [String] = []
    private var profile: (String) -> ProfileFetch = { _ in .unreachable }

    private let liveSlot = CLIState.credentialService(environment: [:])
    private let stranger = "torn-stranger@example.com"
    private let mailA = "torn-a@example.com"
    private let mailB = "torn-b@example.com"
    private let mailC = "torn-c@example.com"
    private let loginA = login("a")
    private let loginB = login("b")
    private let loginC = login("c")

    private static func login(_ name: String) -> Data {
        credential(
            access: "\(name)-access",
            expiresAt: 4_000_000_000_000,
            refresh: "\(name)-refresh"
        )
    }

    private struct World {
        let store: AccountStore
        let keychain: FakeKeychain
        let a: Account
        let b: Account
        let c: Account
    }

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty, "the store writes through StateDirectory, see ActivateSmokeTests")
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hats-torn-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        CLIState.forgetTheCLIConfiguration()
    }

    override func tearDownWithError() throws {
        CLIState.forgetTheCLIConfiguration()
        if home.path != "/" { try? FileManager.default.removeItem(at: home) }
    }

    private func world(
        live: Data,
        named: String,
        storesIdentityOfB: Bool = true
    ) throws -> World {
        let stateFile = home.appendingPathComponent(".claude.json")
        try JSONSerialization.data(withJSONObject: [
            "oauthAccount": [
                "emailAddress": named,
            ],
            "userID": named,
        ])
            .write(to: stateFile)
        let keychain = FakeKeychain([
            liveSlot: live,
        ])
        let system = FakeSystem(home: home.path)
        system.askStatus = {
            let object = (try? Data(contentsOf: stateFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
            let account = (object as? [String: Any])?["oauthAccount"] as? [String: Any]
            return (account?["emailAddress"] as? String).map { loggedIn(as: $0) }
        }
        system.copyForSignIn = { _ in ClaudeCopy(
            path: "/nonexistent/claude",
            file: "/nonexistent/claude",
            version: [
                2,
                1,
            ],
            choice: 1
        ) }
        let store = AccountStore(
            osAccount: "torn-switch-test",
            keychain: keychain.world(),
            system: system.world(),
            index: home.appendingPathComponent("accounts-\(UUID().uuidString.prefix(8)).json"),
            renewals: HeldRenewals(),
            fetchingTokenIdentity: { [unowned self] token in
                if Thread.isMainThread { self.questionsOnMainDuringTheSwitch.append(token) }

                return Thread.isMainThread ? self.profile(token) : .unreachable
            }
        )
        store.journaling = { [unowned self] in self.lines.append(($0, $1)) }
        var hats: [Account] = []
        for (mail, login) in [
            (mailA, loginA),
            (mailB, loginB),
            (mailC, loginC),
        ] {
            let hat = try store.add(email: mail, browser: nil)
            keychain.contents[Slot.parked(hat.id)] = login
            let hasIdentity = mail != mailB || storesIdentityOfB
            store.noteStored(
                hat.id,
                payload: CredentialPayload(raw: login),
                identity: hasIdentity
                    ? CLIIdentity(oauthAccount: [
                        "emailAddress": .string(mail),
                    ], userID: mail) : nil
            )
            hats.append(hat)
        }

        return World(
            store: store,
            keychain: keychain,
            a: hats[0],
            b: hats[1],
            c: hats[2]
        )
    }

    private func put(
        on hat: Account,
        in world: World,
        over expected: String? = nil
    ) throws -> Bool {
        try world.store.hasSwitched(
            to: hat.id,
            over: expected,
            meters: .unavailable,
            targetMeters: .unavailable
        )
    }

    private func slot(_ hat: Account, in world: World) -> Data? { world.keychain.contents[Slot.parked(hat.id)] }

    private func live(in world: World) -> Data? { world.keychain.contents[liveSlot] }

    private func nameOnDisk() -> String? {
        CLIState.readIdentity(at: home.appendingPathComponent(".claude.json"))?.email
    }

    private func identity(_ email: String, uuid: String = "u") -> ProfileFetch {
        .identity(TokenIdentity(
            email: email,
            accountUUID: uuid,
            organizationUUID: nil,
            organizationName: nil
        ))
    }

    private func profileSays(_ email: String) {
        profile = { [unowned self] _ in self.identity(email) }
    }

    private func assertRefused(
        _ hat: Account,
        in world: World,
        line: UInt = #line,
        where matches: (SwitchError) -> Bool
    ) {
        XCTAssertThrowsError(try put(on: hat, in: world), line: line) {
            guard let error = $0 as? SwitchError, matches(error) else { return XCTFail("\($0)", line: line) }
        }
    }

    private func assertNothingWritten(
        _ world: World,
        named: String,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            world.keychain.writes.isEmpty,
            "\(world.keychain.writes.map(\.service))",
            line: line
        )
        XCTAssertEqual(
            nameOnDisk(),
            named,
            line: line
        )
    }

    func testAnOrdinarySwitchAsksNoProfile() throws {
        let world = try world(live: loginA, named: mailA)

        XCTAssertTrue(try put(
            on: world.b,
            in: world,
            over: mailA
        ))

        XCTAssertEqual(slot(world.a, in: world), loginA)
        XCTAssertEqual(live(in: world), loginB)
        XCTAssertEqual(nameOnDisk(), mailB)
        XCTAssertEqual(world.store.activeID, world.b.id)
        XCTAssertEqual(questionsOnMainDuringTheSwitch, [])
    }

    func testTornThenTheTargetIsTheHatAlreadyLive() throws {
        let world = try world(live: loginB, named: mailA)

        XCTAssertTrue(try put(
            on: world.b,
            in: world,
            over: mailA
        ), "the name moved, so this is a change")

        XCTAssertEqual(slot(world.a, in: world), loginA)
        XCTAssertEqual(live(in: world), loginB)
        XCTAssertFalse(world.keychain.writes.contains { $0.service == liveSlot }, "the live login is left alone")
        XCTAssertEqual(nameOnDisk(), mailB)
        XCTAssertEqual(world.store.activeID, world.b.id)
        XCTAssertEqual(
            questionsOnMainDuringTheSwitch,
            [
                "b-access",
            ],
            "a slot against the name is a question for the profile"
        )
    }

    func testTornThenTheTargetWithoutAnIdentityIsRefused() throws {
        let world = try world(
            live: loginB,
            named: mailA,
            storesIdentityOfB: false
        )

        XCTAssertThrowsError(try put(on: world.b, in: world)) {
            guard case CLIStateError.noIdentityStored = $0 else { return XCTFail("\($0)") }
        }
        assertNothingWritten(world, named: mailA)
    }

    func testTornThenTheTargetIsTheHatTheNameSays() throws {
        let world = try world(live: loginB, named: mailA)

        XCTAssertTrue(try put(on: world.a, in: world))

        XCTAssertEqual(slot(world.b, in: world), loginB)
        XCTAssertEqual(slot(world.a, in: world), loginA)
        XCTAssertEqual(live(in: world), loginA)
        XCTAssertEqual(nameOnDisk(), mailA)
        XCTAssertEqual(world.store.activeID, world.a.id)
    }

    func testTornThenAnAutomaticSwitchFromTheNamedHatGoesToAThird() throws {
        let world = try world(live: loginB, named: mailA)

        XCTAssertTrue(try world.store.hasSwitched(
            to: world.c.id,
            insteadOf: world.a.id,
            meters: .unavailable,
            targetMeters: .unavailable
        ))

        XCTAssertEqual(world.keychain.writes.map(\.service), [
            Slot.parked(world.b.id),
            liveSlot,
        ])
        XCTAssertEqual(slot(world.b, in: world), loginB)
        XCTAssertEqual(slot(world.a, in: world), loginA)
        XCTAssertEqual(live(in: world), loginC)
        XCTAssertEqual(nameOnDisk(), mailC)
    }

    func testAnAutomaticSwitchStillChecksTheNameItDecidedBy() throws {
        let world = try world(live: loginB, named: mailA)

        for target in [
            world.a,
            world.b,
        ] {
            XCTAssertThrowsError(try put(
                on: target,
                in: world,
                over: mailC
            )) {
                guard case SwitchError.liveMoved = $0 else { return XCTFail("\($0)") }
            }
        }
        assertNothingWritten(world, named: mailA)
    }

    func testARenewedLiveLoginIsPlacedByItsProfile() throws {
        let renewed = Self.login("b-renewed")
        profileSays(mailB)

        for target in [
            \World.a,
            \.b,
            \.c,
        ] {
            let world = try world(live: renewed, named: mailA)
            questionsOnMainDuringTheSwitch = []

            XCTAssertTrue(try put(
                on: world[keyPath: target],
                in: world,
                over: mailA
            ))

            XCTAssertEqual(questionsOnMainDuringTheSwitch, [
                "b-renewed-access",
            ])
            XCTAssertEqual(slot(world.b, in: world), renewed)
            XCTAssertEqual(slot(world.a, in: world), loginA)
            XCTAssertEqual(nameOnDisk(), world[keyPath: target].email)
        }
    }

    func testARenewedLiveLoginWithoutAProfileGoesByTheNameAndSaysWhy() throws {
        let renewed = Self.login("renewed")
        let world = try world(live: renewed, named: mailA)

        XCTAssertTrue(try put(
            on: world.c,
            in: world,
            over: mailA
        ))

        XCTAssertEqual(slot(world.a, in: world), renewed)
        let line = try XCTUnwrap(lines.last { $0.operation == "live.owner" }?.details)
        XCTAssertEqual(line["by"], "name")
        XCTAssertEqual(line["reason"], LiveLoginMatch.heldByNobody)
        XCTAssertEqual(line["profile"], "unchecked:unreachable")
        XCTAssertFalse(line.values.contains { $0.contains("renewed-") }, "no token in the journal")
    }

    func testASlotThatCannotBeReadIsNamedInTheJournalAndDoesNotStopTheSwitch() throws {
        let world = try world(live: loginB, named: mailA)
        world.keychain.readFailures = [
            Slot.parked(world.a.id),
        ]

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(world.keychain.contents[Slot.parked(world.a.id)], loginA)
        XCTAssertEqual(
            lines.last { $0.operation == "live.owner" }?.details["unreadableSlots"],
            String(world.a.id.prefix(8))
        )
    }

    func testASilentSlotCountsAsUnreadableWithoutACallAndTheOthersAreReadOnce() throws {
        let world = try world(live: loginA, named: mailA)
        world.keychain.silence.noteSilence(
            of: Slot.parked(world.b.id),
            during: .read,
            startedAt: Date()
        )
        world.keychain.reads = []
        var readsBeforeTheQuestion: [String] = []
        profile = { [unowned self] token in
            if token.hasPrefix("c-") { readsBeforeTheQuestion = world.keychain.reads }

            return self.identity(token.hasPrefix("a-") ? self.mailA : self.mailC)
        }

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(questionsOnMainDuringTheSwitch, [
            "a-access",
            "c-access",
        ])
        let count = { (hat: Account) in readsBeforeTheQuestion.filter { $0 == Slot.parked(hat.id) }.count }
        XCTAssertEqual(count(world.b), 0)
        XCTAssertEqual(count(world.a), 2, "one read by each of the two attempts")
        XCTAssertEqual(count(world.c), 3, "one read by each of the two attempts, and one after the claim of its token")
        XCTAssertFalse(world.keychain.reads.contains(Slot.parked(world.b.id)))
        XCTAssertEqual(
            lines.last { $0.operation == "live.owner" }?.details["unreadableSlots"],
            String(world.b.id.prefix(8))
        )
    }

    private func makeWait(_ hat: Account, in world: World) {
        world.keychain.silence.noteSilence(
            of: Slot.parked(hat.id),
            during: .read,
            startedAt: Date()
        )
    }

    func testAWaitingSlotIsReadBeforeTheNameAloneDecides() throws {
        let world = try world(live: loginB, named: mailA)
        makeWait(world.b, in: world)

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(slot(world.a, in: world), loginA, "the name says A, the slot of B says B")
        XCTAssertEqual(slot(world.b, in: world), loginB)
        XCTAssertEqual(live(in: world), loginC)
    }

    func testAWaitingSlotThatFailsNowLeavesTheNameToDecide() throws {
        let renewed = Self.login("a-renewed")
        let world = try world(live: renewed, named: mailA)
        makeWait(world.b, in: world)
        world.keychain.readFailures = [
            Slot.parked(world.b.id),
        ]

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(slot(world.a, in: world), renewed)
        XCTAssertEqual(
            lines.last { $0.operation == "live.owner" }?.details["unreadableSlots"],
            String(world.b.id.prefix(8))
        )
    }

    func testADiscoveredNameOverALoginOfAWaitingHatAddsNoHat() throws {
        let world = try world(live: loginB, named: stranger)
        makeWait(world.b, in: world)
        let outcome = try world.store.reconcileWithLiveLogin(observing: .account(stranger), claiming: .noWatch)

        XCTAssertEqual(outcome, .credentialUnclaimed)
        XCTAssertEqual(world.store.claudeHats.count, 3)
        assertNothingWritten(world, named: stranger)

        makeWait(world.b, in: world)
        XCTAssertFalse(try world.store.canStoreTheLiveLogin(for: stranger))
    }

    func testSigningInToTheNamedHatReadsAWaitingSlotBeforeItParks() throws {
        let newer = credential(
            access: "b-newer",
            expiresAt: 4_000_000_000_000,
            refresh: "b-refresh"
        )
        let world = try world(live: newer, named: mailA)
        makeWait(world.b, in: world)

        try world.store.parkTheLiveLoginBeforeSigningIn(world.a)

        XCTAssertEqual(slot(world.b, in: world), newer)
        XCTAssertEqual(slot(world.a, in: world), loginA)
    }

    func testAnExpiredLiveLoginGoesByTheNameWithoutAskingTheProfile() throws {
        let expired = credential(
            access: "x",
            expiresAt: 1_700_000_000_000,
            refresh: "x-refresh"
        )
        let world = try world(live: expired, named: mailA)

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(slot(world.a, in: world), expired)
        XCTAssertEqual(questionsOnMainDuringTheSwitch, [])
        XCTAssertEqual(lines.last { $0.operation == "live.owner" }?.details["profile"], "unchecked:no usable token")
    }

    func testALoginThatMovedWhileTheProfileWasAskedIsNotOverwritten() throws {
        let world = try world(live: Self.login("renewed"), named: mailA)
        let newer = Self.login("newer")
        profile = { [unowned self] _ in
            world.keychain.contents[self.liveSlot] = newer

            return .unreachable
        }

        XCTAssertThrowsError(try put(on: world.c, in: world)) {
            guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(live(in: world), newer)
        assertNothingWritten(world, named: mailA)
    }

    func testALoginRenewedWhileTheOutgoingOneIsParkedIsNotOverwritten() throws {
        let world = try world(live: loginA, named: mailA)
        let renewed = Self.login("a-renewed")
        world.keychain.whenWritten = { [unowned self] in
            if $0 == Slot.parked(world.a.id) { world.keychain.contents[self.liveSlot] = renewed }
        }

        XCTAssertThrowsError(try put(on: world.c, in: world)) {
            guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
        }

        XCTAssertEqual(live(in: world), renewed)
        XCTAssertFalse(world.keychain.writes.contains { $0.service == liveSlot })
        XCTAssertEqual(nameOnDisk(), mailA)

        world.keychain.whenWritten = { _ in }
        profileSays(mailA)
        XCTAssertTrue(try put(on: world.c, in: world), "the next try goes on")
        XCTAssertEqual(slot(world.a, in: world), renewed)
        XCTAssertEqual(live(in: world), loginC)
    }

    func testAKeychainThatFailsAfterTheParkingIsNamedAndTheListIsSaved() throws {
        let world = try world(live: loginA, named: mailA)
        world.keychain.whenWritten = { [unowned self] in
            if $0 == Slot.parked(world.a.id) { world.keychain.readFailures = [self.liveSlot] }
        }

        XCTAssertThrowsError(try put(on: world.c, in: world)) {
            XCTAssertTrue($0 is KeychainError, "\($0)")
        }

        XCTAssertFalse(world.keychain.writes.contains { $0.service == liveSlot })
        XCTAssertEqual(live(in: world), loginA)
        XCTAssertFalse(world.store.hasUnsavedChanges)
    }

    func testASlotThatAlreadyHoldsAnotherHatsLoginIsNotPutOn() throws {
        let world = try world(live: loginB, named: mailA)
        world.keychain.contents[Slot.parked(world.a.id)] = loginB
        profileSays(mailB)

        XCTAssertThrowsError(try put(on: world.a, in: world)) {
            guard case SwitchError.storedLoginIsAnothers = $0 else { return XCTFail("\($0)") }
            XCTAssertTrue($0.localizedDescription.contains("Log in as \(self.mailA) again"), $0.localizedDescription)
        }
        assertNothingWritten(world, named: mailA)
    }

    func testASlotThatAlreadyHoldsAnotherHatsLoginWithoutAProfileGoesByTheName() throws {
        let world = try world(live: loginB, named: mailA)
        world.keychain.contents[Slot.parked(world.a.id)] = loginB

        XCTAssertFalse(try put(on: world.a, in: world), "as before: the name says this hat is live already")

        XCTAssertEqual(lines.last { $0.operation == "live.owner" }?.details["reason"], LiveLoginMatch.heldByMany)
    }

    func testALiveLoginOfNoHatIsNotOverwritten() throws {
        let world = try world(live: Self.login("s"), named: mailA)
        profileSays(stranger)

        for target in [
            world.a,
            world.b,
        ] {
            XCTAssertThrowsError(try put(on: target, in: world)) {
                guard case SwitchError.outgoingUnknown(let email) = $0 else { return XCTFail("\($0)") }
                XCTAssertEqual(email, self.stranger)
            }
        }
        assertNothingWritten(world, named: mailA)
    }

    func testSigningInToAThirdHatParksTheLiveLoginWithItsOwner() throws {
        let world = try world(live: loginB, named: mailA)
        world.keychain.contents[Slot.parked(world.b.id)] = credential(
            access: "b-older",
            expiresAt: 1_700_000_000_000,
            refresh: "b-refresh"
        )

        try world.store.parkTheLiveLoginBeforeSigningIn(world.c)

        XCTAssertEqual(slot(world.b, in: world), loginB)
        XCTAssertEqual(slot(world.a, in: world), loginA)
    }

    func testSigningInParksNoLoginOfAStranger() throws {
        let world = try world(live: Self.login("s"), named: mailA)
        profileSays(stranger)

        try world.store.parkTheLiveLoginBeforeSigningIn(world.c)

        assertNothingWritten(world, named: mailA)
        XCTAssertEqual(lines.last?.details["owner"], stranger)
    }

    func testSigningInToTheHatAlreadyLiveParksNothing() throws {
        let world = try world(live: loginB, named: mailA)

        try world.store.parkTheLiveLoginBeforeSigningIn(world.b)

        assertNothingWritten(world, named: mailA)
    }

    func testStoringByNameRefusesALoginKnownAsAnotherHats() throws {
        let world = try world(live: loginB, named: mailA)

        XCTAssertThrowsError(try world.store.capture(into: world.a.id)) {
            guard case SwitchError.identityMismatch(let expected, let actual) = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual([
                expected,
                actual,
            ], [
                self.mailA,
                self.mailB,
            ])
        }
        assertNothingWritten(world, named: mailA)
        XCTAssertEqual(questionsOnMainDuringTheSwitch, [])
    }

    func testADiscoveredNameOverAKnownLoginAddsNoHat() throws {
        let world = try world(live: loginB, named: stranger)

        let outcome = try world.store.reconcileWithLiveLogin(observing: .account(stranger), claiming: .noWatch)

        XCTAssertEqual(outcome, .credentialUnclaimed)
        XCTAssertEqual(lines.map(\.operation), [
            "reconcile.credentialNotClaimed",
        ])
        XCTAssertEqual(world.store.claudeHats.count, 3)
        assertNothingWritten(world, named: stranger)
    }

    func testAKnownHatWithoutALoginIsNotGivenAnotherHatsLogin() throws {
        let world = try world(live: loginB, named: stranger)
        let empty = try world.store.add(email: stranger, browser: nil)

        let outcome = try world.store.reconcileWithLiveLogin(observing: .account(stranger), claiming: .noWatch)

        XCTAssertEqual(outcome, .credentialUnclaimed)
        XCTAssertEqual(lines.last?.details["heldBy"], mailB)
        XCTAssertNil(slot(empty, in: world))
        assertNothingWritten(world, named: stranger)
    }

    func testOneFailedReadOfTheOwnerNeverGivesItsLoginToAnotherHat() throws {
        for failing in 1...8 {
            let world = try world(live: loginB, named: stranger)
            let empty = try world.store.add(email: stranger, browser: nil)
            var reads = 0
            world.keychain.failsRead = { service in
                guard service == Slot.parked(world.b.id) else { return false }
                reads += 1

                return reads == failing
            }

            _ = try? world.store.reconcileWithLiveLogin(observing: .account(stranger), claiming: .noWatch)

            XCTAssertNil(slot(empty, in: world), "read \(failing) of the hat that owns the login failed")
        }
    }

    func testAnUnreadableSlotDoesNotKeepANewAccountOut() throws {
        for isKnown in [
            false,
            true,
        ] {
            let fresh = Self.login("fresh")
            let world = try world(live: fresh, named: stranger)
            if isKnown { _ = try world.store.add(email: stranger, browser: nil) }
            world.keychain.readFailures = [
                Slot.parked(world.a.id),
            ]

            let outcome = try world.store.reconcileWithLiveLogin(observing: .account(stranger), claiming: .noWatch)

            XCTAssertEqual(outcome, .reconciled(account: stranger, changed: true))
            let adopted = try XCTUnwrap(world.store.claudeHats.first { $0.email == stranger })
            XCTAssertEqual(slot(adopted, in: world), fresh)
        }
    }

    func testAnUnfinishedSwitchDoesNotPromiseThatARefreshRepairsIt() {
        let text = SwitchError.liveSlotMovedDuringRollback("B", cause: "x").localizedDescription

        XCTAssertFalse(text.contains("nothing needs undoing"), text)
        XCTAssertTrue(text.contains("Put on the hat you want while Anthropic can be reached"), text)
    }

    func testASlotAgainstTheNameIsSettledByTheProfile() throws {
        let newB = Self.login("b-new")
        let world = try world(live: newB, named: mailB)
        world.keychain.contents[Slot.parked(world.a.id)] = newB
        profileSays(mailB)

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(
            slot(world.b, in: world),
            newB,
            "the damaged slot of A does not make A the owner"
        )
        XCTAssertEqual(world.keychain.writes.map(\.service), [
            Slot.parked(world.b.id),
            liveSlot,
        ])
    }

    func testASlotAgainstTheNameWithoutAProfileGoesByTheSlot() throws {
        let newB = Self.login("b-new")
        let world = try world(live: newB, named: mailB)
        world.keychain.contents[Slot.parked(world.a.id)] = newB

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(slot(world.a, in: world), newB)
        XCTAssertEqual(
            slot(world.b, in: world),
            loginB,
            "written only where it already lay"
        )
        let line = lines.last { $0.operation == "live.owner" }?.details
        XCTAssertEqual(line?["by"], "slots")
        XCTAssertEqual(line?["reason"], LiveLoginMatch.heldByAnother)
    }

    func testAnUnreadableSlotOfTheRealOwnerIsSettledByTheProfile() throws {
        let world = try world(live: loginA, named: mailA)
        world.keychain.readFailures = [
            Slot.parked(world.b.id),
        ]
        profile = { [unowned self] in self.identity($0.hasPrefix("a-") ? self.mailB : self.mailC) }

        XCTAssertThrowsError(try put(on: world.c, in: world)) {
            guard case SwitchError.storedLoginUnreadable = $0 else { return XCTFail("\($0)") }
        }

        XCTAssertEqual(questionsOnMainDuringTheSwitch, [
            "a-access",
            "c-access",
        ])
        XCTAssertEqual(
            world.keychain.writes.map(\.service),
            [],
            "nobody knows which login B's slot holds, so nothing is written over it"
        )
        XCTAssertEqual(live(in: world), loginA)
        XCTAssertEqual(lines.last { $0.operation == "live.owner" }?.details["reason"], LiveLoginMatch.notAllRead)
    }

    func testAHatWhoseAddressChangedIsKnownByItsAccount() throws {
        let renewed = Self.login("a-renewed")
        let world = try world(live: renewed, named: mailA)
        world.store.noteStored(
            world.a.id,
            payload: CredentialPayload(raw: loginA),
            identity: CLIIdentity(
                oauthAccount: [
                    "emailAddress": .string(mailA),
                    "accountUuid": .string("uuid-a"),
                ],
                userID: mailA
            )
        )
        profile = { [unowned self] _ in self.identity("new-address@example.com", uuid: "uuid-a") }

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(slot(world.a, in: world), renewed)
    }

    func testTheTargetHoldingTheLiveLoginIsRefusedWithoutAProfile() throws {
        let world = try world(live: loginB, named: mailA)
        world.keychain.contents[Slot.parked(world.a.id)] = loginB

        assertRefused(world.b, in: world) {
            guard case .storedLoginIsTheLiveOne = $0 else { return false }
            return true
        }
        assertNothingWritten(world, named: mailA)
    }

    func testTheTargetHoldingTheLiveLoginOfAStrangerIsRefused() throws {
        let world = try world(live: loginB, named: mailA)
        profileSays(stranger)

        assertRefused(world.b, in: world) {
            guard case .storedLoginIsAnothers(_, let owner) = $0 else { return false }
            return owner == self.stranger
        }
        assertNothingWritten(world, named: mailA)
    }

    func testTheTargetHoldingAThirdHatsLoginIsRefused() throws {
        let world = try world(live: loginA, named: mailA)
        world.keychain.contents[Slot.parked(world.c.id)] = loginB
        profileSays(mailB)

        assertRefused(world.c, in: world) {
            guard case .storedLoginIsAnothers = $0 else { return false }
            return true
        }
        XCTAssertEqual(
            questionsOnMainDuringTheSwitch,
            [
                "b-access",
            ],
            "the login asked about is the incoming one"
        )
        assertNothingWritten(world, named: mailA)
    }

    func testTheTargetSharingALoginGoesOnWhenItIsItsOwnOrNobodyAnswers() throws {
        for answer in [
            identity(mailC),
            .unreachable,
        ] {
            let world = try world(live: loginA, named: mailA)
            world.keychain.contents[Slot.parked(world.b.id)] = loginC
            profile = { _ in answer }

            XCTAssertTrue(try put(on: world.c, in: world))

            XCTAssertEqual(live(in: world), loginC)
            XCTAssertNotNil(lines.last { $0.operation == "incoming.owner" })
            lines = []
        }
    }

    func testALiveLoginThatMovedWhileTheIncomingOneWasAskedAboutIsNotOverwritten() throws {
        let world = try world(live: loginA, named: mailA)
        world.keychain.contents[Slot.parked(world.b.id)] = loginC
        let newer = Self.login("newer")
        profile = { [unowned self] _ in
            world.keychain.contents[self.liveSlot] = newer

            return .unreachable
        }

        assertRefused(world.c, in: world) {
            guard case .liveChangedDuringTheCheck = $0 else { return false }
            return true
        }
        XCTAssertEqual(live(in: world), newer)
        assertNothingWritten(world, named: mailA)
    }

    func testTheNameIsNotWrittenOverALoginThatHasJustMoved() throws {
        let world = try world(live: loginB, named: mailA)
        let stateFile = CLIStateReading(
            file: .resolved(home.appendingPathComponent(".claude.json")),
            source: .ourOwn
        )

        let seen = LoginsBeforeTheSwitch(
            configuration: CLIConfiguration(
                variables: [:],
                source: .ourOwn,
                home: home.path
            ),
            live: Self.login("b-seen-earlier"),
            target: try XCTUnwrap(world.store.claudeHats.first { $0.id == world.b.id }),
            incoming: loginB,
            logins: world.store.getStoredLogins()
        )

        XCTAssertThrowsError(try world.store.atOnce { try world.store.putTheNameRight(seen, in: stateFile) }) {
            guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
        }
        assertNothingWritten(world, named: mailA)
    }

    func testPuttingTheNameRightKeepsTheRefusedMark() throws {
        let world = try world(live: loginB, named: mailA)
        world.store.noteAuthObservation(
            refused: [
                world.b.id,
            ],
            accepted: [],
            at: Date()
        )
        XCTAssertNotNil(world.store.claudeHats.first { $0.id == world.b.id }?.authRefusedAt)

        XCTAssertTrue(try put(on: world.b, in: world))

        XCTAssertNotNil(
            world.store.claudeHats.first { $0.id == world.b.id }?.authRefusedAt,
            "only a login or a successful read spends a refusal, and this switch is neither"
        )
    }

    func testALiveLoginProvenToBeTheNamedHatsIsStoredThoughAnotherSlotHoldsIt() throws {
        let newA = Self.login("a-new")
        let world = try world(live: newA, named: mailA)
        world.keychain.contents[Slot.parked(world.b.id)] = newA
        profileSays(mailA)

        XCTAssertFalse(try put(on: world.a, in: world), "already live")

        XCTAssertEqual(slot(world.a, in: world), newA)
    }

    func testAnAddedHatTakesTheLiveLoginUnlessAnotherHatHoldsIt() throws {
        let world = try world(live: loginB, named: stranger)
        XCTAssertFalse(try world.store.canStoreTheLiveLogin(for: stranger), "B holds it")

        world.keychain.contents[liveSlot] = Self.login("fresh")
        world.keychain.readFailures = [
            Slot.parked(world.a.id),
        ]
        XCTAssertTrue(try world.store.canStoreTheLiveLogin(for: stranger), "an unreadable slot does not refuse")

        world.keychain.contents[liveSlot] = nil
        XCTAssertFalse(try world.store.canStoreTheLiveLogin(for: stranger), "nothing to store: sign in")

        world.keychain.readFailures = [
            liveSlot,
        ]
        XCTAssertThrowsError(try world.store.canStoreTheLiveLogin(for: stranger), "a sign-in could overwrite it")
    }

    func testAddingAHatSignsInWhenTheLiveLoginIsNotFree() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/Hats/HatAddition.swift"),
            encoding: .utf8
        )
        let marks = try [
            "store.lookBeforeAWrite()",
            "store.getComparedLogins(using: configuration, needingTheName: true)",
            "store.canStoreTheLiveLogin(for: wanted.email, in: compared)",
            "store.add(",
            "guard canStoreIt else { return .needsALogin(hat) }",
            "store.capture(into: hat.id, using: configuration)",
        ].map { try XCTUnwrap(source.range(of: $0), $0).lowerBound }

        XCTAssertEqual(
            marks,
            marks.sorted(),
            "the hat is added, then its login is stored or a sign-in begins"
        )
    }

    func testANameThatCannotBeWrittenPutsTheLiveLoginBack() throws {
        let world = try world(live: loginA, named: mailA)
        try FileManager.default.setAttributes([
            .posixPermissions: 0o500,
        ], ofItemAtPath: home.path)
        defer { try? FileManager.default.setAttributes([
            .posixPermissions: 0o700,
        ], ofItemAtPath: home.path) }

        XCTAssertThrowsError(try put(on: world.b, in: world))

        XCTAssertTrue(world.keychain.writes.contains { $0.service == liveSlot && $0.data == loginB }, "it got that far")
        XCTAssertEqual(live(in: world), loginA)
        XCTAssertEqual(nameOnDisk(), mailA)
    }

    func testALoginThatMovedDuringTheQuestionAtSignInStopsItInNeutralWords() throws {
        let world = try world(live: Self.login("renewed"), named: mailA)
        profile = { [unowned self] _ in
            world.keychain.contents[self.liveSlot] = Self.login("newer-\(self.questionsOnMainDuringTheSwitch.count)")

            return .unreachable
        }

        XCTAssertThrowsError(try world.store.parkTheLiveLoginBeforeSigningIn(world.c)) {
            guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
            XCTAssertFalse($0.localizedDescription.contains("switch"), $0.localizedDescription)
        }
        assertNothingWritten(world, named: mailA)
    }

    func testSigningInToTheNamedHatAsksNothingAndNeverStops() throws {
        let world = try world(live: Self.login("renewed"), named: mailA)
        profile = { [unowned self] _ in
            world.keychain.contents[self.liveSlot] = Self.login("newer")

            return .unreachable
        }

        try world.store.parkTheLiveLoginBeforeSigningIn(world.a)

        XCTAssertEqual(questionsOnMainDuringTheSwitch, [])
        assertNothingWritten(world, named: mailA)
    }

    func testSigningInToTheNamedHatParksALoginOnlyAnotherHatHolds() throws {
        let newer = credential(
            access: "b-newer",
            expiresAt: 4_000_000_000_000,
            refresh: "b-refresh"
        )
        let world = try world(live: newer, named: mailA)

        try world.store.parkTheLiveLoginBeforeSigningIn(world.a)

        XCTAssertEqual(questionsOnMainDuringTheSwitch, [])
        XCTAssertEqual(slot(world.b, in: world), newer)
        XCTAssertEqual(slot(world.a, in: world), loginA)
    }

    func testATargetSlotRenewedDuringTheQuestionStopsTheSwitch() throws {
        for (target, owner) in [
            (\World.a, mailA),
            (\World.b, mailB),
            (\World.c, mailA),
        ] {
            let world = try world(live: Self.login("renewed"), named: mailA)
            let hat = world[keyPath: target]
            let newer = Self.login("polled")
            profile = { [unowned self] _ in
                world.keychain.contents[Slot.parked(hat.id)] = newer

                return self.identity(owner)
            }

            assertRefused(hat, in: world) {
                guard case .liveChangedDuringTheCheck = $0 else { return false }
                return true
            }
            XCTAssertEqual(slot(hat, in: world), newer)
            assertNothingWritten(world, named: mailA)
        }
    }

    func testANameChangedDuringTheQuestionStopsTheSwitch() throws {
        let world = try world(live: Self.login("renewed"), named: mailA)
        profile = { [unowned self] _ in
            try? Data(#"{"oauthAccount":{"emailAddress":"\#(self.mailC)"}}"#.utf8)
                .write(to: self.home.appendingPathComponent(".claude.json"))

            return .unreachable
        }

        assertRefused(world.b, in: world) {
            guard case .liveChangedDuringTheCheck = $0 else { return false }
            return true
        }
        assertNothingWritten(world, named: mailC)
    }

    func testANameThatCannotBeReadAgainIsNotAChange() throws {
        let world = try world(live: Self.login("b-renewed"), named: mailA)
        profile = { [unowned self] _ in
            try? Data("{}".utf8).write(to: self.home.appendingPathComponent(".claude.json"))

            return self.identity(self.mailB)
        }

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(live(in: world), loginC)
    }

    func testALoginHeldByTwoOtherHatsIsNotStoredUnderTheName() throws {
        let world = try world(live: loginB, named: mailC)
        world.keychain.contents[Slot.parked(world.a.id)] = loginB

        assertRefused(world.c, in: world) {
            guard case .identityMismatch = $0 else { return false }
            return true
        }
        XCTAssertEqual(slot(world.c, in: world), loginC)
        assertNothingWritten(world, named: mailC)
    }

    func testTheAccountIdOutweighsTheAddress() throws {
        let renewed = Self.login("renewed")
        let world = try world(live: renewed, named: mailA)
        world.store.noteStored(
            world.b.id,
            payload: CredentialPayload(raw: loginB),
            identity: CLIIdentity(
                oauthAccount: [
                    "emailAddress": .string(mailB),
                    "accountUuid": .string("uuid-b"),
                ],
                userID: mailB
            )
        )
        profile = { [unowned self] _ in self.identity(self.mailA, uuid: "uuid-b") }

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(slot(world.b, in: world), renewed)
        XCTAssertEqual(slot(world.a, in: world), loginA)
    }

    func testOfTwoHatsWithOneAccountIdTheAddressPicksTheOwner() throws {
        let renewed = Self.login("renewed")
        let world = try world(live: renewed, named: mailB)
        for (hat, login) in [(world.a, loginA), (world.b, loginB)] {
            world.store.noteStored(
                hat.id,
                payload: CredentialPayload(raw: login),
                identity: CLIIdentity(
                    oauthAccount: [
                        "emailAddress": .string(hat.email),
                        "accountUuid": .string("uuid-shared"),
                    ],
                    userID: hat.email
                )
            )
        }
        profile = { [unowned self] _ in self.identity(self.mailB, uuid: "uuid-shared") }

        XCTAssertTrue(try put(on: world.c, in: world))

        XCTAssertEqual(slot(world.b, in: world), renewed)
        XCTAssertEqual(slot(world.a, in: world), loginA)
    }

    func testAnUnreadableSlotMakesTheIncomingLoginAQuestionToo() throws {
        let world = try world(live: loginA, named: mailA)
        world.keychain.contents[Slot.parked(world.c.id)] = loginB
        world.keychain.readFailures = [
            Slot.parked(world.b.id),
        ]
        profile = { [unowned self] in self.identity($0.hasPrefix("a-") ? self.mailA : self.mailB) }

        assertRefused(world.c, in: world) {
            guard case .storedLoginIsAnothers = $0 else { return false }
            return true
        }
        assertNothingWritten(world, named: mailA)
    }

    func testASwitchToTheNamedHatDecidedByTheRealOwnerGoesOn() throws {
        let renewed = Self.login("b-renewed")
        let world = try world(live: renewed, named: mailA)
        profileSays(mailB)

        XCTAssertTrue(try put(
            on: world.a,
            in: world,
            over: mailB
        ))

        XCTAssertEqual(slot(world.b, in: world), renewed)
        XCTAssertEqual(live(in: world), loginA)
    }

    func testANameThatMovedStopsTheSwitchBeforeAnyQuestion() throws {
        let world = try world(live: Self.login("b-renewed"), named: mailA)
        profileSays(mailB)

        XCTAssertThrowsError(try put(
            on: world.c,
            in: world,
            over: mailB
        )) {
            guard case SwitchError.liveMoved = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(questionsOnMainDuringTheSwitch, [])
        assertNothingWritten(world, named: mailA)
    }

    func testANamePutRightWhoseLoginCannotBeParkedIsStillASwitch() throws {
        let renewed = Self.login("b-renewed")
        let world = try world(live: renewed, named: mailA)
        world.keychain.writeFailures = [
            Slot.parked(world.b.id),
        ]
        profileSays(mailB)

        XCTAssertThrowsError(try put(on: world.b, in: world)) {
            guard case SwitchError.wornButNotParked? = ($0 as? WornButNotSaved)?.cause else { return XCTFail("\($0)") }
            XCTAssertTrue($0.localizedDescription.contains("\(self.mailB) is on"), $0.localizedDescription)
        }
        XCTAssertTrue(lines.contains { $0.operation == "park.failed" && $0.details["owner"] == mailB })
        XCTAssertEqual(nameOnDisk(), mailB)
        XCTAssertEqual(world.store.activeID, world.b.id)
        XCTAssertEqual(live(in: world), renewed)
    }

    func testAStoredLoginWithANullBlockDoesNotStopTheSwitch() throws {
        let world = try world(live: loginA, named: mailA)
        world.keychain.contents[Slot.parked(world.c.id)] = Data(#"{"claudeAiOauth":null}"#.utf8)

        XCTAssertTrue(try put(on: world.b, in: world))

        XCTAssertEqual(live(in: world), loginB)
    }

    func testLoginsAreComparedByEitherTokenAndNeverByAnEmptyOne() {
        let base = credential(
            access: "x",
            expiresAt: nil,
            refresh: "y"
        )

        XCTAssertTrue(LiveLoginMatch.isSameLogin(base, credential(
            access: "z",
            expiresAt: nil,
            refresh: "y"
        )))
        XCTAssertTrue(LiveLoginMatch.isSameLogin(base, credential(
            access: "x",
            expiresAt: nil,
            refresh: "z"
        )))
        XCTAssertFalse(LiveLoginMatch.isSameLogin(base, credential(
            access: "z",
            expiresAt: nil,
            refresh: "z"
        )))
        let empty = credential(
            access: "",
            expiresAt: nil,
            refresh: ""
        )
        XCTAssertFalse(LiveLoginMatch.isSameLogin(empty, credential(
            access: "",
            expiresAt: 1,
            refresh: ""
        )))
        XCTAssertFalse(LiveLoginMatch.isSameLogin(Data(), Data()))
        let unparsed = Data("another format".utf8)
        XCTAssertTrue(LiveLoginMatch.isSameLogin(unparsed, unparsed), "equal bytes are one login in any format")
    }
}
