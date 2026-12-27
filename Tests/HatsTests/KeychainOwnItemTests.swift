import XCTest
@testable import Hats

final class KeychainOwnItemTests: XCTestCase {
    private let parked = Slot.parked("A-1")

    private var staging: String { Keychain.stagingName(for: parked) }

    private func park(_ data: Data, service: String? = nil, store: KeychainItemStore) throws {
        try store.write(service ?? parked, data)
    }

    private func storeWithARefusedItem() -> KeychainItemStore {
        let store = KeychainItemStore()
        store.items[parked] = Data("old".utf8)
        store.refused = [parked]

        return store
    }

    func testParkingWritesTheNewValueReadsItBackAndOnlyThenRemovesTheOldItem() throws {
        let store = storeWithARefusedItem()
        let data = Data("{\"token\":\"x\"}".utf8)

        try park(data, store: store)

        XCTAssertEqual(store.added, data)
        XCTAssertEqual(store.order, [
            "read \(parked)",
            "remove \(staging)",
            "add \(staging)",
            "read \(staging)",
            "remove \(parked)",
            "rename \(staging) -> \(parked)",
        ])
        XCTAssertEqual(store.items, [parked: data])
    }

    func testALeftoverStagingItemBesideTheRealOneIsRemoved() throws {
        let store = storeWithARefusedItem()
        store.items[staging] = Data("leftover".utf8)

        try park(Data("new".utf8), store: store)

        XCTAssertEqual(Array(store.order.prefix(3)), ["read \(parked)", "remove \(staging)", "add \(staging)"])
        XCTAssertEqual(store.items, [parked: Data("new".utf8)])
    }

    func testAStagingItemLeftAloneIsRenamedBackBeforeTheWrite() throws {
        let store = KeychainItemStore()
        store.items[staging] = Data("interrupted".utf8)

        try park(Data("new".utf8), store: store)

        XCTAssertEqual(store.order, [
            "read \(parked)",
            "read \(staging)",
            "rename \(staging) -> \(parked)",
            "read \(parked)",
            "update \(parked)",
            "read \(parked)",
        ])
        XCTAssertEqual(store.items, [parked: Data("new".utf8)])
    }

    func testAStagingItemThatCannotBeRenamedBackStopsTheWriteAndIsKept() {
        let store = KeychainItemStore()
        store.items[staging] = Data("interrupted".utf8)
        store.renameStatus = errSecDuplicateItem

        XCTAssertThrowsError(try park(Data("new".utf8), store: store))
        XCTAssertEqual(store.items, [staging: Data("interrupted".utf8)], "the only copy of the login must stay")
    }

    func testAFailedAddThrowsWithItsStatusAndKeepsTheOldItem() {
        let store = storeWithARefusedItem()
        store.addStatus = errSecDuplicateItem

        XCTAssertThrowsError(try park(Data("new".utf8), store: store)) {
            XCTAssertTrue(
                $0.localizedDescription.contains("\(errSecDuplicateItem)"),
                "the message names the status: \($0.localizedDescription)"
            )
        }
        XCTAssertEqual(
            store.order,
            ["read \(parked)", "remove \(staging)", "add \(staging)"],
            "the old item must not be removed"
        )
        XCTAssertEqual(store.items, [parked: Data("old".utf8)])
    }

    func testAValueThatReadsBackDifferentRemovesTheStagingItemAndKeepsTheOldOne() {
        let store = storeWithARefusedItem()
        store.readOverride[staging] = .found(Data("other".utf8))

        XCTAssertThrowsError(try park(Data("new".utf8), store: store))
        XCTAssertEqual(
            store.order,
            [
                "read \(parked)",
                "remove \(staging)",
                "add \(staging)",
                "read \(staging)",
                "remove \(staging)",
            ],
            "the staging item goes and the old item stays"
        )
        XCTAssertEqual(store.items, [parked: Data("old".utf8)])
    }

    func testAFailedRemoveOfTheOldItemRemovesTheStagingItemAndThrows() {
        let store = storeWithARefusedItem()
        store.failRemoveOf = parked

        XCTAssertThrowsError(try park(Data("new".utf8), store: store))
        XCTAssertEqual(Array(store.order.suffix(2)), ["remove \(parked)", "remove \(staging)"])
        XCTAssertFalse(store.order.contains { $0.hasPrefix("rename") }, "nothing is renamed over an old item")
    }

    func testAFailedRenameThrowsNamingTheStatusAndWhereTheValueIs() {
        let store = storeWithARefusedItem()
        store.renameStatus = errSecDuplicateItem

        XCTAssertThrowsError(try park(Data("new".utf8), store: store)) {
            let text = $0.localizedDescription
            XCTAssertTrue(text.contains("\(errSecDuplicateItem)"), "the message names the status: \(text)")
            XCTAssertTrue(text.contains(self.staging), "the message says where the value is: \(text)")
        }
    }

    func testAReadableItemIsUpdatedInPlaceAndIsNeverAbsent() throws {
        let store = KeychainItemStore()
        store.items[parked] = Data("old".utf8)
        store.whenChanged = { XCTAssertNotNil(store.items[self.parked]) }

        try park(Data("new".utf8), store: store)

        XCTAssertEqual(store.order, ["read \(parked)", "update \(parked)", "read \(parked)"], "no add and no remove")
        XCTAssertEqual(store.items, [parked: Data("new".utf8)])
    }

    func testAnUpdateThatReadsBackWrongPutsTheEarlierValueBack() {
        let store = KeychainItemStore()
        store.items[parked] = Data("old".utf8)
        store.damages = Data("damaged".utf8)

        XCTAssertThrowsError(try park(Data("new".utf8), store: store))
        XCTAssertEqual(store.items, [parked: Data("old".utf8)])

        store.updateStatus = errSecAuthFailed
        XCTAssertThrowsError(try park(Data("new".utf8), store: store))
        XCTAssertEqual(store.items, [parked: Data("old".utf8)])
    }

    func testAMissingItemIsAddedUnderItsOwnName() throws {
        let store = KeychainItemStore()

        try park(Data("new".utf8), store: store)

        XCTAssertEqual(store.order, ["read \(parked)", "read \(staging)", "read \(parked)", "add \(parked)", "read \(parked)"])
        XCTAssertEqual(store.items, [parked: Data("new".utf8)])
    }

    func testAnAddThatReadsBackWrongIsTakenAway() {
        let store = KeychainItemStore()
        store.damages = Data("damaged".utf8)

        XCTAssertThrowsError(try park(Data("new".utf8), store: store))
        XCTAssertEqual(store.items, [:])
    }

    func testAConfirmedWriteEndsTheWriteWait() throws {
        for (old, isRefused) in [(Data("old".utf8), false), (Data("old".utf8), true), (nil, false)] {
            let store = KeychainItemStore()
            store.items[parked] = old
            store.refused = isRefused ? [parked] : []
            store.silence.noteSilence(
                of: parked,
                during: .write,
                startedAt: Date()
            )

            try park(Data("new".utf8), store: store)

            XCTAssertTrue(store.silence.getEpisodes(of: parked).isEmpty, "refused \(isRefused)")
        }
        let store = storeWithARefusedItem()
        store.silentRemoveOf = parked
        store.silentRemoveLands = false
        XCTAssertThrowsError(try park(Data("new".utf8), store: store))
        XCTAssertFalse(store.silence.getEpisodes(of: parked).isEmpty, "a write that failed ends nothing")
    }

    func testAHangingFindDoesNotDelayAnotherItem() throws {
        let store = storeWithARefusedItem()
        let other = Slot.parked("B-2")
        store.items[other] = Data("other".utf8)
        let isRead = expectation(description: "the other item was read during the find")

        _ = try store.read(parked) { _ in
            DispatchQueue.global().async {
                let value = try? store.read(other) { _ in .createForATest(status: 44) }
                if value == Data("other".utf8) { isRead.fulfill() }
            }
            self.wait(for: [isRead], timeout: 1.5)
            return .createForATest(status: 0, stdout: "old")
        }
    }

    func testAnItemReplacedDuringTheFindIsNotTakenForAMissingOne() throws {
        let store = storeWithARefusedItem()

        let value = try store.read(parked) { _ in
            store.refused = []
            store.items[self.parked] = Data("new".utf8)
            return .createForATest(status: 44)
        }

        XCTAssertEqual(value, Data("new".utf8))
    }

    func testAFailedSaveNamesItsStatusAndUndoesNothing() {
        for old in [nil, Data("old".utf8)] {
            let store = KeychainItemStore()
            store.items[parked] = old
            store.addStatus = errSecDuplicateItem
            store.updateStatus = errSecAuthFailed

            XCTAssertThrowsError(try park(Data("new".utf8), store: store)) {
                let status = old == nil ? errSecDuplicateItem : errSecAuthFailed
                XCTAssertTrue($0.localizedDescription.contains("\(status)"), $0.localizedDescription)
            }
            XCTAssertFalse(store.order.contains("remove \(parked)"), "an item another write has added is not ours to remove")
            XCTAssertEqual(store.items[parked], old)
        }
    }

    func testDyingBetweenAnyTwoStepsLeavesTheOldOrTheNewLogin() throws {
        let (old, new) = (Data("old".utf8), Data("new".utf8))
        for isRefused in [false, true] {
            for changes in 0...5 {
                let store = KeychainItemStore()
                store.items[parked] = old
                store.refused = isRefused ? [parked] : []
                store.changesLeft = changes
                try? park(new, store: store)
                store.changesLeft = .max

                let left = try store.read(parked) { _ in .createForATest(status: 0, stdout: "old") }

                XCTAssertTrue(left == old || left == new, "refused \(isRefused), \(changes) changes")
            }
        }
    }

    func testASilentRemoveOfARefusedItemLosesNoLogin() throws {
        for lands in [true, false] {
            let store = storeWithARefusedItem()
            store.silentRemoveOf = parked
            store.silentRemoveLands = lands

            if lands {
                try park(Data("new".utf8), store: store)
                XCTAssertEqual(store.items, [parked: Data("new".utf8)])
            } else {
                XCTAssertThrowsError(try park(Data("new".utf8), store: store)) { XCTAssertTrue($0 is KeychainUnanswered) }
                XCTAssertEqual(store.items, [parked: Data("old".utf8), staging: Data("new".utf8)])
            }
        }
    }

    func testACodexItemOfFourKilobytesIsAddedWhole() throws {
        let store = KeychainItemStore()
        let service = Slot.codexParked("C-1")
        let data = Data(repeating: 0x7a, count: 4220)

        try park(data, service: service, store: store)

        XCTAssertEqual(Keychain.route(for: service), .hatsOwned)
        XCTAssertEqual(store.added?.count, 4220)
        XCTAssertEqual(store.items, [service: data])
    }

    private func readParked(from store: KeychainItemStore, finds: inout Int) throws -> Data? {
        var count = 0
        defer { finds = count }
        return try Keychain.read(
            service: parked,
            account: "me",
            readOwn: { name, _ in store.read(name) },
            find: { _ in
                count += 1
                return Keychain.Result(status: 0, stdout: "found", stderr: "")
            },
            rename: { from, to, _ in store.rename(from, to) }
        )
    }

    func testReadingAHatLeftOnlyUnderItsStagingNameRenamesItBack() throws {
        let store = KeychainItemStore()
        store.items[staging] = Data("interrupted".utf8)
        var finds = 0

        let value = try readParked(from: store, finds: &finds)

        XCTAssertEqual(value, Data("interrupted".utf8))
        XCTAssertEqual(store.items, [parked: Data("interrupted".utf8)])
        XCTAssertEqual(finds, 0, "security find must not run")
    }

    func testReadingAStagingItemThatCannotBeRenamedStillReturnsIt() throws {
        let store = KeychainItemStore()
        store.items[staging] = Data("interrupted".utf8)
        store.renameStatus = errSecDuplicateItem
        var finds = 0

        let value = try readParked(from: store, finds: &finds)

        XCTAssertEqual(value, Data("interrupted".utf8))
        XCTAssertEqual(store.items, [staging: Data("interrupted".utf8)], "the item stays where it is")
    }

    func testReadingAHatWithNeitherItemIsNil() throws {
        let store = KeychainItemStore()
        var finds = 0

        let value = try readParked(from: store, finds: &finds)

        XCTAssertNil(value)
        XCTAssertEqual(store.order, ["read \(parked)", "read \(staging)"])
        XCTAssertEqual(finds, 0, "security find must not run")
    }

    func testAStagingItemIsNeverListedAsAHat() {
        let names = [Slot.parked("A-1"), Slot.legacyParked("A-1"), Slot.codexParked("C-1")].map(Keychain.stagingName)
        var dump = ""
        for name in names + [Slot.parked("B-2"), Slot.codexParked("D-4")] {
            dump += "keychain: \"/k\"\nattributes:\n    \"acct\"<blob>=\"me\"\n    \"svce\"<blob>=\"\(name)\"\n"
        }
        for name in names {
            XCTAssertFalse(Slot.hatsOwnedPrefixes.contains(where: name.hasPrefix), name)
        }

        XCTAssertEqual(Keychain.parsedParkedIDs(dump: dump, account: "me"), ["B-2"])
        XCTAssertEqual(Keychain.parsedParkedIDs(dump: dump, account: "me", prefixes: [Slot.codexParked("")]), ["D-4"])
    }

    private func read(own: Keychain.OwnRead, findPrints: String = "", found: inout [[String]]) throws -> Data? {
        var seen: [[String]] = []
        defer { found = seen }
        return try Keychain.read(
            service: Slot.parked("A-1"),
            account: "me",
            readOwn: { _, _ in own },
            find: { arguments in
                seen.append(arguments)
                return Keychain.Result(status: 0, stdout: findPrints, stderr: "")
            }
        )
    }

    func testAnItemTheAPIReadsIsReturnedWithoutRunningSecurity() throws {
        var finds: [[String]] = []

        let value = try read(own: .found(Data("own".utf8)), findPrints: "other", found: &finds)

        XCTAssertEqual(value, Data("own".utf8))
        XCTAssertEqual(finds, [], "security find must not run when the API read the item")
    }

    func testAnItemTheAPIDoesNotFindIsNilWithoutRunningSecurity() throws {
        var finds: [[String]] = []

        let value = try read(own: .missing, findPrints: "other", found: &finds)

        XCTAssertNil(value)
        XCTAssertEqual(finds, [], "security find must not run when the API found no item")
    }

    func testARefusedItemThatSecurityDoesNotFindIsNil() throws {
        let value = try Keychain.read(
            service: Slot.parked("A-1"),
            account: "me",
            readOwn: { _, _ in .refused(errSecAuthFailed) },
            find: { _ in Keychain.Result(status: 44, stdout: "", stderr: "could not be found") }
        )

        XCTAssertNil(value)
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

    func testAnItemTheAPIIsRefusedFallsBackToSecurity() throws {
        var finds: [[String]] = []

        let value = try read(own: .refused(errSecAuthFailed), findPrints: "legacy", found: &finds)

        XCTAssertEqual(value, Data("legacy".utf8))
        XCTAssertEqual(finds, [["find-generic-password", "-s", Slot.parked("A-1"), "-a", "me", "-w"]])
    }
}
