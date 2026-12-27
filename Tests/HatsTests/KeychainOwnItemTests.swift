import XCTest
@testable import Hats

final class KeychainOwnItemTests: XCTestCase {
    private let parked = Slot.parked("A-1")

    private var staging: String { Keychain.stagingName(for: parked) }

    private let old = Data("old".utf8)
    private let new = Data("new".utf8)
    private let newest = Data("newest".utf8)

    private func createStore(
        old: Data?,
        copy: Data? = nil,
        isChecked: Bool = false
    ) -> KeychainItemStore {
        let store = KeychainItemStore()
        store.items[parked] = old
        store.items[staging] = copy
        if isChecked { store.checked = [staging] }

        return store
    }

    private func read(_ store: KeychainItemStore) throws -> Data? {
        store.order = []
        return try store.read(parked) { _ in
            XCTFail("security find must not run")
            return .createForATest(status: 44)
        }
    }

    func testAWriteSavesTheCheckedCopyFirstAndCleansUpAfter() throws {
        let store = createStore(old: old)

        try store.write(parked, new)

        XCTAssertEqual(store.order, [
            "add \(staging)",
            "mark \(staging)",
            "remove \(parked)",
            "rename \(staging) -> \(parked)",
        ])
        XCTAssertEqual(store.items, [parked: new])
        XCTAssertEqual(store.checked, [])
    }

    func testASilentOrRefusedCleanUpIsNotAFailedWrite() throws {
        for spoil in [
            { (store: KeychainItemStore) in
                store.silentRemoveOf = self.parked
                store.silentRemoveLands = false
            },
            { $0.failRemoveOf = self.parked },
            { $0.renameStatus = errSecAuthFailed },
        ] {
            let store = createStore(old: old)
            spoil(store)

            try store.write(parked, new)

            XCTAssertEqual(try read(store), new)
            XCTAssertEqual(store.order, [], "a read removes nothing and renames nothing")
        }
    }

    func testASilentRemoveThatLandedEndsWithTheNewItem() throws {
        let store = createStore(old: old)
        store.silentRemoveOf = parked

        try store.write(parked, new)

        XCTAssertEqual(store.items, [parked: new])
    }

    func testAWriteOverACheckedCopySavesInPlaceAndDoesNotAskTheSilentRemoveAgain() throws {
        let store = createStore(old: old)
        store.silentRemoveOf = parked
        store.silentRemoveLands = false
        try store.write(parked, new)
        store.order = []

        try store.write(parked, newest)

        XCTAssertEqual(store.order, ["update \(staging)", "mark \(staging)"], "the newest login is saved, then it waits")
        XCTAssertEqual(try read(store), newest)
    }

    func testTheBackgroundCleanUpFinishesOnceItsWaitIsOver() throws {
        let store = createStore(
            old: old,
            copy: new,
            isChecked: true
        )
        store.silence.noteSilence(
            of: parked,
            during: .cleanUp,
            startedAt: Date()
        )
        store.cleanUp(parked)
        XCTAssertEqual(store.order, [])

        store.silence.noteAnswer(
            of: parked,
            to: .cleanUp,
            at: Date()
        )
        store.cleanUp(parked)
        XCTAssertEqual(store.items, [parked: new])
    }

    func testTwoCleanUpsOfOneItemDoNotRunTogether() {
        let store = createStore(
            old: old,
            copy: new,
            isChecked: true
        )
        var items = store.createItems()
        items.remove = { name in
            store.cleanUp(self.parked)
            try store.remove(name)
        }

        Keychain.cleanUp(
            service: parked,
            items: items,
            silence: store.silence
        )

        XCTAssertEqual(store.removes, [parked], "a second remove could land on the renamed new login")
        XCTAssertEqual(store.items, [parked: new])
    }

    func testAReadIsNotHeldUpByACleanUpThatWaitsForSecurity() {
        let store = createStore(
            old: old,
            copy: new,
            isChecked: true
        )
        var items = store.createItems()
        let isRead = expectation(description: "the read returned during the remove")
        items.remove = { name in
            DispatchQueue.global().async {
                let value = try? store.read(self.parked) { _ in .createForATest(status: 44) }
                if value == self.new { isRead.fulfill() }
            }
            self.wait(for: [isRead], timeout: 1.5)
            try store.remove(name)
        }

        Keychain.cleanUp(
            service: parked,
            items: items,
            silence: store.silence
        )
    }

    func testAnUncheckedCopyBesideAGoodItemLoses() throws {
        let store = createStore(old: old, copy: new)

        XCTAssertEqual(try read(store), old)
        store.cleanUp(parked)
        XCTAssertEqual(store.items[parked], old)
        XCTAssertEqual(store.removes, [])

        try store.write(parked, newest)
        XCTAssertEqual(store.items, [parked: newest])
    }

    func testAnUncheckedCopyAloneIsRenamedBack() throws {
        let store = createStore(old: nil, copy: new)

        XCTAssertEqual(try read(store), new)
        XCTAssertEqual(store.items, [parked: new])

        let stuck = createStore(old: nil, copy: new)
        stuck.renameStatus = errSecAuthFailed
        XCTAssertEqual(try read(stuck), new)
        XCTAssertEqual(stuck.items, [staging: new])
    }

    func testACopyThatCannotBeReadIsAskedOfSecurityAndOnlyAMarkedOneStays() throws {
        for (old, isChecked, asked) in [(old, true, staging), (old, false, nil), (nil, false, staging)] {
            let store = createStore(
            old: old,
            copy: new,
            isChecked: isChecked
        )
            store.refused = [staging]
            var names: [String] = []

            let value = try store.read(parked) { arguments in
                names.append(arguments[2])
                return .createForATest(status: 0, stdout: "new")
            }

            XCTAssertEqual(names, [asked].compactMap { $0 })
            XCTAssertEqual(value, asked == nil ? old : new)
            guard isChecked else {
                try store.write(parked, newest)
                XCTAssertEqual(store.items, [parked: newest])
                continue
            }
            XCTAssertThrowsError(try store.write(parked, newest))
            XCTAssertEqual(store.removes, [])
            XCTAssertEqual(store.items[staging], new, "the marked login is not touched")
        }
    }

    private func createStoreWithALeftover(old: Data?) -> KeychainItemStore {
        let store = createStore(old: old, copy: new)
        store.refused = [staging]

        return store
    }

    func testALeftoverIsRemovedBeforeTheAddAlsoBesideAnOldItemThatIsRefused() throws {
        for refused in [[staging], [staging, parked]] {
            let store = createStoreWithALeftover(old: old)
            store.refused = Set(refused)

            try store.write(parked, newest)

            XCTAssertEqual(Array(store.order.prefix(2)), ["remove \(staging)", "add \(staging)"])
            XCTAssertEqual(store.items, [parked: newest])
        }
    }

    func testALeftoverThatIsTheOnlyLoginIsKeptBeforeItIsRemoved() throws {
        let store = createStoreWithALeftover(old: nil)

        try store.write(parked, newest)

        XCTAssertEqual(Array(store.order.prefix(3)), ["ask \(staging)", "add \(parked)", "remove \(staging)"])
        XCTAssertEqual(store.items, [parked: newest])

        for spoil in [{ $0.securityIsSilent = true }, { $0.addStatus = errSecAuthFailed }] as [(KeychainItemStore) -> Void] {
            let stuck = createStoreWithALeftover(old: nil)
            spoil(stuck)
            XCTAssertThrowsError(try stuck.write(parked, newest))
            XCTAssertEqual(stuck.items, [staging: new], "without its value in hand the only login stays")
        }
    }

    func testASilentRemovalOfALeftoverChangesNothingAndIsNotTriedAgainAtOnce() {
        let store = createStoreWithALeftover(old: old)
        store.silentRemoveOf = staging
        store.silentRemoveLands = false

        XCTAssertThrowsError(try store.write(parked, newest)) { XCTAssertTrue($0 is KeychainUnanswered) }
        XCTAssertThrowsError(try store.write(parked, newest))

        XCTAssertEqual(store.order, ["remove \(staging)"])
        XCTAssertEqual(store.items, [parked: old, staging: new])
    }

    func testAWriteDoesNotRemoveALeftoverThatAnotherOneRemoves() throws {
        let store = createStoreWithALeftover(old: old)
        var items = store.createItems()
        items.remove = { name in
            XCTAssertThrowsError(try store.write(self.parked, self.new), "a second remove could land on the new copy")
            try store.remove(name)
        }

        try Keychain.removeTheLeftover(
            of: parked,
            items: items,
            silence: store.silence
        )

        XCTAssertEqual(store.removes, [staging])
    }

    func testACheckedCopyThatCannotBeReadCanStillTakeItsPlace() {
        let store = createStore(
            old: old,
            copy: new,
            isChecked: true
        )
        store.refused = [staging]

        store.cleanUp(parked)

        XCTAssertEqual(store.items, [parked: new])
    }

    func testAFailedSaveThrowsAndKeepsTheEarlierLogin() {
        let spoils: [(KeychainItemStore) -> Void] = [
            { $0.addStatus = errSecAuthFailed; $0.updateStatus = errSecAuthFailed },
            { $0.damages = Data("damaged".utf8) },
        ]
        for spoil in spoils {
            for copy in [nil, new] {
                let store = createStore(
            old: old,
            copy: copy,
            isChecked: copy != nil
        )
                spoil(store)

                XCTAssertThrowsError(try store.write(parked, newest))

                XCTAssertEqual(try read(store), copy ?? old)
                XCTAssertEqual(store.items[staging], copy)
                XCTAssertEqual(store.items[parked], old)
            }
        }
    }

    func testAFailedAddNamesItsStatus() {
        let store = createStore(old: old)
        store.addStatus = errSecAuthFailed

        XCTAssertThrowsError(try store.write(parked, new)) {
            XCTAssertTrue($0.localizedDescription.contains("\(errSecAuthFailed)"), $0.localizedDescription)
        }
    }

    func testACopyThatCannotBeMarkedIsNotSaved() {
        let store = createStore(old: old)
        store.markStatus = errSecAuthFailed

        XCTAssertThrowsError(try store.write(parked, new))
        XCTAssertEqual(store.items, [parked: old])
    }

    func testDeletingAHatDeletesItsStagedCopyFirst() throws {
        for service in [Slot.parked("A-1"), Slot.legacyParked("A-1"), Slot.codexParked("C-1")] {
            for (copy, expected) in [
                (StagedCopy.present(nil, isChecked: false), [Keychain.stagingName(for: service), service]),
                (.missing, [service]),
            ] {
                var deleted: [String] = []
                try Keychain.delete(
                    service: service,
                    account: "me",
                    remove: { arguments in
                        deleted.append(arguments[2])
                        return .createForATest(status: 0)
                    },
                    readCopy: { _, _ in copy },
                    silence: KeychainSilence()
                )
                XCTAssertEqual(deleted, expected)
            }
        }
    }

    func testReadingAHatWithNeitherItemIsNil() throws {
        XCTAssertNil(try read(createStore(old: nil)))
    }

    func testACodexItemOfFourKilobytesIsAddedWhole() throws {
        let store = KeychainItemStore()
        let service = Slot.codexParked("C-1")
        let data = Data(repeating: 0x7a, count: 4220)

        try store.write(service, data)

        XCTAssertEqual(Keychain.route(for: service), .hatsOwned)
        XCTAssertEqual(store.items, [service: data])
    }

    func testAStagedCopyIsListedUnderTheHatItBelongsTo() {
        let names = [Slot.parked("A-1"), Slot.legacyParked("A-1"), Slot.codexParked("C-1")].map(Keychain.stagingName)
        var dump = ""
        for name in names + [Slot.parked("B-2"), Slot.codexParked("D-4")] {
            dump += "keychain: \"/k\"\nattributes:\n    \"acct\"<blob>=\"me\"\n    \"svce\"<blob>=\"\(name)\"\n"
        }
        for name in names {
            XCTAssertFalse(Slot.hatsOwnedPrefixes.contains(where: name.hasPrefix), name)
        }

        XCTAssertEqual(Keychain.parsedParkedIDs(dump: dump, account: "me").sorted(), ["A-1", "B-2"])
        XCTAssertEqual(Keychain.parsedParkedIDs(dump: dump, account: "me", prefixes: [Slot.codexParked("")]).sorted(), ["C-1", "D-4"])
    }

    func testARefusedItemThatSecurityDoesNotFindIsNil() throws {
        let store = createStore(old: old)
        store.refused = [parked]

        XCTAssertNil(try store.read(parked) { _ in .createForATest(status: 44) })
    }

    func testAnItemTheAPIIsRefusedFallsBackToSecurity() throws {
        let store = createStore(old: old)
        store.refused = [parked]
        var finds: [[String]] = []

        let value = try store.read(parked) { arguments in
            finds.append(arguments)
            return .createForATest(status: 0, stdout: "legacy")
        }

        XCTAssertEqual(value, Data("legacy".utf8))
        XCTAssertEqual(finds, [["find-generic-password", "-s", Slot.parked("A-1"), "-a", "me", "-w"]])
    }

    func testACarriageReturnLineFeedPairInANameIsRefused() {
        XCTAssertThrowsError(try Keychain.createInteractiveAddCommand(
            service: "S\r\n",
            account: "me",
            data: Data("x".utf8)
        ))
        XCTAssertThrowsError(try Keychain.createInteractiveAddCommand(
            service: "S",
            account: "me\r\n",
            data: Data("x".utf8)
        ))
    }

    func testACarriageReturnInANameIsRefused() {
        XCTAssertThrowsError(try Keychain.createInteractiveAddCommand(
            service: "S\r",
            account: "me",
            data: Data("x".utf8)
        ))
        XCTAssertThrowsError(try Keychain.createInteractiveAddCommand(
            service: "S",
            account: "m\re",
            data: Data("x".utf8)
        ))
    }
}
