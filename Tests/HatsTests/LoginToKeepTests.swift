import XCTest
@testable import Hats

final class LoginToKeepTests: ShownLoginCase {
    private enum Door: CaseIterable {
        case switching
        case signingIn
        case capturing
    }

    private var slot = ""
    private var slotOfA: String { Slot.parked(a.id) }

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
        store.fetchingTokenIdentity = { [owners] in owners.value[$0] ?? .unreachable }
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
        }
    }

    private func getToken(in slot: String) -> String? {
        keychain.contents[slot].flatMap { CredentialPayload(raw: $0).accessToken }
    }

    func testSwitchingBackToAHatThatIsLiveWithAnOldLoginKeepsTheRenewedOne() throws {
        for isNamedByTheServer in [false, true] {
            owners.value = isNamedByTheServer ? ["old": says(a), "renewed": says(a)] : [:]
            try reopenTheFolderOfA(
                holding: create("old", access: 1_800_000_000_000),
                stored: create("renewed", access: 1_900_000_000_000)
            )

            XCTAssertFalse(try store.hasSwitched(
                to: a.id,
                over: nil,
                meters: .unavailable,
                targetMeters: .unavailable
            ), "already live")

            XCTAssertEqual(
                getToken(in: slotOfA),
                "renewed",
                "named by the server: \(isNamedByTheServer)"
            )
            XCTAssertEqual(getToken(in: slot), "old")
            XCTAssertEqual(
                store.claudeHats.first { $0.id == a.id }?.accessExpiresAt,
                Date(timeIntervalSince1970: 1_900_000_000),
                "the dates are those of the login in the slot"
            )
        }
    }

    func testALiveLoginThatMovesDuringTheQuestionIsNotOverwritten() throws {
        for door in Door.allCases {
            try reopenTheFolderOfA(
                holding: create("old", access: 1_800_000_000_000),
                stored: create("renewed", access: 1_900_000_000_000)
            )
            let moved = create("by-claude", access: 1_950_000_000_000)
            store.fetchingTokenIdentity = { [keychain, slot] token in
                if token == "renewed", Thread.isMainThread { keychain.contents[slot] = moved }

                return .unreachable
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
                holding: create("old", access: 1_800_000_000_000),
                stored: create("renewed", access: 1_900_000_000_000)
            )
            let moved = create("by-a-poll", access: 1_950_000_000_000)
            store.fetchingTokenIdentity = { [keychain, slotOfA] token in
                if token == "renewed", Thread.isMainThread { keychain.contents[slotOfA] = moved }

                return .refused(401)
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
        for door in Door.allCases {
            let stored = create("renewed", access: 1_900_000_000_000)
            try reopenTheFolderOfA(holding: create("old", access: 1_800_000_000_000), stored: stored)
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
        let renewed = create("renewed", access: 1_900_000_000_000)
        for (answer, expected) in [
            (says(a), "renewed"),
            (says(c), "old"),
            (.unreachable, "old"),
        ] {
            owners.value = ["renewed": answer]
            try reopenTheFolderOfA(holding: create("old", access: 1_800_000_000_000), stored: renewed)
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
        let ended = 1_600_000_000_000.0
        let later = 1_700_000_000_000.0
        let good = 1_900_000_000_000.0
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
            (.refused(403), "old"),
            (.errored(500), "renewed"),
            (.unreadable, "renewed"),
        ] {
            owners.value = ["renewed": answer]
            try reopenTheFolderOfA(
                holding: create("old", access: 1_800_000_000_000),
                stored: create("renewed", access: 1_900_000_000_000)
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
        for door in Door.allCases {
            let old = create("old", access: 1_800_000_000_000)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
            object["mcpOAuth"] = ["server": ["accessToken": "of-the-server"]]
            try reopenTheFolderOfA(
                holding: JSONSerialization.data(withJSONObject: object),
                stored: create("renewed", access: 1_900_000_000_000)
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
}
