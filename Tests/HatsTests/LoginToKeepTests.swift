import XCTest
@testable import Hats

final class LoginToKeepTests: ShownLoginCase {
    private enum Door: CaseIterable {
        case switching
        case signingIn
        case capturing
        case repairingTheName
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

    private func reopenTheFolderOfA(holding live: Data, stored: Data) throws {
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
        keychain.writes = []
        questions = []
        store.fetchingTokenIdentity = { [unowned self] token in
            if Thread.isMainThread { questions.append(token) }

            return owners.value[token] ?? .unreachable
        }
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

    func testSwitchingBackToAHatThatIsLiveWithAnOldLoginKeepsTheRenewedOne() throws {
        for isNamedByTheServer in [false, true] {
            owners.value = isNamedByTheServer ? ["old": says(a), "renewed": says(a)] : [:]
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("renewed", access: hours(5))
            )

            XCTAssertTrue(try putOnA(), "the old login was live, and the renewed one is put on")

            XCTAssertEqual(
                getToken(in: slotOfA),
                "renewed",
                "named by the server: \(isNamedByTheServer)"
            )
            XCTAssertEqual(getToken(in: slot), "renewed")
            XCTAssertEqual(
                questions.first,
                "old",
                "the live login was asked about first"
            )
            XCTAssertEqual(
                store.claudeHats.first { $0.id == a.id }?.accessExpiresAt?.timeIntervalSince1970 ?? 0,
                hours(5) / 1000,
                accuracy: 1,
                "the dates are those of the login in the slot"
            )
            XCTAssertNotNil(store.claudeHats.first { $0.id == a.id }?.lastActivatedAt)
        }
    }

    func testALiveLoginThatMovesDuringTheQuestionIsNotOverwritten() throws {
        for door in Door.allCases {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("renewed", access: hours(5))
            )
            let moved = create("by-claude", access: hours(8))
            let saysA = says(a)
            store.fetchingTokenIdentity = { [keychain, slot] token in
                if token == "renewed", Thread.isMainThread { keychain.contents[slot] = moved }

                return token == "old" ? saysA : .unreachable
            }

            XCTAssertThrowsError(try go(through: door), "\(door)") {
                guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\(door): \($0)") }
            }

            XCTAssertEqual(
                keychain.contents[slot],
                moved,
                "\(door)"
            )
            XCTAssertTrue(keychain.writes.isEmpty, "\(door)")
        }
    }

    func testAStoredLoginThatMovesDuringTheQuestionIsNotOverwritten() throws {
        for door in Door.allCases {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("renewed", access: hours(5))
            )
            let moved = create("by-a-poll", access: hours(8))
            let saysA = says(a)
            store.fetchingTokenIdentity = { [keychain, slotOfA] token in
                if token == "renewed", Thread.isMainThread { keychain.contents[slotOfA] = moved }

                return token == "old" ? saysA : .refused(401)
            }

            XCTAssertThrowsError(try go(through: door), "\(door)")

            XCTAssertEqual(
                keychain.contents[slotOfA],
                moved,
                "\(door)"
            )
            XCTAssertTrue(keychain.writes.isEmpty, "\(door)")
        }
    }

    func testAStoredSlotThatCannotBeReadIsNotAnEmptyOne() throws {
        for door in Door.allCases where door != .repairingTheName {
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

    func testACopyInAnotherSlotProvesNothingWhenTheServerNamesTheHat() throws {
        let c = try store.add(email: "c@b.com", browser: nil)
        let renewed = create("renewed", access: hours(5))
        for (answer, expected) in [
            (says(a), "renewed"),
            (says(c), "old"),
            (.unreachable, "old"),
        ] {
            owners.value = ["renewed": answer]
            try reopenTheFolderOfA(holding: create("old", access: hours(1)), stored: renewed)
            keychain.contents[Slot.parked(c.id)] = renewed

            try go(through: .signingIn)

            XCTAssertEqual(
                getToken(in: slotOfA),
                expected,
                "\(answer)"
            )
            XCTAssertEqual(
                keychain.contents[Slot.parked(c.id)],
                renewed,
                "the copy stays"
            )
        }
    }

    func testALoginThatCanStillBeRenewedWins() throws {
        let ended = hours(-5)
        let later = hours(-1)
        let good = hours(100)
        for (live, stored, expected) in [
            (create(
                "live",
                access: ended,
                renewal: good
            ), create("stored", access: later, renewal: ended), "live"),
            (create(
                "live",
                access: later,
                renewal: ended
            ), create("stored", access: ended, renewal: good), "stored"),
            (create(
                "live",
                access: ended,
                renewal: good
            ), create("stored", access: later, renewal: good), "stored"),
            (create(
                "live",
                access: later,
                renewal: good
            ), create("stored", access: later, renewal: good), "live"),
        ] {
            try reopenTheFolderOfA(holding: live, stored: stored)

            try go(through: .signingIn)

            XCTAssertEqual(getToken(in: slotOfA), expected)
        }
    }

    func testARevokedStoredLoginDoesNotWin() throws {
        for (answer, expected) in [
            (ProfileFetch.refused(401), "old"),
            (.refused(403), "renewed"),
            (.errored(500), "renewed"),
            (.unreadable, "renewed"),
        ] {
            owners.value = ["renewed": answer]
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("renewed", access: hours(5))
            )

            try go(through: .signingIn)

            XCTAssertEqual(
                getToken(in: slotOfA),
                expected,
                "\(answer)"
            )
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

    func testAnAnswerThatNamesAnotherHatDoesNotWin() throws {
        for (account, expected) in [(b.email, "old"), (a.email, "stored")] {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("stored", access: hours(-1))
            )
            renewals.hold(
                HeldLogin(
                    login: RenewedLogin(
                        accessToken: "minted",
                        refreshToken: "r-minted",
                        expiresAt: startedAt.addingTimeInterval(8 * 3600),
                        refreshExpiresAt: nil,
                        scopes: [],
                        account: account
                    ),
                    sentWith: "r-stored"
                ),
                waiting: [slotOfA],
                unwritten: [slotOfA],
                isStored: false
            )

            try go(through: .signingIn)

            XCTAssertEqual(
                getToken(in: slotOfA),
                expected,
                "the server named \(account)"
            )
        }
    }

    func testARefusedLiveLoginReplacesNoStoredOneTheServerNames() throws {
        for (ofTheLive, ofTheStored, expected) in [
            (ProfileFetch.refused(401), says(a), "stored"),
            (.refused(401), .unreachable, "old"),
            (.refused(401), .errored(500), "old"),
            (.refused(401), .refused(401), "old"),
            (.refused(401), .refused(403), "old"),
            (.refused(401), says(b), "old"),
            (.refused(403), says(a), "old"),
            (.unreachable, says(a), "old"),
        ] {
            for door in Door.allCases where door != .repairingTheName {
                owners.value = [
                    "old": ofTheLive,
                    "stored": ofTheStored,
                ]
                try reopenTheFolderOfA(
                    holding: create("old", access: hours(5)),
                    stored: create("stored", access: hours(1))
                )

                try go(through: door)

                XCTAssertEqual(
                    getToken(in: slotOfA),
                    expected,
                    "\(door): \(ofTheLive), \(ofTheStored)"
                )
            }
        }
    }

    func testARefusedLiveLoginStaysWhenTheStoredOneHasEnded() throws {
        for code in [401, 403] {
            for door in Door.allCases where door != .repairingTheName {
                owners.value = [
                    "old": .refused(code),
                    "spent": says(a),
                ]
                try reopenTheFolderOfA(
                    holding: create("old", access: hours(5)),
                    stored: create(
                        "spent",
                        access: hours(-1),
                        renewal: hours(100)
                    )
                )

                try go(through: door)

                XCTAssertEqual(
                    getToken(in: slotOfA),
                    "old",
                    "\(door), \(code)"
                )
            }
            try reopenTheFolderOfA(
                holding: create("old", access: hours(5)),
                stored: create(
                    "spent",
                    access: hours(-1),
                    renewal: hours(100)
                )
            )

            XCTAssertFalse(try putOnA(), "already live")

            XCTAssertEqual(getToken(in: slot), "old")
            XCTAssertEqual(getToken(in: slotOfA), "old")
            XCTAssertFalse(keychain.writes.contains { $0.service == slot }, "the live slot is left alone")
        }
    }

    func testARefusedLiveLoginDoesNotGiveWayToAnEarlierCopyOfItself() throws {
        owners.value = [
            "old": .refused(401),
            "earlier": says(a),
        ]
        try reopenTheFolderOfA(
            holding: create("old", access: hours(5)),
            stored: credential(
                access: "earlier",
                expiresAt: hours(1),
                refresh: "r-old"
            )
        )

        try go(through: .signingIn)

        XCTAssertEqual(getToken(in: slotOfA), "old")
    }

    func testANameIsPutRightWithoutPuttingTheEndedLoginOn() throws {
        owners.value = ["old": .refused(401)]
        try reopenTheFolderOfA(
            holding: create("old", access: hours(5)),
            stored: credential(
                access: "spent",
                expiresAt: hours(-1),
                refresh: "r-old",
                refreshExpiresAt: hours(100)
            )
        )

        try go(through: .repairingTheName)

        XCTAssertEqual(
            getToken(in: slot),
            "old",
            "a refused login is known as that of A by its refresh token only"
        )
        XCTAssertEqual(getToken(in: slotOfA), "old")
    }

    func testAStoredLoginRefusedARenewalNeverWins() throws {
        for isRefusedARenewal in [false, true] {
            try reopenTheFolderOfA(
                holding: create(
                    "old",
                    access: hours(-5),
                    renewal: hours(100)
                ),
                stored: create(
                    "stored",
                    access: hours(-1),
                    renewal: hours(100)
                )
            )
            store.noteAuthObservation(refused: [a.id], accepted: [])
            if isRefusedARenewal {
                _ = AutoSwitchWatch.fetched([(a.id, false)], world: createPollWorld { _ in .needsLogin })
            }

            try go(through: .signingIn)

            XCTAssertEqual(
                getToken(in: slotOfA),
                isRefusedARenewal ? "old" : "stored",
                "a 401 of the worn login says nothing about the stored one"
            )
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
                    holding: create("old", access: hours(isKept ? 1 : 8)),
                    stored: create("renewed", access: hours(5))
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

    func testANameThatChangesDuringTheLastQuestionStopsTheDoor() throws {
        for door in Door.allCases {
            try reopenTheFolderOfA(
                holding: create("old", access: hours(1)),
                stored: create("renewed", access: hours(5))
            )
            let saysA = says(a)
            store.fetchingTokenIdentity = { [names, slot] token in
                guard token == "renewed" else { return saysA }
                if Thread.isMainThread { names.mutate { $0[slot] = "somebody@b.com" } }

                return saysA
            }

            XCTAssertThrowsError(try go(through: door), "\(door)") {
                guard case SwitchError.liveChangedDuringTheCheck = $0 else { return XCTFail("\(door): \($0)") }
            }

            XCTAssertTrue(keychain.writes.isEmpty, "\(door)")
        }
    }
}
