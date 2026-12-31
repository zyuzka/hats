import Foundation

extension Keychain {
    static let interactiveCommandLimit = 4032

    static func writeLiveItem(
        service: String,
        account: String,
        data: Data,
        runInteractive: (Data) -> Result = { run(["-i"], input: $0) },
        silence: KeychainSilence = .shared
    ) throws {
        let command = try createInteractiveAddCommand(
            service: service,
            account: account,
            data: data
        )
        let result = ask(
            service,
            for: .write,
            noting: silence
        ) {
            runInteractive(command)
        }
        guard result.status == 0 else {
            throw createLiveWriteError(from: result, in: "write \(service)")
        }
    }

    static func measure(service: String, account: String, login: Data) -> LoginSize {
        do {
            _ = try createInteractiveAddCommand(
                service: service,
                account: account,
                data: login
            )
        } catch let size as LiveLoginTooLarge {
            return .tooLarge(size)
        } catch {
            return .fits
        }

        return .fits
    }

    static func createInteractiveAddCommand(service: String, account: String, data: Data) throws -> Data {
        guard !hasUnquotableCharacter(service), !hasUnquotableCharacter(account) else {
            throw KeychainError(
                operation: "write \(service)",
                detail: "the item name cannot be quoted for security -i; nothing was written"
            )
        }
        let start = "add-generic-password -U -a \"\(account)\" -s \"\(service)\""
        let inHex = Data("\(start) -X \"\(hexString(data))\"\n".utf8)
        guard inHex.count > interactiveCommandLimit else { return inHex }
        guard !data.contains(where: isEndOfACommand) else {
            throw LiveLoginTooLarge(loginBytes: data.count, commandBytes: inHex.count)
        }
        let asText = Data("\(start) -w \"".utf8) + quoted(data) + Data("\"\n".utf8)
        guard asText.count <= interactiveCommandLimit else {
            throw LiveLoginTooLarge(loginBytes: data.count, commandBytes: min(inHex.count, asText.count))
        }

        return asText
    }

    private static func createLiveWriteError(from result: Result, in operation: String) -> Error {
        guard result.status > 0 else { return result.createError(in: operation) }
        let reasons = result.stderr
            .split(separator: "\n")
            .filter { $0.hasPrefix("security: Sec") }
            .joined(separator: "\n")

        return KeychainError(
            operation: operation,
            detail: reasons.isEmpty ? "security stopped with status \(result.status)" : reasons
        )
    }

    private static func hexString(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func quoted(_ data: Data) -> Data {
        var bytes = Data()
        for byte in data {
            if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "\\") { bytes.append(UInt8(ascii: "\\")) }
            bytes.append(byte)
        }

        return bytes
    }

    private static func isEndOfACommand(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "\n") || byte == 0
    }

    private static func hasUnquotableCharacter(_ name: String) -> Bool {
        name.unicodeScalars.contains { "\"\\\n\r".unicodeScalars.contains($0) }
    }
}
