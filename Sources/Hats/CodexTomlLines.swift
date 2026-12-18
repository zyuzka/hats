import Foundation

struct CodexTomlLines {
    private(set) var depth = 0
    private(set) var openQuote: String?

    var isInsideAValue: Bool { depth > 0 || openQuote != nil }

    static func isAHeader(_ line: String) -> Bool {
        var probe = CodexTomlLines()
        let code = probe.findCode(line).trimmingCharacters(in: .whitespaces)

        return code.hasPrefix("[")
            && code.hasSuffix("]")
            && !probe.isInsideAValue
    }

    @discardableResult
    mutating func findCode(_ line: String) -> Substring {
        var rest = Substring(line)
        while let next = rest.first {
            if let quote = openQuote {
                rest = findRestAfterClosing(quote, in: rest)
                continue
            }
            if next == "#" { return line[..<rest.startIndex] }
            if next == "\"" || next == "'" {
                rest = findRestAfterOpening(next, in: rest)
                continue
            }
            if next == "[" { depth += 1 }
            if next == "]" { depth = max(0, depth - 1) }
            rest = rest.dropFirst()
        }
        if openQuote?.count == 1 { openQuote = nil }

        return Substring(line)
    }

    private mutating func findRestAfterOpening(_ quote: Character, in text: Substring) -> Substring {
        let triple = String(repeating: quote, count: 3)
        let opened = text.hasPrefix(triple) ? triple : String(quote)
        openQuote = opened

        return findRestAfterClosing(opened, in: text.dropFirst(opened.count))
    }

    private mutating func findRestAfterClosing(_ quote: String, in text: Substring) -> Substring {
        var rest = text
        while !rest.isEmpty {
            if quote.hasPrefix("\""), rest.first == "\\" {
                rest = rest.dropFirst(2)
                continue
            }
            if rest.hasPrefix(quote) {
                openQuote = nil
                return rest.dropFirst(quote.count)
            }
            rest = rest.dropFirst()
        }

        return rest
    }
}
