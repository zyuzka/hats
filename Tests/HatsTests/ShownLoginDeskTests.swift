import XCTest
@testable import Hats

final class ShownLoginDeskTests: ShownLoginCase {
    func testAfterASessionQuitTheTimerPollBooksNothingOnTheWrongHat() {
        setTwoFolders()
        running.value = [alt]
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        XCTAssertEqual(desk.shown.identity, .account(b.email))
        let watch = createWatch()
        defer { watch.stop() }
        desk.attach(to: watch)
        running.value = []
        forgetTheSessions()

        poll(watch)

        XCTAssertEqual(
            desk.shown.identity,
            .account(a.email),
            "the menu stayed closed"
        )
        XCTAssertEqual(watch.readings[a.id]?.session?.percent, 10)
        XCTAssertEqual(
            watch.readings[b.id]?.session?.percent,
            10,
            "read with the stored login of B"
        )
        XCTAssertEqual(watch.lastPoll?.liveSlot, own)
        XCTAssertEqual(
            tokens.value.filter { $0 == "live-a" }.count,
            2,
            "one poll is dropped and one is booked"
        )
    }

    func testAnotherLiveSlotAndTheLoginOfAnotherAccountAtOnceTakeOneRepeat() throws {
        for isTorn in [false, true] {
            setTwoFolders()
            owners.value = ["live-a": says(a), "live-b": says(b)]
            if isTorn { names.mutate { $0[own] = b.email } }
            running.value = [alt]
            forgetTheSessions()
            desk = createDesk()
            desk.syncWithTheCurrentConfiguration(reportingErrors: true)
            XCTAssertEqual(desk.shown.identity, .account(b.email))
            let watch = createWatch()
            defer { watch.stop() }
            desk.attach(to: watch)
            var polls = 0
            let makeWorld = watch.makeWorld
            watch.makeWorld = {
                polls += 1

                return makeWorld($0)
            }
            running.value = []
            forgetTheSessions()
            asked.value = []

            poll(watch)

            let worn = try XCTUnwrap(isTorn ? b : a)
            XCTAssertEqual(
                polls,
                isTorn ? 1 : 2,
                "one repeat for both reasons, and none when the sync finds the poll in the right folder"
            )
            XCTAssertEqual(
                asked.value,
                [own],
                "one sync, in the folder the poll read"
            )
            XCTAssertEqual(desk.shown.identity, .account(worn.email))
            XCTAssertEqual(
                watch.readings[worn.id]?.session?.percent,
                10,
                "the live login of the current folder"
            )
            XCTAssertEqual(watch.lastPoll?.liveSlot, own)
        }
    }

    func testARefusedSwitchIsMarkedThenDrawnThenPolled() throws {
        setTwoFolders()
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        let watch = createWatch()
        defer { watch.stop() }
        desk.attach(to: watch)
        poll(watch)
        var steps: [String] = []
        desk.redraw = { [unowned self] in
            steps.append(watch.troubles[b.id] == .anothersLogin("c@b.com") ? "marked redraw" : "redraw")
        }
        let flow = SwitchRefusalFlow(
            mark: { watch.setRefusal(of: $0, after: $1) },
            redraw: { [unowned self] in desk.readAgain() },
            poll: { steps.append("poll") }
        )

        let result = desk.getResultOfPuttingOn(
            b.id,
            reportingErrors: true,
            switching: { [unowned self] _ in throw SwitchError.storedLoginIsAnothers(b.email, owner: "c@b.com") },
            settling: { _ in steps.append("settled") },
            refusing: { [unowned self] error in flow.take(error, of: b.id) }
        )

        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(steps, ["settled", "marked redraw", "poll"])
        XCTAssertEqual(desk.shown.identity, .account(a.email))
    }

    func testAPollThatCannotSettleTheNameIsNotRepeatedAndLeavesTheWornHatAlone() {
        setTwoFolders()
        running.value = [alt]
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        let watch = createWatch()
        defer { watch.stop() }
        var changes = 0
        watch.getStanding = { _ in .elsewhere }
        watch.hasSyncedTheShownLogin = {
            changes += 1
            return true
        }

        poll(watch)

        XCTAssertEqual(
            changes,
            1,
            "a second miss does not start a third poll"
        )
        XCTAssertNil(watch.readings[b.id])
        XCTAssertNotNil(watch.readings[a.id], "the stored hats are booked as ever")
        XCTAssertNil(watch.lastPoll?.liveSlot)
        XCTAssertNil(watch.liveCredential)
    }

    func testAPollLandingLearnsTheNameTheFirstScanMissed() {
        setTwoFolders()
        running.value = nil
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        XCTAssertEqual(desk.shown, .unknown)
        let watch = createWatch()
        defer { watch.stop() }
        desk.attach(to: watch)

        poll(watch)
        XCTAssertEqual(desk.shown, .unknown)
        XCTAssertEqual(
            tokens.value.count,
            2,
            "a sync that learned nothing repeats no poll"
        )

        running.value = []
        RecentSessions.shared.forget()
        poll(watch)

        XCTAssertEqual(desk.shown.identity, .account(a.email))
        XCTAssertNotNil(watch.readings[a.id])
        XCTAssertTrue(tokens.value.contains("live-a"), "the poll ran again with the worn hat known")
    }

    private func putOn(_ hat: Account, losing outcome: @escaping () throws -> Bool) -> Result<Bool, Error> {
        desk.getResultOfPuttingOn(
            hat.id,
            reportingErrors: true,
            switching: { _ in
                let result = Result { try outcome() }
                running.value = nil
                return try result.get()
            },
            settling: { _ in },
            refusing: { _ in desk.readAgain() }
        )
    }

    func testAfterASwitchAFailedScanDoesNotBringTheOldNameBack() {
        for outcome: () throws -> Bool in [
            { true },
            { false },
            { throw WornButNotSaved(cause: SwitchError.identityUnknown) },
        ] {
            setTwoFolders()
            running.value = []
            desk = createDesk()
            desk.syncWithTheCurrentConfiguration(reportingErrors: false)
            XCTAssertEqual(desk.shown.identity, .account(a.email))
            desk.present = { _ in }

            _ = putOn(b, losing: outcome)

            XCTAssertEqual(desk.shown.identity, .account(b.email))
            XCTAssertEqual(desk.shown.getStanding(of: store.findConfigurationOfHats()), .same)
        }
    }

    func testAFailedSwitchKeepsTheName() {
        setTwoFolders()
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)

        _ = putOn(b) { throw SwitchError.nothingToCapture }

        XCTAssertEqual(desk.shown.identity, .account(a.email))
    }

    func testASwitchIsFollowedByASyncAfterItsOutcomeIsNoted() throws {
        setTwoFolders()
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        var steps: [String] = []
        desk.redraw = { steps.append("redraw") }
        asked.value = []

        for hasSwitched in [true, false] {
            let result = desk.getResultOfPuttingOn(
                b.id,
                reportingErrors: true,
                switching: { _ in hasSwitched },
                settling: { _ in steps.append("settled") },
                refusing: { XCTFail("nothing was refused: \($0)") }
            )
            XCTAssertEqual(try result.get(), hasSwitched)
        }

        XCTAssertEqual(steps, ["settled", "redraw", "settled", "redraw"])
        XCTAssertEqual(
            asked.value,
            [own, own],
            "claude is asked who is live after each switch"
        )
        XCTAssertEqual(
            desk.shown.identity,
            .account(a.email),
            "claude itself has the last word"
        )
    }

    private func createFlow() throws -> LoginFlow {
        try files.add("local", ClaudeCopyFiles.working("2.1.354", login: "exec cat"))
        let flow = LoginFlow(store: store, window: window)
        flow.journaling = { _, _ in }
        desk.attach(to: flow)

        return flow
    }

    func testACancelledSignInOfAClosedSessionLeavesTheShownHatAlone() throws {
        setTwoFolders()
        running.value = [alt]
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        let flow = try createFlow()
        try flow.begin(a.id, expecting: a.email)
        asked.value = []
        wait { self.asked.value.count >= 2 }

        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
        running.value = []
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        XCTAssertEqual(desk.shown.identity, .account(a.email))
        var syncs = 0
        desk.redraw = { syncs += 1 }
        wait { syncs >= 2 }

        XCTAssertEqual(
            desk.shown.identity,
            .account(a.email),
            "the watch went on reading the closed folder"
        )
        flow.generations.standDown(flow.generations.dutyHolder)
    }

    func testASignInOfAClosedSessionIsFollowedByTheCurrentHatWhileItsProcessRuns() throws {
        let session = ["CLAUDE_CONFIG_DIR": home.appendingPathComponent("alt").path]
        let slot = CLIState.credentialService(environment: session)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("alt"),
            withIntermediateDirectories: true
        )
        try Data("{}".utf8).write(to: home.appendingPathComponent("alt/.claude.json"))
        setLive(
            a,
            token: "live-a",
            in: own
        )
        setLive(
            a,
            token: "old-a",
            in: slot
        )
        running.value = [session]
        system.startedByHats = { $0 == 100 && self.window.isOpen }
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        let flow = try createFlow()
        var namesWhenSettled: [LiveIdentity] = []
        flow.signInSettled = { namesWhenSettled.append(self.desk.shown.identity) }

        try flow.begin(b.id, expecting: b.email)
        setLive(
            b,
            token: "new-b",
            in: slot
        )
        wait { !namesWhenSettled.isEmpty }

        XCTAssertTrue(flow.inFlight.isInFlight, "claude auth login still runs, and it is the only process left")
        XCTAssertEqual(namesWhenSettled, [.account(a.email)])
        XCTAssertEqual(
            keychain.contents[Slot.parked(b.id)].map { CredentialPayload(raw: $0).accessToken },
            "new-b",
            "the login itself is stored"
        )
        XCTAssertEqual(store.activeID, a.id)
        flow.generations.standDown(flow.generations.dutyHolder)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testASessionClosedWhileTheNameIsReadLeavesItsHatInactive() throws {
        let folder = home.appendingPathComponent("alt")
        let session = ["CLAUDE_CONFIG_DIR": folder.path]
        let slot = CLIState.credentialService(environment: session)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(".claude.json"))
        running.value = [session]
        let flow = try createFlow()
        var isSettled = false
        flow.signInSettled = { isSettled = true }
        try flow.begin(b.id, expecting: b.email)
        let answer = try XCTUnwrap(system.askStatusUsing)
        system.askStatusUsing = { [running] configuration in
            if Thread.isMainThread, configuration.credentialService == slot { running.value = [] }

            return answer(configuration)
        }

        setLive(
            b,
            token: "new-b",
            in: slot
        )
        wait { isSettled }

        XCTAssertEqual(running.value, [])
        XCTAssertNotEqual(
            store.activeID,
            b.id,
            "nobody uses that folder any more"
        )
        flow.generations.standDown(flow.generations.dutyHolder)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testASignInInTheCurrentFolderMakesItsHatActive() throws {
        setLive(
            a,
            token: "live-a",
            in: own
        )
        running.value = []
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        XCTAssertEqual(store.activeID, a.id)
        let flow = try createFlow()
        var isSettled = false
        flow.signInSettled = { isSettled = true }

        try flow.begin(b.id, expecting: b.email)
        setLive(
            b,
            token: "new-b",
            in: own
        )
        wait { isSettled }

        XCTAssertEqual(store.activeID, b.id)
        XCTAssertEqual(desk.shown.identity, .account(b.email))
        flow.generations.standDown(flow.generations.dutyHolder)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testASignInThatIsNotShownDoesNotMakeItsHatActive() throws {
        let session = ["CLAUDE_CONFIG_DIR": home.appendingPathComponent("alt").path]
        let slot = CLIState.credentialService(environment: session)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("alt"),
            withIntermediateDirectories: true
        )
        try Data("{}".utf8).write(to: home.appendingPathComponent("alt/.claude.json"))
        running.value = [session]
        let flow = try createFlow()
        var isSettled = false
        flow.signInSettled = { isSettled = true }

        try flow.begin(b.id, expecting: b.email)
        running.value = []
        forgetTheSessions()
        setLive(
            b,
            token: "new-b",
            in: slot
        )
        wait { isSettled }

        XCTAssertNotEqual(
            store.activeID,
            b.id,
            "nobody is logged in where Hats looks now"
        )
        XCTAssertNoThrow(try store.remove(b.id))
        flow.generations.standDown(flow.generations.dutyHolder)
        flow.cancelTheSignIn()
        wait { !self.window.isOpen }
    }

    func testAProcessHatsStartedIsNotASession() throws {
        running.value = [alt]
        system.startedByHats = { $0 == 100 }

        XCTAssertEqual(try store.findConfiguration().get().source, .ourOwn)

        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "/bin/sleep 5 & echo $!; wait"]
        let output = Pipe()
        child.standardOutput = output
        try child.run()
        defer { child.terminate() }
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let grandchild = try XCTUnwrap(Int32(line.trimmingCharacters(in: .whitespacesAndNewlines)))
        defer { kill(grandchild, SIGKILL) }

        XCTAssertTrue(ProcessParents.isDescendant(child.processIdentifier, of: getpid()))
        XCTAssertTrue(ProcessParents.isDescendant(grandchild, of: getpid()))
        XCTAssertFalse(ProcessParents.isDescendant(getppid(), of: getpid()))
        XCTAssertFalse(ProcessParents.isDescendant(getpid(), of: getpid()))
    }

    func testTheUsageFileNamesNoItemThatIsNotOfTheShownHat() {
        setTwoFolders()
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        let watch = createWatch()
        defer { watch.stop() }
        desk.attach(to: watch)
        poll(watch)
        var snapshot = HatsSnapshot()
        snapshot.rows = ClaudeDoors.claudeRows(store.accounts, live: a.email) {
            HatRowState(
                hat: $0,
                isWearing: $1,
                usage: nil,
                usageTrouble: nil
            )
        }
        let getService = {
            HatUsageRecord.create(
                from: snapshot,
                watch: watch,
                stages: []
            ).credentialService
        }
        XCTAssertEqual(getService(), own)

        running.value = [alt]
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)

        XCTAssertNil(getService(), "the plugin compares this item with that of its session")
    }

    private func setOldLoginOfA(expires: Double?) throws -> (old: Data, renewed: Data) {
        let folder = home.appendingPathComponent("alt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(".claude.json"))
        let session = ["CLAUDE_CONFIG_DIR": folder.path]
        let slot = CLIState.credentialService(environment: session)
        let old = credential(
            access: "old-a",
            expiresAt: expires,
            refresh: "R1"
        )
        let renewed = credential(
            access: "renewed-a",
            expiresAt: milliseconds(Date().addingTimeInterval(5 * 3600)),
            refresh: "R2"
        )
        keychain.contents[Slot.parked(a.id)] = renewed
        keychain.contents[slot] = old
        names.mutate { $0[slot] = a.email }
        running.value = [session]

        return (old, renewed)
    }

    func testAnOldLoginOfAnOpenedFolderDoesNotReplaceTheRenewedOne() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        var lines: [String] = []
        store.journaling = { operation, _ in lines.append(operation) }
        let (_, renewed) = try setOldLoginOfA(expires: milliseconds(Date().addingTimeInterval(3600)))

        _ = try store.beginLogin(b.id)
        XCTAssertEqual(
            keychain.contents[Slot.parked(a.id)],
            renewed,
            "R2 is the only login that still works"
        )
        XCTAssertTrue(lines.contains("park.storedKept"))

        XCTAssertTrue(try store.hasSwitched(
            to: b.id,
            insteadOf: a.id,
            meters: .unavailable,
            targetMeters: .unavailable
        ))
        XCTAssertEqual(keychain.contents[Slot.parked(a.id)], renewed)
    }

    func testAStoredLoginIsReplacedByALaterOneAndWhenItIsAnotherHats() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let (later, _) = try setOldLoginOfA(expires: milliseconds(Date().addingTimeInterval(8 * 3600)))
        _ = try store.beginLogin(b.id)
        XCTAssertEqual(keychain.contents[Slot.parked(a.id)], later)

        let (old, _) = try setOldLoginOfA(expires: milliseconds(Date().addingTimeInterval(3600)))
        keychain.contents[Slot.parked(a.id)] = keychain.contents[Slot.parked(b.id)]
        _ = try store.beginLogin(b.id)
        XCTAssertEqual(
            keychain.contents[Slot.parked(a.id)],
            old,
            "B's login under A is no login to keep"
        )
    }

    func testAStoredLoginThatAnthropicNamesAsAnothersIsReplaced() throws {
        try files.add("local", ClaudeCopyFiles.working("2.1.354"))
        let (old, _) = try setOldLoginOfA(expires: milliseconds(Date().addingTimeInterval(3600)))
        store.fetchingTokenIdentity = { token in
            guard token == "renewed-a" else { return .unreachable }

            return .identity(TokenIdentity(
                email: "stranger@b.com",
                accountUUID: "stranger",
                organizationUUID: nil,
                organizationName: nil
            ))
        }

        _ = try store.beginLogin(b.id)

        XCTAssertEqual(keychain.contents[Slot.parked(a.id)], old)
    }

    func testARenewalSkippedForASessionRaisesNoWait() {
        setTwoFolders()
        desk.syncWithTheCurrentConfiguration(reportingErrors: true)
        let expired = credential(
            access: "x",
            expiresAt: 1_000,
            refresh: "r-shared"
        )
        keychain.contents[Slot.parked(b.id)] = expired
        keychain.contents[other] = expired
        running.value = [[:], alt]
        let watch = createWatch()
        defer { watch.stop() }
        let renewals = Locked(0)
        let makeWorld = watch.makeWorld
        watch.makeWorld = { account in
            var world = makeWorld(account)
            world.renew = { _, _ in
                renewals.mutate { $0 += 1 }

                return .failed("asked")
            }

            return world
        }

        for _ in 1...2 { poll(watch) }
        XCTAssertEqual(renewals.value, 0)
        XCTAssertEqual(
            watch.backoff,
            RenewalBackoff(),
            "nothing was asked of the server"
        )

        running.value = [[:]]
        poll(watch)
        XCTAssertEqual(renewals.value, 1)
    }

    func testTheAppHandsTheShownLoginToTheDesk() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats")
        let delegate = try String(contentsOf: sources.appendingPathComponent("AppDelegate+Sync.swift"), encoding: .utf8)
        let main = try String(contentsOf: sources.appendingPathComponent("main.swift"), encoding: .utf8)

        XCTAssertTrue(delegate.contains("shownLogin.attach(to: login)"))
        XCTAssertTrue(delegate.contains("shownLogin.attach(to: usage)"))
        let attached = try XCTUnwrap(main.range(of: "attachTheShownLogin()")).lowerBound
        let started = try XCTUnwrap(main.range(of: "usage.start(hats:")).lowerBound
        XCTAssertLessThan(attached, started)
    }
}
