import Foundation

enum SignInStage: Equatable {
    case starting
    case waitingForTheCode
    case working
}

struct SignInTranscript: Equatable {
    private(set) var text = ""
    private(set) var awaitsTheCode = false
    private(set) var codes: [String] = []

    static let prompt = "Paste code here"
    static let refusal = "Invalid code."
    static let offer = "If the browser didn't open, visit: "

    mutating func read(_ chunk: String) {
        text += chunk
        guard chunk.contains(Self.prompt) || chunk.contains(Self.refusal) else { return }
        awaitsTheCode = true
    }

    mutating func sent(_ code: String) {
        text += code + "\n"
        codes.append(code)
        awaitsTheCode = false
    }

    var stage: SignInStage {
        guard !text.isEmpty else { return .starting }
        return awaitsTheCode ? .waitingForTheCode : .working
    }

    static let longestCharacter = 4

    static func getText(of data: Data, isLast: Bool) -> (text: String, tail: Data) {
        for length in 0..<longestCharacter where !isLast && length <= data.count {
            guard let text = String(data: data.dropLast(length), encoding: .utf8) else { continue }

            return (text, Data(data.suffix(length)))
        }

        return (String(bytes: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self), Data())
    }

    var hasAskedThePerson: Bool { text.contains("https://") || text.contains(Self.prompt) }

    var textWithoutAddresses: String {
        text.split(whereSeparator: \.isNewline).filter { !$0.contains("://") }.joined(separator: "\n")
    }

    var signInURL: URL? {
        guard let after = text.components(separatedBy: Self.offer).dropFirst().first else { return nil }
        return URL(string: String(after.prefix { !$0.isWhitespace }))
    }
}
