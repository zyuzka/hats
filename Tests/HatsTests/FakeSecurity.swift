import Foundation
@testable import Hats

final class FakeSecurity {
    private(set) var commands: [Data] = []
    private(set) var stored = Data()

    func take(_ command: Data) -> Keychain.Result {
        commands.append(command)
        let words = Self.split(command)
        guard words.count == 8, words[0] == Data("add-generic-password".utf8),
              ["-X", "-w"].contains(String(decoding: words[6], as: UTF8.self)) else {
            return Keychain.Result(status: 1, stdout: "", stderr: "security: unknown command")
        }
        stored = words[6] == Data("-X".utf8) ? Self.decodeHex(words[7]) : words[7]

        return Keychain.Result(status: 0, stdout: "", stderr: "")
    }

    var printed: String {
        let isPrintable = stored.allSatisfy { (0x20..<0x7f).contains($0) }

        return isPrintable
            ? String(decoding: stored, as: UTF8.self)
            : stored.map { String(format: "%02x", $0) }.joined()
    }

    private static func split(_ command: Data) -> [Data] {
        var words: [Data] = []
        var word: Data?
        var isQuoted = false
        var isEscaped = false
        for byte in command.prefix(while: { $0 != UInt8(ascii: "\n") && $0 != 0 }) {
            switch byte {
            case _ where isEscaped:
                word = (word ?? Data()) + [byte]
                isEscaped = false
            case UInt8(ascii: "\\"):
                isEscaped = true
            case UInt8(ascii: "\""):
                isQuoted.toggle()
                word = word ?? Data()
            case UInt8(ascii: " ") where !isQuoted:
                if let word { words.append(word) }
                word = nil
            default:
                word = (word ?? Data()) + [byte]
            }
        }
        if let word { words.append(word) }

        return words
    }

    private static func decodeHex(_ digits: Data) -> Data {
        let text = Array(String(decoding: digits, as: UTF8.self))

        return Data(stride(from: 0, to: text.count - 1, by: 2).compactMap { UInt8(String(text[$0...$0 + 1]), radix: 16) })
    }
}
