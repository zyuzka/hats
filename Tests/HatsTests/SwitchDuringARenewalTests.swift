import XCTest
@testable import Hats

final class SwitchDuringARenewalTests: OffMainCase {
    private var lines: [(operation: String, details: [String: String])] = []

    private var folder: URL { home.appendingPathComponent(".claude") }
    private var lock: URL { folder.appendingPathComponent(ClaudeRefreshLock.folderName) }
    private var waits: Int { lines.filter { $0.operation == "activate.waitsForRenewal" }.count }

    override func setUpWithError() throws {
        try super.setUpWithError()
        store.journaling = { [unowned self] in lines.append(($0, $1)) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func setLock(touched: Date = Date()) throws {
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.modificationDate: touched], ofItemAtPath: lock.path)
    }

    private func finishTheRenewal(after seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [self] in
            keychain.contents[own] = login("renewed-a")
            try? FileManager.default.removeItem(at: lock)
        }
    }

    private func assertHatBIsOn(leaving token: String, line: UInt = #line) {
        XCTAssertEqual(liveToken, "stored-\(b.email)", line: line)
        XCTAssertEqual(CLIState.readNames(at: stateFile), [b.email], line: line)
        XCTAssertEqual(self.token(of: a), token, line: line)
    }

    private func assertRenewing(_ putting: Putting, line: UInt = #line) {
        XCTAssertThrowsError(try putting.done?.get(), line: line) {
            guard case SwitchError.claudeCodeIsRenewing = $0 else { return XCTFail("\($0)", line: line) }
            XCTAssertEqual(
                $0.localizedDescription,
                "Claude Code is renewing its login. Try again in a moment.",
                line: line
            )
        }
        XCTAssertTrue(renewals.isEmpty, "a claim is left", line: line)
    }

    func testHatsWaitsForTenSeconds() { XCTAssertEqual(store.renewalWaitLimit, 10) }

    func testWithoutALockNothingWaitsAndNothingIsLeftInTheLoginFolder() throws {
        finish(putOn(b))

        assertHatBIsOn(leaving: "live-a")
        XCTAssertEqual(waits, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testTheRenewedLoginIsKeptAndTheWindowAnswersMeanwhile() throws {
        try setLock()
        let putting = putOn(b)
        runTheMainLoop(until: { waits == 1 })
        finishTheRenewal(after: 1)

        assertTheWindowAnswers()
        XCTAssertNil(putting.done)
        XCTAssertTrue(keychain.writes.isEmpty)
        finish(putting)

        XCTAssertTrue(try XCTUnwrap(putting.done).get())
        assertHatBIsOn(leaving: "renewed-a")
        XCTAssertEqual(waits, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testARenewalWithoutAnEndChangesNothingAndTheNextTryWorks() throws {
        for isByHand in [true, false] {
            store.renewalWaitLimit = 0.3
            try setLive(a, token: "live-a")
            keychain.writes = []
            let state = try Data(contentsOf: stateFile)
            let touched = Date(timeIntervalSinceNow: -5)
            try setLock(touched: touched)

            let putting = putOn(b, isByHand: isByHand)
            finish(putting)

            assertRenewing(putting)
            XCTAssertTrue(keychain.writes.isEmpty)
            XCTAssertEqual(liveToken, "live-a")
            XCTAssertEqual(try Data(contentsOf: stateFile), state)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [lock.lastPathComponent])
            let mark = try FileManager.default.attributesOfItem(atPath: lock.path)[.modificationDate] as? Date
            XCTAssertEqual(try XCTUnwrap(mark).timeIntervalSince(touched), 0, accuracy: 0.01)
            XCTAssertEqual(createWatch().setRefusal(of: b.id, after: SwitchError.claudeCodeIsRenewing), .notMarked)

            try FileManager.default.removeItem(at: lock)
            finish(putOn(b, isByHand: isByHand))
            assertHatBIsOn(leaving: "live-a")
        }
    }

    func testAnAbandonedLockIsNotWaitedFor() throws {
        try setLock(touched: Date(timeIntervalSinceNow: -61))
        finish(putOn(b))

        assertHatBIsOn(leaving: "live-a")
        XCTAssertEqual(waits, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lock.path), "the lock is not of Hats")
    }

    func testAMarkInTheFutureIsWaitedFor() throws {
        store.renewalWaitLimit = 0.3
        try setLock(touched: Date(timeIntervalSinceNow: 1))
        let putting = putOn(b)
        finish(putting)

        assertRenewing(putting)
    }

    func testALockThatCannotBeReadIsWrittenDownAndNotWaitedFor() throws {
        try Data().write(to: lock)
        finish(putOn(b))

        assertHatBIsOn(leaving: "live-a")
        XCTAssertEqual(waits, 0)
        XCTAssertEqual(
            lines.filter { $0.operation == "activate.lockUnreadable" }.map(\.details),
            [["reason": "it is not a folder"]]
        )
    }

    func testTheLockOfTheFolderOfTheSessionCountsAndThatOfTheUsualFolderDoesNot() throws {
        store.renewalWaitLimit = 0.3
        let other = home.appendingPathComponent("other")
        let otherLock = other.appendingPathComponent(ClaudeRefreshLock.folderName)
        let session = [CLIState.configDirVariable: other.path]
        let slot = CLIState.credentialService(environment: session)
        try FileManager.default.createDirectory(at: otherLock, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: stateFile, to: other.appendingPathComponent(".claude.json"))
        keychain.contents[slot] = login("session-a")
        running.value = [session]
        forgetTheSessions()
        desk.syncWithTheCurrentConfiguration(reportingErrors: false)
        XCTAssertEqual(desk.shown.configuration?.credentialService, slot)
        keychain.writes = []

        let waiting = putOn(b)
        finish(waiting)
        assertRenewing(waiting)
        XCTAssertEqual(waits, 1)
        XCTAssertTrue(keychain.writes.isEmpty)

        try FileManager.default.removeItem(at: otherLock)
        try setLock()
        let free = putOn(b)
        finish(free)
        XCTAssertTrue(try XCTUnwrap(free.done).get())
        XCTAssertEqual(waits, 1, "the lock of the usual folder is of another login")
        XCTAssertEqual(keychain.contents[slot], keychain.contents[Slot.parked(b.id)])
        XCTAssertEqual(token(of: a), "session-a")
        XCTAssertEqual(liveToken, "live-a")
    }

    private func setLockWhenTheOutgoingIsStored() {
        var isSet = false
        keychain.whenWritten = { [unowned self] slot in
            guard slot == Slot.parked(a.id), !isSet else { return }
            isSet = true
            try? setLock()
        }
    }

    func testALockThatComesAfterTheOutgoingLoginIsStoredStopsTheWriteUntilItsEnd() throws {
        setLockWhenTheOutgoingIsStored()
        let putting = putOn(b)
        runTheMainLoop(until: { waits == 1 })
        XCTAssertEqual(keychain.writes.map(\.service), [Slot.parked(a.id)])
        finishTheRenewal(after: 0.2)
        finish(putting)

        XCTAssertTrue(try XCTUnwrap(putting.done).get())
        assertHatBIsOn(leaving: "renewed-a")
    }

    private func putOnB(whenTheLiveLoginIsRead read: @escaping (_ isTheOutgoingStored: Bool) -> Void) throws -> Putting {
        try setLive(a, token: "live-a")
        keychain.writes = []
        keychain.whenRead = { [unowned self] slot in
            guard slot == own, !keychain.writes.contains(where: { $0.service == own }) else { return }
            read(keychain.writes.contains { $0.service == Slot.parked(a.id) })
        }
        let putting = putOn(b)
        finish(putting)
        keychain.whenRead = { _ in }

        return putting
    }

    func testALockThatComesWhileTheLiveLoginIsReadForTheLastTimeStopsTheWrite() throws {
        store.renewalWaitLimit = 0.3
        for isStored in [false, true] {
            finish(putOn(b))
            finish(putOn(a))
            var last = 0
            let free = try putOnB { if $0 == isStored { last += 1 } }
            XCTAssertTrue(try XCTUnwrap(free.done).get())
            finish(putOn(a))

            var reads = 0
            let putting = try putOnB { [unowned self] in
                if $0 == isStored { reads += 1 }
                if $0 == isStored, reads == last { try? setLock() }
            }
            assertRenewing(putting)
            XCTAssertEqual(liveToken, "live-a", "the outgoing login was stored: \(isStored)")
            XCTAssertEqual(keychain.writes.map(\.service), isStored ? [Slot.parked(a.id)] : [])
            try FileManager.default.removeItem(at: lock)
        }
    }

    func testTheOwnerThatAnthropicNamedIsKnownAfterTheWait() throws {
        try setLive(a, token: "live-unknown")
        owners.value = ["live-unknown": says(c)]
        let storedOfA = token(of: a)
        try setLock()
        let putting = putOn(b)
        runTheMainLoop(until: { waits == 1 })
        owners.value = [:]
        try FileManager.default.removeItem(at: lock)
        finish(putting)

        XCTAssertTrue(try XCTUnwrap(putting.done).get())
        XCTAssertEqual(token(of: c), "live-unknown")
        XCTAssertEqual(token(of: a), storedOfA)
    }

    func testALockThatComesLateAndStaysLeavesTheLiveLogin() throws {
        store.renewalWaitLimit = 0.3
        setLockWhenTheOutgoingIsStored()
        let putting = putOn(b)
        finish(putting)

        assertRenewing(putting)
        XCTAssertEqual(keychain.writes.map(\.service), [Slot.parked(a.id)])
        XCTAssertEqual(liveToken, "live-a")
        XCTAssertEqual(CLIState.readNames(at: stateFile), [a.email])
        XCTAssertFalse(store.hasUnsavedChanges, "the stored login is in the list")
    }

    func testAnAccountFileThatKeepsChangingPutsTheLiveLoginBack() throws {
        var changes = 0
        store.writingIdentity = { identity, url in
            try CLIState.writeIdentity(identity, to: PrivateFile(url: url) {
                changes += 1
                try JSONSerialization.data(withJSONObject: [
                    "oauthAccount": ["emailAddress": "a@b.com"],
                    "change": changes,
                ]).write(to: url)
                return try Data(contentsOf: $0)
            })
        }
        let putting = putOn(b)
        finish(putting)

        XCTAssertThrowsError(try putting.done?.get()) {
            guard case CLIStateError.keepsChanging = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(changes, 4, "one try and three repeats")
        XCTAssertEqual(liveToken, "live-a")
        XCTAssertEqual(CLIState.readNames(at: stateFile), [a.email])
    }
}
