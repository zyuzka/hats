import XCTest
@testable import Hats

final class KeychainHexCopyTests: XCTestCase {
    private let parked = Slot.parked("A-1")
    private let login = Data(#"{"claudeAiOauth":{"accessToken":"t"},"имя":"шляпа"}"#.utf8)

    private func hex(_ data: Data) -> Data { Data(data.map { String(format: "%02x", $0) }.joined().utf8) }

    private func read(_ stored: Data, isRefused: Bool) throws -> Data? {
        let store = KeychainItemStore()
        store.items[parked] = stored
        if isRefused { store.refused = [parked] }

        return try store.read(parked) { _ in
            Keychain.Result(status: 0, stdout: String(decoding: stored, as: UTF8.self), stderr: "")
        }
    }

    func testACopyAnEarlierVersionStoredAsHexIsReadAsTheLogin() throws {
        let plain = Data(#"{"a":1}"#.utf8)
        for copy in [login, plain] {
            for isRefused in [false, true] {
                XCTAssertEqual(try read(hex(copy), isRefused: isRefused), copy, "through security: \(isRefused)")
                XCTAssertEqual(try read(copy, isRefused: isRefused), copy, "through security: \(isRefused)")
            }
        }
    }

    func testOnlyTheHexOfAJSONObjectIsDecoded() throws {
        let others = [
            Data("616263".utf8),
            hex(Data("[1]".utf8)),
            hex(login).dropLast(),
            Data(String(decoding: hex(login), as: UTF8.self).uppercased().utf8),
        ]
        for other in others {
            for isRefused in [false, true] {
                XCTAssertEqual(try read(Data(other), isRefused: isRefused), Data(other))
            }
        }
    }

    func testAStagedHexCopyIsReadAsTheLogin() throws {
        let store = KeychainItemStore()
        store.items[Keychain.stagingName(for: parked)] = hex(login)

        XCTAssertEqual(try store.read(parked) { _ in Keychain.Result(status: 44, stdout: "", stderr: "") }, login)
    }

    func testAHexCopyIsPutOnWithoutAFalseError() throws {
        let security = FakeSecurity()
        let copy = try XCTUnwrap(try read(hex(login), isRefused: false))

        try Keychain.writeLiveItem(
            service: "ST",
            account: "me",
            data: copy,
            runInteractive: security.take,
            silence: KeychainSilence()
        )
        let live = try Keychain.read(
            service: "ST",
            account: "me",
            find: { _ in Keychain.Result(status: 0, stdout: security.printed, stderr: "") },
            silence: KeychainSilence()
        )

        XCTAssertEqual(live, copy)
        XCTAssertEqual(security.stored, login)
    }
}
