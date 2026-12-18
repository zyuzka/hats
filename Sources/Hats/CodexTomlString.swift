import Foundation

typealias CodexTomlText = Substring.UnicodeScalarView

struct CodexTomlString {
    static let escapes: [Unicode.Scalar: Unicode.Scalar] = [
        "b": "\u{08}",
        "t": "\t",
        "n": "\n",
        "f": "\u{0C}",
        "e": "\u{1B}",
        "r": "\r",
        "\"": "\"",
        "\\": "\\",
    ]
    static let digitCounts: [Unicode.Scalar: Int] = [
        "x": 2,
        "u": 4,
        "U": 8,
    ]
    static let longestClosingRun = 5

    let quote: Unicode.Scalar
    let width: Int
    private(set) var content = String.UnicodeScalarView()
    private(set) var isValid = true
    private var isFresh = true
    private var isTrimming = false

    var isMultiLine: Bool { width == 3 }
    var decoded: String? { isValid ? String(content) : nil }

    static func isBlank(_ scalar: Unicode.Scalar) -> Bool { scalar == " " || scalar == "\t" }

    static func createOpening(_ text: CodexTomlText) -> (string: CodexTomlString, rest: CodexTomlText)? {
        guard let quote = text.first, quote == "\"" || quote == "'" else { return nil }
        let width = text.starts(with: repeatElement(quote, count: 3)) ? 3 : 1

        return (CodexTomlString(quote: quote, width: width), text.dropFirst(width))
    }

    mutating func findRestAfterClosing(in text: CodexTomlText) -> CodexTomlText? {
        var rest = isTrimming ? text.drop(while: Self.isBlank) : text
        isTrimming = isTrimming && rest.isEmpty
        while let next = rest.first {
            if next == "\\", quote == "\"" {
                rest = findRestAfterEscape(rest.dropFirst())
                continue
            }
            let run = rest.prefix(while: { $0 == quote }).count
            if run >= width { return findRestAfterClosingRun(run, in: rest) }
            content.append(next)
            isFresh = false
            rest = rest.dropFirst()
        }

        return nil
    }

    mutating func endLine() {
        guard !isTrimming else { return }
        if !isFresh { content.append("\n") }
        isFresh = false
    }

    private mutating func findRestAfterClosingRun(_ run: Int, in text: CodexTomlText) -> CodexTomlText {
        let taken = isMultiLine ? min(run, Self.longestClosingRun) : width
        content.append(contentsOf: repeatElement(quote, count: taken - width))

        return text.dropFirst(taken)
    }

    private mutating func findRestAfterEscape(_ text: CodexTomlText) -> CodexTomlText {
        if isMultiLine, text.allSatisfy(Self.isBlank) {
            isTrimming = true
            return text.dropFirst(text.count)
        }
        isFresh = false
        guard let letter = text.first else {
            isValid = false
            return text
        }
        if let simple = Self.escapes[letter] {
            content.append(simple)
            return text.dropFirst()
        }
        let count = Self.digitCounts[letter] ?? 0
        let digits = text.dropFirst().prefix(count)
        guard count > 0, digits.count == count, let scalar = Self.findScalar(digits) else {
            isValid = false
            return text.dropFirst()
        }
        content.append(scalar)

        return text.dropFirst(1 + count)
    }

    private static func findScalar(_ digits: CodexTomlText) -> Unicode.Scalar? {
        guard digits.allSatisfy(\.properties.isASCIIHexDigit) else { return nil }
        guard let code = UInt32(String(Substring(digits)), radix: 16) else { return nil }

        return Unicode.Scalar(code)
    }
}
