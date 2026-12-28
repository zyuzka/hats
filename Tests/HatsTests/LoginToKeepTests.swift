import XCTest
@testable import Hats

final class LoginToKeepTests: ShownLoginCase {
    private enum Door: CaseIterable {
        case switching
        case signingIn
        case capturing
        case alreadyLive
        case repairingTheName

        var changesTheLiveSlot: Bool { self == .alreadyLive || self == .repairingTheName }
    }

    private var slot = ""
    private var questions: [String] = []
    private var slotOfA: String { Slot.parked(a.id) }

    private let startedAt = Date()

    private func hours(_ count: Double) -> Double {
        milliseconds(startedAt.addingTimeInterval(count * 3600)).rounded()
    }

    private func create(
        _ name: String,
        access: Double,
        renewal: Double? = nil
    ) -> Data {
        credential(
            access: name,
            expiresAt: access,
            refresh: "r-\(name)",
            refreshExpiresAt: renewal
        )
    }

    private func restart() {
        store = createStore()
        questions = []
        store.fetchingTokenIdentity = { [unowned self] token in
            if Thread.isMainThread { questions.append(token) }

            return owners.value[token] ?? .unreachable
        }
    }

    private func setMinted(_ stored: Data, under hat: Account) {
        let login = CredentialPayload(raw: stored).oauth
        store.setRenewed([hat.id: RenewedLogin(
            accessToken: login?.accessToken ?? "",
            refreshToken: login?.refreshToken ?? "",
            expiresAt: login?.expires ?? startedAt,
            refreshExpiresAt: login?.refreshExpires,
            scopes: [],
            account: nil
        )])
    }

    private func getMark(of hat: Account) -> String? {
        store.claudeHats.first { $0.id == hat.id }?.mintedLogin
    }

    private func reopenTheFolderOfA(
        holding live: Data,
        stored: Data,
        isMinted: Bool = true
    ) throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let folder = home.appendingPathComponent("alt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["oauthAccount": ["emailAddress": a.email]])
            .write(to: folder.appendingPathComponent(".claude.json"))
        let session = ["CLAUDE_CONFIG_DIR": folder.path]
        slot = CLIState.credentialService(environment: session)
        names.mutate { $0[slot] = a.email }
        running.value = [session]
        keychain.contents[slot] = live
        keychain.contents[slotOfA] = stored
        _ = renewals.takeNews()
        store.forgetMinted(Set(store.claudeHats.compactMap(\.mintedLogin)))
        restart()
        if isMinted { setMinted(stored, under: a) }
        XCTAssertEqual(getMark(of: a) != nil, isMinted)
        keychain.writes = []
    }

    private func go(through door: Door) throws {
        switch door {
        case .switching:
            _ = try store.hasSwitched(
                to: b.id,
                over: nil,
                meters: .unavailable,
                targetMeters: .unavailable
            )
        case .signingIn:
            _ = try store.beginLogin(b.id)
        case .capturing:
            try store.capture(into: a.id)
        case .alreadyLive:
            _ = try putOnA()
        case .repairingTheName:
            names.mutate { $0[slot] = b.email }
            _ = try putOnA()
        }
    }

    private func putOnA() throws -> Bool {
        try store.hasSwitched(
            to: a.id,
            over: nil,
            meters: .unavailable,
            targetMeters: .unavailable
        )
    }

    private func getToken(in slot: String) -> String? {
        keychain.contents[slot].flatMap { CredentialPayload(raw: $0).accessToken }
    }

    func testAStoredSlotThatCannotBeReadIsNotAnEmptyOne() throws {
        for door in Door.allCases where !door.changesTheLiveSlot {
            let stored = create("renewed", access: hours(5))
            try reopenTheFolderOfA(holding: create("old", access: hours(1)), stored: stored)
            keychain.readFailures = [slotOfA]

            XCTAssertThrowsError(try go(through: door), "\(door)") {
                guard case SwitchError.storedLoginUnreadable(let hat, _) = $0 else {
                    return XCTFail("\(door): \($0)")
                }
                XCTAssertEqual(hat, a.display)
            }

            keychain.readFailures = []
            XCTAssertEqual(
                keychain.contents[slotOfA],
                stored,
                "\(door)"
            )
            XCTAssertTrue(keychain.writes.isEmpty, "\(door)")
        }
    }

    func testTheOtherDataOfTheLiveLoginGoesIntoTheSlotWithTheKeptOne() throws {
        owners.value = ["old": says(a)]
        for door in Door.allCases {
            let old = create("old", access: hours(1))
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
            object["mcpOAuth"] = ["server": ["accessToken": "of-the-server"]]
            try reopenTheFolderOfA(
                holding: JSONSerialization.data(withJSONObject: object),
                stored: create("renewed", access: hours(5))
            )

            try go(through: door)

            let kept = CredentialPayload(raw: try XCTUnwrap(keychain.contents[slotOfA]))
            XCTAssertEqual(
                kept.accessToken,
                "renewed",
                "\(door)"
            )
            XCTAssertEqual(
                kept.oauth?.refreshToken,
                "r-renewed",
                "\(door)"
            )
            XCTAssertEqual(
                kept.mcpKeys,
                ["server"],
                "\(door)"
            )
        }
    }

    func testConnectedServicesOfTheStoredLoginStayWhenTheLiveOneKnowsNone() throws {
        for (services, expected) in [(nil, ["stored-server"]), ([:], [])] as [([String: Any]?, [String])] {
            var stored = try XCTUnwrap(
                JSONSerialization.jsonObject(with: create("renewed", access: hours(5))) as? [String: Any]
            )
            stored["mcpOAuth"] = ["stored-server": ["accessToken": "s"]]
            var live = try XCTUnwrap(
                JSONSerialization.jsonObject(with: create("old", access: hours(1))) as? [String: Any]
            )
            live["mcpOAuth"] = services
            try reopenTheFolderOfA(
                holding: JSONSerialization.data(withJSONObject: live),
                stored: JSONSerialization.data(withJSONObject: stored)
            )

            try go(through: .signingIn)

            let kept = CredentialPayload(raw: try XCTUnwrap(keychain.contents[slotOfA]))
            XCTAssertEqual(kept.accessToken, "renewed")
            XCTAssertEqual(kept.mcpKeys, expected)
        }
    }

    private func createPollWorld(renewing answer: @escaping (String) -> Renewal) -> UsageWorld {
        var world = UsageWorld.real(keychain: keychain.world(), system: system.world())
        world.renew = { token, _ in answer(token) }
        world.usage = { _ in .unreachable }
        world.profile = { _ in .unreachable }
        world.log = { _, _ in }
        world.renewals = renewals

        return world
    }

    private func getRefreshToken(in slot: String) -> String? {
        keychain.contents[slot].flatMap { CredentialPayload(raw: $0).oauth?.refreshToken }
    }

    func testAPollBetweenAnyTwoReadsBringsNoSpentTokenBack() throws {
        owners.value = ["old": says(a)]
        for door in Door.allCases {
            var moment = 0
            var wasReached = true
            while wasReached {
                moment += 1
                wasReached = false
                var live = try XCTUnwrap(JSONSerialization.jsonObject(
                    with: create(
                        "old",
                        access: hours(-5),
                        renewal: hours(100)
                    )
                ) as? [String: Any])
                live["mcpOAuth"] = ["server": ["accessToken": "s"]]
                try reopenTheFolderOfA(
                    holding: JSONSerialization.data(withJSONObject: live),
                    stored: create(
                        "stored",
                        access: hours(-1),
                        renewal: hours(100)
                    )
                )
                var spent: [String] = []
                let world = createPollWorld { [startedAt] token in
                    spent.append(token)

                    return .renewed(RenewedLogin(
                        accessToken: "minted",
                        refreshToken: "r-minted",
                        expiresAt: startedAt.addingTimeInterval(8 * 3600),
                        refreshExpiresAt: nil,
                        scopes: [],
                        account: nil
                    ))
                }
                var reads = 0
                var isPolling = false
                keychain.whenRead = { [unowned self] service in
                    guard service == slotOfA, !isPolling else { return }
                    reads += 1
                    guard reads == moment else { return }
                    wasReached = true
                    isPolling = true
                    _ = AutoSwitchWatch.fetched([(a.id, false)], world: world)
                    isPolling = false
                }

                do {
                    try go(through: door)
                } catch {
                    XCTAssertTrue(error is LoginBeingRenewed || error is SwitchError, "\(door): \(error)")
                }
                keychain.whenRead = { _ in }

                for place in [slotOfA, slot] {
                    let token = getRefreshToken(in: place)
                    XCTAssertFalse(spent.contains(token ?? "-"), "\(door), read \(moment): \(token ?? "-") is back")
                }
                XCTAssertTrue(renewals.isEmpty, "\(door), read \(moment): every claim has ended")
                guard !spent.isEmpty else { continue }
                XCTAssertEqual(
                    getRefreshToken(in: slotOfA),
                    "r-minted",
                    "\(door), read \(moment): the new login is lost"
                )
            }
            XCTAssertGreaterThan(
                moment,
                2,
                "\(door) reads the slot more than once"
            )
        }
    }

    func testALoginThatAPollIsRenewingStopsTheDoor() throws {
        owners.value = ["old": says(a)]
        for door in Door.allCases {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("renewed", access: hours(5))
            )
            XCTAssertTrue(renewals.hasClaimed("r-renewed"))

            XCTAssertThrowsError(try go(through: door), "\(door)") {
                XCTAssertTrue($0 is LoginBeingRenewed, "\(door): \($0)")
            }

            XCTAssertTrue(keychain.writes.isEmpty, "\(door)")
            XCTAssertFalse(renewals.hasClaimed("r-renewed"), "the claim of the poll is not touched")
            renewals.endTheClaim(of: "r-renewed")
        }
    }

    func testTheStoredLoginIsNotPutOnWhenTheNameCannotBeWritten() throws {
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("renewed", access: hours(5))
        )
        let folder = home.appendingPathComponent("alt")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }

        XCTAssertThrowsError(try putOnA())

        XCTAssertTrue(keychain.writes.contains { $0.service == slot }, "it got that far")
        XCTAssertEqual(
            getToken(in: slot),
            "old",
            "the live login is back"
        )
    }

    func testTheIdentityAndTheRefusalOfAKeptLoginStay() throws {
        for door in [Door.signingIn, .capturing] {
            for isKept in [true, false] {
                try reopenTheFolderOfA(
                    holding: create("old", access: hours(1)),
                    stored: create("renewed", access: hours(5)),
                    isMinted: isKept
                )
                try JSONSerialization.data(withJSONObject: [
                    "oauthAccount": ["emailAddress": a.email, "accountUuid": "number-of-the-folder"],
                    "userID": "user-of-the-folder",
                ])
                    .write(to: home.appendingPathComponent("alt/.claude.json"))
                store.noteStored(
                    a.id,
                    payload: CredentialPayload(raw: create("renewed", access: hours(5))),
                    identity: CLIIdentity(
                        oauthAccount: ["emailAddress": .string(a.email), "accountUuid": .string("number-of-the-hat")],
                        userID: "user-of-the-hat"
                    )
                )
                store.noteAuthObservation(refused: [a.id], accepted: [])

                try go(through: door)

                let hat = try XCTUnwrap(store.claudeHats.first { $0.id == a.id })
                XCTAssertEqual(
                    hat.identity?.userID,
                    isKept ? "user-of-the-hat" : "user-of-the-folder",
                    "\(door)"
                )
                guard door == .capturing else { continue }
                XCTAssertEqual(
                    hat.authRefusedAt != nil,
                    isKept,
                    "the refusal was met by the login that stays"
                )
            }
        }
    }

    func testTheLoginHatsRenewedStaysAtEveryDoor() throws {
        owners.value = ["old": says(a)]
        for isRestarted in [false, true] {
            for door in Door.allCases {
                try reopenTheFolderOfA(
                    holding: create("old", access: hours(1)),
                    stored: create("renewed", access: hours(5))
                )
                if isRestarted { restart() }

                try go(through: door)

                XCTAssertEqual(
                    getToken(in: slotOfA),
                    "renewed",
                    "\(door), restarted: \(isRestarted)"
                )
                XCTAssertFalse(questions.contains("renewed"), "\(door): no server decides which login stays")
                let expected = door == .switching ? "stored-b@b.com" : door.changesTheLiveSlot ? "renewed" : "old"
                XCTAssertEqual(
                    getToken(in: slot),
                    expected,
                    "\(door)"
                )
                XCTAssertEqual(
                    getMark(of: a) == nil,
                    door.changesTheLiveSlot,
                    "\(door): put on or not"
                )
            }
        }
    }

    func testAHatThatIsLiveWithAnOldLoginIsPutOnWithTheRenewedOne() throws {
        for answers in [[:], ["old": says(a)]] {
            owners.value = answers
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("renewed", access: hours(5))
            )

            XCTAssertTrue(try putOnA(), "the old login was live, and the renewed one is put on")

            XCTAssertEqual(getToken(in: slot), "renewed")
            XCTAssertEqual(
                questions,
                ["old"],
                "only whose the live login is was asked"
            )
            let hat = try XCTUnwrap(store.claudeHats.first { $0.id == a.id })
            XCTAssertEqual(
                hat.accessExpiresAt?.timeIntervalSince1970 ?? 0,
                hours(5) / 1000,
                accuracy: 1
            )
            XCTAssertNotNil(hat.lastActivatedAt)
        }
    }

    func testWithoutAMarkTheLiveLoginIsStored() throws {
        let far = hours(24 * 365)
        let rows: [(name: String, live: Data, stored: Data)] = [
            (
                "worn for a day",
                create("live", access: hours(5)),
                create(
                    "spent",
                    access: hours(-1),
                    renewal: far
                )
            ),
            (
                "separate sign-ins, both ended",
                create(
                    "live",
                    access: hours(-5),
                    renewal: far
                ),
                create(
                    "spent",
                    access: hours(-1),
                    renewal: far
                )
            ),
            (
                "a clock that was ahead",
                create("live", access: hours(5)),
                create(
                    "spent",
                    access: far,
                    renewal: far
                )
            ),
            (
                "missing dates",
                credential(
                    access: "live",
                    expiresAt: nil,
                    refresh: "r-live"
                ),
                create(
                    "spent",
                    access: hours(5),
                    renewal: far
                )
            ),
            (
                "no refresh token",
                credential(
                    access: "live",
                    expiresAt: hours(1),
                    refresh: nil
                ),
                create(
                    "spent",
                    access: hours(5),
                    renewal: far
                )
            ),
            (
                "an earlier copy of the same login",
                create("live", access: hours(5)),
                credential(
                    access: "spent",
                    expiresAt: hours(1),
                    refresh: "r-live"
                )
            ),
        ]
        for row in rows {
            for answer in [says(a), .refused(401), .refused(403), .unreachable] {
                let isNamed = answer == says(a) && CredentialPayload(raw: row.live).hasAUsableAccessToken()
                for door in Door.allCases where door != .repairingTheName || isNamed {
                    owners.value = ["live": answer, "spent": says(a)]
                    try reopenTheFolderOfA(
                        holding: row.live,
                        stored: row.stored,
                        isMinted: false
                    )

                    try go(through: door)

                    let name = "\(row.name), \(door), \(answer)"
                    XCTAssertEqual(
                        getToken(in: slotOfA),
                        "live",
                        name
                    )
                    guard door != .switching else { continue }
                    XCTAssertEqual(
                        getToken(in: slot),
                        "live",
                        name
                    )
                    XCTAssertFalse(keychain.writes.contains { $0.service == slot }, name)
                }
            }
        }
    }

    func testAMarkedLoginThatIsTheLiveOneGivesWayToIt() throws {
        try reopenTheFolderOfA(
            holding: create("live", access: hours(5)),
            stored: credential(
                access: "earlier",
                expiresAt: hours(1),
                refresh: "r-live"
            )
        )

        try go(through: .signingIn)

        XCTAssertEqual(getToken(in: slotOfA), "live")
    }

    func testAPutOnLoginIsUnusedForNoHatThatHoldsIt() throws {
        for canBeSaved in [true, false] {
            let renewed = create("renewed", access: hours(5))
            try reopenTheFolderOfA(holding: create("old", access: hours(1)), stored: renewed)
            let ofB = keychain.contents[Slot.parked(b.id)]
            defer { keychain.contents[Slot.parked(b.id)] = ofB }
            keychain.contents[Slot.parked(b.id)] = renewed
            setMinted(renewed, under: b)
            XCTAssertEqual(getMark(of: a), getMark(of: b))
            let index = home.appendingPathComponent("accounts.json")
            try FileManager.default.setAttributes([.posixPermissions: canBeSaved ? 0o700 : 0o500], ofItemAtPath: home.path)
            let result = Result { try putOnA() }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)

            if canBeSaved {
                XCTAssertTrue(try result.get())
                XCTAssertFalse(try String(contentsOf: index, encoding: .utf8).contains("mintedLogin"))
            } else {
                XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is WornButNotSaved, "\($0)") }
            }
            XCTAssertEqual(
                getToken(in: slot),
                "renewed",
                "the switch went on"
            )
            XCTAssertNil(getMark(of: a))
            XCTAssertNil(getMark(of: b))
            setMinted(renewed, under: a)
            XCTAssertNil(getMark(of: a), "a poll that lands after the switch marks nothing")

            keychain.contents[slot] = create("by-claude", access: hours(3))
            try go(through: .signingIn)
            XCTAssertEqual(getToken(in: slotOfA), "by-claude")
        }
    }

    func testALoginThatWasSentForARenewalIsNoLongerUnused() throws {
        for answer in [Renewal.needsLogin, .failed("http 500")] {
            for isLanded in [false, true] {
                try reopenTheFolderOfA(
                    holding: create("old", access: hours(1)),
                    stored: create(
                        "stored",
                        access: hours(-1),
                        renewal: hours(100)
                    )
                )
                _ = AutoSwitchWatch.fetched([(a.id, false)], world: createPollWorld { _ in answer })
                if isLanded {
                    store.noteAuthObservation(refused: [], accepted: [])
                    _ = renewals.takeNews()
                    restart()
                }

                try go(through: .signingIn)

                XCTAssertEqual(
                    getToken(in: slotOfA),
                    "old",
                    "\(answer), landed: \(isLanded)"
                )
            }
        }
    }

    func testARefusalOfTheWornLoginLeavesTheMark() throws {
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("renewed", access: hours(5))
        )

        store.noteAuthObservation(refused: [a.id], accepted: [])

        try go(through: .signingIn)
        XCTAssertEqual(getToken(in: slotOfA), "renewed")
    }

    func testAnotherLoginInTheSlotHasNoMark() throws {
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("renewed", access: hours(5))
        )
        keychain.contents[slotOfA] = create("somebody-else-wrote", access: hours(8))

        try go(through: .signingIn)

        XCTAssertEqual(getToken(in: slotOfA), "old")
        XCTAssertNil(getMark(of: a), "the mark goes with the login it stood for")
    }

    func testAMarkNeedsTheTokenInTheSlotAndNoOtherAccount() throws {
        let stored = create("renewed", access: hours(5))
        for (token, account, isMarked) in [
            ("r-renewed", nil, true),
            ("r-renewed", a.email, true),
            ("r-other", nil, false),
            ("r-renewed", b.email, false),
        ] as [(String, String?, Bool)] {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: stored,
                isMinted: false
            )

            store.setRenewed([a.id: createRenewed(
                "renewed",
                refresh: token,
                account: account
            )])

            XCTAssertEqual(
                getMark(of: a) != nil,
                isMarked,
                "\(token), \(account ?? "-")"
            )
        }
    }

    func testAnEditMadeFromAnEarlierCopyBringsNoMarkBack() throws {
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("renewed", access: hours(5))
        )
        var edited = try XCTUnwrap(store.claudeHats.first { $0.id == a.id })
        _ = try putOnA()
        edited.name = "Renamed"

        try store.update(edited)

        XCTAssertEqual(store.claudeHats.first { $0.id == a.id }?.name, "Renamed")
        XCTAssertNil(getMark(of: a))
    }

    func testALoginFoundToBeAnothersLosesItsMark() throws {
        let c = try store.add(email: "c@b.com", browser: nil)
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("renewed", access: hours(5))
        )
        var world = createPollWorld { _ in .failed("not asked") }
        world.memory.hats = store.claudeHats
        let ofC = says(c)
        world.profile = { _ in ofC }
        _ = AutoSwitchWatch.fetched([(a.id, false)], world: world)

        try go(through: .signingIn)
        XCTAssertEqual(
            getToken(in: slotOfA),
            "old",
            "the poll asked whose it is"
        )

        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("renewed", access: hours(5))
        )
        keychain.contents[Slot.parked(c.id)] = create("renewed", access: hours(5))
        owners.value = ["renewed": ofC]
        names.mutate { $0[slot] = b.email }
        XCTAssertThrowsError(try putOnA()) {
            guard case SwitchError.storedLoginIsAnothers = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertNil(getMark(of: a), "the switch asked whose it is")
    }

    private func createRenewed(
        _ access: String,
        refresh: String,
        account: String? = nil
    ) -> RenewedLogin {
        RenewedLogin(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: startedAt.addingTimeInterval(8 * 3600),
            refreshExpiresAt: nil,
            scopes: [],
            account: account
        )
    }

    private func hold(_ login: RenewedLogin, sentWith token: String) {
        renewals.hold(
            HeldLogin(login: login, sentWith: token),
            waiting: [slotOfA],
            unwritten: [slotOfA],
            isStored: false
        )
    }

    func testAnAnswerThatIsNotStoredYetGoesIntoTheSlotItself() throws {
        owners.value = ["old": says(a)]
        for door in Door.allCases {
            var live = try XCTUnwrap(
                JSONSerialization.jsonObject(with: create("old", access: hours(1))) as? [String: Any]
            )
            live["mcpOAuth"] = ["server": ["accessToken": "s"]]
            try reopenTheFolderOfA(
                holding: JSONSerialization.data(withJSONObject: live),
                stored: create("sent", access: hours(-1)),
                isMinted: false
            )
            hold(createRenewed("minted", refresh: "r-minted"), sentWith: "r-sent")

            try go(through: door)

            XCTAssertEqual(
                getRefreshToken(in: slotOfA),
                "r-minted",
                "\(door): not the token that was sent"
            )
            XCTAssertEqual(
                renewals.findUnwrittenSlots(),
                [],
                "\(door)"
            )
            XCTAssertEqual(
                getMark(of: a) == nil,
                door.changesTheLiveSlot,
                "\(door)"
            )
            _ = renewals.setReleased(slotOfA)
            guard !door.changesTheLiveSlot else { continue }
            let kept = CredentialPayload(raw: try XCTUnwrap(keychain.contents[slotOfA]))
            XCTAssertEqual(
                kept.mcpKeys,
                ["server"],
                "\(door)"
            )
        }
    }

    func testAnAnswerTheKeychainRefusesStopsTheDoorAndIsNotLost() throws {
        for door in Door.allCases where !door.changesTheLiveSlot {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("sent", access: hours(-1)),
                isMinted: false
            )
            hold(createRenewed("minted", refresh: "r-minted"), sentWith: "r-sent")
            keychain.writeFailures = [slotOfA]

            XCTAssertThrowsError(try go(through: door), "\(door)")

            keychain.writeFailures = []
            XCTAssertEqual(
                getToken(in: slot),
                "old",
                "\(door)"
            )
            XCTAssertEqual(
                getToken(in: slotOfA),
                "sent",
                "\(door)"
            )
            XCTAssertEqual(
                renewals.findUnwrittenSlots(),
                [slotOfA],
                "\(door): the answer waits in memory"
            )
            _ = renewals.setReleased(slotOfA)
        }
    }

    func testAnAnswerThatWentLiveOrNamesAnotherAccountDoesNotStay() throws {
        for (account, isPutOn) in [(b.email, false), ("stranger@b.com", false), (nil, true)] as [(String?, Bool)] {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("sent", access: hours(-1)),
                isMinted: false
            )
            hold(createRenewed(
                "minted",
                refresh: "r-minted",
                account: account
            ), sentWith: "r-sent")
            if isPutOn { store.forgetMinted(create("minted", access: hours(8))) }

            try go(through: .signingIn)

            XCTAssertEqual(
                getToken(in: slotOfA),
                "old",
                account ?? "put on under another hat"
            )
            _ = renewals.setReleased(slotOfA)
        }
    }

    func testALiveLoginThatMovesDuringTheCheckIsNotLost() throws {
        owners.value = ["old": says(a)]
        for door in Door.allCases {
            for isMinted in [true, false] {
                var moment = 0
                var wasReached = true
                while wasReached {
                    moment += 1
                    wasReached = false
                    try reopenTheFolderOfA(
                        holding: create("old", access: hours(1)),
                        stored: create("stored", access: hours(5)),
                        isMinted: isMinted
                    )
                    let moved = create("by-claude", access: hours(8))
                    var reads = 0
                    keychain.whenRead = { [unowned self] service in
                        guard service == slotOfA else { return }
                        reads += 1
                        guard reads == moment, keychain.writes.isEmpty else { return }
                        wasReached = true
                        keychain.contents[slot] = moved
                    }

                    let result = Result { try go(through: door) }
                    keychain.whenRead = { _ in }

                    guard wasReached, case .failure(let error) = result else { continue }
                    guard case SwitchError.liveChangedDuringTheCheck = error else {
                        XCTFail("\(door), read \(moment): \(error)")
                        continue
                    }
                    XCTAssertEqual(
                        keychain.contents[slot],
                        moved,
                        "\(door), read \(moment)"
                    )
                    XCTAssertTrue(keychain.writes.isEmpty, "\(door), read \(moment)")
                }
                XCTAssertGreaterThan(
                    moment,
                    2,
                    "\(door)"
                )
            }
        }
    }

    func testANameThatChangesDuringAQuestionStopsTheDoor() throws {
        let c = try store.add(email: "c@b.com", browser: nil)
        for (asked, doors) in [
            ("old", Door.allCases.filter { $0 != .capturing }),
            ("shared", [Door.switching]),
        ] {
            for door in doors {
                try reopenTheFolderOfA(
                    holding: create("old", access: hours(1)),
                    stored: create("renewed", access: hours(5))
                )
                let shared = create("shared", access: hours(5))
                keychain.contents[Slot.parked(b.id)] = shared
                keychain.contents[Slot.parked(c.id)] = shared
                let (saysA, saysB) = (says(a), says(b))
                store.fetchingTokenIdentity = { [names, slot] token in
                    if token == asked, Thread.isMainThread { names.mutate { $0[slot] = "somebody@b.com" } }

                    return token == "old" ? saysA : saysB
                }

                XCTAssertThrowsError(try go(through: door), "\(asked), \(door)") {
                    guard case SwitchError.liveChangedDuringTheCheck = $0 else {
                        return XCTFail("\(asked), \(door): \($0)")
                    }
                }

                XCTAssertTrue(keychain.writes.isEmpty, "\(asked), \(door)")
            }
        }
    }

    func testAnAnswerWhoseTokenAPollIsRenewingStopsTheDoor() throws {
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("sent", access: hours(-1)),
            isMinted: false
        )
        hold(createRenewed("minted", refresh: "r-minted"), sentWith: "r-sent")
        XCTAssertTrue(renewals.hasClaimed("r-minted"))

        XCTAssertThrowsError(try go(through: .signingIn)) { XCTAssertTrue($0 is LoginBeingRenewed, "\($0)") }

        XCTAssertTrue(keychain.writes.isEmpty)
        renewals.endTheClaim(of: "r-minted")
        _ = renewals.setReleased(slotOfA)
    }

    func testAnAnswerAPollHasJustStoredStaysBeforeItsLanding() throws {
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("sent", access: hours(-1)),
            isMinted: false
        )
        hold(createRenewed("minted", refresh: "r-minted"), sentWith: "r-sent")
        _ = AutoSwitchWatch.fetched([(a.id, false)], world: createPollWorld { _ in .failed("not asked") })
        XCTAssertEqual(getToken(in: slotOfA), "minted")

        try go(through: .signingIn)

        XCTAssertEqual(getToken(in: slotOfA), "minted")
    }

    func testAMintedLoginOfAnotherAccountDoesNotStay() throws {
        let c = try store.add(email: "c@b.com", browser: nil)
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create(
                "sent",
                access: hours(-1),
                renewal: hours(100)
            )
        )
        let minted = createRenewed("minted", refresh: "r-minted")
        var world = createPollWorld { _ in .renewed(minted) }
        world.memory.hats = store.claudeHats
        let ofC = says(c)
        world.profile = { _ in ofC }
        _ = AutoSwitchWatch.fetched([(a.id, false)], world: world)
        XCTAssertEqual(getToken(in: slotOfA), "minted")

        try go(through: .signingIn)

        XCTAssertEqual(getToken(in: slotOfA), "old")
    }
}
