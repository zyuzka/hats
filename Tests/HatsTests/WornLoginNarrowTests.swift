import XCTest
@testable import Hats

final class WornLoginNarrowTests: WornLoginCase {
    private func with(_ blocks: [String: Any], in data: Data) throws -> Data {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        return try JSONSerialization.data(withJSONObject: object.merging(blocks) { $1 })
    }

    private func block(_ name: String, in data: Data?) throws -> String? {
        try (JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])?[name] as? String
    }

    private func setTheName(_ email: String?) throws {
        let file: [String: Any] = email.map { ["oauthAccount": ["emailAddress": $0]] } ?? [:]
        try JSONSerialization.data(withJSONObject: file).write(to: home.appendingPathComponent(".claude.json"))
    }

    func testALogoutBeforeTheEndIsNotAnEndAfterTheDateEither() throws {
        try wearA(endsIn: 3600)
        try erase()
        land()
        now = now.addingTimeInterval(7200)
        openTheMenu()
        try restart()
        land()

        XCTAssertEqual(decide().outcome.decision, .hold)
        settings.autoSwitch.isOn = false
        XCTAssertNil(decide().warning)
    }

    func testALoginOfAnUnknownOwnerWithAnotherDateDropsTheMemory() throws {
        try wearA(endsIn: -60)
        let remembered = try XCTUnwrap(settings.wornLogin)
        let seen = try XCTUnwrap(watch.liveLogin)
        let after = { [a] (endsAt: Date?) in
            WornLoginSight(
                seen: LiveLoginSighting(
                    hat: nil,
                    configuration: seen.configuration,
                    state: .holding(endsAt: endsAt),
                    readAt: seen.readAt
                ),
                worn: nil,
                active: a?.id,
                remembered: remembered
            ).findWhatToRemember()
        }

        XCTAssertEqual(after(remembered.endsAt), remembered, "the same login, only its name was not read")
        XCTAssertNil(after(now.addingTimeInterval(day)))
    }

    func testTokensThatNoClockAcceptsAreNotAnEnd() throws {
        try wearA(endsIn: -60)
        keychain.contents[own] = try login("live-a", endsIn: -60, accessEndsIn: -30)
        for isNamed in [true, false] {
            if !isNamed { names.mutate { $0[own] = nil } }
            openTheMenu()
            land()
            XCTAssertEqual(decide().outcome.decision, .hold)
            XCTAssertThrowsError(try switchToB())
            XCTAssertEqual(token(in: own), "live-a")
        }
    }

    func testALoginMadeWhileTheServicesAreStoredIsNotOverwritten() throws {
        let fresh = try login("fresh-a", endsIn: 30 * day)
        for isByHand in [false, true] {
            try wearA(endsIn: -60)
            try erase(services: ["server"])
            openTheMenu()
            land()
            keychain.whenWritten = { [keychain, own, a] slot in
                guard let a, slot == Slot.parked(a.id) else { return }
                keychain.contents[own] = fresh
            }

            XCTAssertThrowsError(isByHand ? try wearByHand(b) : try switchToB()) {
                switch $0 {
                case SwitchError.liveMoved where !isByHand, SwitchError.liveChangedDuringTheCheck where isByHand: break
                default: XCTFail("\($0)")
                }
            }

            keychain.whenWritten = { _ in }
            XCTAssertEqual(keychain.contents[own], fresh)
        }
    }

    private func assertStoppedByTheRenewal(byHand isByHand: Bool, line: UInt = #line) throws {
        let live = keychain.contents[own]
        XCTAssertThrowsError(isByHand ? try wearByHand(b) : try switchToB(), line: line) {
            guard case SwitchError.claudeCodeIsRenewing = $0 else { return XCTFail("\($0)", line: line) }
        }
        XCTAssertEqual(keychain.contents[own], live, "the live slot", line: line)
    }

    func testARenewalStopsTheSwitchOverAnEmptiedLoginUntilItsEnd() throws {
        store.renewalWaitLimit = 0.2
        let lock = home.appendingPathComponent(".claude").appendingPathComponent(ClaudeRefreshLock.folderName)
        let setLock = { try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true) }
        for isByHand in [false, true] {
            try setTheName(nil)
            try wearA(endsIn: -60)
            try erase(services: ["server"])
            openTheMenu()
            land()
            keychain.writes = []

            try setLock()
            try assertStoppedByTheRenewal(byHand: isByHand)
            XCTAssertEqual(keychain.writes.map(\.service), [], "held from the start")

            try FileManager.default.removeItem(at: lock)
            keychain.whenWritten = { [a] in if $0 == Slot.parked(a?.id ?? "") { try? setLock() } }
            try assertStoppedByTheRenewal(byHand: isByHand)
            XCTAssertEqual(keychain.writes.map(\.service), [Slot.parked(a.id)], "taken while the services were stored")

            keychain.whenWritten = { _ in }
            try FileManager.default.removeItem(at: lock)
            XCTAssertTrue(isByHand ? try wearByHand(b) : try switchToB())
            XCTAssertEqual(token(in: own), "stored-b@b.com")
        }
    }

    func testTheSwitchIsRefusedInAnotherConfigurationThanThatOfTheDecision() throws {
        try wearA(endsIn: -60)
        try erase()
        land()
        let outcome = decide().outcome
        let folder = home.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(".claude.json"))
        let session = ["CLAUDE_CONFIG_DIR": folder.path]
        keychain.contents[CLIState.credentialService(environment: session)] = try emptied()
        keychain.writes = []

        XCTAssertThrowsError(
            try carryOut(outcome, using: CLIConfiguration(variables: session, source: .liveCLI, home: home.path))
        ) {
            guard case SwitchError.liveMoved = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testALoginMadeWhileTheTargetIsReadIsNeverWrittenOver() throws {
        for moment in 1...8 {
            keychain.whenRead = { _ in }
            try wearA(endsIn: -60)
            try erase()
            openTheMenu()
            land()
            let made = try login("made-in-the-terminal", endsIn: 3600)
            var reads = 0
            keychain.whenRead = { [unowned self] service in
                guard service == Slot.parked(b.id) else { return }
                reads += 1
                if reads == moment { keychain.contents[own] = made }
            }

            _ = try? wearByHand(b)

            guard reads >= moment else { continue }
            XCTAssertEqual(token(in: own), "made-in-the-terminal", "at read \(moment) of the target")
        }
    }

    func testServicesWhoseOwnerIsNotProvenStopTheSwitch() throws {
        for isByHand in [false, true] {
            try wearA(endsIn: -60)
            try erase(services: ["server"])
            openTheMenu()
            land()
            try setTheName(b.email)
            let (live, stored) = (keychain.contents[own], keychain.contents[Slot.parked(a.id)])

            XCTAssertThrowsError(isByHand ? try wearByHand(b) : try switchToB())

            XCTAssertEqual(keychain.contents[own], live)
            XCTAssertEqual(keychain.contents[Slot.parked(a.id)], stored)
            try setTheName(nil)
        }
    }

    func testServicesWithNoRememberedHatStopTheHand() throws {
        keychain.contents[own] = try emptied(services: ["server"])
        openTheMenu()
        XCTAssertNil(store.activeID)
        let live = keychain.contents[own]

        XCTAssertThrowsError(try wearByHand(b))
        XCTAssertEqual(keychain.contents[own], live)

        keychain.contents[own] = try emptied()
        XCTAssertTrue(try wearByHand(b), "without services there is nothing to lose")
    }

    func testTheStoredLoginOfTheEndedHatItselfIsCheckedToo() throws {
        try wearA(endsIn: 3600)
        try erase()
        openTheMenu()
        keychain.contents[Slot.parked(a.id)] = keychain.contents[Slot.parked(b.id)]
        owners.value = ["stored-b@b.com": says(b)]
        store.fetchingTokenIdentity = { [owners] in owners.value[$0] ?? .unreachable }

        XCTAssertThrowsError(try wearByHand(a)) {
            guard case SwitchError.storedLoginIsAnothers = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertNil(token(in: own).flatMap { $0.isEmpty ? nil : $0 })
    }

    func testAHalfEmptiedLoginDoesNotReplaceTheStoredOne() throws {
        try wearA(endsIn: 3600)
        let stored = try login("same", endsIn: 3600, accessEndsIn: -60)
        park(a, stored)
        keychain.contents[own] = credential(access: "same", expiresAt: 1, refresh: "")
        names.mutate { $0[own] = nil }
        openTheMenu()

        XCTAssertThrowsError(try wearByHand(b))
        XCTAssertEqual(keychain.contents[Slot.parked(a.id)], stored)
    }

    func testAStoredLoginThatCannotBeParsedIsNotTakenForAnEmptyOne() throws {
        try wearA(endsIn: -60)
        let stored = Data(#"{"claudeAiOauth":{"accessToken":"x","refreshToken":"y","scopes":7}}"#.utf8)
        keychain.contents[Slot.parked(a.id)] = stored
        try erase(services: ["server"])
        land()

        XCTAssertThrowsError(try switchToB())
        XCTAssertEqual(keychain.contents[Slot.parked(a.id)], stored)
    }

    func testALiveLoginWithTokensIsStoredWhateverTheClockSays() throws {
        try wearA(endsIn: 3600)
        keychain.contents[own] = try login("live-a", endsIn: -60, accessEndsIn: -60)

        XCTAssertTrue(try wearByHand(b))
        XCTAssertEqual(token(in: Slot.parked(a.id)), "live-a")
    }

    func testAClaudeThatDoesNotAnswerIsNotALogout() throws {
        try wearA(endsIn: -60)
        try erase()
        land()
        keychain.writes = []
        answers = false

        XCTAssertThrowsError(try switchToB())
        XCTAssertThrowsError(try wearByHand(b))
        XCTAssertTrue(keychain.writes.isEmpty)
    }

    func testTheOtherBlocksOfBothLoginsStay() throws {
        try wearA(endsIn: -60)
        let stored = try with(["ofTheStored": "s"], in: login("stored-a", endsIn: -60))
        keychain.contents[Slot.parked(a.id)] = stored
        keychain.contents[own] = try with(["ofTheLive": "l"], in: emptied(services: ["server"]))
        names.mutate { $0[own] = nil }
        land()

        XCTAssertTrue(try switchToB())

        let kept = keychain.contents[Slot.parked(a.id)]
        XCTAssertEqual(try block("ofTheStored", in: kept), "s")
        XCTAssertEqual(try block("ofTheLive", in: kept), "l")
        XCTAssertEqual(token(in: Slot.parked(a.id)), "stored-a")
    }

    func testEveryToldEndIsRememberedUntilItHasPassed() throws {
        try wearA(endsIn: 30 * day)
        for hours in [4, 8, 4, 8] as [Double] {
            park(b, try login("stored-b", endsIn: hours * 3600))
            try restart()
            land()
        }

        XCTAssertEqual(said.count, 2)
    }

    func testAHatWithoutAnIdentityIsWarnedAboutToo() throws {
        park(c, try login("stored-c", endsIn: 3600))
        XCTAssertEqual(store.claudeHats.first { $0.id == c.id }?.blocker(), .needsOneMoreLogin)

        flow.noteAPoll()

        XCTAssertEqual(said.map(\.0), ["c@b.com's login ends soon"])
    }

    func testTheEndIsSpokenWhenNobodyIsShownAsWorn() throws {
        settings.autoSwitch.isOn = false
        try wearA(endsIn: -60)
        try erase()
        openTheMenu()
        land()
        var shown = snapshot
        shown.autoSwitchWarning = decide().warning

        XCTAssertNil(shown.wearing)
        XCTAssertEqual(shown.menuBarAccessibilityLabel, "Hats — no hat on, a@b.com's login ended")
    }
}
