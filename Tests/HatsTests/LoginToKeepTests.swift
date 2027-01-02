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

    private func getMarks(of hat: Account) -> [String] {
        store.claudeHats.first { $0.id == hat.id }?.exchangedLogins ?? []
    }

    private func getMark(_ refreshToken: String) -> String { CredentialPayload.getRenewalMark(of: refreshToken) }

    private func forgetTheRecord() throws {
        let index = home.appendingPathComponent("accounts.json")
        let text = try String(contentsOf: index, encoding: .utf8)
        try text.replacingOccurrences(
            of: #""exchangedLogins"\s*:\s*\[[^\]]*\]\s*,?"#,
            with: "",
            options: .regularExpression
        )
            .write(
                to: index,
                atomically: true,
                encoding: .utf8
            )
        _ = renewals.takeExchanged()
        restart()
        XCTAssertEqual(getMarks(of: a), [])
    }

    private func reopenTheFolderOfA(
        holding live: Data,
        stored: Data,
        isExchanged: Bool = true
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
        try forgetTheRecord()
        if isExchanged { store.noteExchanged([a.id: [try XCTUnwrap(CredentialPayload(raw: live).renewalMark)]]) }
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

    func testALoginThatArrivesWhileTheStoredOneIsPreparedIsNotOverwritten() throws {
        var old = try XCTUnwrap(
            JSONSerialization.jsonObject(with: create("old", access: hours(1))) as? [String: Any]
        )
        old["mcpOAuth"] = ["server": ["accessToken": "s"]]
        try reopenTheFolderOfA(
            holding: try JSONSerialization.data(withJSONObject: old),
            stored: create("renewed", access: hours(5))
        )
        let newer = create("newer", access: hours(6))
        keychain.whenWritten = { [unowned self] in
            if $0 == slotOfA { keychain.contents[slot] = newer }
        }

        XCTAssertThrowsError(try putOnA()) {
            guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\($0)") }
        }

        XCTAssertEqual(keychain.contents[slot], newer)
        XCTAssertTrue(keychain.writes.contains { $0.service == slotOfA }, "it got that far")
    }

    func testARenewalStopsTheStoredLoginFromBeingPutOnUntilItsEnd() throws {
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: create("old", access: hours(1))) as? [String: Any]
        )
        object["mcpOAuth"] = ["server": ["accessToken": "s"]]
        let old = try JSONSerialization.data(withJSONObject: object)
        let renewed = create("renewed", access: hours(5))
        try reopenTheFolderOfA(holding: old, stored: renewed)
        store.renewalWaitLimit = 0.2
        let lock = home.appendingPathComponent("alt").appendingPathComponent(ClaudeRefreshLock.folderName)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)

        XCTAssertThrowsError(try putOnA()) {
            guard case SwitchError.claudeCodeIsRenewing = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(keychain.writes.map(\.service), [])
        XCTAssertEqual(keychain.contents[slotOfA], renewed)
        XCTAssertEqual(keychain.contents[slot], old)

        try FileManager.default.removeItem(at: lock)
        XCTAssertTrue(try putOnA())
        XCTAssertEqual(getToken(in: slot), "renewed")
    }

    private func createLargeOldLogin() throws -> Data {
        var old = try XCTUnwrap(
            JSONSerialization.jsonObject(with: create("old", access: hours(1))) as? [String: Any]
        )
        old["mcpOAuth"] = ["server": ["accessToken": String(repeating: "L", count: 4100)]]

        return try JSONSerialization.data(withJSONObject: old)
    }

    func testAStoredLoginThatIsTooLargeWithTheServicesOfTheLiveOneChangesNothing() throws {
        let (old, renewed) = (try createLargeOldLogin(), create("renewed", access: hours(5)))
        try reopenTheFolderOfA(holding: old, stored: renewed)

        XCTAssertThrowsError(try putOnA()) { XCTAssertTrue($0 is HatLoginTooLarge, "\($0)") }

        XCTAssertTrue(keychain.writes.isEmpty, "\(keychain.writes.map(\.service))")
        XCTAssertEqual(keychain.contents[slot], old)
        XCTAssertEqual(keychain.contents[slotOfA], renewed)
    }

    func testAPreviousLoginWhoseNewerCopyWasKeptIsNamedWithItsHat() throws {
        try reopenTheFolderOfA(holding: try createLargeOldLogin(), stored: create("renewed", access: hours(5)))
        keychain.limitsTheLiveWrite = true
        let stateFile = home.appendingPathComponent("alt/.claude.json")
        keychain.whenWritten = { [unowned self] in
            if $0 == slot { try? Data("not json".utf8).write(to: stateFile) }
        }

        XCTAssertThrowsError(try go(through: .switching)) {
            XCTAssertEqual(($0 as? PreviousLoginTooLarge)?.owner, a.display, "\($0)")
        }

        XCTAssertEqual(getToken(in: slotOfA), "renewed")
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

    func testTheLiveLoginThatAPollIsRenewingFromTheSlotStopsTheDoor() throws {
        owners.value = ["old": says(a)]
        for door in Door.allCases {
            let old = create("old", access: hours(1))
            try reopenTheFolderOfA(
                holding: old,
                stored: old,
                isExchanged: false
            )
            XCTAssertTrue(renewals.hasClaimed("r-old"))
            defer { renewals.endTheClaim(of: "r-old") }

            XCTAssertThrowsError(try go(through: door), "\(door)") {
                XCTAssertTrue($0 is LoginBeingRenewed, "\(door): \($0)")
            }

            XCTAssertTrue(keychain.writes.isEmpty, "\(door)")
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
                    isExchanged: isKept
                )
                try JSONSerialization.data(withJSONObject: [
                    "oauthAccount": ["emailAddress": a.email, "accountUuid": "number-of-the-person"],
                    "userID": "user-of-the-folder",
                ])
                    .write(to: home.appendingPathComponent("alt/.claude.json"))
                store.noteStored(
                    a.id,
                    payload: CredentialPayload(raw: create("renewed", access: hours(5))),
                    identity: CLIIdentity(
                        oauthAccount: ["emailAddress": .string(a.email), "accountUuid": .string("number-of-the-person")],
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
                XCTAssertEqual(
                    hat.authRefusedAt != nil,
                    isKept || door == .signingIn,
                    "\(door): only a capture of the live login answers the refusal"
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

    func testALiveLoginHatsNeverExchangedIsStored() throws {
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
                        isExchanged: false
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

    func testAnAnswerTheKeychainRefusesStopsTheDoorAndIsNotLost() throws {
        for door in Door.allCases where !door.changesTheLiveSlot {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("sent", access: hours(-1)),
                isExchanged: false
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

    func testALiveLoginThatMovesDuringTheCheckIsNotLost() throws {
        owners.value = ["old": says(a)]
        for door in Door.allCases {
            for isExchanged in [true, false] {
                var moment = 0
                var wasReached = true
                while wasReached {
                    moment += 1
                    wasReached = false
                    try reopenTheFolderOfA(
                        holding: create("old", access: hours(1)),
                        stored: create("stored", access: hours(5)),
                        isExchanged: isExchanged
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
                let stateFile = home.appendingPathComponent("alt/.claude.json")
                store.fetchingTokenIdentity = { [names, slot] token in
                    if token == asked, Thread.isMainThread {
                        names.mutate { $0[slot] = "somebody@b.com" }
                        try? JSONSerialization.data(withJSONObject: ["oauthAccount": ["emailAddress": "somebody@b.com"]])
                            .write(to: stateFile)
                    }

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
            stored: create("sent", access: hours(-1))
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
            stored: create("sent", access: hours(-1))
        )
        hold(createRenewed("minted", refresh: "r-minted"), sentWith: "r-sent")
        _ = AutoSwitchWatch.fetched([(a.id, false)], world: createPollWorld { _ in .failed("not asked") })
        XCTAssertEqual(getToken(in: slotOfA), "minted")

        try go(through: .signingIn)

        XCTAssertEqual(getToken(in: slotOfA), "minted")
    }

    func testAnAnswerThatIsNotStoredYetGoesIntoTheSlotItself() throws {
        for name in ["old", "sent"] {
            for door in Door.allCases {
                owners.value = [name: says(a)]
                try reopenTheFolderOfA(
                    holding: createWithAService(name, access: hours(1)),
                    stored: create("sent", access: hours(-1))
                )
                hold(createRenewed("minted", refresh: "r-minted"), sentWith: "r-sent")

                try go(through: door)

                XCTAssertEqual(
                    getRefreshToken(in: slotOfA),
                    "r-minted",
                    "\(name), \(door): not the token that was sent"
                )
                XCTAssertEqual(
                    renewals.findUnwrittenSlots(),
                    [],
                    "\(name), \(door)"
                )
                _ = renewals.setReleased(slotOfA)
                let kept = CredentialPayload(raw: try XCTUnwrap(keychain.contents[slotOfA]))
                XCTAssertEqual(
                    kept.mcpKeys,
                    ["server"],
                    "\(name), \(door)"
                )
                guard door.changesTheLiveSlot else { continue }
                XCTAssertEqual(
                    getRefreshToken(in: slot),
                    "r-minted",
                    "\(name), \(door)"
                )
            }
        }
    }

    func testAnAnswerForAnotherAccountDoesNotStay() throws {
        for account in [b.email, "stranger@b.com"] {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("sent", access: hours(-1))
            )
            hold(createRenewed(
                "minted",
                refresh: "r-minted",
                account: account
            ), sentWith: "r-sent")

            try go(through: .signingIn)

            XCTAssertEqual(
                getToken(in: slotOfA),
                "old",
                account
            )
            _ = renewals.setReleased(slotOfA)
        }
    }

    private func createWithAService(_ name: String, access: Double) throws -> Data {
        var login = try XCTUnwrap(
            JSONSerialization.jsonObject(with: create(name, access: access)) as? [String: Any]
        )
        login["mcpOAuth"] = ["server": ["accessToken": "s"]]

        return try JSONSerialization.data(withJSONObject: login)
    }

    private func setThePoll(renewing answer: @escaping (String) -> Renewal) {
        let sessions = running.value
        running.value = []
        forgetTheSessions()
        _ = AutoSwitchWatch.fetched([(a.id, false)], world: createPollWorld(renewing: answer))
        running.value = sessions
        forgetTheSessions()
    }

    private var goodUsage: UsageFetch {
        .reading(UsageReading(
            session: UsageWindow(
                used: 10,
                limit: 100,
                resetsAt: nil
            ),
            weekly: nil
        ))
    }

    private func notePoll(of worn: Account, answering answer: UsageFetch) {
        var world = createPollWorld { _ in .failed("not asked") }
        world.usage = { _ in answer }
        let batch = AutoSwitchWatch.fetched([(worn.id, true)], world: world)
        store.noteAuthObservation(refused: batch.refused, accepted: Set(batch.readings.keys))
    }

    func testAWornHatThatWasRefusedStaysBlockedAfterItIsTakenOff() throws {
        for door in [Door.switching, .signingIn] {
            for stored in ["dead", "ancestor"] {
                let name = "\(door), \(stored)"
                try reopenTheFolderOfA(
                    holding: create("dead", access: hours(5)),
                    stored: create(stored, access: hours(1)),
                    isExchanged: false
                )
                notePoll(of: a, answering: .refused(401))

                try go(through: door)

                XCTAssertEqual(
                    getToken(in: slotOfA),
                    "dead",
                    name
                )
                let hat = try XCTUnwrap(store.claudeHats.first { $0.id == a.id })
                XCTAssertEqual(
                    hat.blocker(),
                    .loginRefused,
                    name
                )
                let rows = store.claudeHats.map {
                    HatRowState(
                        hat: $0,
                        isWearing: false,
                        usage: nil,
                        usageTrouble: nil,
                        now: Date()
                    )
                }
                XCTAssertEqual(
                    AutoSwitchEngine.eligible(in: rows),
                    [b.id],
                    name
                )
                notePoll(of: a, answering: goodUsage)
            }
        }
    }

    func testAnExchangeWhosePollHasNotLandedIsRecordedAtTheQuit() throws {
        try reopenTheFolderOfA(
            holding: create("live", access: hours(5)),
            stored: create(
                "old",
                access: hours(-1),
                renewal: hours(100)
            ),
            isExchanged: false
        )
        let minted = createRenewed("minted", refresh: "r-minted")
        setThePoll { _ in .renewed(minted) }

        store.takeTheRenewalNews()

        XCTAssertTrue(renewals.takeExchanged().isEmpty)
        restart()
        XCTAssertEqual(getMarks(of: a), [getMark("r-old")])
    }

    private enum StoredLogin: CaseIterable {
        case healthy
        case ended
        case revoked
        case heldAndNotWritten
    }

    private enum SignIn: CaseIterable {
        case button
        case terminal
    }

    private func setAFreshSignIn(over standing: StoredLogin) throws {
        let isOver = standing == .ended || standing == .heldAndNotWritten
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create(
                "renewed",
                access: hours(isOver ? -5 : 5),
                renewal: hours(standing == .ended ? -1 : 100)
            )
        )
        if standing == .revoked { store.noteAuthObservation(refused: [a.id], accepted: []) }
        if standing == .heldAndNotWritten {
            hold(createRenewed("minted", refresh: "r-minted"), sentWith: "r-renewed")
        }
        keychain.contents[slot] = create("fresh", access: hours(8))
        owners.value = ["fresh": says(a)]
    }

    func testAFreshSignInIsNeverReplacedByAStoredLogin() throws {
        for standing in StoredLogin.allCases {
            for door in Door.allCases {
                try setAFreshSignIn(over: standing)

                try go(through: door)

                XCTAssertEqual(
                    getToken(in: slotOfA),
                    "fresh",
                    "\(standing), \(door)"
                )
                if ![.capturing, .alreadyLive].contains(door) { notePoll(of: a, answering: goodUsage) }
                XCTAssertNil(store.claudeHats.first { $0.id == a.id }?.authRefusedAt, "\(standing), \(door)")
                if door != .switching {
                    XCTAssertEqual(
                        getToken(in: slot),
                        "fresh",
                        "\(standing), \(door)"
                    )
                }
                setThePoll { _ in .failed("not asked") }
                XCTAssertEqual(
                    getToken(in: slotOfA),
                    "fresh",
                    "\(standing), \(door): the held answer comes too late"
                )
                _ = renewals.setReleased(slotOfA)
            }
        }
    }

    func testAFreshSignInIsThereAfterASwitchAwayAndBack() throws {
        for standing in StoredLogin.allCases {
            for signIn in SignIn.allCases {
                let name = "\(standing), \(signIn)"
                try setAFreshSignIn(over: standing)
                if signIn == .button {
                    try store.reconcileWithLiveLogin(
                        observing: .account(a.email),
                        claiming: .confirmedByWatch(
                            email: a.email,
                            credential: try XCTUnwrap(keychain.contents[slot])
                        )
                    )
                }

                try go(through: .switching)
                XCTAssertEqual(
                    getToken(in: slot),
                    "stored-b@b.com",
                    name
                )
                names.mutate { $0[slot] = b.email }
                owners.mutate { $0["stored-b@b.com"] = says(b) }
                XCTAssertTrue(try putOnA(), name)

                XCTAssertEqual(
                    getToken(in: slot),
                    "fresh",
                    name
                )
                notePoll(of: a, answering: goodUsage)
                let hat = try XCTUnwrap(store.claudeHats.first { $0.id == a.id })
                XCTAssertNil(hat.authRefusedAt, name)
                XCTAssertNil(hat.blocker(at: startedAt), name)
                _ = renewals.setReleased(slotOfA)
            }
        }
    }

    func testAFolderReopenedAfterRenewalsGivesWayToTheStoredLogin() throws {
        owners.value = ["old": says(a)]
        for count in [1, 3] {
            for isRestarted in [false, true] {
                for door in Door.allCases {
                    let name = "\(count), restarted: \(isRestarted), \(door)"
                    try reopenTheFolderOfA(
                        holding: create("old", access: hours(1)),
                        stored: create(
                            "old",
                            access: hours(-1),
                            renewal: hours(100)
                        ),
                        isExchanged: false
                    )
                    for number in 1 ... count {
                        setThePoll { [startedAt] _ in
                            .renewed(RenewedLogin(
                                accessToken: "minted-\(number)",
                                refreshToken: "r-minted-\(number)",
                                expiresAt: startedAt.addingTimeInterval(number == count ? 8 * 3600 : -60),
                                refreshExpiresAt: startedAt.addingTimeInterval(100 * 3600),
                                scopes: [],
                                account: nil
                            ))
                        }
                    }
                    XCTAssertEqual(
                        getToken(in: slotOfA),
                        "minted-\(count)",
                        name
                    )
                    if isRestarted {
                        store.noteAuthObservation(refused: [], accepted: [])
                        XCTAssertTrue(renewals.takeExchanged().isEmpty, name)
                        restart()
                        XCTAssertEqual(
                            getMarks(of: a),
                            (["r-old"] + (1 ..< count).map { "r-minted-\($0)" }).map(getMark),
                            name
                        )
                    }

                    try go(through: door)

                    XCTAssertEqual(
                        getToken(in: slotOfA),
                        "minted-\(count)",
                        name
                    )
                    guard door.changesTheLiveSlot else { continue }
                    XCTAssertEqual(
                        getToken(in: slot),
                        "minted-\(count)",
                        name
                    )
                }
            }
        }
    }

    func testARenewalThatEndsBetweenTwoReadsOfTheDoorIsSeen() throws {
        owners.value = ["old": says(a)]
        for door in Door.allCases {
            var moment = 0
            var wasReached = true
            var renewed = 0
            while wasReached {
                moment += 1
                wasReached = false
                let name = "\(door), read \(moment)"
                try reopenTheFolderOfA(
                    holding: create("old", access: hours(1)),
                    stored: create(
                        "old",
                        access: hours(-1),
                        renewal: hours(100)
                    ),
                    isExchanged: false
                )
                var isSpent = false
                var reads = 0
                keychain.whenRead = { [unowned self] service in
                    guard service == slotOfA, keychain.writes.isEmpty else { return }
                    reads += 1
                    guard reads == moment else { return }
                    wasReached = true
                    setThePoll { [startedAt] _ in
                        isSpent = true

                        return .renewed(RenewedLogin(
                            accessToken: "minted",
                            refreshToken: "r-minted",
                            expiresAt: startedAt.addingTimeInterval(8 * 3600),
                            refreshExpiresAt: nil,
                            scopes: [],
                            account: nil
                        ))
                    }
                }

                let result = Result { try go(through: door) }
                keychain.whenRead = { _ in }

                guard isSpent else { continue }
                renewed += 1
                XCTAssertEqual(
                    getToken(in: slotOfA),
                    "minted",
                    "\(name), \(result)"
                )
            }
            XCTAssertGreaterThan(
                renewed,
                0,
                "\(door)"
            )
        }
    }

    func testAnExchangeWithoutANewRefreshTokenRecordsNothing() throws {
        let same = createRenewed("by-the-server", refresh: "r-sent")
        for (name, answer) in [
            ("refused", .needsLogin),
            ("timed out", .failed("timed out")),
            ("the same refresh token", .renewed(same)),
        ] as [(String, Renewal)] {
            try reopenTheFolderOfA(
                holding: create("live", access: hours(8)),
                stored: create(
                    "sent",
                    access: hours(-1),
                    renewal: hours(100)
                ),
                isExchanged: false
            )
            var sent: [String] = []
            setThePoll {
                sent.append($0)

                return answer
            }
            XCTAssertEqual(
                sent,
                ["r-sent"],
                name
            )
            store.noteAuthObservation(refused: [], accepted: [])
            XCTAssertEqual(
                getMarks(of: a),
                [],
                name
            )

            keychain.contents[slot] = credential(
                access: "by-claude",
                expiresAt: hours(8),
                refresh: "r-sent"
            )
            keychain.contents[slotOfA] = create("stored", access: hours(5))
            try go(through: .signingIn)
            XCTAssertEqual(
                getToken(in: slotOfA),
                "by-claude",
                name
            )
        }
    }

    func testASpentLoginStaysLiveWhenNothingElseIsStored() throws {
        let earlier = credential(
            access: "earlier",
            expiresAt: hours(1),
            refresh: "r-old"
        )
        for stored in [nil, earlier] {
            for door in [Door.switching, .signingIn, .capturing] {
                try reopenTheFolderOfA(holding: create("old", access: hours(5)), stored: earlier)
                keychain.contents[slotOfA] = stored

                try go(through: door)

                XCTAssertEqual(
                    getToken(in: slotOfA),
                    "old",
                    "\(door), stored: \(stored != nil)"
                )
            }
        }
    }

    func testTheRecordIsOnlyAddedTo() throws {
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("renewed", access: hours(5)),
            isExchanged: false
        )
        var edited = try XCTUnwrap(store.claudeHats.first { $0.id == a.id })
        store.noteExchanged([a.id: ["0"], "no-such-hat": ["x"]])
        edited.name = "Renamed"

        try store.update(edited)

        XCTAssertEqual(store.claudeHats.first { $0.id == a.id }?.name, "Renamed")
        XCTAssertEqual(getMarks(of: a), ["0"])
        try go(through: .switching)
        names.mutate { $0[slot] = b.email }
        XCTAssertTrue(try putOnA())
        XCTAssertEqual(
            getMarks(of: a),
            ["0"],
            "a switch takes nothing out"
        )

        for number in 1 ... 204 { store.noteExchanged([a.id: ["\(number)"]]) }
        store.noteExchanged([a.id: ["100"]])
        restart()
        XCTAssertEqual(getMarks(of: a), ((5 ... 204).filter { $0 != 100 } + [100]).map(String.init))
        XCTAssertEqual(getMarks(of: b), [])
    }

    func testTheRecordHoldsInMemoryWhenItCannotBeSaved() throws {
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("renewed", access: hours(5)),
            isExchanged: false
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: home.path)
        store.noteExchanged([a.id: [getMark("r-old")]])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)

        try go(through: .signingIn)

        XCTAssertEqual(getToken(in: slotOfA), "renewed")
    }

    func testALoginExchangedUnderAnotherHatIsSpentToo() throws {
        try reopenTheFolderOfA(
            holding: create("old", access: hours(1)),
            stored: create("renewed", access: hours(5)),
            isExchanged: false
        )
        store.noteExchanged([b.id: [getMark("r-old")]])

        try go(through: .signingIn)

        XCTAssertEqual(getToken(in: slotOfA), "renewed")
    }

    func testAForeignWriteToTheStoredSlotStopsTheDoor() throws {
        owners.value = ["old": says(a)]
        for door in Door.allCases {
            for isExchanged in [true, false] where isExchanged || !door.changesTheLiveSlot {
                var moment = 0
                var stops = 0
                var lostAt: [Int] = []
                var wasReached = true
                while wasReached {
                    moment += 1
                    wasReached = false
                    let name = "\(door), exchanged: \(isExchanged), read \(moment)"
                    try reopenTheFolderOfA(
                        holding: createWithAService("old", access: hours(1)),
                        stored: create("stored", access: hours(5)),
                        isExchanged: isExchanged
                    )
                    let foreign = create("foreign", access: hours(8))
                    var reads = 0
                    keychain.whenRead = { [unowned self] service in
                        guard service == slotOfA, keychain.writes.isEmpty else { return }
                        reads += 1
                        guard reads == moment else { return }
                        wasReached = true
                        keychain.contents[slotOfA] = foreign
                    }

                    let result = Result { try go(through: door) }
                    keychain.whenRead = { _ in }

                    guard wasReached else { continue }
                    if case .failure = result {
                        stops += 1
                        XCTAssertEqual(
                            keychain.contents[slotOfA],
                            foreign,
                            name
                        )
                        XCTAssertTrue(keychain.writes.isEmpty, name)
                    } else if isExchanged, getToken(in: slotOfA) != "foreign" {
                        lostAt.append(moment)
                    }
                }
                XCTAssertTrue(
                    lostAt.allSatisfy { $0 == moment - 1 },
                    "\(door): only a write after the last check is not seen, \(lostAt) of \(moment - 1)"
                )
                XCTAssertGreaterThan(
                    stops,
                    0,
                    "\(door), exchanged: \(isExchanged)"
                )
            }
        }
    }
}
