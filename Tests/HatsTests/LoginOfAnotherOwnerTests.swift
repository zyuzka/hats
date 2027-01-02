import XCTest
@testable import Hats

final class LoginOfAnotherOwnerTests: ShownLoginCase {
    private enum Door: CaseIterable {
        case switching
        case signingInToAnother
        case capturing
        case alreadyLive
        case repairingTheName
        case takingASignIn
    }

    private var lines: [(operation: String, details: [String: String])] = []
    private var slotOfA: String { Slot.parked(a.id) }
    private var stateFile: URL { home.appendingPathComponent(".claude.json") }
    private let one = OwnerSamples.login("one", "p", "o1")
    private let two = OwnerSamples.login("two", "p", "o2")

    override func setUpWithError() throws {
        try super.setUpWithError()
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        store.fetchingTokenIdentity = { [owners] in owners.value[$0] ?? .unreachable }
        store.journaling = { [unowned self] in lines.append(($0, $1)) }
        try reset()
    }

    private func reset(live: Data? = nil, liveOwner: (String, String) = ("p", "o2")) throws {
        setStored(one, identity: OwnerSamples.identity(a, "p", "o1"))
        keychain.contents[own] = live ?? two
        names.mutate { $0[own] = a.email }
        owners.value = [:]
        try CLIState.writeIdentity(OwnerSamples.identity(a, liveOwner.0, liveOwner.1), to: stateFile)
        keychain.writes = []
    }

    private func setStored(_ login: Data?, identity: CLIIdentity) {
        keychain.contents[slotOfA] = login
        store.noteStored(a.id, payload: CredentialPayload(raw: login ?? Data()), identity: identity)
    }

    private func prepare(for door: Door) throws {
        try reset()
        if door == .repairingTheName { try nameTheLiveLoginAsB() }
    }

    private func nameTheLiveLoginAsB() throws {
        owners.value = ["two": .identity(OwnerSamples.says(a, "p", "o2"))]
        names.mutate { $0[own] = b.email }
        try CLIState.writeIdentity(OwnerSamples.identity(b, "q", "o1"), to: stateFile)
    }

    private func go(through door: Door, agreeingTo consent: LoginConsent? = nil) throws {
        let configuration = try store.findConfiguration().get()
        let copy = try system.copyForSignIn([])
        try store.atOnce(agreeingTo: consent) {
            switch door {
            case .switching: try putOn(b, using: configuration)
            case .signingInToAnother: _ = try store.beginLogin(b.id, from: copy, using: configuration)
            case .capturing: try store.capture(into: a.id, using: configuration)
            case .alreadyLive, .repairingTheName: try putOn(a, using: configuration)
            case .takingASignIn:
                try store.reconcileWithLiveLogin(
                    claiming: .confirmedByWatch(email: a.email, credential: XCTUnwrap(keychain.contents[own])),
                    using: configuration,
                    activating: true
                )
            }
        }
    }

    private func putOn(_ hat: Account, using configuration: CLIConfiguration) throws {
        _ = try store.hasSwitched(
            to: hat.id,
            over: nil,
            meters: .unavailable,
            targetMeters: .unavailable,
            using: configuration
        )
    }

    private func getRefusal(at door: Door, agreeingTo consent: LoginConsent? = nil) -> LoginOfAnotherOwner? {
        do {
            try go(through: door, agreeingTo: consent)
            return nil
        } catch {
            XCTAssertNotNil(error.loginOfAnotherOwner, "\(door): \(error)")
            return error.loginOfAnotherOwner
        }
    }

    private func assertNothingWasWritten(_ state: Data?, _ message: String, line: UInt = #line) {
        XCTAssertEqual(keychain.contents[slotOfA], one, message, line: line)
        XCTAssertEqual(keychain.contents[own], two, message, line: line)
        XCTAssertTrue(keychain.writes.isEmpty, message, line: line)
        XCTAssertEqual(try? Data(contentsOf: stateFile), state, message, line: line)
        XCTAssertEqual(ownerOfA, ClaudeOwner(account: "p", organization: "o1"), message, line: line)
    }

    private var ownerOfA: ClaudeOwner? { ClaudeOwner.of(store.claudeHats.first { $0.id == a.id }?.identity) }

    private var told: [[String: String]] { lines.filter { $0.operation == "login.ofAnotherOwner" }.map(\.details) }

    func testNoDoorReplacesTheLoginOfAnotherOrganization() throws {
        for door in Door.allCases {
            try prepare(for: door)
            let state = try Data(contentsOf: stateFile)

            let found = try XCTUnwrap(getRefusal(at: door), "\(door)")

            XCTAssertEqual(found.hat, a.id, "\(door)")
            XCTAssertFalse(found.isOfAnotherAccount, "\(door)")
            XCTAssertEqual(found.stored.organization, "Name of o1", "\(door)")
            XCTAssertEqual(found.live.organization, "Name of o2", "\(door)")
            assertNothingWasWritten(state, "\(door)")
        }
    }

    func testTheLoginOfAnotherAccountWithTheSameAddressIsNotReplacedEither() throws {
        for organization in ["o1", nil] {
            try reset(live: OwnerSamples.login("three", "p2", organization), liveOwner: ("p2", "o1"))

            let found = try XCTUnwrap(getRefusal(at: .switching))

            XCTAssertTrue(found.isOfAnotherAccount)
            XCTAssertEqual(keychain.contents[slotOfA], one)
        }
    }

    func testAConsentIsNotAskedForAgainWhenARenewalComesAfterTheLoginIsStored() throws {
        let found = try XCTUnwrap(getRefusal(at: .switching))
        let lock = home.appendingPathComponent(".claude").appendingPathComponent(ClaudeRefreshLock.folderName)
        let slot = slotOfA
        var isSet = false
        keychain.whenWritten = {
            guard $0 == slot, !isSet else { return }
            isSet = true
            try? FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { try? FileManager.default.removeItem(at: lock) }
        }

        XCTAssertNoThrow(try go(through: .switching, agreeingTo: found.consent))

        XCTAssertTrue(isSet)
        XCTAssertEqual(keychain.contents[slotOfA], two)
    }

    func testARenewalStopsTheRepairOfTheNameUntilItsEnd() throws {
        store.renewalWaitLimit = 0.2
        try prepare(for: .repairingTheName)
        let found = try XCTUnwrap(getRefusal(at: .repairingTheName))
        let state = try Data(contentsOf: stateFile)
        let lock = home.appendingPathComponent(".claude").appendingPathComponent(ClaudeRefreshLock.folderName)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)

        XCTAssertThrowsError(try go(through: .repairingTheName, agreeingTo: found.consent)) {
            guard case SwitchError.claudeCodeIsRenewing = $0 else { return XCTFail("\($0)") }
        }
        assertNothingWasWritten(state, "the lock is held")

        try FileManager.default.removeItem(at: lock)
        try go(through: .repairingTheName, agreeingTo: found.consent)
        XCTAssertEqual(CLIState.readIdentity(at: stateFile)?.email, a.email)
        XCTAssertEqual(keychain.contents[slotOfA], two)
    }

    func testConsentLetsEveryDoorReplaceTheLoginAndTheOwner() throws {
        for door in Door.allCases {
            try prepare(for: door)
            let found = try XCTUnwrap(getRefusal(at: door), "\(door)")

            try go(through: door, agreeingTo: found.consent)

            XCTAssertEqual(keychain.contents[slotOfA], two, "\(door)")
            XCTAssertEqual(ownerOfA, ClaudeOwner(account: "p", organization: "o2"), "\(door)")
            XCTAssertNil(store.anotherOwners.find(of: a.id, knowing: nil, readAt: nil), "\(door)")
        }
    }

    func testTheRepairedNameIsThatOfTheNewOwner() throws {
        try prepare(for: .repairingTheName)
        let found = try XCTUnwrap(getRefusal(at: .repairingTheName))

        try go(through: .repairingTheName, agreeingTo: found.consent)

        let named = NamedOwner.of(CLIState.readIdentity(at: stateFile))
        XCTAssertEqual(named?.owner, ClaudeOwner(account: "p", organization: "o2"))
        XCTAssertEqual(named?.organization, "Name of o2")
        XCTAssertEqual(CLIState.readIdentity(at: stateFile)?.email, a.email)
    }

    func testTheHatTakesTheNewOwnerAlsoWhenTheStateFileNamesTheOldOne() throws {
        for door in [Door.switching, .capturing] {
            try reset(liveOwner: ("p", "o1"))
            let found = try XCTUnwrap(getRefusal(at: door), "\(door)")

            try go(through: door, agreeingTo: found.consent)

            XCTAssertEqual(ownerOfA, ClaudeOwner(account: "p", organization: "o2"), "\(door)")
            XCTAssertEqual(store.claudeHats.first { $0.id == a.id }?.isSwitchable, true, "\(door)")
        }
    }

    func testConsentToAnotherLoginOrAnotherHatDoesNotFit() throws {
        let found = try XCTUnwrap(getRefusal(at: .switching))
        let three = OwnerSamples.login("three", "p", "o3")

        let given = found.consent
        for other in [
            LoginConsent(hat: b.id, login: given.login, stored: given.stored, owners: given.owners),
            LoginConsent(hat: given.hat, login: given.login, stored: "another", owners: given.owners),
            LoginConsent(hat: given.hat, login: given.login, stored: given.stored, owners: given.owners.reversed()),
        ] {
            XCTAssertNotNil(getRefusal(at: .switching, agreeingTo: other))
        }
        keychain.contents[own] = three
        let next = try XCTUnwrap(getRefusal(at: .switching, agreeingTo: found.consent))

        XCTAssertNotEqual(next.consent, found.consent)
        XCTAssertEqual(next.live.owner.organizationUUID, "o3")
        XCTAssertEqual(keychain.contents[slotOfA], one)
        XCTAssertEqual(keychain.contents[own], three)
    }

    func testALoginWithoutAPairIsOfTheOwnerInTheStateFile() throws {
        let doors = [Door.switching, .capturing, .takingASignIn, .signingInToAnother]
        for live in [OwnerSamples.login("new"), OwnerSamples.login("new", "p")] {
            for door in doors {
                try reset(live: live)

                let found = try XCTUnwrap(getRefusal(at: door), "\(door)")

                XCTAssertEqual(found.live.owner, ClaudeOwner(account: "p", organization: "o2"), "\(door)")
                XCTAssertEqual(found.live.organization, "Name of o2", "\(door)")
                XCTAssertEqual(keychain.contents[slotOfA], one, "\(door)")
            }
        }
    }

    func testTheStateFileOfAnotherAddressNamesNoOwner() throws {
        try reset(live: OwnerSamples.login("new"))
        owners.value = ["new": .unreachable]
        try CLIState.writeIdentity(OwnerSamples.identity(b, "q", "o9"), to: stateFile)

        try go(through: .capturing)

        XCTAssertEqual(keychain.contents[slotOfA], OwnerSamples.login("new"))
    }

    func testTheSamePairAndAnUnknownPairAreReplacedWithoutAQuestion() throws {
        let rows: [(name: String, live: Data, hat: (String?, String?))] = [
            ("the same pair", OwnerSamples.login("new", "p", "o1"), ("p", "o1")),
            ("no pair in the login", OwnerSamples.login("new"), ("p", "o1")),
            ("no organization in the login", OwnerSamples.login("new", "p"), ("p", "o1")),
            ("no organization of the hat", OwnerSamples.login("new", "p", "o2"), ("p", nil)),
            ("no pair of the hat", OwnerSamples.login("new", "p", "o2"), (nil, nil)),
        ]
        for row in rows {
            for door in [Door.switching, .capturing, .takingASignIn, .signingInToAnother] {
                try reset(live: row.live)
                setStored(one, identity: OwnerSamples.identity(a, row.hat.0, row.hat.1))
                try CLIState.writeIdentity(OwnerSamples.identity(a, nil, nil), to: stateFile)

                XCTAssertNoThrow(try go(through: door), "\(row.name), \(door)")

                XCTAssertEqual(keychain.contents[slotOfA], row.live, "\(row.name), \(door)")
            }
        }
        XCTAssertTrue(told.isEmpty)
    }

    func testTheAnswerAboutTheTokenGoesBeforeThePairInTheLogin() throws {
        try reset(live: OwnerSamples.login("new", "p", "o1"))
        owners.value = ["new": .identity(OwnerSamples.says(a, "p", "o2"))]

        XCTAssertEqual(getRefusal(at: .switching)?.live.owner.organizationUUID, "o2")

        try reset(live: OwnerSamples.login("new", "p", "o2"))
        owners.value = ["new": .identity(OwnerSamples.says(a, "p", "o1"))]
        XCTAssertNoThrow(try go(through: .switching))
        XCTAssertEqual(ownerOfA, ClaudeOwner(account: "p", organization: "o1"), "a stale state file names o2")

        keychain.contents[own] = two
        names.mutate { $0[own] = a.email }
        try CLIState.writeIdentity(OwnerSamples.identity(a, "p", "o2"), to: stateFile)
        XCTAssertNotNil(getRefusal(at: .switching), "the next login of o2 still meets the question")
    }

    func testAStaleStateFileCostsTheHatNoneOfItsFields() throws {
        let kept = CLIIdentity(
            oauthAccount: OwnerSamples.identity(a, "p", "o1").oauthAccount
                .merging(["displayName": .string("Anna")]) { own, _ in own },
            userID: "user-of-a"
        )
        try reset(live: OwnerSamples.login("new", "p", "o1"), liveOwner: ("p", "o2"))
        setStored(one, identity: kept)

        try go(through: .switching)

        let identity = try XCTUnwrap(store.claudeHats.first { $0.id == a.id }?.identity)
        XCTAssertEqual(keychain.contents[slotOfA], OwnerSamples.login("new", "p", "o1"))
        guard case .string("Anna")? = identity.oauthAccount["displayName"] else { return XCTFail("the name is gone") }
        XCTAssertEqual(identity.userID, "user-of-a")
    }

    func testAnAnswerWithoutAnOrganizationIsCompletedFromTheStateFile() throws {
        try reset(live: OwnerSamples.login("new"))
        owners.value = ["new": .identity(OwnerSamples.says(a, "p", nil))]

        XCTAssertEqual(getRefusal(at: .switching)?.live.owner.organizationUUID, "o2")
    }

    func testTheOrganizationIsKeptWhenTheStateFileHasNone() throws {
        try reset(liveOwner: ("p", "o2"))
        try CLIState.writeIdentity(OwnerSamples.identity(a, "p", nil), to: stateFile)
        let found = try XCTUnwrap(getRefusal(at: .capturing))

        try go(through: .capturing, agreeingTo: found.consent)

        XCTAssertEqual(ownerOfA, ClaudeOwner(account: "p", organization: "o2"))
        keychain.contents[own] = OwnerSamples.login("three", "p", "o3")
        XCTAssertNotNil(getRefusal(at: .capturing), "a third organization is asked about too")
    }

    func testTheSameLoginDoesNotTakeTheOldOwnerBackFromAStaleStateFile() throws {
        for live in [two, OwnerSamples.login("two")] {
            try reset(live: live, liveOwner: ("p", "o1"))
            setStored(live, identity: OwnerSamples.identity(a, "p", "o2"))

            try go(through: .switching)

            XCTAssertEqual(ownerOfA, ClaudeOwner(account: "p", organization: "o2"))
        }
    }

    func testTheUserIDOfThePreviousAccountIsNotKept() throws {
        try reset(live: OwnerSamples.login("three", "p2", "o1"), liveOwner: ("p", "o1"))
        let found = try XCTUnwrap(getRefusal(at: .capturing))
        try go(through: .capturing, agreeingTo: found.consent)

        let identity = try XCTUnwrap(store.claudeHats.first { $0.id == a.id }?.identity)
        XCTAssertEqual(ClaudeOwner.of(identity)?.accountUUID, "p2")
        XCTAssertNil(identity.userID)
        XCTAssertEqual(identity.email, a.email)
    }

    func testTheLoginOfAnotherHatIsNeverStoredUnderTheNamedOne() throws {
        let ofB = OwnerSamples.login("new-of-b", "q", "o1")
        store.noteStored(b.id, payload: CredentialPayload(raw: ofB), identity: OwnerSamples.identity(b, "q", "o1"))
        for isSaid in [true, false] {
            let live = isSaid ? OwnerSamples.login("new-of-b") : ofB
            try reset(live: live, liveOwner: ("p", "o1"))
            store.findSaidOwner = { [unowned self] _ in isSaid ? OwnerSamples.says(b, "q", "o1") : nil }

            XCTAssertThrowsError(try go(through: .capturing)) {
                guard case SwitchError.identityMismatch = $0 else { return XCTFail("\($0)") }
            }

            XCTAssertEqual(keychain.contents[slotOfA], one, "said: \(isSaid)")
            XCTAssertEqual(ownerOfA, ClaudeOwner(account: "p", organization: "o1"))
        }
    }

    func testTheFirstLoginOfASecondHatOfOneAccountIsStored() throws {
        let ofB = OwnerSamples.login("first-of-b", "p", "o1")
        store.findSaidOwner = { [unowned self] _ in OwnerSamples.says(b, "p", "o1") }
        for earlier in [nil, OwnerSamples.login("earlier-of-b")] {
            try reset()
            keychain.contents[Slot.parked(b.id)] = earlier
            try store.commit { [b] accounts, _ in
                for index in accounts.indices where accounts[index].id == b?.id {
                    accounts[index].identity = nil
                    accounts[index].hasStoredCredentials = earlier != nil
                }
            }
            keychain.contents[own] = ofB
            names.mutate { $0[own] = b.email }
            try CLIState.writeIdentity(OwnerSamples.identity(b, "p", "o1"), to: stateFile)
            let configuration = try store.findConfiguration().get()

            try store.atOnce { try store.capture(into: b.id, using: configuration) }

            XCTAssertEqual(keychain.contents[Slot.parked(b.id)], ofB)
            XCTAssertEqual(keychain.contents[slotOfA], one)
        }
    }

    func testALoginOfAnotherHatAlreadyStoredHereDoesNotStopTheSwitch() throws {
        let c = try store.add(email: "c@b.com", browser: nil)
        store.noteStored(c.id, payload: CredentialPayload(raw: Data()), identity: OwnerSamples.identity(c, "r", "o1"))
        try reset()
        setStored(two, identity: OwnerSamples.identity(a, "p", "o1"))
        store.findSaidOwner = { $0.accessToken == "two" ? OwnerSamples.says(c, "r", "o1") : nil }

        XCTAssertNoThrow(try go(through: .switching))

        XCTAssertEqual(keychain.contents[slotOfA], two)
    }

    func testAnAccountThatChangedItsAddressDoesNotStopTheSwitch() throws {
        for identity in [OwnerSamples.identity(a, nil, nil), OwnerSamples.identity(a, "p", "o2")] {
            try reset()
            setStored(two, identity: identity)
            store.findSaidOwner = {
                guard $0.accessToken == "two" else { return nil }
                return TokenIdentity(email: "new@b.com", accountUUID: "p", organizationUUID: "o2", organizationName: nil)
            }

            XCTAssertNoThrow(try go(through: .switching))

            XCTAssertEqual(keychain.contents[slotOfA], two)
        }
    }

    func testAnOwnerThatTurnsOutToBeTheStoredOneFinishesTheAgreedChange() throws {
        try reset(live: OwnerSamples.login("new"))
        let found = try XCTUnwrap(getRefusal(at: .switching))
        owners.value = ["new": .identity(OwnerSamples.says(a, "p", "o1"))]

        XCTAssertNoThrow(try go(through: .switching, agreeingTo: found.consent))

        XCTAssertEqual(keychain.contents[slotOfA], OwnerSamples.login("new"))
        XCTAssertEqual(ownerOfA, ClaudeOwner(account: "p", organization: "o1"))
    }

    func testConsentLetsNothingElseBeReplaced() throws {
        for door in [Door.switching, .signingInToAnother, .capturing] {
            try reset()
            let found = try XCTUnwrap(getRefusal(at: door), "\(door)")
            keychain.contents[own] = OwnerSamples.login("back", "p", "o1")

            XCTAssertThrowsError(try go(through: door, agreeingTo: found.consent), "\(door)") {
                guard case SwitchError.liveMoved = $0 else { return XCTFail("\($0)") }
            }

            XCTAssertEqual(keychain.contents[slotOfA], one, "\(door)")
            XCTAssertTrue(keychain.writes.isEmpty, "\(door)")
        }
    }

    func testASyncDoesNotMarkTheNamedHatWithTheLoginOfAnotherHat() throws {
        let configuration = try store.findConfiguration().get()
        let ofB = OwnerSamples.login("live-of-b", "q", "o1")
        store.noteStored(b.id, payload: CredentialPayload(raw: ofB), identity: OwnerSamples.identity(b, "q", "o1"))
        for isSaid in [true, false] {
            store.anotherOwners = LoginsOfAnotherOwner()
            try reset(live: isSaid ? OwnerSamples.login("live-of-b") : ofB, liveOwner: ("p", "o1"))
            store.findSaidOwner = { [unowned self] _ in isSaid ? OwnerSamples.says(b, "q", "o1") : nil }

            try store.atOnce {
                try store.reconcileWithLiveLogin(claiming: .noWatch, using: configuration, activating: true)
            }

            XCTAssertNil(store.anotherOwners.find(of: a.id, knowing: nil, readAt: nil), "said: \(isSaid)")
        }
    }

    func testTheAnswerOfAnEarlierPollIsUsedWithoutAQuestionToTheServer() throws {
        try reset(live: OwnerSamples.login("new"))
        store.findSaidOwner = { [unowned self] in $0.accessToken == "new" ? OwnerSamples.says(a, "p", "o2") : nil }
        store.fetchingTokenIdentity = { _ in
            XCTFail("the server was asked")
            return .unreachable
        }

        XCTAssertEqual(getRefusal(at: .takingASignIn)?.live.organization, "Name of o2")
    }

    func testAnEmptyPlaceTakesTheLoginWithoutAQuestion() throws {
        let withoutALogin = Data(#"{"mcpOAuth":{"x":{"accessToken":"s"}}}"#.utf8)
        for (name, stored) in [("empty", nil), ("only services", withoutALogin)] as [(String, Data?)] {
            for door in [Door.switching, .capturing] {
                try reset()
                setStored(stored, identity: OwnerSamples.identity(a, "p", "o1"))

                XCTAssertNoThrow(try go(through: door), "\(name), \(door)")

                XCTAssertEqual(keychain.contents[slotOfA], two, "\(name), \(door)")
            }
        }
    }

    func testTheSameLoginAndAStoredOneThatStaysNeedNoQuestion() throws {
        setStored(two, identity: OwnerSamples.identity(a, "p", "o1"))
        XCTAssertNoThrow(try go(through: .switching))

        try reset()
        store.noteExchanged([a.id: [try XCTUnwrap(CredentialPayload(raw: two).renewalMark)]])
        XCTAssertNoThrow(try go(through: .switching))
        XCTAssertEqual(CredentialPayload(raw: try XCTUnwrap(keychain.contents[slotOfA])).accessToken, "one")
        XCTAssertTrue(told.isEmpty)
    }

    func testASyncReplacesNothingAndWritesOneLine() throws {
        let configuration = try store.findConfiguration().get()
        func sync() throws {
            try store.atOnce {
                try store.reconcileWithLiveLogin(claiming: .noWatch, using: configuration, activating: true)
            }
        }
        let state = try Data(contentsOf: stateFile)

        try sync()
        try sync()
        XCTAssertNotNil(getRefusal(at: .switching))
        XCTAssertNotNil(getRefusal(at: .capturing))

        assertNothingWasWritten(state, "a sync")
        XCTAssertNotNil(store.anotherOwners.find(of: a.id, knowing: nil, readAt: nil))
        XCTAssertEqual(told.count, 1)
        XCTAssertEqual(told.first?["differs"], "organization")
        XCTAssertEqual(told.first?["hat"], a.shortNumber)

        keychain.contents[own] = one
        try sync()
        XCTAssertNil(store.anotherOwners.find(of: a.id, knowing: nil, readAt: nil), "the stored login is live again")

        keychain.contents[own] = two
        try sync()
        XCTAssertEqual(told.count, 2, "a new meeting is told again")
    }

    func testASyncThatMeetsAnExchangedLoginMarksNothing() throws {
        store.noteExchanged([a.id: [try XCTUnwrap(CredentialPayload(raw: two).renewalMark)]])
        let configuration = try store.findConfiguration().get()

        try store.atOnce {
            try store.reconcileWithLiveLogin(claiming: .noWatch, using: configuration, activating: true)
        }

        XCTAssertNil(store.anotherOwners.find(of: a.id, knowing: nil, readAt: nil), "the stored one stays by itself")
        XCTAssertTrue(told.isEmpty)
    }

    func testTheJournalAndTheErrorNameNoOrganizationAndNoNumber() throws {
        let numbers = ["11111111-aaaa-4aaa-8aaa-111111111111", "22222222-bbbb-4bbb-8bbb-222222222222"]
        let live = OwnerSamples.login("new", "person", numbers[1])
        setStored(one, identity: OwnerSamples.identity(a, "person", numbers[0]))
        keychain.contents[own] = live
        try CLIState.writeIdentity(OwnerSamples.identity(a, "person", numbers[1]), to: stateFile)

        let found = try XCTUnwrap(getRefusal(at: .switching))

        let written = lines.flatMap { [$0.operation] + $0.details.map { "\($0.key)=\($0.value)" } }.joined(separator: "\n")
            + SwitchError.loginOfAnotherOwner(found).localizedDescription
        for secret in ["Name of", "person", "11111111", "22222222"] {
            XCTAssertFalse(written.contains(secret), "\(secret) in \(written)")
        }
    }

    func testARefusalIsForgottenOnlyWhenALaterPollReadsAnotherLogin() throws {
        var logins = LoginsOfAnotherOwner()
        let found = try XCTUnwrap(OwnerSamples.found(("p", "o1", nil), ("p", "o2", nil)))
        let now = Date()
        XCTAssertTrue(logins.isNew(found, at: now))
        XCTAssertFalse(logins.isNew(found, at: now))
        let (same, other) = (SeenLogin(token: "two", isWorn: true), SeenLogin(token: "one", isWorn: true))

        XCTAssertNotNil(logins.find(of: "a", knowing: other, readAt: now.addingTimeInterval(-1)))
        XCTAssertNotNil(logins.find(of: "a", knowing: same, readAt: now.addingTimeInterval(1)))
        XCTAssertNil(logins.find(of: "a", knowing: other, readAt: now.addingTimeInterval(1)))
        XCTAssertNil(logins.find(of: "b", knowing: nil, readAt: nil))
        let (kept, new) = (ClaudeOwner(account: "p", organization: "o1"), ClaudeOwner(account: "p", organization: "o2"))
        XCTAssertNil(logins.find(of: "a", knowing: same, saidToBe: kept, readAt: nil), "the server names the stored owner")
        XCTAssertNotNil(logins.find(of: "a", knowing: same, saidToBe: new, readAt: nil))
        XCTAssertNotNil(logins.find(of: "a", knowing: other, saidToBe: kept, readAt: nil), "said of another login")
        let later = now.addingTimeInterval(1)
        XCTAssertNotNil(logins.find(of: "a", knowing: other, saidToBe: new, readAt: later), "a new token, the same owner")
        XCTAssertNil(logins.find(of: "a", knowing: other, saidToBe: kept, readAt: later))
    }
}
