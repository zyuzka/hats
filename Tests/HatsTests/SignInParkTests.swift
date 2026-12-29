import XCTest
@testable import Hats

final class SignInParkTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")

    private let wornEmail = "signin-worn-\(UUID().uuidString.prefix(8))@b.com"
    private let targetEmail = "signin-target-\(UUID().uuidString.prefix(8))@b.com"
    private let liveLogin = credential(
        access: "live-new",
        expiresAt: 1_800_000_000_000,
        refresh: "live-r"
    )
    private let staleCopy = credential(
        access: "parked-old",
        expiresAt: 1_700_000_000_000,
        refresh: "parked-r"
    )

    override func setUpWithError() throws {
        let override = ProcessInfo.processInfo.environment[StateDirectory.overrideName] ?? ""
        try XCTSkipIf(override.isEmpty,
                      "the store writes accounts.json through StateDirectory, which reads "
                          + "HATS_STATE_HOME from the process environment")
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("hats-signin-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try JSONSerialization
            .data(withJSONObject: [
                "oauthAccount": ["emailAddress": wornEmail],
                "userID": "user-worn",
            ])
            .write(to: home.appendingPathComponent(".claude.json"))
    }

    override func tearDownWithError() throws {
        CLIState.forgetTheCLIConfiguration()
        if home.path != "/" { try? FileManager.default.removeItem(at: home) }
    }

    private func world(status: CLI.Status?, live: Data?) -> (AccountStore, FakeKeychain, String) {
        let liveSlot = CLIState.credentialService(environment: [:])
        var contents: [String: Data] = [:]
        if let live { contents[liveSlot] = live }
        let keychain = FakeKeychain(contents)
        let system = FakeSystem(home: home.path)
        system.status = status
        system.copyForSignIn = { _ in ClaudeCopy(path: "/nonexistent/claude", file: "/nonexistent/claude", version: [2, 1], choice: 1) }
        let store = AccountStore(osAccount: "signin-park-test",
                                 keychain: keychain.world(),
                                 system: system.world(),
                                 fetchingTokenIdentity: OfflineProfile.fetch)

        return (store, keychain, liveSlot)
    }

    func testSigningIntoAnotherHatParksTheLoginThatIsAboutToBeOverwritten() throws {
        let (store, keychain, liveSlot) = world(status: loggedIn(as: wornEmail), live: liveLogin)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: nil)
        keychain.contents[Slot.parked(worn.id)] = staleCopy

        try store.parkTheLiveLoginBeforeSigningIn(target)

        XCTAssertEqual(keychain.contents[Slot.parked(worn.id)], liveLogin,
                       "Claude Code had replaced the worn hat's login since it was parked, and "
                           + "the sign-in overwrites the live slot. Without this the hat kept the "
                           + "old copy and the server refused it one second later — measured "
                           + "twice on 2026-10-14, 10:47:23 and 10:49:29")
        XCTAssertEqual(keychain.contents[liveSlot], liveLogin, "the live slot is left alone")
        XCTAssertNil(keychain.contents[Slot.parked(target.id)])
    }

    func testSigningIntoTheWornHatAgainParksNothing() throws {
        let (store, keychain, _) = world(status: loggedIn(as: wornEmail), live: liveLogin)
        let worn = try store.add(email: wornEmail, browser: nil)
        keychain.contents[Slot.parked(worn.id)] = staleCopy

        try store.parkTheLiveLoginBeforeSigningIn(worn)

        XCTAssertTrue(keychain.writes.isEmpty, "the new login replaces this one through capture")
    }

    func testAnEmptyLiveSlotParksNothing() throws {
        let (store, keychain, _) = world(status: nil, live: nil)
        let target = try store.add(email: targetEmail, browser: nil)

        try store.parkTheLiveLoginBeforeSigningIn(target)

        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testALiveLoginWhoseOwnerCannotBeReadLetsTheSignInGoAndKeepsNothing() throws {
        let (store, keychain, liveSlot) = world(status: nil, live: liveLogin)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: nil)
        keychain.contents[Slot.parked(worn.id)] = staleCopy

        XCTAssertNoThrow(try store.parkTheLiveLoginBeforeSigningIn(target),
                         "refusing would leave no way to sign in from the app while the CLI cannot "
                             + "answer; losing the live copy costs one more sign-in. Decided 2026-10-15")
        XCTAssertTrue(keychain.writes.isEmpty, "with no owner there is no slot it could safely go to")
        XCTAssertEqual(keychain.contents[liveSlot], liveLogin)
    }

    func testALiveSlotThatCannotBeReadLetsTheSignInGo() throws {
        let (store, keychain, liveSlot) = world(status: loggedIn(as: wornEmail), live: liveLogin)
        _ = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: nil)
        keychain.readFailures = [liveSlot]

        XCTAssertNoThrow(try store.parkTheLiveLoginBeforeSigningIn(target),
                         "LoginFlow.begin reads the same slot through liveSlotNow and goes on, and the "
                             + "park step answers the same way")
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testALiveSlotTheCLICallsLoggedOutParksNothingAndLetsTheSignInGo() throws {
        let loggedOut = CLI.Status(loggedIn: false, email: nil, orgName: nil, subscriptionType: nil, authMethod: nil)
        let (store, keychain, _) = world(status: loggedOut, live: liveLogin)
        let target = try store.add(email: targetEmail, browser: nil)

        XCTAssertNoThrow(try store.parkTheLiveLoginBeforeSigningIn(target),
                         "Claude Code itself says nobody is logged in, so the slot holds no login to keep")
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testALiveSlotOfTheSessionsConfigurationIsParkedUnderTheOwnerItsStatusNames() throws {
        let otherDir = home.appendingPathComponent("other-config").path
        let sessionsSlot = CLIState.credentialService(environment: [CLIState.configDirVariable: otherDir])
        let keychain = FakeKeychain([sessionsSlot: liveLogin])
        let system = FakeSystem(home: home.path)
        system.askStatusUsing = { [wornEmail] in
            loggedIn(as: $0.credentialService == sessionsSlot ? wornEmail : "own-folder@b.com")
        }
        system.table = { arguments in
            arguments.contains("pid=,comm=")
                ? "111 /usr/local/bin/claude\n"
                : "111 01:00 claude\n"
        }
        system.trusts = { _ in true }
        system.environmentOf = { _ in .read([CLIState.configDirVariable: otherDir]) }
        let store = AccountStore(
            osAccount: "signin-park-test",
            keychain: keychain.world(),
            system: system.world(),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: nil)
        keychain.contents[Slot.parked(worn.id)] = staleCopy

        XCTAssertNoThrow(try store.parkTheLiveLoginBeforeSigningIn(target))

        XCTAssertEqual(keychain.contents[Slot.parked(worn.id)], liveLogin,
                       "claude auth status is asked with the settings that chose the slot, so the owner it "
                           + "names owns the token, and the sign-in is about to overwrite that very slot")
    }

    func testAParkThatCannotBeWrittenStopsTheSignInAndLeavesTheOldCopy() throws {
        let (store, keychain, _) = world(status: loggedIn(as: wornEmail), live: liveLogin)
        let worn = try store.add(email: wornEmail, browser: nil)
        let target = try store.add(email: targetEmail, browser: nil)
        keychain.contents[Slot.parked(worn.id)] = staleCopy
        keychain.writeFailures = [Slot.parked(worn.id)]

        XCTAssertThrowsError(try store.parkTheLiveLoginBeforeSigningIn(target),
                             "going ahead would overwrite the only copy of the newest login; the person "
                                 + "sees the keychain error and can retry")
        XCTAssertEqual(keychain.contents[Slot.parked(worn.id)], staleCopy)
    }

    func testALiveLoginThatIsNoHatIsLeftWhereItIs() throws {
        let (store, keychain, _) = world(status: loggedIn(as: "stranger@b.com"), live: liveLogin)
        let target = try store.add(email: targetEmail, browser: nil)

        XCTAssertNoThrow(try store.parkTheLiveLoginBeforeSigningIn(target),
                         "a login nobody added as a hat has no slot to go to, and refusing the "
                             + "sign-in over it would lock the person out of adding one")
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testACancelledSignInLeavesTheDeadHatBlockedBeforeAnyPoll() throws {
        let (store, _, _) = world(status: loggedIn(as: wornEmail), live: liveLogin)
        let worn = try store.add(email: wornEmail, browser: nil)
        let dead = try store.add(email: targetEmail, browser: .firefox)
        for hat in [worn, dead] {
            store.noteStored(
                hat.id,
                payload: CredentialPayload(raw: credential(access: "a", expiresAt: nil)),
                identity: CLIIdentity(oauthAccount: [:], userID: hat.id)
            )
        }
        store.noteAuthObservation(refused: [dead.id], accepted: [], at: Date().addingTimeInterval(-60))

        _ = try store.beginLogin(dead.id)

        let spent = UsageReading(session: UsageWindow(used: 97, limit: 100, resetsAt: nil), weekly: nil)
        let rows = store.accounts.filter { [worn.id, dead.id].contains($0.id) }.map {
            HatRowState(
                hat: $0,
                isWearing: $0.id == worn.id,
                usage: $0.id == worn.id ? spent : nil,
                usageTrouble: nil
            )
        }
        let outcome = CodexAutoSwitch.outcome(policy: AutoSwitchPolicy(isOn: true), rows: rows, keychain: .answering, handWorn: nil, at: Date())
        XCTAssertEqual(rows.last?.blocker, "login refused — needs logging in again")
        XCTAssertNil(outcome.wearsHat)
    }

    private func getBodyOfBeginLogin() throws -> String {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/Hats/AccountStore.swift"),
            encoding: .utf8
        )
        let start = try XCTUnwrap(source.range(of: "func beginLogin(")).upperBound
        let rest = source[start...]

        return String(rest[..<(try XCTUnwrap(rest.range(of: "\n    }")).upperBound)])
    }

    func testBeginningASignInIsNotRecordedAsALogin() throws {
        XCTAssertFalse(try getBodyOfBeginLogin().contains("lastLoginAt"),
                       "a login is known only once its credential is captured; the behaviour is tested above, "
                           + "where the claude executable is present")
    }

    func testStartingASignInParksTheLiveLoginFirst() throws {
        let body = try getBodyOfBeginLogin()

        XCTAssertTrue(body.contains("parkTheLiveLoginBeforeSigningIn"),
                      "beginLogin needs the claude executable, which CI does not have, so the call "
                          + "is held here in the source and the behaviour in the tests above")
    }
}
