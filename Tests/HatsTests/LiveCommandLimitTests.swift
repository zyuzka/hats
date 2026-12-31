import XCTest
@testable import Hats

final class LiveCommandLimitTests: XCTestCase {
    private let service = "ST"
    private let hexFrame = "add-generic-password -U -a \"me\" -s \"ST\" -X \"\"\n".utf8.count
    private let textFrame = "add-generic-password -U -a \"me\" -s \"ST\" -w \"\"\n".utf8.count
    private let mixed = #"{"имя":"шляпа 🎩","q":"a\"b\\c'$`#"}"#

    private func write(_ data: Data, to security: FakeSecurity) throws {
        try Keychain.writeLiveItem(
            service: service,
            account: "me",
            data: data,
            runInteractive: security.take,
            silence: KeychainSilence()
        )
    }

    private func readBack(from security: FakeSecurity) throws -> Data? {
        try Keychain.read(
            service: service,
            account: "me",
            find: { _ in Keychain.Result(status: 0, stdout: security.printed, stderr: "") },
            silence: KeychainSilence()
        )
    }

    private func createLogin(startingWith start: String, forATextCommandOf bytes: Int) -> Data {
        let escapes = start.utf8.filter { $0 == UInt8(ascii: "\"") || $0 == UInt8(ascii: "\\") }.count
        let rest = bytes - textFrame - start.utf8.count - escapes

        return Data((start + String(repeating: "z", count: rest)).utf8)
    }

    func testAValueThatFitsInHexGoesInHexUpToTheLimit() throws {
        let security = FakeSecurity()
        let bytes = (Keychain.interactiveCommandLimit - hexFrame) / 2
        let login = Data(repeating: 0x41, count: bytes)

        try write(login, to: security)

        let hex = String(repeating: "41", count: bytes)
        XCTAssertEqual(
            security.commands.map { String(data: $0, encoding: .utf8) },
            ["add-generic-password -U -a \"me\" -s \"ST\" -X \"\(hex)\"\n"]
        )
        XCTAssertGreaterThan(security.commands[0].count + 2, Keychain.interactiveCommandLimit)
        XCTAssertEqual(try readBack(from: security), login)
    }

    func testOneByteMoreThanHexTakesGoesAsText() throws {
        let security = FakeSecurity()
        let login = Data(repeating: 0x41, count: (Keychain.interactiveCommandLimit - hexFrame) / 2 + 1)

        try write(login, to: security)

        XCTAssertEqual(security.commands.count, 1)
        XCTAssertEqual(security.commands[0].count, textFrame + login.count)
        XCTAssertEqual(try readBack(from: security), login)
    }

    func testTheTextCommandIsExactlyThis() throws {
        let filler = String(repeating: "z", count: 2500)
        let command = try Keychain.createInteractiveAddCommand(
            service: service,
            account: "me",
            data: Data((#"{"q":"a\"b"}"# + filler).utf8)
        )

        XCTAssertEqual(
            String(data: command, encoding: .utf8),
            #"add-generic-password -U -a "me" -s "ST" -w "{\"q\":\"a\\\"b\"}"# + filler + "\"\n"
        )
    }

    func testTheFakeRefusesAFlagSecurityDoesNotHave() {
        let security = FakeSecurity()

        let result = security.take(Data("add-generic-password -U -a \"me\" -s \"ST\" -z \"v\"\n".utf8))

        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(security.stored, Data())
    }

    func testATextCommandUpToTheLimitIsWrittenAndReadBackExactly() throws {
        for start in ["plain", mixed] {
            for bytes in [4031, 4032] {
                let security = FakeSecurity()
                let login = createLogin(startingWith: start, forATextCommandOf: bytes)

                try write(login, to: security)

                XCTAssertEqual(security.commands.map(\.count), [bytes], start)
                XCTAssertEqual(try readBack(from: security), login, "\(start) in \(bytes) bytes")
            }
        }
    }

    func testATextCommandOneByteOverTheLimitDoesNotStartSecurity() {
        for start in ["plain", mixed] {
            let security = FakeSecurity()
            let login = createLogin(startingWith: start, forATextCommandOf: 4033)

            XCTAssertThrowsError(try write(login, to: security)) {
                XCTAssertEqual($0 as? LiveLoginTooLarge, LiveLoginTooLarge(loginBytes: login.count, commandBytes: 4033))
                XCTAssertTrue($0.localizedDescription.contains("4033"), $0.localizedDescription)
                XCTAssertFalse($0.localizedDescription.contains("zzz"), "the message must not carry the login")
            }
            XCTAssertEqual(security.commands, [], start)
        }
    }

    func testASmallUnicodeValueIsReadBackExactly() throws {
        let security = FakeSecurity()

        try write(Data(mixed.utf8), to: security)

        XCTAssertEqual(try readBack(from: security), Data(mixed.utf8))
    }

    func testALineBreakOrANulGoesOnlyInHex() throws {
        for end in ["\n", "\0"] {
            let security = FakeSecurity()
            let small = Data("a\(end)b".utf8)
            try write(small, to: security)
            XCTAssertEqual(try readBack(from: security), small)

            let large = Data((String(repeating: "z", count: 2500) + end).utf8)
            XCTAssertThrowsError(try write(large, to: security)) {
                XCTAssertEqual(
                    $0 as? LiveLoginTooLarge,
                    LiveLoginTooLarge(loginBytes: 2501, commandBytes: hexFrame + 5002)
                )
            }
            XCTAssertEqual(security.commands.count, 1, "the large one must not reach security")
        }
    }

    func testAnErrorOfSecurityThatRepeatsTheLoginIsNotShown() {
        let refusal = "security: SecKeychainItemCreateFromContent (<default>): User interaction is not allowed."
        let cases = [
            ("security: unknown command \"secret-tail\"\nsecret-tail\": returned 1\n", "security stopped with status 1"),
            ("security: unknown command \"secret-tail\"\n\(refusal)\n", refusal),
        ]
        for (stderr, shown) in cases {
            XCTAssertThrowsError(try Keychain.writeLiveItem(
                service: service,
                account: "me",
                data: Data("secret-tail".utf8),
                runInteractive: { _ in Keychain.Result(status: 1, stdout: "", stderr: stderr) },
                silence: KeychainSilence()
            )) {
                XCTAssertEqual($0.localizedDescription, "write ST failed: \(shown)")
            }
        }
    }
}
