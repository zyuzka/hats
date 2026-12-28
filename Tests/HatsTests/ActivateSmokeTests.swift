import XCTest
@testable import Hats

final class ActivateSmokeTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private var stateFile = URL(fileURLWithPath: "/")

    private let outgoingEmail = "smoke-out-\(UUID().uuidString.prefix(8))@b.com"
    private let incomingEmail = "smoke-in-\(UUID().uuidString.prefix(8))@b.com"
    private let outgoing = credential(
        access: "out-1",
        expiresAt: 1_700_000_000_000,
        refresh: "out-r"
    )
    private let incoming = credential(
        access: "in-1",
        expiresAt: 1_800_000_000_000,
        refresh: "in-r"
    )

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty,
                      "activate writes accounts.json through StateDirectory, which reads "
                          + "HATS_STATE_HOME from the process environment rather than through any "
                          + "seam — without it this test would rewrite the developer's own hats and "
                          + "move their active one")
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("hats-smoke-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        stateFile = home.appendingPathComponent(".claude.json")
        try JSONSerialization
            .data(withJSONObject: [
                "oauthAccount": ["emailAddress": outgoingEmail],
                "userID": "user-outgoing",
                "cachedUsageUtilization": 42,
            ])
            .write(to: stateFile)
    }

    override func tearDownWithError() throws {
        CLIState.forgetTheCLIConfiguration()
        if home.path != "/" { try? FileManager.default.removeItem(at: home) }
    }

    private func identity(of email: String, userID: String) -> CLIIdentity {
        CLIIdentity(oauthAccount: ["emailAddress": .string(email)], userID: userID)
    }

    private func readBack() throws -> [String: Any] {
        let data = try Data(contentsOf: stateFile)

        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testTheWholeSwitchRunsWithNoSubprocessAndNoRealKeychain() throws {
        let liveSlot = CLIState.credentialService(environment: [:])
        let keychain = FakeKeychain([liveSlot: outgoing])
        let system = FakeSystem(home: home.path)
        system.status = loggedIn(as: outgoingEmail)
        let store = AccountStore(osAccount: "activate-smoke-test",
                                 keychain: keychain.world(),
                                 system: system.world(),
                                 fetchingTokenIdentity: OfflineProfile.fetch)

        let leaving = try store.add(email: outgoingEmail, browser: nil)
        let arriving = try store.add(email: incomingEmail, browser: nil)
        keychain.contents[Slot.parked(arriving.id)] = incoming
        store.noteStored(arriving.id,
                         payload: CredentialPayload(raw: incoming),
                         identity: identity(of: incomingEmail, userID: "user-incoming"))

        XCTAssertTrue(try store.hasSwitched(to: arriving.id, over: nil, meters: .unavailable, targetMeters: .unavailable),
                      "a switch that ran reports a change, which is what the hand-wear line counts")

        XCTAssertEqual(keychain.contents[liveSlot], incoming,
                       "the live slot carries the hat that was put on")
        XCTAssertEqual(keychain.contents[Slot.parked(leaving.id)], outgoing,
                       "and the hat that came off is parked under its own id rather than lost")
        XCTAssertEqual(store.activeID, arriving.id)

        let written = try readBack()
        XCTAssertEqual((written["oauthAccount"] as? [String: Any])?["emailAddress"] as? String,
                       incomingEmail,
                       "the account file names the new owner, which is what the CLI reads")
        XCTAssertEqual(written["userID"] as? String, "user-incoming")
        XCTAssertNil(written["cachedUsageUtilization"],
                     "an account-scoped cache left behind belongs to the hat that came off")

        system.status = loggedIn(as: incomingEmail)
        keychain.contents[Slot.parked(arriving.id)] = incoming
        XCTAssertFalse(try store.hasSwitched(to: arriving.id, over: nil, meters: .unavailable, targetMeters: .unavailable),
                       "the hat already in the live slot is not a change")
    }

    func testTheSwitchAsksEveryOutsideSystemThroughItsSeam() throws {
        let liveSlot = CLIState.credentialService(environment: [:])
        let keychain = FakeKeychain([liveSlot: outgoing])
        let system = FakeSystem(home: home.path)
        system.status = loggedIn(as: outgoingEmail)
        system.table = { arguments in
            arguments.contains("pid=,comm=")
                ? "111 /usr/local/bin/claude\n"
                : "111 01:00 claude\n"
        }
        system.trusts = { _ in true }
        system.environmentOf = { _ in .read([:]) }
        let store = AccountStore(osAccount: "activate-smoke-seams",
                                 keychain: keychain.world(),
                                 system: system.world(),
                                 fetchingTokenIdentity: OfflineProfile.fetch)

        let leaving = try store.add(email: outgoingEmail, browser: nil)
        let arriving = try store.add(email: incomingEmail, browser: nil)
        keychain.contents[Slot.parked(arriving.id)] = incoming
        store.noteStored(arriving.id,
                         payload: CredentialPayload(raw: incoming),
                         identity: identity(of: incomingEmail, userID: "user-incoming"))

        XCTAssertTrue(try store.hasSwitched(
            to: arriving.id,
            insteadOf: leaving.id,
            meters: .unavailable,
            targetMeters: .unavailable
        ))

        XCTAssertEqual(system.processTables.count, 2,
                       "the process table is read twice per sweep — once for executables, once for "
                           + "commands — and both went through the seam rather than to /bin/ps")
        XCTAssertEqual(system.budgets, [ProcessTable.budget, ProcessTable.budget],
                       "at the writer's budget, which is the half CLIStateLocationTests holds in "
                           + "the source text and this one holds in the call")
        XCTAssertEqual(system.trustAsked, [111],
                       "the session's signature was checked before its environment was believed — "
                           + "wired to the real SecCodeCheckValidity this is a live-system call")
        XCTAssertEqual(system.environmentsRead, [111, 111],
                       "and its environment was read twice, once to route the session and once to "
                           + "resolve the configuration; wired for real that is sysctl against "
                           + "somebody else's process")
        XCTAssertEqual(system.keysWanted,
                       [[ShellEnvironment.baseURLName], CLIState.configKeys],
                       "each read asks for the keys its own question needs, and the seam carries "
                           + "them rather than dropping them on the floor")
        XCTAssertGreaterThan(system.statusAsked, 0,
                             "who is logged in was asked of the seam, not of a claude subprocess")
        XCTAssertEqual(keychain.writes.map(\.service), [Slot.parked(leaving.id), liveSlot],
                       "two writes, in this order: park the outgoing login, then put the incoming "
                           + "one live. Every one of them reached the double instead of "
                           + "/usr/bin/security")
        XCTAssertTrue(keychain.reads.contains(liveSlot),
                      "and the live slot was read back after being written")
    }

    func testASwitchWhoseListIsNotSavedStillSaysTheHatChanged() throws {
        let liveSlot = CLIState.credentialService(environment: [:])
        let keychain = FakeKeychain([liveSlot: outgoing])
        let system = FakeSystem(home: home.path)
        system.status = loggedIn(as: outgoingEmail)
        let store = AccountStore(osAccount: "activate-smoke-unsaved",
                                 keychain: keychain.world(),
                                 system: system.world(),
                                 fetchingTokenIdentity: OfflineProfile.fetch)
        _ = try store.add(email: outgoingEmail, browser: nil)
        let arriving = try store.add(email: incomingEmail, browser: nil)
        keychain.contents[Slot.parked(arriving.id)] = incoming
        store.noteStored(arriving.id,
                         payload: CredentialPayload(raw: incoming),
                         identity: identity(of: incomingEmail, userID: "user-incoming"))
        let folder = StateDirectory.url.path
        let permissions = try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions]
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: permissions ?? 0o700], ofItemAtPath: folder) }

        XCTAssertThrowsError(try store.hasSwitched(to: arriving.id, over: nil, meters: .unavailable, targetMeters: .unavailable)) {
            XCTAssertTrue(HandWear.hasChanged(after: $0), "\($0)")
        }
        XCTAssertEqual(keychain.contents[liveSlot], incoming, "the hat did change")
        XCTAssertFalse(HandWear.hasChanged(after: SwitchError.notCaptured("x")))
    }

    func testASwitchExpectingAnotherLiveLoginChangesNothing() throws {
        let liveSlot = CLIState.credentialService(environment: [:])
        let keychain = FakeKeychain([liveSlot: outgoing])
        let system = FakeSystem(home: home.path)
        system.status = loggedIn(as: outgoingEmail)
        let store = AccountStore(osAccount: "activate-smoke-moved",
                                 keychain: keychain.world(),
                                 system: system.world(),
                                 fetchingTokenIdentity: OfflineProfile.fetch)
        _ = try store.add(email: outgoingEmail, browser: nil)
        let arriving = try store.add(email: incomingEmail, browser: nil)
        keychain.contents[Slot.parked(arriving.id)] = incoming
        store.noteStored(arriving.id,
                         payload: CredentialPayload(raw: incoming),
                         identity: identity(of: incomingEmail, userID: "user-incoming"))

        XCTAssertThrowsError(try store.hasSwitched(
            to: arriving.id,
            over: "someone-else@example.com",
            meters: .unavailable,
            targetMeters: .unavailable
        )) {
            guard case SwitchError.liveMoved = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(keychain.contents[liveSlot], outgoing, "the login that moved in stays live")

        XCTAssertTrue(try store.hasSwitched(
            to: arriving.id,
            over: outgoingEmail,
            meters: .unavailable,
            targetMeters: .unavailable
        ), "the login asked about is still live, so the switch goes on")
    }

    func testAnAutomaticSwitchLeavesALoginMadeSinceItsDecision() throws {
        let liveSlot = CLIState.credentialService(environment: [:])
        let keychain = FakeKeychain([liveSlot: outgoing])
        let system = FakeSystem(home: home.path)
        system.status = loggedIn(as: outgoingEmail)
        let store = AccountStore(
            osAccount: "activate-smoke-auto",
            keychain: keychain.world(),
            system: system.world(),
            index: home.appendingPathComponent("accounts.json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        let decidedOn = try store.add(email: "decided-on@example.com", browser: nil)
        let live = try store.add(email: outgoingEmail, browser: nil)
        let arriving = try store.add(email: incomingEmail, browser: nil)
        let stored = [
            live,
            arriving,
        ]
        for hat in stored {
            keychain.contents[Slot.parked(hat.id)] = incoming
            store.noteStored(
                hat.id,
                payload: CredentialPayload(raw: incoming),
                identity: identity(of: hat.email, userID: hat.id)
            )
        }

        XCTAssertThrowsError(try store.hasSwitched(
            to: arriving.id,
            insteadOf: decidedOn.id,
            meters: .unavailable,
            targetMeters: .unavailable
        )) {
            guard case SwitchError.liveMoved = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(keychain.contents[liveSlot], outgoing)

        XCTAssertFalse(try store.hasSwitched(
            to: live.id,
            insteadOf: decidedOn.id,
            meters: .unavailable,
            targetMeters: .unavailable
        ), "the person already signed in to the target, so Hats switched nothing")
        XCTAssertEqual(keychain.contents[liveSlot], outgoing)
    }

    func testAfterALoginMadeByHandTheOfferToSwitchBackIsGoneAndNoUsageIsAskedAtOnce() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/AppDelegate+AutoSwitch.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "private func noteTheLoginMoved(")).upperBound
        let end = try XCTUnwrap(source.range(of: "\n    }\n", range: start..<source.endIndex)).lowerBound
        let body = source[start..<end]

        XCTAssertTrue(body.contains("settings.autoSwitchRecord = nil\n        saveSettings()"))
        XCTAssertTrue(body.contains("syncWithTheCurrentConfiguration(reportingErrors: false)"))
        XCTAssertFalse(body.contains("usage.poll"), "the keychain may still hold the earlier login")
        XCTAssertEqual(source.components(separatedBy: "noteTheLoginMoved(record)").count, 3, "both outcomes end there")
    }
}
