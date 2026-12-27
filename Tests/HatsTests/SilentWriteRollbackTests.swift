import XCTest
@testable import Hats

final class SilentWriteRollbackTests: XCTestCase {
    private let slot = "Claude Code-credentials"
    private let before = Data("before".utf8)
    private let incoming = Data("incoming".utf8)
    private let target = Account(id: "b", email: "b@example.com", browser: nil)

    private func switchLogin(leaving left: Data) throws -> (keychain: FakeKeychain, error: Error?) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let keychain = FakeKeychain([slot: before])
        keychain.silentWriteLeaves = [slot: left]
        let store = AccountStore(
            osAccount: "silent-write",
            keychain: keychain.world(),
            system: FakeSystem(home: folder.path).world(),
            index: folder.appendingPathComponent("accounts.json"),
            fetchingTokenIdentity: OfflineProfile.fetch
        )
        do {
            try store.rollingBackOnFailure(
                incoming: incoming,
                liveBefore: before,
                target: target,
                inSlot: slot
            ) {
                try store.writeVerified(incoming, to: slot, label: "b")
            }
            return (keychain, nil)
        } catch {
            return (keychain, error)
        }
    }

    func testASilentWriteThatLandedIsRolledBack() throws {
        let (keychain, error) = try switchLogin(leaving: incoming)

        XCTAssertTrue(error is KeychainUnanswered, "got \(String(describing: error))")
        XCTAssertEqual(keychain.contents[slot], before)
        XCTAssertEqual(keychain.writes.map(\.data), [incoming, before])
    }

    func testALoginOfSomebodyElseFoundAfterASilentWriteIsLeftAlone() throws {
        let stranger = Data("stranger".utf8)
        let (keychain, error) = try switchLogin(leaving: stranger)

        guard case SwitchError.liveSlotMovedDuringRollback = try XCTUnwrap(error) else {
            return XCTFail("got \(String(describing: error))")
        }
        XCTAssertEqual(keychain.contents[slot], stranger)
        XCTAssertEqual(keychain.writes.map(\.data), [incoming])
    }
}
